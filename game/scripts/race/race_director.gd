class_name RaceDirector
extends Node3D

const SETTINGS_PATH := "res://tuning/race.tres"
const ROWS := [
	["Race", "race", "ai_level", 0.25, 1.0, 5.0],
	["Race", "race", "opponents", 1.0, 0.0, 11.0],
	["Race", "race", "laps", 1.0, 1.0, 20.0],
]
const GHOST_BACK := 70.0
const COUNTDOWN := 3.5

enum State { PRACTICE, COUNTDOWN, RACING, DONE }

signal race_started
signal line_built

var track: RaceTrack
var line: RacingLine
var settings: RaceSettings
var competitors: Array[Competitor] = []
var player: Competitor
var player_car: Car
## The cars of players 2 to 4 (LocalPlayers) in this race.
var other_cars: Array[Car] = []
var state := State.PRACTICE
var race_clock := 0.0
var laps := 3
var level := 3.0
var finish_order: Array[Competitor] = []
var racing := false
var seed_value := 1
var bot_level := 0
var tune: TrackTune
var built_grip := -1.0
## The car the line was made for.
var built_car := ""
var hot_lap := false
var native := NativeRace.new()

var _ai_cars: Array[Car] = []
var _in := PackedFloat64Array()


## A cold launch opens on pole. Park the last car with its saved paint.
## Track changes carry settings directly and keep the current selection.
static func load_settings(start_menu := false) -> RaceSettings:
	var saved := SavePath.read(SETTINGS_PATH)
	var s: RaceSettings = load(saved) if ResourceLoader.exists(saved) else RaceSettings.new()
	if start_menu and roundi(s.car) != CarCatalog.LINEUP[0]:
		s = s.duplicate(true)
		s.select_car(CarCatalog.LINEUP[0])
	if WebPage.active() and saved == SETTINGS_PATH:
		s = first_visit(s)
	# The web boot scene reads this before building the track. Request the
	# right panorama then, so Rain doesn't first compile the Sunny shaders.
	if Graphics.env("RAIN") == "1":
		s = s.duplicate()
		s.lighting = Lighting.PRESETS.find("res://env/sky/rain.tres")
	return s


## What a web visitor who has saved nothing starts with. race.tres is the owner's: free
## drive, and the fastest AI. A newcomer gets a race they can win.
static func first_visit(shipped: RaceSettings) -> RaceSettings:
	var s: RaceSettings = shipped.duplicate()
	s.mode = "race"
	s.ai_level = 1.0
	return s


func _ready() -> void:
	process_physics_priority = -8
	native.set_history_capacity(TimeControl.CAPACITY)
	if settings == null:
		settings = load_settings()
	SpeedUnits.apply(settings.units)


func difficulty() -> DifficultyPreset:
	return DifficultyPreset.named(settings.difficulty)


## Give the planner the same asphalt limit as the contact solver. Keep the
## actual setup dry so every wheel can mix kerb, asphalt and grass separately.
static func planning_tuning(tuning: CarTuning, wet_pavement: bool) -> CarTuning:
	if not wet_pavement:
		return tuning
	var wet := tuning.duplicate() as CarTuning
	wet.tire_grip *= NativeTrack.wet_grip(false)
	return wet


## AI-only tuning. Reserve up to 10% of wet grip for simultaneous braking
## and steering corrections. Easier levels already leave more margin.
func _ai_grip_scale(lvl := level) -> float:
	return lerpf(0.94, 0.90, clampf((lvl - 1.0) * 0.5, 0.0, 1.0)) if track.wet else 1.0


## The grip the AI at a level plans with in this car and weather.
func ai_grip(tuning: CarTuning, lvl: float) -> float:
	return planning_tuning(tuning, track.wet).tire_grip * _ai_grip_scale(lvl)


func set_wet(wet: bool, tuning: CarTuning) -> void:
	if wet == track.wet:
		return
	track.wet = wet
	if line == null:
		return
	if not in_race():
		build_line(tuning)
		return
	var plan := planning_tuning(tuning, track.wet)
	line.limits = CarLimits.new(plan)
	native.set_planning_grip(plan.tire_grip, _ai_grip_scale())
	_sync_speeds()


