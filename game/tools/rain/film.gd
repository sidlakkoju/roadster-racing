extends Camera3D
## Times are shot lengths in seconds. Tracking offsets and focus targets are
## in the Roadster's local frame. A duration alone selects a trackside pan.
const SHOTS := [
	[3.55, Vector3(2.6, 0.53, -4.23), Vector3(3.45, 0.12, -5.25), 28.0, Vector3(0.15, 0.075, -0.66)],
	[3.35, Vector3(-3.50, 0.04, 5.76), Vector3(-2.1, 0.59, 6.4), 26.5, Vector3(0, -0.04, 0.18)],
	[3.4, "cockpit"],
	[2.65, Vector3(-2.55, -0.09, -6.3), Vector3(-4.4, 0.36, -5.6), 25.0, Vector3(0, -0.07, -0.35)],
	[2.35, "driver"],
	[2.7, "cockpit"],
	[3.2, Vector3(4.28, 0.24, 3.75), Vector3(3.1, 0.47, 5.3), 30.0, Vector3(0.25, 0.12, 0.50)],
	[2.8],
	[3.3, Vector3(2.3, 0.37, 5.5), Vector3(-1.45, 4.37, 8.76), 30.0, Vector3(0, 0.17, -0.72)],
	[3.8, Vector3(3.92, 0.46, -5.84), Vector3(1.15, -0.06, -5.4), 26.0, Vector3(0, 0.02, -0.25)],
	[4.2, Vector3(-3.68, 0.5, 5.45), Vector3(-1.15, 1.18, 7.8), 25.0, Vector3(0, 0.14, 0.1)],
]

var elapsed := 0.0
var index := 0
var passenger := false
var line: RacingLine
var pan_position: Vector3
var arm: Basis
var car: Car
var onboard: ChaseCamera
var lens := CameraAttributesPractical.new()
var shutter := preload("shutter.gd").new()


func start(drive: DriveScene) -> void:
	car = drive.car
	onboard = drive.camera
	drive.set_physics_process(false)
	drive.race.settings.opponents = 0
	drive.race.settings.laps = 5
	drive.race.bot_level = 5
	drive.goto("race")
	line = drive.race.line
	drive.get_node("UI").hide()
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	process_priority = -2 # Cut before ChaseCamera updates cockpit visibility.
	drive.add_child(self)
	lens.dof_blur_far_enabled = true
	lens.dof_blur_amount = 0.115
	attributes = lens
	compositor = Compositor.new()
	compositor.compositor_effects = [preload("motion.gd").new(), shutter]
	make_current()


# Set a tripod ahead of the car on the side opposite the racing line.
# Use distance along the track so this also works on subsequent laps.
func _tripod(duration: float) -> Vector3:
	var track := car.track
	var i := track.nearest(car.global_position, -1)
	var metres := clampf(car.speed * duration * 0.49, 18.0, 84.0)
	var k := posmod(i + roundi(metres / RaceTrack.SAMPLE_SPACING), track.points.size())
	var across := track.tangents[k].cross(Vector3.UP).normalized()
	var pos := track.points[k] + across * (-8.7 if line.line_d[k] > 0.0 else 8.7)
	pos.y = track.surface_height(pos.x, pos.z) + 1.28
	return pos


func _process(delta: float) -> void:
	elapsed += delta
	var shot: Array = SHOTS[index]
	if elapsed >= shot[0]:
		elapsed -= shot[0]
		index = (index + 1) % SHOTS.size()
		shot = SHOTS[index]
		if shot.size() == 2 and shot[1] == "cockpit":
			onboard.set_mode(ChaseCamera.COCKPIT)
			onboard.make_current()
		else:
			if onboard.current:
				onboard.set_mode(ChaseCamera.CHASE)
				make_current()
			if shot.size() == 1:
				pan_position = _tripod(shot[0])
	if onboard.current:
		return
	var driver: bool = shot.size() == 2 and shot[1] == "driver"
	passenger = driver and (car.definition.id == "classic" or car.model().scene.has_node("Pilot"))
	near = 0.02 if driver else 0.05
	lens.dof_blur_far_enabled = not driver
	lens.dof_blur_near_enabled = false
	lens.dof_blur_amount = 0.115
	if driver:
		_passenger()
		return
	shutter.exposure = 0.0 if elapsed < delta * 1.5 else minf(2.5, 0.011 / delta)
	var xf := car.get_global_transform_interpolated()
	var target := xf * Vector3(0, 0.16, 0)
	if shot.size() == 1:
		global_position = pan_position
		var distance := global_position.distance_to(target)
		fov = clampf(rad_to_deg(2.0 * atan(1.82 / distance)), 4.6, 46.0)
		lens.dof_blur_far_transition = maxf(10.0, distance * 0.65)
	else:
		var t: float = elapsed / shot[0]
		# Let the car pitch and turn a little within the frame. A rigid mount
		# would transfer every suspension movement straight to the lens.
		if elapsed < delta * 1.5:
			arm = xf.basis
		arm = arm.slerp(xf.basis, 1.0 - exp(-12.0 * delta))
		var offset: Vector3 = shot[1].lerp(shot[2], t)
		global_position = xf.origin + arm * offset
		target = xf * shot[4]
		fov = shot[3]
		lens.dof_blur_far_transition = 16.0
	look_at(target)
	lens.dof_blur_far_distance = global_position.distance_to(xf.origin) + 2.25


# A rigid passenger-side mount lets the viewer see the wrists and
# harness react to braking. The unoccupied red road car keeps a chase cut.
func _passenger() -> void:
	shutter.exposure = 0.0
	var xf := car.get_global_transform_interpolated()
	if car.definition.id == "classic":
		global_position = xf * Vector3(0.409, 0.437, -0.472)
		look_at(xf * Vector3(-0.30, 0.37, 0.124))
		fov = 42.0
	elif passenger:
		var rs := car.definition.id == "gt3rs"
		xf = car.model().scene.get_global_transform_interpolated()
		# The Roadster's passenger side houses the pressure vessels.
		# Place the mount just ahead of the tank and by the A pillar.
		var mount := Vector3(0.472, 0.95, -0.328) if rs else Vector3(0.209, 0.928, -0.345)
		var focus := Vector3(-0.334, 0.856, 0.097) if rs else Vector3(-0.382, 0.805, 0.129)
		near = 0.03
		global_position = xf * mount
		look_at(xf * focus, xf.basis.y)
		fov = 44.0 if rs else 49.0
		lens.dof_blur_far_enabled = true
		lens.dof_blur_far_distance = 1.06
		lens.dof_blur_far_transition = 0.88
		lens.dof_blur_near_enabled = true
		lens.dof_blur_near_distance = 0.61
		lens.dof_blur_near_transition = 0.35
		lens.dof_blur_amount = 0.089
	else:
		global_position = xf * Vector3(3.2, 0.72, 5.7)
		look_at(xf.origin)
		fov = 28.0


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		get_viewport().set_input_as_handled()
		if event.keycode == KEY_ESCAPE:
			get_tree().quit()
