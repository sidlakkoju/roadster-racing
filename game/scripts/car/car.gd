class_name Car
extends RigidBody3D

const ColdGas := preload("res://scripts/car/cold_gas.gd")
const BrakeHeat := preload("res://scripts/car/brake_heat.gd")
const Brakes := preload("res://scripts/car/roadster_brakes.gd")
const Rims := preload("res://scripts/car/car_rims.gd")
const AIR_DENSITY := 1.225
const NOMINAL_LOAD := 3500.0
const GROUND_LAYER := 1
const CAR_LAYER := 2
const WALL_LAYER := 4
const OUT_HEADER := 25
const OUT_WHEEL := 28

class Wheel:
	var mount: Vector3
	var radius := 0.33
	var width := 0.24
	var front: bool
	var left: bool
	var driven: bool
	var grounded := false
	var compression := 0.0
	var visual_lift := 0.0
	var prev_compression := 0.0
	var contact := Vector3.ZERO
	var normal := Vector3.UP
	var load := 0.0
	var spin := 0.0
	var spin_angle := 0.0
	var slip_ratio := 0.0
	var slip_angle := 0.0
	var grip_usage := 0.0
	var fx := 0.0
	var fy := 0.0
	var drive_torque := 0.0
	var brake_torque := 0.0
	var tc_cut := 0.0
	var abs_cut := 0.0
	var track_hint := -1
	var surface := 1.0
	var surface_kind := 0
	var compression_rate := 0.0
	## Metres of water over the ground here, how far the tyre has sunk into sand, and how
	## much of the ground is sand and how damp that is (0 to 1).
	var depth := 0.0
	var sunk := 0.0
	var sand := 0.0
	var damp := 0.0
	var pivot: Node3D
	var spinner: Node3D
	var steered: Node3D

@export var definition: CarDefinition
@export var tuning: CarTuning
@export var body_color := Color(0.72, 0.73, 0.74)

var track: RaceTrack

## The player's difficulty, which can add grip and driving aids. Null for everyone else.
var help: DifficultyPreset

var input_steer := 0.0
var input_throttle := 0.0
var input_brake := 0.0
var hold := false
var draft := 0.0

var contact_count := 0
var contact_speed := 0.0
var contact_log: Array = []
var wall_hits := 0
var wall_speed := 0.0

var wheels: Array[Wheel] = []
var rim_style := "stock"
var roadster_calipers := "red"
var gear := 1
var engine_rpm := 900.0
var speed := 0.0
var steer_angle := 0.0
var body_slip := 0.0
var tc_active := false
var abs_active := false
var limiter := false
var shifting := 0.0
var engine_load := 0.0
var shift_count := 0
var last_shift_up := true
## How much of the hull is under water, and how full of it the cabin is, 0 to 1.
var afloat := 0.0
var flooded := 0.0

## Driving cars get contact shadows and a solid sun shadow. Display cars
## (showroom and shader warm-up) never tick physics and skip the contact pass.
var contact_shadow := true
var _since_shift := 0.0
var _reverse_timer := 0.0

var _core := NativeCar.new()
var _bound_track: RaceTrack
var _bound_land: Frontier
var _inputs := PackedFloat64Array()
var _hits := PackedFloat64Array()
var _last_out := PackedFloat64Array()
var _ray := PhysicsRayQueryParameters3D.new()
var _shape: CollisionShape3D
var _visual_root: Node3D
var _gas: ColdGas
var _brake_heat := BrakeHeat.new()
var _jet_forces := PackedFloat64Array()
var _paint_materials: Array[BaseMaterial3D] = []
var cockpit_override: CarDefinition
var _rain := false
var _rich_rain := false
var _finish_watched := false
var _finish: RefCounted
var _model: CarModel
var _fan_scale := 1.0
var _kickup: Kickup
var _soaked := false
var _gas_low := false
## Easy flying lands below the first of these (kg) and lifts again above the second.
const GAS_LOW := 80.0
const GAS_BACK := 160.0
## Easy flying: the sideways push a turn may ask for (m/s²).
const EASY_PUSH := 10.0
## Seconds a car that has been in deep water stays beaded with it.
const SOAKED_FOR := 20.0
var _lights: CarLights
var _shadow: CarContactShadow
# Set while set_definition_paced builds the model: its lights come a frame later.
var _lights_later := false
## Counts definition changes, so a paced swap that a newer pick overtook stops.
var _definition_gen := 0