## `prebuilt` is a line already loaded or solved for this track (by the scene that built
## it in the background); it is used in place of building another.
func build_line(tuning: CarTuning, prebuilt: RacingLine = null) -> void:
	var plan := planning_tuning(tuning, track.wet)
	var limits := CarLimits.new(plan)
	var fresh := line == null
	if fresh and prebuilt != null and prebuilt.track == track and prebuilt.line_d.size() == prebuilt.n:
		line = prebuilt
		line.limits = limits
	elif fresh:
		line = RacingLine.new(track, limits)
		# Refreshed below, once, with the tune's margins and offsets if there is one.
		line.build()
	else:
		line.limits = limits
	tune = AiTuner.cached_tune(line, plan)
	if tune == null:
		tune = TrackTune.load_for_grip(line, plan.tire_grip, plan.car_id)
	if tune == null and track.wet:
		# A drawn track may only have a custom dry line. Reuse its offsets
		# and recompute speeds at the reduced limit.
		tune = AiTuner.cached_tune(line, tuning)
	if tune != null:
		line.set_margins(tune.edge_margin, tune.curb_reach)
		line.line_d = tune.line_offsets
	if fresh:
		line.refresh()
	built_grip = tuning.tire_grip
	built_car = tuning.car_id
	if not native.build(track.native, plan, line.line_d, line.edge_margin, line.curb_reach, tune):
		push_error("NativeRace.build failed")
	_sync_speeds()


func _sync_speeds() -> void:
	line.line_v = PackedFloat32Array(Array(native.line_speeds(1.0, 1.0)))
	line.lap_time = native.model_lap()
	line_built.emit()


func start_race(player_target: Car, ai_tuning: CarTuning = null, others: Array[Car] = []) -> void:
	end_race()
	player_car = player_target
	other_cars = others
	var base_tuning: CarTuning = player_car.tuning if player_car != null else (ai_tuning if ai_tuning != null else CarTuning.new())
	build_line(base_tuning)
	laps = int(settings.laps)
	level = settings.ai_level
	native.start_race_with(seed_value, settings.laps, settings.ai_level, settings.opponents, bot_level, 1 + others.size() if player_car != null else 0)
	_spawn(base_tuning, false)
	race_started.emit()


func start_hot_lap(tuning: CarTuning, hot_level: float) -> Competitor:
	end_race()
	build_line(tuning)
	laps = 99
	level = hot_level
	native.start_hot_lap(seed_value, GHOST_BACK, hot_level)
	_spawn(tuning, true)
	hot_lap = true
	return competitors[0] if competitors.size() > 0 else null


func _spawn(base_tuning: CarTuning, ghost: bool) -> void:
	if track.wet:
		native.set_planning_grip(base_tuning.tire_grip * NativeTrack.wet_grip(false), _ai_grip_scale())
	competitors.clear()
	finish_order.clear()
	player = null
	for i in native.count():
		var c := Competitor.new()
		c.id = i
		c.name = native.name(i)
		c.is_player = native.is_player(i)
		var has_driver := native.has_driver(i)
		var human := native.human_index(i)
		if human > 0:
			c.car = other_cars[human - 1]
			c.color = c.car.body_color
		elif c.is_player and player_car != null:
			player = c
			c.car = player_car
			c.color = player_car.body_color
		else:
			var created := native.creation_index(i)
			var def := _definition(base_tuning)
			var p := settings.paint_for(roundi(settings.car))
			c.color = def.paint(p) if c.is_player else def.paint(p + 1 + maxi(created, 0))
			var car := Car.new()
			car.definition = def
			car.tuning = base_tuning.duplicate()
			car.body_color = c.color
			car.track = track
			car.name = "AI_%s" % c.name
			add_child(car)
			if ghost:
				car.collision_mask = Car.GROUND_LAYER | Car.WALL_LAYER
				car.collision_layer = 0
			_ai_cars.append(car)
			c.car = car
		if has_driver:
			var dr := AiDriver.new()
			dr.setup(c, self, _skill_of(i))
			c.driver = dr
		competitors.append(c)
	_in.resize(competitors.size() * NativeRace.IN_STRIDE)
	_apply(native.snapshot())


