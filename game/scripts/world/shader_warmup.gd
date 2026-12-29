class_name ShaderWarmup
extends Node3D
## Builds the web version's shaders before they are needed.
##
## WebGL (Godot's Compatibility renderer) compiles a material's shader program the
## first time it draws, and which program it needs depends on more than the material:
## whether it is a MultiMesh, which kinds of light touch it that frame (an omni, a
## spot, a spot with shadows) and scene-wide state (the sun's shadow and splits, fog).
## Each new program holds the page for a frame of 20-200 ms, more on a phone. The
## lights near the pit garages, the AI cars, the tyre marks and the racing line only
## turn up once driving, so most of these landed in the first lap.
##
## This draws every material the scene can show, once in each light context it can
## meet, on a few millimetres of geometry: a row of cells with no light, an omni, a
## spot, both, a spot with shadows, and a shadowed spot with an omni, each light black
## and 0.2 m across, in front of a camera of its own high above the world, out of reach
## of the scene's lights.
## Proxies go up in batches sized to keep frames short and come down two frames later,
## offscreen during the first menu or behind the loading card otherwise.
## The materials come from every GeometryInstance3D in the scene, hidden ones too,
## plus a spare of each racing car drawn as a car nobody watches (the grid and AI).
## Showroom warms a parked preview's detailed model when it is first selected.
## One material stands for all that share a shader. Which contexts a material gets
## follows the scene's lights:
## their kind, their cull mask, where the static ones reach (a car's lights reach
## anywhere, its beams only the playground), and whether the lighting can turn them on.
##
## Native builds compile shaders their own way, so this only runs on the web
## (PHONE_RACER_WARMUP=1 forces it, for tests).

## Light contexts, one cell each.
enum {NONE, OMNI, SPOT, BOTH, SHADOWED, SHADOWED_OMNI, CELLS}

## Where the warm-up camera looks from: well above anything the scene's lights reach.
const EYE_AT := Vector3(0.0, 2500.0, 0.0)
const AHEAD := 3.0
const CELL_GAP := 0.5
const LIGHT_REACH := 0.2
## Proxies are scaled to about this size (m).
const PROXY_SIZE := 0.002
## Frames a batch stays up: lights pair with a new instance in the frame it appears.
const HOLD_FRAMES := 2
## Batches grow while frames stay under FAST_USEC and shrink when one passes SLOW_USEC
## (a frame that compiles a program takes 20-200 ms whatever the batch size).
const FIRST_BATCH := 8
const MAX_BATCH := 64
const FAST_USEC := 30000
const SLOW_USEC := 120000
## Proxies up at a time where the engine lets the browser compile several shaders at
## once (see _overlap), and while the menu is live.
const AT_ONCE := 16
const AT_ONCE_LIVE := 12
## RenderingServer.RENDERING_INFO_DRAWS_WAITING_FOR_SHADERS, which only godot-dlss has.
const WAITING_INFO := 11
## Go back to one at a time when no shader has finished for this long.
const STALL_USEC := 10_000_000
## Anything larger than this (m) is treated as reaching every light, like the tyre marks
## and racing line, whose bounds cover the whole world.
const HUGE := 5000.0

## What the last warm-up covered (see state_key); a start from the menu warms again
## when the lighting or graphics changed since.
static var warmed_key := ""
## The cars drawn, by id, and the state_key they were drawn for.
static var warmed_cars := {}
## The warmed cars' scenes and materials, kept so their programs stay built.
static var _kept_scenes := {}
static var _kept_materials := {}
## Materials the last warm-up drew, by RID, and their shaders (see shader_key), for
## tests and diagnostics.
static var planned := {}
static var planned_keys := {}

var drive: DriveScene
## Awaited a frame in, before anything is planned: it adds what this warm-up is for
## (DriveScene.playground_first, a car the menu shows).
var prepare := Callable()
## 0..1 while running.
var progress := 0.0
var done := false
## Number of proxies drawn, and how many frames it took.
var proxies := 0
var frames := 0
var elapsed_usec := 0
var cars_usec := 0
var plan_usec := 0
var first_picture_usec := 0
var first_picture_frames := 0
## Jobs per light context, for the log.
var cell_jobs: Array[int] = []

