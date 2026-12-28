class_name ShaderAhead
extends Node3D
## Builds shaders before they are first needed, while the desktop menu is idle.
##
## Drawing waits for a shader's pipelines. Starting a drive, the first look from the
## driver's seat and the first change of sky each bring dozens, and used to hold one frame
## for a second or more: the driver and the thrusters, the cabin, then the wet road, the
## drops on the glass and the beads on the paint. Night has its own water, and a game
## launched in the rain or at night has yet to build the dry road or the daytime water.
## Godot builds the pipelines of a mesh that is in the scene but hidden on its worker
## threads. So this adds a hidden mesh for each of those shaders, a step at a time, with
## the vertex layout the real one has. Nothing here is ever drawn, and the car and track
## aren't changed.
##
## The web version warms its shaders by drawing them (ShaderWarmup), and the iPhone
## game prepares its rain shaders behind the launch screen (boot_ios.gd).

## How long the menu must have been still, so this never competes with loading.
const SETTLE := 1.0
## Between one step and the next (s). A new shader that arrives while the workers still
## build the last one's pipelines waits for them, and so does the frame. Processors with
## fewer than MANY_CORES need longer: on four, 0.5 s held menu frames for up to 0.77 s and
## 1.5 s for 0.12 s.
const GAP := 0.5
const SLOW_GAP := 1.5
const MANY_CORES := 12
const CABIN_BATCH := 5
## The mist off the Roadster's thrusters, the rear view in the cabin and the GT3 RS's exhaust.
const DRIVE := ["res://scripts/car/cold_gas_mist.gdshader", "res://tools/rain/rear_feed.gdshader", "res://tools/rain/gt3_exhaust.gdshader"]
const Driver := preload("res://scripts/rain/driver.gd")
const ColdGas := preload("res://scripts/car/cold_gas.gd")

var drive: DriveScene
## True once every hidden mesh is in the scene.
var done := false
var _shown := ""
var _still := 0.0
var _gap := GAP if OS.get_processor_count() >= MANY_CORES else SLOW_GAP
var _steps: Array[Callable] = []
var _added := {}


static func enabled() -> bool:
	return not Graphics.web() and not OS.has_feature("ios") and DisplayServer.get_name() != "headless" \
			and RenderingServer.get_current_rendering_method() in ["forward_plus", "mobile"]


func _init(scene: DriveScene) -> void:
	drive = scene
	name = "ShaderAhead"
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	var car := _car()
	if not (drive.menu.active or drive.time.paused) or car == null or car.definition == null:
		_still = 0.0
		return
	# A car or quality change brings other shaders.
	var shown := "%s %s %s" % [car.definition.id, Graphics.tier, drive.track.surfaces._metal_rays]
	if shown != _shown:
		_shown = shown
		_still = 0.0
		done = false
		plan()
	_still += minf(delta, 0.1)
	if _still >= SETTLE and not done:
		_still = SETTLE - _gap
		step()


## The car the menu shows, which is the one that will drive, or the one on the track.
func _car() -> Car:
	var room := drive.showroom
	if room != null and room.active and is_instance_valid(room.display):
		return room.display
	return drive.car


## Lists the work for the current car and quality.
func plan() -> void:
	clear()
	_steps.assign([_driver_meshes, _driver, _jet, _quads.bind(DRIVE), _screen, _cabin,
			_pavement.bind(0), _pavement.bind(1), _pavement.bind(2), _quads.bind(["res://scripts/rain/drizzle.gdshader"]),
			_quads.bind(["res://scripts/rain/spray.gdshader"]), _windscreen,
			_beads, _water])


## Lets go of the meshes at once, so none outlives the car or track it came from.
func clear() -> void:
	for old: MeshInstance3D in get_children():
		old.mesh = null
		old.queue_free()
	_added.clear()


func _exit_tree() -> void:
	clear()


func step() -> void:
	if _steps.is_empty():
		done = true
	else:
		(_steps.pop_front() as Callable).call()


## The jet at each of the Roadster's thrusters.
func _jet() -> void:
	if _car().definition.id == "roadster" and _car().model() != null:
		var m := ShaderMaterial.new()
		m.shader = load("res://scripts/car/cold_gas.gdshader")
		_add(ColdGas._column_mesh(m), 0, m)


## Effects drawn on quads: one a step, as each has a shader of its own.
func _quads(paths: Array) -> void:
	var path: String = paths[0]
	if paths.size() > 1:
		_steps.push_front(_quads.bind(paths.slice(1)))
	var tools_only := path.begins_with("res://tools/")
	if tools_only and not (Graphics.realistic() and _has_cabin()):
		return
	var m := ShaderMaterial.new()
	m.shader = Graphics.shader(path, false, "PORTABLE_RAIN") if path.ends_with("/spray.gdshader") and not Graphics.realistic() else load(path)
	_add(QuadMesh.new(), 0, m)


## The GT3 RS's instruments, live only from the driver's seat.
func _screen() -> void:
	var model := _car().model()
	if model == null or _car().definition.id != "gt3rs" or model._screen == null:
		return
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/car/gt3rs_display.gdshader")
	for k in model._screen.mesh.get_surface_count():
		_add(model._screen.mesh, k, m)