func _skill_of(i: int) -> AiSkill:
	var a := native.skill(i)
	var s := AiSkill.new()
	s.level = int(a[0])
	s.level_value = a[1]
	s.mu = a[2]
	s.replan = a[3]
	return s


func end_race() -> void:
	for car in _ai_cars:
		car.queue_free()
	_ai_cars.clear()
	if player_car != null:
		player_car.hold = false
	for car in other_cars:
		car.hold = false
	other_cars = []
	competitors.clear()
	finish_order.clear()
	player = null
	state = State.PRACTICE
	racing = false
	hot_lap = false
	native.end_race()


func start_lights() -> int:
	if state != State.COUNTDOWN:
		return 0
	return clampi(int((race_clock + COUNTDOWN) / (COUNTDOWN - 0.5) * 5.0), 0, 5)


func in_race() -> bool:
	return state != State.PRACTICE


func _physics_process(delta: float) -> void:
	if state == State.PRACTICE or competitors.is_empty():
		return
	_pack()
	_apply(native.update(delta, _in))


func _pack() -> void:
	var stride: int = NativeRace.IN_STRIDE
	for c in competitors:
		var car := c.car
		var b := c.id * stride
		var xf := car.global_transform
		var bx := xf.basis.x
		var by := xf.basis.y
		var bz := xf.basis.z
		var lv := car.linear_velocity
		var av := car.angular_velocity
		_in[b] = xf.origin.x
		_in[b + 1] = xf.origin.y
		_in[b + 2] = xf.origin.z
		_in[b + 3] = bx.x
		_in[b + 4] = bx.y
		_in[b + 5] = bx.z
		_in[b + 6] = by.x
		_in[b + 7] = by.y
		_in[b + 8] = by.z
		_in[b + 9] = bz.x
		_in[b + 10] = bz.y
		_in[b + 11] = bz.z
		_in[b + 12] = lv.x
		_in[b + 13] = lv.y
		_in[b + 14] = lv.z
		_in[b + 15] = av.x
		_in[b + 16] = av.y
		_in[b + 17] = av.z
		_in[b + 18] = car.speed
		_in[b + 19] = car.body_slip
		_in[b + 20] = car.engine_rpm
		_in[b + 21] = car.gear
		_in[b + 22] = 1.0 if car.hold else 0.0
		_in[b + 23] = car.input_steer
		_in[b + 24] = car.input_throttle
		_in[b + 25] = car.input_brake
		for k in 4:
			var w: Car.Wheel = car.wheels[k]
			var o := b + 26 + k * 4
			_in[o] = 1.0 if w.grounded else 0.0
			_in[o + 1] = w.surface
			_in[o + 2] = w.slip_ratio
			_in[o + 3] = w.slip_angle