var _jobs: Array = []
var _next := 0
var _batch := FIRST_BATCH
var _up: Array = []
var _cells: Array[Node3D] = []
var _rig: Node3D
## On the first web load the menu keeps its camera and can accept
## input as soon as it has drawn. Only the tiny proxies use this viewport.
var background := false
## First look at a new sky. Only prepare the visible scene, without spawning
## racing spares or claiming the full driving warm-up is complete.
var preview := false
var _background_view: SubViewport
## The viewport that leaves out what isn't compiled yet, while overlapping.
var _overlapping := RID()
var _waiting := 0
var _waiting_since := 0
var _planned_state := ""
var _eye: Camera3D
var _was: Camera3D
var _spares: Node3D
var _last_usec := 0
var _t0 := 0


static func enabled() -> bool:
	return OS.has_feature("web") or OS.get_environment("PHONE_RACER_WARMUP") == "1"


## Whether `def`'s shaders are built for the scene as it is (always, without a warm-up).
static func car_warm(def: CarDefinition) -> bool:
	return not enabled() or def == null or warmed_cars.get(def.id, "") == state_key()


## The scene-wide state that decides which programs the materials need.
static func state_key() -> String:
	var d := DriveScene.current
	var light := d._lighting_index if d != null else -1
	return "%d|%s|%d" % [light, Graphics.tier, Graphics.guard_shadows]


func _init() -> void:
	name = "ShaderWarmup"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_t0 = Time.get_ticks_usec()
	if background and not preview and not WebPage.is_ready():
		# Before the menu's first picture is drawn, still behind the loading screen.
		_overlap(true, drive.view_3d())
	_run()


func _run() -> void:
	# Let the scene settle for a frame: the menu places its camera and the lighting
	# shows or hides its lights.
	await get_tree().process_frame
	if not is_inside_tree():
		return
	if background:
		# A visible menu must not start by linking FIRST_BATCH * 2
		# programs on one frame, before we know this GPU's link time.
		_batch = 1
		_background_view = SubViewport.new()
		_background_view.size = Vector2i(128, 64)
		_background_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_background_view.positional_shadow_atlas_size = drive.view_3d().positional_shadow_atlas_size
		add_child(_background_view)
		if preview:
			# Input may arrive before process_frame. Give the showroom
			# and track lights a turn to move and switch on first.
			await get_tree().process_frame
			if not is_inside_tree() or is_queued_for_deletion():
				return
			var camera := get_viewport().get_camera_3d()
			if camera == null:
				_finish()
				return
			var start := Time.get_ticks_usec()
			_plan()
			plan_usec = Time.get_ticks_usec() - start
			_build_rig(camera)
			_last_usec = Time.get_ticks_usec()
			return
		if not await _picture_complete():
			return
		# The menu camera has drawn its first frame. Keep preparing the
		# driving shaders while the player chooses a car and track.
		WebPage.ready()
		# Present the menu and let the far-shadow readback finish before
		# attaching terrain physics. Driving waits for both.
		while drive.far_shadow != null and drive.far_shadow.busy():
			await get_tree().process_frame
			if not is_inside_tree():
				return
	if prepare.is_valid():
		await prepare.call()
		if not is_inside_tree():
			return
	if get_viewport().get_camera_3d() == null:
		_finish()
		return
	_planned_state = state_key()
	_spares = Node3D.new()
	_spares.name = "Cars"
	_spares.visible = false
	add_child(_spares)
	var t := Time.get_ticks_usec()
	await _add_spares()
	cars_usec = Time.get_ticks_usec() - t
	if not is_inside_tree():
		return
	t = Time.get_ticks_usec()
	_plan()
	plan_usec = Time.get_ticks_usec() - t
	_build_rig(get_viewport().get_camera_3d())
	_last_usec = Time.get_ticks_usec()