func _ready() -> void:
	if definition == null:
		definition = CarCatalog.find(tuning.car_id) if tuning != null else CarCatalog.get_car(0)
	if tuning == null:
		tuning = definition.load_tuning() if definition != null else CarTuning.new()
	can_sleep = false
	continuous_cd = true
	collision_layer = CAR_LAYER
	collision_mask = GROUND_LAYER | CAR_LAYER | WALL_LAYER
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.0
	var material := PhysicsMaterial.new()
	material.friction = 0.4
	physics_material_override = material
	contact_monitor = true
	max_contacts_reported = 4
	body_entered.connect(_on_body_entered)
	_inputs.resize(12)
	_hits.resize(28)
	_ray.collision_mask = GROUND_LAYER
	_shape = CollisionShape3D.new()
	_shape.shape = BoxShape3D.new()
	add_child(_shape)
	for i in 4:
		var w := Wheel.new()
		w.front = i < 2
		w.left = i % 2 == 0
		w.driven = not w.front
		wheels.append(w)
	_build_visuals()
	apply_tuning()


func _on_body_entered(body: Node) -> void:
	if body is Car:
		contact_count += 1
		contact_speed = (linear_velocity - (body as Car).linear_velocity).length()
		if contact_log.size() < 2048:
			contact_log.append(body)
	elif body is CollisionObject3D and (body as CollisionObject3D).collision_layer & WALL_LAYER:
		wall_hits += 1
		wall_speed = maxf(wall_speed, linear_velocity.length())


func apply_tuning() -> void:
	mass = tuning.mass
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, tuning.com_height, -tuning.com_forward)
	_core.set_tuning(help.fit(tuning) if help != null else tuning)
	inertia = _core.inertia()
	var hull := CarHull.shape_for(definition, tuning)
	if hull != null:
		_shape.shape = hull
		_shape.position = Vector3(0, tuning.ground_offset(), 0)
	else:
		var box := BoxShape3D.new()
		box.size = Vector3(tuning.body_width, tuning.body_height, tuning.body_length)
		_shape.shape = box
		_shape.position = Vector3(0, tuning.body_center_y, 0)
	var rebuild := false
	for w in wheels:
		var mount := tuning.wheel_mount(w.front, w.left)
		rebuild = rebuild or not mount.is_equal_approx(w.mount) or not is_equal_approx(w.radius, tuning.wheel_radius(w.front))
		w.mount = mount
		w.radius = tuning.wheel_radius(w.front)
		w.width = tuning.wheel_width(w.front)
	if rebuild and _visual_root != null:
		_build_visuals()


func set_definition(def: CarDefinition) -> void:
	_definition_gen += 1
	_brake_heat = BrakeHeat.new()
	rim_style = "stock"
	definition = def
	tuning = def.load_tuning()
	_build_visuals()
	apply_tuning()


## set_definition spread over three frames, for the web's menu, which swaps a car in
## behind its busy card (the web has no threads, so each step holds the page): the
## collision hull (CarHull caches it), then the model, then its lights.
func set_definition_paced(def: CarDefinition) -> void:
	_definition_gen += 1
	var gen := _definition_gen
	var t := def.load_tuning()
	CarHull.shape_for(def, t)
	await get_tree().process_frame
	if not is_inside_tree() or gen != _definition_gen:
		return
	_brake_heat = BrakeHeat.new()
	rim_style = "stock"
	definition = def
	tuning = t
	_lights_later = true
	_build_visuals()
	_lights_later = false
	apply_tuning()
	await get_tree().process_frame
	if not is_inside_tree() or gen != _definition_gen:
		return
	if _lights == null:
		_add_lights()
		_add_contact_shadow()


func set_paint(color: Color) -> void:
	body_color = color
	for m in _paint_materials:
		m.albedo_color = color
	if _model != null:
		_model.set_paint(color)
	if _finish != null:
		_finish.set_paint(color)


func set_roadster_calipers(id: String) -> void:
	if not id in Brakes.IDS:
		id = Brakes.IDS[0]
	if id == roadster_calipers:
		return
	roadster_calipers = id
	if _model != null and definition.id == "roadster":
		Brakes.paint(self)


func set_rims(style: String) -> void:
	if style == rim_style:
		return
	var options := Rims.options(definition.id)
	if options.is_empty():
		return
	if not options.has(style):
		style = options.keys()[0]
	if style != rim_style:
		rim_style = style
		if _model != null:
			Rims.fit(self)