func _apply(o: PackedFloat64Array) -> void:
	state = int(o[0]) as State
	race_clock = o[1]
	racing = o[4] > 0.5
	var finished_count := int(o[6])
	var header: int = NativeRace.OUT_HEADER
	var stride: int = NativeRace.OUT_STRIDE
	var pace := 1.0 if hot_lap else difficulty().opponent_speed
	for c in competitors:
		var b := header + c.id * stride
		if b + stride > o.size():
			continue
		var car := c.car
		if o[b + 5] > 0.5:
			_teleport(c)
		if c.driver != null:
			car.input_steer = o[b]
			car.input_throttle = o[b + 1]
			car.input_brake = o[b + 2]
		car.hold = o[b + 3] > 0.5
		car.draft = o[b + 4]
		c.idx = int(o[b + 6])
		c.s = o[b + 7]
		c.d = o[b + 8]
		c.v_s = o[b + 9]
		c.v_d = o[b + 10]
		c.pace = o[b + 11]
		if pace < 1.0 and c.driver != null and not c.is_player:
			var most := line.line_v[c.idx] * pace
			car.input_throttle = minf(car.input_throttle, clampf((most - car.speed) * 0.35 + 0.1, 0.0, 1.0))
		c.crossings = int(o[b + 12])
		c.progress = o[b + 13]
		c.position = int(o[b + 14])
		var finished := o[b + 15] > 0.5
		if finished and not c.finished and c == player:
			WebPage.count("race-finish")
		c.finished = finished
		c.finish_time = o[b + 16]
		c.lap_start = o[b + 17]
		c.last_lap = o[b + 18]
		c.best_lap = o[b + 19]
		c.off_track = o[b + 20] > 0.5
		c.off_track_count = int(o[b + 21])
		c.resets = int(o[b + 22])
		var lap_count := int(o[b + 25])
		while c.lap_times.size() < lap_count:
			c.lap_times.append(native.lap_time(c.id, c.lap_times.size()))
		c.grid_slot = int(o[b + 26])
		c.spins = int(o[b + 43])
		var dr := c.driver
		if dr != null:
			dr.lateral_error = o[b + 28]
			dr.target_speed = o[b + 29]
			dr.plan_lane = int(o[b + 30])
			dr.mistake_zone = int(o[b + 31])
			dr.defend_side = int(o[b + 32])
			dr.evading = o[b + 33]
			dr.attack_target = _at(int(o[b + 34]))
			dr.pass_side = int(o[b + 35])
			dr.free_pace = o[b + 36]
			dr.passes_tried = int(o[b + 37])
			dr.passes_done = int(o[b + 38])
			dr.passes_aborted = int(o[b + 39])
			dr.mistakes_made = int(o[b + 40])
			dr.following = _at(int(o[b + 41]))
			dr.mode = "cooldown" if o[b + 42] > 0.5 else "race"
	while finish_order.size() < finished_count:
		finish_order.append(_at(native.finish_order_at(finish_order.size())))


func _at(i: int) -> Competitor:
	return competitors[i] if i >= 0 and i < competitors.size() else null


func _teleport(c: Competitor) -> void:
	var t := native.teleport_state(c.id)
	if t.size() < 24:
		return
	var basis := Basis(Vector3(t[0], t[1], t[2]), Vector3(t[3], t[4], t[5]), Vector3(t[6], t[7], t[8]))
	var car := c.car
	car.reset_to(Transform3D(basis, Vector3(t[9], t[10], t[11])))
	car.linear_velocity = Vector3(t[12], t[13], t[14])
	car.angular_velocity = Vector3(t[15], t[16], t[17])
	car.gear = int(t[18])
	for k in 4:
		car.wheels[k].spin = t[19 + k]
	car.hold = t[23] > 0.5


func ai_cars() -> Array[Car]:
	return _ai_cars


func competitor_of(car: Car) -> Competitor:
	for c in competitors:
		if c.car == car:
			return c
	return null


func save_state(frame: int) -> void:
	if in_race():
		native.save_state(frame)


func restore_state(frame: int) -> void:
	if not in_race() or not native.load_state(frame):
		return
	var o := native.snapshot()
	var header: int = NativeRace.OUT_HEADER
	var stride: int = NativeRace.OUT_STRIDE
	for c in competitors:
		var b := header + c.id * stride
		if b + stride <= o.size() and c.lap_times.size() > int(o[b + 25]):
			c.lap_times.resize(int(o[b + 25]))
	if finish_order.size() > int(o[6]):
		finish_order.resize(int(o[6]))
	_apply(o)


func clear_states() -> void:
	native.clear_states()


func standings() -> Array[Competitor]:
	var order: Array[Competitor] = competitors.duplicate()
	order.sort_custom(func(a: Competitor, b: Competitor) -> bool: return a.position < b.position)
	return order


func gap_seconds(ahead: Competitor, behind: Competitor) -> float:
	return native.gap_seconds(ahead.id, behind.id)


func rescue(c: Competitor) -> void:
	if c == null or c.id < 0:
		return
	native.rescue(c.id)
	_apply(native.snapshot())


func _definition(base_tuning: CarTuning) -> CarDefinition:
	if player_car != null and player_car.definition != null:
		return player_car.definition
	return CarCatalog.find(base_tuning.car_id)