func _process(_delta: float) -> void:
	if _rig == null or done:
		return
	var now := Time.get_ticks_usec()
	var took := now - _last_usec
	_last_usec = now
	frames += 1
	if _overlapping.is_valid():
		_process_overlapped(now)
		return
	# Take down what has been up long enough.
	while not _up.is_empty() and (_up[0][0] as int) <= frames:
		for n: Node in _up[0][1]:
			n.queue_free()
		_up.pop_front()
	if _next >= _jobs.size():
		if _up.is_empty():
			_finish()
		return
	if background:
		# A single cold WebGL link can already take a whole frame.
		_batch = mini(_batch + 1, 4) if took < 20000 else 1
	elif took < FAST_USEC:
		_batch = mini(_batch * 2, MAX_BATCH)
	elif took > SLOW_USEC:
		_batch = maxi(_batch / 4, 1)
	_put_up(_batch)


## The usual way asks the browser for one shader and waits for it before the next, so
## it never compiles two at once. Here the engine hands them over, leaves the proxies
## out until their shaders are done, and the next ones go up meanwhile.
func _process_overlapped(now: int) -> void:
	var waiting := _draws_waiting()
	if waiting != _waiting or waiting == 0:
		_waiting = waiting
		_waiting_since = now
	elif now - _waiting_since > STALL_USEC:
		# Draw the rest the usual way: it waits for whatever is left.
		_overlap(false)
		return
	if not _up.is_empty():
		if waiting > 0 or (_up[0][0] as int) > frames:
			return
		for n: Node in _up[0][1]:
			n.queue_free()
		_up.clear()
	if _next < _jobs.size():
		_put_up(AT_ONCE_LIVE if background and not preview else AT_ONCE)
	else:
		_finish()


func _draws_waiting() -> int:
	return RenderingServer.get_rendering_info(WAITING_INFO as RenderingServer.RenderingInfo)


## Waits until the menu's first picture has everything in it. False if this left the scene.
func _picture_complete() -> bool:
	var clear := 0
	var since := Time.get_ticks_usec()
	while _overlapping.is_valid() and clear < 2 and Time.get_ticks_usec() - since < STALL_USEC:
		await get_tree().process_frame
		if not is_inside_tree():
			return false
		var waiting := _draws_waiting()
		if waiting != _waiting:
			_waiting = waiting
			since = Time.get_ticks_usec()
		clear = clear + 1 if waiting == 0 else 0
		first_picture_frames += 1
	first_picture_usec = Time.get_ticks_usec() - _t0
	_overlap(false)
	return true


## Only Chrome and its relatives on a computer. In the iPhone simulator, Safari sometimes
## lost the game's graphics with several shaders at once, and never with one at a time.
## Other browsers haven't been tried.
static func _can_overlap() -> bool:
	if not OS.has_feature("web") or not RenderingServer.has_method("viewport_set_defer_shader_compilation"):
		return false
	return overlaps_in(str(JavaScriptBridge.eval("navigator.userAgent", true)))


static func overlaps_in(user_agent: String) -> bool:
	return user_agent.contains(" Chrome/") and not user_agent.contains("Mobile") and not user_agent.contains("Android")


## Lets the browser compile several shaders at once in `in_view`.
func _overlap(on: bool, in_view: Viewport = null) -> void:
	if on and _can_overlap():
		_overlapping = in_view.get_viewport_rid()
		_waiting_since = Time.get_ticks_usec()
	elif not _overlapping.is_valid():
		return
	RenderingServer.call("viewport_set_defer_shader_compilation", _overlapping, on)
	if not on:
		_overlapping = RID()


func _exit_tree() -> void:
	_overlap(false)


func _put_up(count: int) -> void:
	var shown: Array[Node] = []
	var end := mini(_next + count, _jobs.size())
	while _next < end:
		var job: Array = _jobs[_next]
		_next += 1
		var p := _proxy(job)
		if p != null:
			_cells[job[1]].add_child(p)
			shown.append(p)
	proxies += shown.size()
	_up.append([frames + HOLD_FRAMES, shown])
	progress = float(_next) / float(maxi(_jobs.size(), 1))