func downforce_kg() -> Vector2:
	return _core.aero_load() / 9.81


func hover_active() -> bool:
	return _core.hover_active()


func pilot_mode() -> int:
	return _core.pilot_mode()


func fuel_percent() -> int:
	return roundi(_core.nitrogen_kg() * 100.0 / 250.0)


func pilot_input(boost: bool, fly: bool, rates: Vector3, tune: Dictionary, control: bool) -> void:
	if boost and not _core.jet_active() and gear > 0 and _core.nitrogen_kg() >= 0.01:
		start_flight("boost")
	if not _core.jet_active():
		return
	var normal := Vector3.ZERO
	var contact_d := 0.0
	if pilot_mode() != 0:
		var com := global_transform * center_of_mass
		_ray.from = com + Vector3.UP * 0.5
		_ray.to = com + Vector3.DOWN * 250.0
		var hit := get_world_3d().direct_space_state.intersect_ray(_ray)
		if not hit.is_empty() and hit.normal.y >= 0.5:
			# Offset the road plane to the centre of mass at first tyre contact.
			normal = hit.normal
			var radius := maxf(tuning.wheel_radius_front, tuning.wheel_radius_rear)
			contact_d = normal.dot(hit.position) + tuning.rest_length + radius - tuning.mount_height + center_of_mass.y
	var coast: float = tune.coast * 0.01 if control else 0.0
	_core.pilot_input(boost, fly, rates if fly or coast > 0 else Vector3.ZERO, normal, contact_d,
		tune.lift, tune.response, coast, tune.margin, tune.braking, tune.touchdown, tune.leveling)


func easy_flying() -> bool:
	return help != null and help.fly_height > 0.0


## Flies level at the difficulty's fly_height, turning right at `turn` rad/s and holding
## `pace` m/s. Without Fly it sinks gently, steering all the way to the ground.
func fly_easily(boost: bool, fly: bool, turn: float, pace: float, tune: Dictionary) -> void:
	# Come down while there is still gas to land with.
	var gas: float = _core.nitrogen_kg()
	_gas_low = gas < (GAS_BACK if _gas_low else GAS_LOW)
	var landing := not fly or _gas_low
	fly = gas > 1.0 and (not landing or wheels.all(func(w: Wheel) -> bool: return not w.grounded))
	var easy := tune.duplicate()
	easy.merge({"response": 16.0, "coast": 100.0, "margin": 5.0, "braking": 9.0, "touchdown": 0.4, "leveling": 6.0}, true)
	var rates := Vector3.ZERO
	if fly:
		_ray.from = global_position + Vector3.UP * 0.5
		_ray.to = global_position + Vector3.DOWN * 250.0
		var hit := get_world_3d().direct_space_state.intersect_ray(_ray)
		var up := global_basis.y
		var ahead := -global_basis.z.slide(Vector3.UP).normalized()
		var side := ahead.cross(Vector3.UP)
		var room: float = help.fly_height if hit.is_empty() else global_position.y - hit.position.y
		if landing:
			# Meet the road pointing the way the car is going.
			var along := linear_velocity.dot(ahead)
			if along > 3.0:
				turn += 2.0 * atan2(linear_velocity.dot(side), along)
		# Turn, stop any sideways drift and reach the pace.
		var forward := linear_velocity.dot(ahead)
		var push := side * clampf(turn * forward - 3.0 * linear_velocity.dot(side), -EASY_PUSH * 1.6, EASY_PUSH * 1.6)
		push += ahead * clampf((pace - forward) * 1.5, -12.0, 3.0)
		# Lean a little, for looks. A force makes up the rest, so the car goes where it is told.
		var want := (Vector3.UP * 9.8 + push.limit_length(EASY_PUSH) * (0.35 * clampf(room - 0.6, 0.0, 1.0))).normalized()
		var axis := up.cross(want)
		var world := Vector3.DOWN * turn
		if axis.length() > 0.001:
			world += axis.normalized() * up.angle_to(want) * 6.0
		rates = global_basis.inverse() * world
		var climb := 0.0 if hit.is_empty() else clampf((help.fly_height - room) * 1.5, -4.0, 5.0)
		if landing:
			climb = -clampf(room, 0.8, 3.0)
		var lift := mass * clampf(9.8 + 5.0 * (climb - linear_velocity.y), 0.0, 30.0) / maxf(up.y, 0.4)
		apply_central_force(mass * push - (up * lift).slide(Vector3.UP))
		easy.lift = (lift + _core.aero_load().x + _core.aero_load().y) * 0.001
	# The jets would outrun the steering in the air.
	pilot_input(boost and (not fly or speed < pace + 8.0), fly, rates, easy, true)


