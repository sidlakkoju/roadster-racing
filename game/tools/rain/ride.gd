extends Node
## Desktop shutter and cabin lighting. Cockpit motion uses the same wheel
## and acceleration samples as Dynamic Chase.

var camera: ChaseCamera
var car: Car
var fill: OmniLight3D
const Motion := preload("motion.gd")
const Shutter := preload("shutter.gd")
const Film := preload("film.gd")
var shutter: Shutter
var cuts := -1
var steady := OS.get_environment("RAIN_STEADY") == "1"


func start(drive: DriveScene) -> void:
	car = drive.car
	camera = drive.camera
	name = "Ride"
	process_priority = 70 # The chase camera has already set its absolute pose.
	drive.add_child(self)
	if not steady:
		shutter = Shutter.new()
		camera.compositor = Compositor.new()
		camera.compositor.compositor_effects = [Motion.new(), shutter]
		camera.snap()

	if car.model() != null:
		_light_cabin()


# Broad cool sky light admitted through the front of the canopy.
func _light_cabin() -> void:
	fill = OmniLight3D.new()
	fill.name = "CabinBounce"
	fill.position = Vector3(-0.24, 1.06, -0.15)
	fill.omni_range = 1.29
	fill.light_color = Color("#d7e6ef")
	fill.light_energy = 0.13
	fill.light_specular = 0.03
	fill.light_volumetric_fog_energy = 0
	fill.light_cull_mask = Graphics.WATCHED_LAYER
	car.model().scene.add_child(fill)


func _process(delta: float) -> void:
	var onboard := camera.current and camera.target == car and camera.is_inside() and not camera.looking_back
	if not is_instance_valid(fill) and car.model() != null:
		_light_cabin()
	if is_instance_valid(fill):
		var film := get_viewport().get_camera_3d() as Film
		fill.visible = onboard or (film != null and film.passenger and car.definition.id != "classic")
		fill.light_energy = 0.13 if onboard else 0.050
	if steady or not camera.current:
		return
	# Spectators may be parked while the car in frame is at racing speed.
	var speed := smoothstep(9.0, 58.0, absf(camera.target.speed)) if is_instance_valid(camera.target) else 0.0
	# Paused cars retain their speed while the user orbits and picks parts.
	var cut := get_tree().paused or camera.cuts != cuts or camera.looking_back
	cuts = camera.cuts
	shutter.exposure = 0.0 if cut else minf(1.5, 0.0042 * speed / maxf(delta, 0.001))
	if camera.target != car or camera.looking_back or camera.orbiting or camera.blending():
		return
	if onboard:
		# A small forward lean improves visibility under the low header.
		var level := 1.0 - smoothstep(0.15, 1.2, absf(camera.head_yaw))
		camera.translate_object_local(Vector3(0.0, -0.015 - camera.ride_kerb.x, -0.053) * level)
		camera.rotate_object_local(Vector3.RIGHT, level * (0.008 + camera.ride_bank.x - camera.ride_kerb.x))
		camera.rotate_object_local(Vector3.BACK, level * (camera.ride_bank.y + camera.ride_kerb.y))
		camera.fov *= 0.92