func _finish() -> void:
	done = true
	_overlap(false)
	progress = 1.0
	elapsed_usec = Time.get_ticks_usec() - _t0
	for entry: Array in _up:
		for n: Node in entry[1]:
			n.queue_free()
	_up.clear()
	if _rig != null:
		_rig.queue_free()
		_rig = null
	if _eye != null:
		if not background and _eye.current and is_instance_valid(_was):
			_was.make_current()
		_eye.queue_free()
		_eye = null
	if _spares != null:
		_spares.queue_free()
		_spares = null
	if preview:
		return
	# A lighting or tier change during a background pass needs a fresh
	# warm-up before driving.
	warmed_key = _planned_state if _planned_state == state_key() else ""
	for def: CarDefinition in _cars:
		warmed_cars[def.id] = warmed_key


## The cars in the scene, by definition.
var _cars: Array[CarDefinition] = []


## A hidden spare of each car in the scene, drawn as a car nobody watches (another layer,
## LOD and finish), so the grid's and the AI's copies find their programs built. Each
## car's scene is kept for the session: a program belongs to its shader, and a shader
## nothing uses any more is freed with its programs.
func _add_spares() -> void:
	for n in drive.find_children("*", "Car", true, false):
		var def := (n as Car).definition
		# A showroom preview is drawn by _plan, but it never races.
		# Its shaders cannot stand in for the full car with the same id.
		if def != null and def == CarCatalog.find(def.id) and not _cars.has(def):
			_cars.append(def)
	for def in _cars:
		if not is_inside_tree():
			return
		if not _kept_scenes.has(def.id) and def.model_scene() != null:
			_kept_scenes[def.id] = def.model_scene()
		if warmed_cars.get(def.id, "") == state_key():
			continue
		var c := Showroom.parked_car(def, def.paint(0))
		# A frame for each car's scene and one for its graphics: the loading card or
		# the busy card gets drawn in between.
		_spares.add_child(c)
		await get_tree().process_frame
		if not is_inside_tree():
			return
		# The car on the turntable has no driver. Prepare the hidden cockpit
		# and glass here too so the first camera cut doesn't link shaders.
		if drive.lighting().preset.key == "rain":
			c.set_rain(true)
		Graphics.apply_car(c, false)
		# The dashboard casts shadows only inside the car. Capture those
		# variants and the live instrument surface on the hidden spare.
		c.set_interior_view(true)
		if def.id == "roadster":
			# A bump on the way to the circuit can arm auto-landing. Warm
			# both exhaust draws on the spare, without starting a flight.
			var nozzle := Node3D.new()
			c.add_child(nozzle)
			c.add_child(Car.ColdGas.new([nozzle]))
		await get_tree().process_frame
		if not is_inside_tree():
			return


## One job per material and light context it can meet: [source, cell, material,
## multimesh, layers, shadows].
func _plan() -> void:
	planned.clear()
	planned_keys.clear()
	var lights := _lights()
	var seen := {}
	for n in drive.find_children("*", "GeometryInstance3D", true, false):
		if preview and not (n as GeometryInstance3D).is_visible_in_tree():
			continue
		if is_ancestor_of(n) and (preview or not _spares.is_ancestor_of(n)):
			continue
		_plan_instance(n as GeometryInstance3D, lights, seen)
	cell_jobs.resize(CELLS)
	cell_jobs.fill(0)
	for j: Array in _jobs:
		cell_jobs[j[1]] += 1
	if preview:
		return
	# Keep a single set per car. A new lighting pass creates fresh
	# material instances even when the shaders are already compiled.
	for spare: Car in _spares.get_children():
		var materials := {}
		for n in spare.find_children("*", "GeometryInstance3D", true, false):
			for m in _materials(n as GeometryInstance3D):
				materials[m.get_rid()] = m
		_kept_materials[spare.definition.id] = materials.values()


