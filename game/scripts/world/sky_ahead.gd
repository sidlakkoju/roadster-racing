class_name SkyAhead
extends Node3D
## Builds the shaders that only another sky needs while the desktop menu is idle.
##
## The first switch to Rain used to hold one frame for over a second: the wet road, the
## drops on the glass, the wiper, the spray and the beads on the paint each need new
## pipelines, and drawing waits for them. Night has its own water, and a game launched
## in the rain or at night has yet to build the dry road or the daytime water. Godot
## builds the pipelines of a mesh that is in the scene but hidden on its worker threads.
## So this adds a hidden mesh for each of those shaders, one step at a time, with the
## vertex layout the real one has. Nothing here is ever drawn, and the car and track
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
const Driver := preload("res://scripts/rain/driver.gd")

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
	name = "SkyAhead"
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	var car := drive.car
	if not (drive.menu.active or drive.time.paused) or car == null or car.definition == null or drive.lighting().preset == null:
		_still = 0.0
		return
	# A car or quality change brings other shaders.
	var display := _shown_car()
	var shown := "%s %s %s %s" % [car.definition.id, display.definition.id if display != null and display.definition != null else "",
			Graphics.tier, drive.track.surfaces._metal_rays]
	if shown != _shown:
		_shown = shown
		_still = 0.0
		done = false
		plan()
	_still += minf(delta, 0.1)
	if _still >= SETTLE and not done:
		_still = SETTLE - _gap
		step()


## Lists the work for the current car and quality.
func plan() -> void:
	clear()
	_steps.assign([_pavement.bind(0), _pavement.bind(1), _pavement.bind(2), _quad.bind("drizzle"), _quad.bind("spray"), _windscreen,
			_driver_meshes, _driver, _beads, _water])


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


## The falling rain (`drizzle`) and the tyre `spray` are both drawn on quads.
func _quad(what: String) -> void:
	var path := "res://scripts/rain/%s.gdshader" % what
	var m := ShaderMaterial.new()
	m.shader = Graphics.shader(path, false, "PORTABLE_RAIN") if what == "spray" and not Graphics.realistic() else load(path)
	_add(QuadMesh.new(), 0, m)


## Fits the wiper and wet glass to the car, copies what they would draw and takes them
## off again, all before the next frame.
func _windscreen() -> void:
	var car := drive.car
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
	var car := drive.car
	if not _has_cabin() or car.model().scene.has_node("Pilot"):
		return
	var driver: Node3D = Driver.new()
	driver.fit(car)
	_copy(driver)
	driver.free()


## Rain lays beads over the paint, the carbon and the lamps (tools/rain/finish.gd), on the
## car the menu shows too.
func _beads() -> void:
	if not Graphics.realistic():
		return
	var beads := ShaderMaterial.new()
	beads.shader = load("res://tools/rain/beads.gdshader")
	for car: Car in [drive.car, _shown_car()]:
		if car == null or car.model() == null or car.definition.id not in ["gt3rs", "roadster"]:
			continue
		for mi: MeshInstance3D in car.model().find_children("*", "MeshInstance3D", true, false):
			if mi.mesh != null:
				for k in mi.mesh.get_surface_count():
					_add(mi.mesh, k, beads)


func _shown_car() -> Car:
	return drive.showroom.display if drive.showroom != null and is_instance_valid(drive.showroom.display) else null


## The cars that rain fits with a wiper and a driver (Car._fit_rain).
func _has_cabin() -> bool:
	var model := drive.car.model()
	return model != null and model.steering_wheel != null and drive.car.definition.id in ["gt3rs", "roadster"]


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


## What a pipeline depends on here: the shader and the vertex layout.
static func key(mesh: Mesh, surface: int, shader: Shader) -> String:
	var array := mesh as ArrayMesh
	if array == null:
		return "%d" % shader.get_instance_id()
	return "%d %d %d" % [shader.get_instance_id(), array.surface_get_format(surface), array.surface_get_primitive_type(surface)]


func covers(pair: String) -> bool:
	return _added.has(pair)


## One hidden mesh for each pair of shader and vertex layout.
func _add(mesh: Mesh, surface: int, material: ShaderMaterial) -> void:
	var pair := key(mesh, surface, material.shader)
	if _added.has(pair):
		return
	_added[pair] = true
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.visible = false
	mi.set_surface_override_material(surface, material)
	add_child(mi)