func _jet_nozzles() -> Array[Node3D]:
	var nozzles: Array[Node3D] = []
	for suffix in ["down_fl", "down_fr", "down_rl", "down_rr", "rear_1", "rear_2", "rear_3", "rear_4", "yaw_l", "yaw_r"]:
		var jet := _model.scene.find_child("thruster_" + suffix, true, false) as Node3D
		if jet == null or jet.get_meta("extras", {}).get("exhaust_axis_godot") != "+Z":
			return []
		nozzles.append(jet)
	return nozzles


func prepare_jets() -> void:
	if _gas != null or _model == null or definition.id != "roadster":
		return
	var nozzles := _jet_nozzles()
	if not nozzles.is_empty():
		_gas = ColdGas.new(nozzles)
		_visual_root.add_child(_gas)


func start_flight(request: String) -> void:
	if definition.id != "roadster" or _model == null or freeze or hold:
		return
	if request == "ramp" and _model.actuators.get_control("fans") == "off":
		return
	# Keep the same order as the native valve limits. Use the authored rigid
	# mounts, excluding the visual suspension correction on the model node.
	var nozzles := _jet_nozzles()
	if nozzles.is_empty():
		return
	var mounts := PackedVector3Array()
	var directions := PackedVector3Array()
	var rest := Transform3D(Basis.IDENTITY, Vector3.UP * _model.rest_y)
	var to_body := rest * _model.global_transform.affine_inverse()
	for jet in nozzles:
		var mount := to_body * jet.global_transform
		mounts.append(mount.origin)
		directions.append(-mount.basis.z.normalized())
	_core.start_flight(request, mounts, directions)
	if _gas == null and _core.jet_active():
		prepare_jets()


func _show_jets(forces: PackedFloat64Array, delta := 0.0) -> void:
	if _gas != null:
		_gas.update_jets(forces, delta)
	_jet_forces = forces


func reset_to(xform: Transform3D) -> void:
	global_transform = xform
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	for w in wheels:
		w.spin = 0.0
		w.compression = 0.0
		w.prev_compression = 0.0
		w.visual_lift = 0.0
		w.tc_cut = 0.0
		w.abs_cut = 0.0
	gear = 1
	steer_angle = 0.0
	shifting = 0.0
	hold = false
	_core.reset()
	_brake_heat.reset()
	_show_jets(PackedFloat64Array())
	if _model != null and tuning.car_id == "gt3rs":
		_model.actuators.sync_aero(CarActuators.AERO_MODES.find("low"), 1.0, 0.0)
	afloat = 0.0
	flooded = 0.0
	if _soaked:
		_soaked = false
		if _finish != null:
			apply_finish(_finish_watched)
	if _kickup != null:
		_kickup.clear()
	reset_physics_interpolation()
	_snap_shadow()


func _physics_process(delta: float) -> void:
	if track != _bound_track:
		_bound_track = track
		_core.set_track(track.native if track else null)
	var land := track.frontier if track != null else null
	if land != _bound_land:
		_bound_land = land
		_core.set_land(land.native if land != null else null)
	_cast_wheels()
	_inputs[0] = input_steer
	_inputs[1] = input_throttle
	_inputs[2] = input_brake
	_inputs[3] = 1.0 if hold else 0.0
	_inputs[4] = draft
	_inputs[5] = gear
	for i in 4:
		_inputs[6 + i] = wheels[i].spin
	_inputs[10] = _model.actuators.aero_setting if _model != null else 0
	_inputs[11] = 1.0 if track != null and track.wet else 0.0
	# Fans switched off from the car controls spin down, and their suction with them.
	var fans := _model.actuators.fan_level() if _model != null else 1.0
	if fans != _fan_scale:
		_fan_scale = fans
		_core.set_fan_scale(fans)
	if help != null and help.copv_refill > 0.0:
		_core.top_up(delta / help.copv_refill)
	var o := _core.step(delta, global_transform, linear_velocity, angular_velocity, center_of_mass, _inputs, _hits)
	apply_central_force(Vector3(o[0], o[1], o[2]))
	apply_torque(Vector3(o[3], o[4], o[5]))
	_last_out = o
	_mirror(o)
	if _gas != null:
		_show_jets(_core.jet_forces(), delta)
	_brake_heat.step(wheels, speed, delta)
	_update_wheel_visuals(delta)
	if _kickup == null and wheels.any(func(w: Wheel) -> bool: return w.depth > 0.0 or w.sand > 0.0):
		_kickup = Kickup.new(self)
		_kickup.name = "Kickup"
		add_child(_kickup)
	var soaked := afloat > 0.05 or (_soaked and _kickup != null and _kickup.dry_for < SOAKED_FOR)
	if soaked != _soaked:
		_soaked = soaked
		if _finish != null:
			apply_finish(_finish_watched)