func _plan_instance(g: GeometryInstance3D, lights: Array, seen: Dictionary) -> void:
	var layers := g.layers
	var shadows := g.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var moving := not preview and _moving(g)
	var local := g.custom_aabb if g.custom_aabb.has_volume() else g.get_aabb()
	var box := g.global_transform * local
	var huge := box.get_longest_axis_size() > HUGE
	var mm: MultiMesh = (g as MultiMeshInstance3D).multimesh if g is MultiMeshInstance3D else null
	var entries := _materials(g)
	if entries.is_empty() and not (g is MeshInstance3D or g is MultiMeshInstance3D):
		# Label3D, Sprite3D and the like make their materials internally: draw a copy.
		entries.append(null)
	if entries.is_empty():
		return
	var kinds := _kinds(g.layers, box, moving or huge, lights)
	for mat: Material in entries:
		var key: Variant = _shader_key(mat) if mat != null else _signature(g)
		if mat != null:
			planned[mat.get_rid()] = true
		planned_keys[key] = true
		var tag := "%s|%d|%d" % [key, 1 if mm != null else 0, 1 if shadows else 0]
		var prev: Array = seen.get(tag, [])
		for cell in _cells_for(kinds):
			if prev.has(cell):
				continue
			prev.append(cell)
			_jobs.append([g, cell, mat, mm, layers, shadows])
		seen[tag] = prev


## Materials for each surface the instance draws, and its overlay.
func _materials(g: GeometryInstance3D) -> Array[Material]:
	var out: Array[Material] = []
	var mesh: Mesh = null
	if g is MeshInstance3D:
		mesh = (g as MeshInstance3D).mesh
	elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh != null:
		mesh = (g as MultiMeshInstance3D).multimesh.mesh
	if mesh == null:
		return out
	if g.material_override != null:
		out.append(g.material_override)
	else:
		for i in mesh.get_surface_count():
			var m: Material = null
			if g is MeshInstance3D:
				m = (g as MeshInstance3D).get_surface_override_material(i)
			if m == null:
				m = mesh.surface_get_material(i)
			if m != null:
				out.append(m)
	if g.material_overlay != null:
		out.append(g.material_overlay)
	# A material's next pass draws with its own shader.
	for i in out.size():
		var m: Material = out[i].next_pass
		while m != null:
			out.append(m)
			m = m.next_pass
	return out


## Materials with the same key share a shader, and so its programs. A ShaderMaterial's
## is its shader; a BaseMaterial3D generates its shader from its modes, flags and
## features (its whole and enum properties), never from colours, amounts or textures.
var _key_of := {}


func _shader_key(m: Material) -> Variant:
	var rid := m.get_rid()
	if not _key_of.has(rid):
		_key_of[rid] = shader_key(m)
	return _key_of[rid]


static func shader_key(m: Material) -> Variant:
	if m is ShaderMaterial:
		var sh := (m as ShaderMaterial).shader
		return sh.get_rid() if sh != null else m.get_rid()
	if not (m is BaseMaterial3D):
		return m.get_rid()
	var parts := PackedStringArray([m.get_class()])
	for p: Dictionary in m.get_property_list():
		var t: int = p["type"]
		if (t == TYPE_INT or t == TYPE_BOOL) and p["usage"] & PROPERTY_USAGE_STORAGE:
			parts.append(str(m.get(p["name"])))
	return "|".join(parts)


## What decides the internal material of a Label3D or Sprite3D.
func _signature(g: GeometryInstance3D) -> String:
	var parts := [g.get_class()]
	for p in ["shaded", "double_sided", "no_depth_test", "fixed_size", "alpha_cut", "billboard", "texture_filter", "transparent"]:
		if p in g:
			parts.append(str(g.get(p)))
	return "|".join(parts)


## Cars, and whatever is attached to one or follows them (the planner, the racing
## line, tyre marks), can be anywhere any light reaches.
func _moving(n: Node) -> bool:
	while n != null and n != drive:
		if n is Car or n is PlannerView or n is RacingLineView or n is TyreMarks:
			return true
		n = n.get_parent()
	return false