## The cabin as the driver sees it, without the fade it has from outside. A few materials
## a step: this comes back until there are none left.
func _cabin() -> void:
	var car := _car()
	if car.model() == null:
		return
	var batch: Array[Material] = []
	for mi in car.model()._cabin:
		var bases: Array = mi.get_meta("gfx_base", [])
		for k in mi.mesh.get_surface_count():
			var own: Material = bases[k] if k < bases.size() else null
			var m: Material = own if own != null else mi.mesh.surface_get_material(k)
			if m != null and (m in batch or batch.size() < CABIN_BATCH) and _add(mi.mesh, k, m) and m not in batch:
				batch.append(m)
	if not batch.is_empty():
		_steps.push_front(_cabin)


## The wet road, or the dry one if it's raining.
func _pavement(i: int) -> void:
	var s := drive.track.surfaces
	var now: ShaderMaterial = [s.road_material, s.road_far_material, s.curb_material][i]
	var other := now.duplicate() as ShaderMaterial
	other.shader = TrackSurfaces.pavement_shader(i, not s._after_rain, Graphics.far_shadow_define(not Graphics.flood), s._metal_rays)
	for mi: MeshInstance3D in drive.track.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh != null:
			for k in mi.mesh.get_surface_count():
				if mi.get_active_material(k) == now:
					_add(mi.mesh, k, other)


## Night's water, or the daytime's if it is night.
func _water() -> void:
	var frontier := drive.track.frontier
	if frontier == null:
		return
	var now := frontier.water_material
	var other := now.duplicate() as ShaderMaterial
	other.shader = frontier.water_shader(not frontier._night)
	for mi: MeshInstance3D in frontier.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh != null:
			for k in mi.mesh.get_surface_count():
				if mi.get_active_material(k) == now:
					_add(mi.mesh, k, other)


## Fits the wiper and wet glass to the car, copies what they would draw and takes them
## off again, all before the next frame.
func _windscreen() -> void:
	var car := _car()
	if car.definition.id == "classic":
		var drops := ShaderMaterial.new()
		drops.shader = load("res://scripts/rain/droplets.gdshader") if Graphics.realistic() \
			else Graphics.shader("res://scripts/rain/droplets.gdshader", false, "PORTABLE_RAIN")
		_add(PlaneMesh.new(), 0, drops)
	if not _has_cabin() or car.model().scene.has_node("Windscreen"):
		return
	var screen: Node3D = load("res://scripts/rain/gt3.gd" if car.definition.id == "gt3rs" else "res://scripts/rain/windscreen.gd").new()
	screen.portable = not Graphics.realistic()
	screen.fit(car)
	_copy(screen)
	for pane: Node in screen.glass:
		_copy(pane)
		pane.free()
	screen.free()


## The driver's meshes are kept once built, so give building them a frame of its own.
func _driver_meshes() -> void:
	if _has_cabin():
		Driver.prewarm()


func _driver() -> void:
	var car := _car()
	if not _has_cabin() or car.model().scene.has_node("Pilot"):
		return
	var driver: Node3D = Driver.new()
	driver.fit(car)
	_copy(driver)
	driver.free()


## Rain lays beads over the paint, the carbon and the lamps (tools/rain/finish.gd).
func _beads() -> void:
	if not Graphics.realistic() or not _has_cabin():
		return
	var beads := ShaderMaterial.new()
	beads.shader = load("res://tools/rain/beads.gdshader")
	for mi: MeshInstance3D in _car().model().find_children("*", "MeshInstance3D", true, false):
		if mi.mesh != null:
			for k in mi.mesh.get_surface_count():
				_add(mi.mesh, k, beads)


## The cars that rain fits with a wiper and a driver (Car._fit_rain).
func _has_cabin() -> bool:
	var model := _car().model()
	return model != null and model.steering_wheel != null and _car().definition.id in ["gt3rs", "roadster"]


func _copy(part: Node) -> void:
	var meshes := part.find_children("*", "MeshInstance3D", true, false)
	meshes.append(part)
	for n: Node in meshes:
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null:
			for k in mi.mesh.get_surface_count():
				var m := mi.get_active_material(k) as ShaderMaterial
				if m != null:
					_add(mi.mesh, k, m)


## What a pipeline depends on here: the shader and the vertex layout. The engine picks a
## built-in material's shader from its settings, so those count by material.
static func key(mesh: Mesh, surface: int, material: Material) -> String:
	var look: Object = (material as ShaderMaterial).shader if material is ShaderMaterial else material
	var array := mesh as ArrayMesh
	if array == null:
		return "%d" % look.get_instance_id()
	return "%d %d %d" % [look.get_instance_id(), array.surface_get_format(surface), array.surface_get_primitive_type(surface)]


func covers(pair: String) -> bool:
	return _added.has(pair)


## One hidden mesh for each pair of shader and vertex layout. False if it was there.
func _add(mesh: Mesh, surface: int, material: Material) -> bool:
	var pair := key(mesh, surface, material)
	if _added.has(pair):
		return false
	_added[pair] = true
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.visible = false
	mi.set_surface_override_material(surface, material)
	add_child(mi)
	return true