func _mirror(o: PackedFloat64Array) -> void:
	gear = int(o[6])
	engine_rpm = o[7]
	speed = o[8]
	steer_angle = o[9]
	body_slip = o[10]
	tc_active = o[11] > 0.5
	abs_active = o[12] > 0.5
	limiter = o[13] > 0.5
	shifting = o[14]
	engine_load = o[15]
	shift_count = int(o[16])
	last_shift_up = o[17] > 0.5
	_since_shift = o[18]
	_reverse_timer = o[19]
	afloat = o[23]
	flooded = o[24]
	if _model != null and tuning.car_id == "gt3rs":
		_model.actuators.sync_aero(int(o[20]), o[21], o[22])
	for i in 4:
		var w := wheels[i]
		var b := OUT_HEADER + i * OUT_WHEEL
		w.grounded = o[b] > 0.5
		w.compression = o[b + 1]
		w.prev_compression = o[b + 2]
		w.compression_rate = o[b + 3]
		w.load = o[b + 4]
		w.spin = o[b + 5]
		w.slip_ratio = o[b + 6]
		w.slip_angle = o[b + 7]
		w.grip_usage = o[b + 8]
		w.fx = o[b + 9]
		w.fy = o[b + 10]
		w.drive_torque = o[b + 11]
		w.brake_torque = o[b + 12]
		w.tc_cut = o[b + 13]
		w.abs_cut = o[b + 14]
		w.surface = o[b + 15]
		w.surface_kind = int(o[b + 16])
		w.track_hint = int(o[b + 17])
		w.contact = Vector3(o[b + 18], o[b + 19], o[b + 20])
		w.normal = Vector3(o[b + 21], o[b + 22], o[b + 23])
		w.depth = o[b + 24]
		w.sunk = o[b + 25]
		w.sand = o[b + 26]
		w.damp = o[b + 27]


## Water and sand thrown up beyond the circuit. Null until the car first gets there.
func kickup() -> Kickup:
	return _kickup


func capture_state() -> Array:
	return [global_transform, linear_velocity, angular_velocity, input_steer, input_throttle, input_brake,
			hold, draft, _last_out.duplicate(), _jet_forces, _brake_heat.surface, _brake_heat.core]


func save_state(frame: int, capacity: int) -> void:
	_core.save_state(frame, capacity)


func restore_state(frame: int, s: Array) -> void:
	_core.load_state(frame)
	linear_velocity = s[1]
	angular_velocity = s[2]
	input_steer = s[3]
	input_throttle = s[4]
	input_brake = s[5]
	hold = s[6]
	draft = s[7]
	_last_out = s[8]
	show_state(s[0], s)


func show_state(xform: Transform3D, s: Array) -> void:
	global_transform = xform
	var o: PackedFloat64Array = s[8]
	if o.size() > 0:
		_mirror(o)
	_show_jets(s[9])
	_brake_heat.restore(s[10], s[11])
	reset_physics_interpolation()
	_snap_shadow(true)
	_update_wheel_visuals(0.0)


func _cast_wheels() -> void:
	var space := get_world_3d().direct_space_state
	var xform := global_transform
	var up := xform.basis.y
	for i in 4:
		var reach := tuning.rest_length + wheels[i].radius
		var origin := xform * wheels[i].mount
		_ray.from = origin
		_ray.to = origin - up * reach
		var hit := space.intersect_ray(_ray)
		var b := i * 7
		if hit.is_empty():
			_hits[b] = 0.0
			continue
		var p: Vector3 = hit.position
		var n: Vector3 = hit.normal
		_hits[b] = 1.0
		_hits[b + 1] = p.x
		_hits[b + 2] = p.y
		_hits[b + 3] = p.z
		_hits[b + 4] = n.x
		_hits[b + 5] = n.y
		_hits[b + 6] = n.z


