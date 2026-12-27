class_name GhostRacer
extends Node3D
## A see-through car to race in free drive: the player's best lap of the session on this
## track, or the AI lap one level faster than it. It touches nothing.
##
## Each car has its own best, and so do wet and dry. The AI laps are driven in the native
## simulation (NativeGhostLap), a slice a frame, at every level.

## RaceSettings.ghost.
const MODES := ["off", "best", "ai"]
const NAMES := ["Off", "My best", "Next AI"]
const DETAILS := ["", "Your best this session", "The next level up"]
const LEVELS := 5
## Processor time a frame for driving the AI laps, while driving and while paused.
const BUDGET_USEC := 1000
const PAUSED_BUDGET_USEC := 4000
const SLICE := 24
## Seconds the ghost rolls on after its finish while it fades.
const FADE := 0.7
## Laps longer than this aren't recorded.
const LONGEST := 1200.0
const MINE := Color(0.55, 0.82, 1.0)
const RIVAL := Color(0.86, 0.45, 1.0)

static var _best := {}
## The AI's lap at each level, slowest level first. Null where it had no clean one.
static var _ai := {}

var drive: DriveScene
var car: Car
## The lap being replayed, if any.
var lap: GhostLap

var _rows := PackedFloat32Array()
var _last_rows := PackedFloat32Array()
var _run: NativeGhostLap
var _run_key := ""
var _line_key := ""
## Draws the shell: see-through, behind a pass that lays down its depth, or dithered.
var _glow: ShaderMaterial
var _depth: ShaderMaterial
var _dither: ShaderMaterial
var _dithered := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# After the cameras and the clock.
	process_priority = 20
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_glow = ShaderMaterial.new()
	_glow.shader = preload("res://scripts/drive/ghost.gdshader")
	_depth = ShaderMaterial.new()
	_depth.shader = preload("res://scripts/drive/ghost_depth.gdshader")
	_depth.render_priority = -1
	_depth.next_pass = _glow
	_dither = ShaderMaterial.new()
	_dither.shader = preload("res://scripts/drive/ghost_dither.gdshader")
	# Never drawn. The web's shader warm-up finds the materials on it.
	var sample := MeshInstance3D.new()
	sample.name = "Sample"
	sample.mesh = BoxMesh.new()
	sample.material_override = _depth
	sample.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sample.visible = false
	add_child(sample)
	drive.race.line_built.connect(_on_line_built)
	_on_line_built()


## A ghost can be chosen in the drive under way: one player, free driving on the circuit.
func offered() -> bool:
	return not drive.menu.active and drive.place == "track" and not drive.race.in_race() and drive.players.playing().size() < 2


func on() -> bool:
	return offered() and drive.race.settings.ghost != "off"


func shown() -> bool:
	return car != null and car.visible


func color() -> Color:
	return RIVAL if lap != null and lap.level > 0 else MINE


## How far behind the ghost the player is, in seconds. Negative is ahead.
func delta() -> float:
	if lap == null or drive.lap_time < 0.0:
		return NAN
	return drive.lap_time - lap.passed(drive._track_index)


func status() -> String:
	if lap != null:
		return "Ghost: %s %s" % [lap.title, TimingBoard.lap_text(lap.time)]
	if drive.race.settings.ghost == "ai" and (_ai.get(_ai_key(), []) as Array).size() < LEVELS:
		return "Ghost: AI is getting ready"
	return "Ghost: set a lap to race it"


func _key() -> String:
	return "%s|%s|%s" % [drive.track.built_id, drive.car.tuning.car_id, drive.track.wet]


## The AI also drives differently for another setup, line or tune.
func _ai_key() -> String:
	return "%s|%s|%s" % [_key(), drive.ai_tuner._current_key(), _line_key]


func _on_line_built() -> void:
	var tune := drive.race.tune
	_line_key = "%d" % hash([drive.race.line.line_d, tune.mu, tune.brake, tune.corner_speed, tune.corner_brake, tune.level_factors] if tune != null else [drive.race.line.line_d])


func best() -> GhostLap:
	return _best.get(_key())


func _choose() -> GhostLap:
	var mine := best()
	if drive.race.settings.ghost == "best":
		return mine
	var laps: Array = _ai.get(_ai_key(), [])
	for l: GhostLap in laps:
		if l != null and (mine == null or l.time < mine.time):
			return l
	# Faster than every AI: only your own lap is left to beat.
	return mine if laps.size() == LEVELS else null


## Called each physics tick with the time into the lap. The time says which row is due, so
## a rewind only has to put the clock back.
func record(point: int, t: float) -> void:
	if t < 0.0 or t > LONGEST:
		return
	var tick := roundi(t * GhostLap.TICKS)
	if tick % GhostLap.EVERY != 0:
		return
	var due := tick / GhostLap.EVERY * GhostLap.STRIDE
	if _rows.size() > due:
		_rows.resize(due)
	if _rows.size() == due:
		_add_row(_rows, point)