## Where the headlight beams can shine: they only light up off the floodlit tracks, on
## the playground, so their reach is the playground's ground and what stands on it,
## grown by a beam's length. Null when there is no playground.
func _playground_reach(lights: Array[Node]) -> Variant:
	var pg: Node = drive.playground
	if pg == null:
		return null
	var box := AABB()
	var any := false
	for n in pg.find_children("*", "GeometryInstance3D", true, false):
		var g := n as GeometryInstance3D
		var b := g.global_transform * g.get_aabb()
		if b.get_longest_axis_size() > HUGE:
			continue
		box = box.merge(b) if any else b
		any = true
	if not any:
		return null
	var reach := 0.0
	for l in lights:
		if l is SpotLight3D and l.get_parent() is CarLights:
			reach = maxf(reach, (l as SpotLight3D).spot_range)
	return box.grow(reach)


## The scene's omni and spot lights that can be on under this lighting:
## [kind (OMNI, SPOT or SHADOWED), cull mask, reach box or null for one that moves].
func _lights() -> Array:
	var out := []
	var atlas := drive.view_3d().positional_shadow_atlas_size
	var all := drive.find_children("*", "Light3D", true, false)
	var beams: Variant = null if preview else _playground_reach(all)
	for n in all:
		if n is DirectionalLight3D or is_ancestor_of(n):
			continue
		var l := n as Light3D
		var parent := l.get_parent()
		var on := l.is_visible_in_tree()
		var moving := not preview and _moving(l)
		# A preview needs the showroom key light and the lights on now.
		# Driving needs every combination that could come on later.
		if not preview:
			if drive.showroom != null and drive.showroom.is_ancestor_of(l):
				continue
			if parent is CarLights:
				on = CarLights.on if l is OmniLight3D else CarLights.beam_level > 0.0
			elif parent is TrackLights:
				on = (parent as TrackLights).lit()
				moving = true
			elif l.has_meta(&"warmup_may_light"):
				on = true
		if not on or l.light_energy <= 0.0 and not (parent is CarLights or parent is TrackLights):
			continue
		var kind := OMNI
		var reach := 0.0
		if l is SpotLight3D:
			reach = (l as SpotLight3D).spot_range
			kind = SHADOWED if l.shadow_enabled and atlas > 0 else SPOT
		elif l is OmniLight3D:
			reach = (l as OmniLight3D).omni_range
		var box: Variant = null
		if not preview and parent is CarLights and l is SpotLight3D:
			if beams == null:
				continue
			box = beams
		elif not moving:
			var r := reach * l.global_transform.basis.get_scale().abs().x
			box = AABB(l.global_position - Vector3.ONE * r, Vector3.ONE * r * 2.0)
		out.append([kind, l.light_cull_mask, box])
	return out


## Which kinds of light can touch an instance with these layers and bounds.
func _kinds(layers: int, box: AABB, anywhere: bool, lights: Array) -> int:
	var kinds := 0
	for l: Array in lights:
		var bit := 1 << int(l[0])
		if kinds & bit or not (int(l[1]) & layers):
			continue
		if anywhere or l[2] == null or (l[2] as AABB).intersects(box):
			kinds |= bit
	return kinds


func _cells_for(kinds: int) -> Array:
	var out := [NONE]
	var o := kinds & (1 << OMNI) != 0
	var s := kinds & (1 << SPOT) != 0
	if preview:
		# Only the current combination for this instance. While driving
		# the cars can move into and out of each light independently.
		if kinds & (1 << SHADOWED):
			var cells := [SHADOWED_OMNI if o else SHADOWED]
			if s:
				cells.append(BOTH if o else SPOT)
			return cells
		if s:
			return [BOTH if o else SPOT]
		return [OMNI if o else NONE]
	if o:
		out.append(OMNI)
	if s:
		out.append(SPOT)
	if o and s:
		out.append(BOTH)
	if kinds & (1 << SHADOWED):
		out.append(SHADOWED)
		if o:
			out.append(SHADOWED_OMNI)
	return out