static func torque_at(t: CarTuning, rpm: float) -> float:
	var c := t.torque_curve
	if c.size() >= 4:
		var n := c.size() / 2
		var peak := 1.0
		for k in n:
			peak = maxf(peak, c[2 * k + 1])
		var v := c[2 * n - 1]
		if rpm <= c[0]:
			v = c[1]
		else:
			for k in range(1, n):
				if rpm <= c[2 * k]:
					v = lerpf(c[2 * k - 1], c[2 * k + 1], (rpm - c[2 * k - 2]) / maxf(c[2 * k] - c[2 * k - 2], 1.0))
					break
		return v * t.peak_torque / peak
	var f: float
	if rpm <= t.peak_torque_rpm:
		f = lerpf(0.55, 1.0, smoothstep(t.idle_rpm, t.peak_torque_rpm, rpm))
	else:
		f = lerpf(1.0, 0.78, clampf((rpm - t.peak_torque_rpm) / (t.redline_rpm - t.peak_torque_rpm), 0.0, 1.0))
	return t.peak_torque * f


func cockpit() -> CarDefinition:
	return cockpit_override if cockpit_override != null else definition


## The desktop finish lives with the visual shell. A parked car in the menu
## and a car the spectator camera follows can each become the hero model.
func apply_finish(watched: bool) -> void:
	_finish_watched = watched
	var detailed := Graphics.realistic()
	var refit := _rain and _rich_rain != detailed
	if refit:
		_remove_rain()
	if _finish != null and not detailed:
		_finish.restore()
		_finish = null
	if detailed and _model != null and _lights != null and definition.id in ["roadster", "gt3rs"]:
		if _finish == null:
			_finish = load("res://tools/rain/finish.gd").new()
			_finish.fit(self)
		var drive := DriveScene.current
		var wet := _rain or _soaked or (is_instance_valid(drive) and drive.car != null and drive.car._rain)
		_finish.update(watched, wet)
	if refit:
		_fit_rain()


## Only the player's car needs a working cabin. Attach the wet parts to the
## existing model so light switches preserve suspension, paint and actuators.
func set_rain(on: bool) -> void:
	if on == _rain:
		return
	_rain = on
	if on:
		_fit_rain()
	else:
		_remove_rain()


func _remove_rain() -> void:
	var spray := get_node_or_null("TireSpray")
	if spray != null:
		spray.free()
	if _model != null:
		var screen := _model.scene.get_node_or_null("Windscreen")
		if screen != null:
			for pane in screen.glass:
				pane.free()
			screen.free()
		var pilot := _model.scene.get_node_or_null("Pilot")
		if pilot != null:
			pilot.free()
	else:
		var classic := _visual_root.get_node_or_null("Classic")
		if classic != null:
			classic.remove_trim()
			classic.free()


func _fit_rain() -> void:
	if definition == null:
		return
	_rich_rain = Graphics.realistic()
	if not has_node("TireSpray"):
		var spray := preload("res://scripts/rain/spray.gd").new()
		spray.name = "TireSpray"
		spray.portable = not _rich_rain
		add_child(spray)
	if definition.id == "classic":
		var classic := preload("res://scripts/rain/classic.gd").new()
		classic.portable = not _rich_rain
		classic.fit(self)
	elif _model != null and _model.steering_wheel != null and definition.id in ["gt3rs", "roadster"]:
		var pane := preload("res://scripts/rain/gt3.gd").new() if definition.id == "gt3rs" else preload("res://scripts/rain/windscreen.gd").new()
		pane.portable = not _rich_rain
		pane.fit(self)
		if _finish != null:
			_finish.bind_screen(pane)
		if not _model.scene.has_node("Pilot"):
			preload("res://scripts/rain/driver.gd").new().fit(self)