func _add_row(rows: PackedFloat32Array, point: int) -> void:
	var c := drive.car
	var at := c.global_position
	var q := c.global_basis.get_rotation_quaternion()
	for v: float in [at.x, at.y, at.z, q.x, q.y, q.z, q.w, c.steer_angle]:
		rows.append(v)
	for w in c.wheels:
		rows.append(w.compression)
	rows.append(point)


func finish(point: int, t: float) -> void:
	_last_rows = _rows
	_rows = PackedFloat32Array()
	var whole := _last_rows.size() == ceili(roundi(t * GhostLap.TICKS) / float(GhostLap.EVERY)) * GhostLap.STRIDE
	var mine := best()
	if not whole or (mine != null and mine.time <= t):
		return
	var rows := _last_rows.duplicate()
	# Packed arrays are passed by reference.
	_add_row(rows, point)
	var fresh := GhostLap.new(rows, t, "Your best")
	if fresh.measure(drive.track.points.size()):
		_best[_key()] = fresh


## A rewind went back over the start line.
func unfinish() -> void:
	_rows = _last_rows


func _process(delta_t: float) -> void:
	if not on():
		lap = null
		_run = null
		if car != null:
			car.queue_free()
			car = null
		return
	if drive.race.settings.ghost == "ai" and not drive.tuning_panel.visible:
		_drive_ai()
	lap = _choose()
	_show(delta_t)


func _drive_ai() -> void:
	var key := _ai_key()
	if not _ai.has(key):
		if _ai.size() > 8:
			_ai.clear()
		_ai[key] = []
	var laps: Array = _ai[key]
	if laps.size() >= LEVELS:
		_run = null
		return
	var level := laps.size() + 1
	if _run == null or _run_key != key:
		_run = NativeGhostLap.new()
		_run_key = key
		var tuning := drive.car.tuning
		_run.start(drive.race.native, tuning, drive.race.ai_grip(tuning, level), drive.track.wet, level)
		return
	var until := Time.get_ticks_usec() + (PAUSED_BUDGET_USEC if drive.time.paused else BUDGET_USEC)
	while Time.get_ticks_usec() < until:
		if not _run.step(SLICE):
			continue
		var l := GhostLap.new(_run.rows(), _run.lap(), "%s AI" % AiSkill.level_name(level), level) if _run.lap() > 0.0 else null
		laps.append(l if l != null and l.measure(drive.track.points.size()) else null)
		_run = null
		return


func _show(delta_t: float) -> void:
	if car == null or _dithered != Graphics.temporal or car.definition != drive.car.definition or car.rim_style != drive.car.rim_style:
		_build()
	var t := drive.time.shown_lap_time()
	var hidden := lap == null or t < 0.0 or t > lap.time + FADE or (drive.showroom != null and drive.showroom.active)
	car.visible = not hidden
	if hidden:
		return
	car.global_transform = lap.pose(t)
	# See through it on the way past, and out of the camera's way.
	var at := car.global_position + Vector3.UP * 0.5
	var near := smoothstep(2.0, 8.0, at.distance_to(drive.car.get_global_transform_interpolated().origin))
	var eye := get_viewport().get_camera_3d()
	if eye != null:
		near = minf(near, smoothstep(2.5, 6.0, at.distance_to(eye.global_position)))
	var shell := _dither if _dithered else _glow
	shell.set_shader_parameter("frame", Engine.get_process_frames() % 64)
	shell.set_shader_parameter("tint", color())
	shell.set_shader_parameter("strength", near * (1.0 - clampf((t - lap.time) / FADE, 0.0, 1.0)))
	var stance := lap.stance(t)
	car.steer_angle = stance[0]
	car.speed = lap.speed(t)
	for i in 4:
		var w := car.wheels[i]
		w.compression = stance[i + 1]
		w.spin = car.speed / w.radius
	car._update_wheel_visuals(0.0 if drive.time.paused else delta_t)


func _build() -> void:
	if car != null:
		car.free()
	_dithered = Graphics.temporal
	car = Showroom.parked_car(drive.car.definition, color())
	car.name = "GhostCar"
	add_child(car)
	# A car turns its collisions on as it enters the tree.
	car.collision_layer = 0
	car.collision_mask = 0
	if car._lights != null:
		car._lights.free()
		car._lights = null
	car.set_rims(drive.car.rim_style)
	var inside := CarModel.CABIN_PARTS + CarModel.UNDER_PARTS + CarModel.SMALL_PARTS
	for n in car.find_children("*", "GeometryInstance3D", true, false):
		var g := n as GeometryInstance3D
		# What can't be seen from outside, and the plain stand-in that casts the shadow.
		if CarModel._named(n.name, inside) or g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			g.visible = false
			continue
		g.material_override = _dither if _dithered else _depth
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