## A camera like the scene's, far from its lights, and a row of cells in front of it,
## each lit by its context's lights.
func _build_rig(cam: Camera3D) -> void:
	_was = cam
	_eye = Camera3D.new()
	_eye.name = "Eye"
	_eye.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_eye.fov = cam.fov
	_eye.near = 0.05
	_eye.far = 50.0
	_eye.cull_mask = Graphics.ALL_LAYERS
	_eye.environment = cam.environment
	_eye.attributes = cam.attributes
	_eye.compositor = cam.compositor
	if background:
		_background_view.add_child(_eye)
	else:
		add_child(_eye)
	_eye.global_transform = Transform3D(Basis(), EYE_AT)
	_eye.make_current()
	_overlap(true, _background_view if background else drive.view_3d())
	_rig = Node3D.new()
	_rig.name = "Rig"
	_rig.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_rig)
	_rig.global_transform = Transform3D(Basis(), EYE_AT + Vector3(0.0, 0.0, -AHEAD))
	for i in CELLS:
		var cell := Node3D.new()
		cell.name = "Cell%d" % i
		cell.position = Vector3((float(i) - float(CELLS - 1) * 0.5) * CELL_GAP, 0.0, 0.0)
		_rig.add_child(cell)
		_cells.append(cell)
		if i == OMNI or i == BOTH or i == SHADOWED_OMNI:
			var o := OmniLight3D.new()
			o.omni_range = LIGHT_REACH
			_black(o)
			cell.add_child(o)
		if i == SPOT or i == BOTH or i == SHADOWED or i == SHADOWED_OMNI:
			var s := SpotLight3D.new()
			s.spot_range = LIGHT_REACH * 1.5
			s.spot_angle = 50.0
			s.position = Vector3(0.0, 0.0, 0.1)
			s.shadow_enabled = i == SHADOWED or i == SHADOWED_OMNI
			_black(s)
			cell.add_child(s)


func _black(l: Light3D) -> void:
	l.light_color = Color.BLACK
	l.light_specular = 0.0
	l.light_cull_mask = Graphics.ALL_LAYERS
	l.distance_fade_enabled = false


var _tri: ArrayMesh


## A triangle with every vertex attribute a material can read.
func _triangle() -> ArrayMesh:
	if _tri != null:
		return _tri
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-1, -1, 0), Vector3(1, -1, 0), Vector3(0, 1, 0)])
	a[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	a[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1])
	a[Mesh.ARRAY_COLOR] = PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE])
	a[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0)])
	a[Mesh.ARRAY_TEX_UV2] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0)])
	_tri = ArrayMesh.new()
	_tri.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return _tri


func _proxy(job: Array) -> GeometryInstance3D:
	var mat := job[2] as Material
	var mm := job[3] as MultiMesh
	var g: GeometryInstance3D
	if mat == null:
		# The menu can replace a car while its jobs wait. Casting a freed node is an error.
		if not is_instance_valid(job[0]):
			return null
		g = (job[0] as GeometryInstance3D).duplicate(0) as GeometryInstance3D
		g.visible = true
		# An empty label draws nothing.
		if g is Label3D and (g as Label3D).text == "":
			(g as Label3D).text = "8"
		g.transform = Transform3D(Basis().scaled(Vector3.ONE * 0.001), Vector3.ZERO)
	elif mm != null:
		var copy := MultiMesh.new()
		copy.transform_format = mm.transform_format
		copy.use_colors = mm.use_colors
		copy.use_custom_data = mm.use_custom_data
		copy.mesh = _triangle()
		copy.instance_count = 1
		copy.set_instance_transform(0, Transform3D())
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = copy
		g = mmi
	else:
		var mi := MeshInstance3D.new()
		mi.mesh = _triangle()
		g = mi
	if mat != null:
		g.material_override = mat
		# A material override draws every surface of the source mesh. Scaling
		# it down still sends all those vertices through WebGL, on top of
		# the flyover. Only the material and instancing mode need warming.
		g.scale = Vector3.ONE * (0.5 * PROXY_SIZE)
	g.layers = job[4]
	g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if job[5] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	g.extra_cull_margin = 0.0
	g.visibility_range_end = 0.0
	return g