func _build_visuals() -> void:
	_finish = null
	cockpit_override = null
	if _visual_root != null:
		_visual_root.free()
	if _lights != null:
		_lights.free()
		_lights = null
	_visual_root = Node3D.new()
	_visual_root.name = "Visuals"
	add_child(_visual_root)
	_gas = null
	_jet_forces.clear()
	_paint_materials.clear()
	_model = null
	_shadow = null
	for w in wheels:
		w.mount = tuning.wheel_mount(w.front, w.left)
		w.radius = tuning.wheel_radius(w.front)
		w.width = tuning.wheel_width(w.front)
		w.pivot = Node3D.new()
		w.pivot.position = w.mount - Vector3(0, tuning.rest_length, 0)
		_visual_root.add_child(w.pivot)
		w.steered = Node3D.new()
		w.pivot.add_child(w.steered)
		w.spinner = Node3D.new()
		w.steered.add_child(w.spinner)
	if definition != null and definition.model_scene() != null:
		_model = CarModel.new()
		_model.name = "Model"
		_visual_root.add_child(_model)
		# The web also uses the simpler caster for its display cars.
		var solid_shadow: bool = Graphics.settings.get("car_shadow_stand_in", contact_shadow)
		_model.build(definition, tuning, wheels, body_color, solid_shadow)
		if definition.id == "roadster":
			Brakes.fit(self)
		if rim_style != "stock":
			Rims.fit(self)
		_brake_heat.fit(wheels, definition)
		if _lights_later:
			return
		_add_lights()
		_add_contact_shadow()
		return
	var paint := StandardMaterial3D.new()
	paint.albedo_color = body_color
	paint.metallic = 0.3
	paint.roughness = 0.35
	_paint_materials.append(paint)
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.08, 0.09, 0.1)
	dark.roughness = 0.2
	var size := Vector3(tuning.body_width - 0.1, 0.4, tuning.body_length - 0.1)
	_add_box(size, Vector3(0, 0, 0), paint)
	_add_box(Vector3(size.x * 0.83, 0.42, size.z * 0.48), Vector3(0, 0.41, 0.25), dark)
	_add_box(Vector3(size.x * 0.89, 0.05, 0.3), Vector3(0, 0.22, -size.z * 0.46), dark)
	for w in wheels:
		_build_wheel_visual(w)
	if _lights_later:
		return
	_add_lights()
	_add_contact_shadow()


func _add_lights() -> void:
	_lights = CarLights.new()
	add_child(_lights)
	_lights.setup(self, _model)
	if _rain:
		_fit_rain()
	# Swapping a model keeps the Car instance, so the rig's identity
	# cache may not see a change. Give the fresh shell the same layers
	# immediately, before it enters the car probe or its own tail glow.
	if _finish_watched and Graphics.realistic():
		Graphics.apply_car(self, true)


func _add_contact_shadow() -> void:
	if contact_shadow and CarContactShadow.strength() > 0.0:
		_shadow = CarContactShadow.new(self)
		_visual_root.add_child(_shadow)


# fresh: the wheels' contacts were just restored for this place (rewind), not left over.
func _snap_shadow(fresh := false) -> void:
	if _shadow != null:
		_shadow.snap(fresh)


## The car's 3D model, or null for a car drawn from boxes.
func model() -> CarModel:
	return _model


## Moves the model's active parts and lights for a car whose own processing is
## off, like the one on the menu's turntable.
func animate_parked(delta: float, inspecting := false) -> void:
	if _model != null:
		if tuning.car_id == "gt3rs" and (not inspecting or _model.actuators.preview_groups.has("aero")):
			var pose := _core.preview_aero(delta, _model.actuators.aero_setting)
			_model.actuators.sync_aero(int(pose.x), pose.y, pose.z)
		_model.actuators.update(self, delta, inspecting)
		_model.sync_finish()
	if _lights != null and _lights.process_mode != Node.PROCESS_MODE_PAUSABLE:
		_lights.process_mode = Node.PROCESS_MODE_PAUSABLE


func set_interior_view(on: bool) -> void:
	if _model != null:
		_model.set_interior_view(on, self)


func _add_box(box_size: Vector3, pos: Vector3, material: Material) -> void:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = box_size
	box.material = material
	mesh.mesh = box
	mesh.position = pos
	_visual_root.add_child(mesh)


func _build_wheel_visual(w: Wheel) -> void:
	var tire := StandardMaterial3D.new()
	tire.albedo_color = Color(0.12, 0.12, 0.13)
	tire.roughness = 0.9
	var rim := StandardMaterial3D.new()
	rim.albedo_color = Color(0.75, 0.76, 0.78)
	rim.metallic = 0.8
	rim.roughness = 0.3
	var tire_mesh := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = w.radius
	cylinder.bottom_radius = w.radius
	cylinder.height = w.width
	cylinder.material = tire
	tire_mesh.mesh = cylinder
	tire_mesh.rotation.z = PI / 2
	w.spinner.add_child(tire_mesh)
	var spoke := MeshInstance3D.new()
	var spoke_box := BoxMesh.new()
	spoke_box.size = Vector3(w.width + 0.02, w.radius * 1.5, 0.08)
	spoke_box.material = rim
	spoke.mesh = spoke_box
	w.spinner.add_child(spoke)


func visual_ground_offset() -> float:
	return _model.rest_y if _model != null else tuning.ground_offset()


## The turntable and tuning preview have a level floor. Align each axle by
## its own radius, then show the change in spring sag on the sprung body.
func set_parked_suspension(t: CarTuning, weight := 1.0) -> void:
	if _model == null:
		return
	var base := definition.factory_tuning
	var front := t.static_compression(true) - base.static_compression(true)
	var rear := t.static_compression(false) - base.static_compression(false)
	for w in wheels:
		w.visual_lift = 0.0
		w.compression = _model.rest_y + w.radius - w.mount.y + tuning.rest_length
	_pose_body(-clampf(front, -CarModel.DROOP, _model.bump.x), -clampf(rear, -CarModel.DROOP, _model.bump.y), weight)


func _axle_lift(first: int, bump: float) -> float:
	var w := wheels[first]
	var other := wheels[first + 1]
	var compression := maxf(w.compression + w.visual_lift, other.compression + other.visual_lift)
	var hub_y := w.mount.y - tuning.rest_length + compression
	return maxf(0.0, hub_y - w.radius - _model.rest_y - bump)


# Keep each tyre on its visible contact patch. When a wheel
# reaches the arch, lift that end of the visible shell to absorb excess
# travel. Pitch around hub height to keep the wheels centred in the arches.
func _pose_body(front: float, rear: float, weight := 1.0) -> void:
	var pitch := atan2(front - rear, tuning.wheelbase)
	var centre := Vector3.UP * (wheels[0].radius + wheels[2].radius) * 0.5
	var turn := Basis(Vector3.RIGHT, pitch)
	var origin := Vector3.UP * (_model.rest_y + (front + rear) * 0.5) + centre - turn * centre
	var pose := Transform3D(turn, origin)
	if weight < 1.0:
		pose = _model.transform.interpolate_with(pose, weight)
	if pose != _model.transform:
		_model.transform = pose
		if _lights != null:
			_lights.transform = pose.translated_local(Vector3.DOWN * _model.rest_y)
	for w in wheels:
		var hub := Vector3(w.mount.x, w.radius, w.mount.z)
		var hub_y := w.mount.y - tuning.rest_length + w.compression + w.visual_lift
		var travel := (hub_y - (pose * hub).y) / pose.basis.y.y
		hub.y += clampf(travel, -CarModel.DROOP, _model.bump.x if w.front else _model.bump.y)
		w.pivot.transform = pose.translated_local(hub)
		if _model.suspension != null:
			_model.suspension.pose(w, hub)


# A few millimetres of tread flatten against the road. The extra height
# belongs to the visible wheel and arch only. Leave native spring travel,
# contact, forces and the state used by rewind untouched.
func _wheel_lift(w: Wheel) -> float:
	if not w.grounded or track == null or track.surfaces == null:
		return 0.0
	var shoulder := global_basis * w.steered.basis.x * (0.40 * w.width)
	var lift := track.surfaces.wheel_lift(w.contact, w.track_hint, shoulder)
	if lift <= 0.0:
		return 0.0
	var up := global_basis.y
	var contact_depth := (global_transform * w.mount - w.contact).dot(up)
	var unclamped := tuning.rest_length + w.radius - contact_depth
	return maxf(0.0, unclamped - w.compression + (lift - 0.004) * up.y)


func _update_wheel_visuals(delta: float) -> void:
	for w in wheels:
		w.spin_angle = wrapf(w.spin_angle + w.spin * delta, -PI, PI)
		w.steered.rotation.y = -steer_angle if w.front else -tuning.rear_steer(steer_angle, speed)
		w.visual_lift = _wheel_lift(w)
		if _model == null:
			w.pivot.position = w.mount - Vector3(0, tuning.rest_length - w.compression - w.visual_lift, 0)
		w.spinner.rotation.x = -w.spin_angle
	if _model != null:
		_pose_body(_axle_lift(0, _model.bump.x), _axle_lift(2, _model.bump.y))
		_model.update(self, delta)
