class_name PitGarages
extends Node3D

const OPEN_DIST := 18.0
const CLOSE_DIST := 22.0
const OPEN_TIME := 2.0
const PASS_OPEN := 0.55
const STOP_SPEED := 0.5
const SIDE_MARGIN := 0.9
const END_MARGIN := 0.25
const ROLLED := 0.035
const LIGHT_ENERGY := 2.2
const LIGHT_COLOR := Color(0.93, 0.96, 1.0)
## The first reflection probe a view draws makes Godot allocate its reflection atlas and
## set up a variant of every shader, about 40 ms. So a new scene first draws the probe tiny
## and empty in front of the camera for this many frames, instead of paying mid-race.
const PRIME_FRAMES := 8
const REST := {2: 1.0, 9: 1.0, 14: 1.0, 17: 1.0, 7: 0.45, 12: 0.3, 19: 0.5}

var drive: DriveScene
var building := Transform3D()
var count := 0
var pitch := 6.0
var open := PackedFloat32Array()
var wanted := PackedByteArray()
var doors: Array[MeshInstance3D] = []
var lights: Array[OmniLight3D] = []
var bays: Array[MeshInstance3D] = []
var inside := -1
var armed := true
var opened_panel := false

var _inverse := Transform3D()
var _shapes: Array[CollisionShape3D] = []
var _drawn := PackedFloat32Array()
var _probe: ReflectionProbe
var _probe_bay := -1
var _prime := PRIME_FRAMES


func setup(xf: Transform3D, garage_count: int) -> void:
	var g := FurnitureCatalog.GARAGE
	building = xf.orthonormalized()
	_inverse = building.affine_inverse()
	count = garage_count
	pitch = g["pitch"]
	open.resize(count)
	wanted.resize(count)
	_drawn.resize(count)
	_drawn.fill(-1.0)
	for i in count:
		open[i] = REST.get(i, 0.0)
	var body := StaticBody3D.new()
	body.name = "Doors"
	body.collision_layer = Car.WALL_LAYER
	body.collision_mask = 0
	var mat := PhysicsMaterial.new()
	mat.friction = 0.3
	body.physics_material_override = mat
	add_child(body)
	var w: float = g["door_to"] - g["door_from"]
	var h: float = g["door_height"]
	var t: float = g["front"]
	for i in count:
		var shape := BoxShape3D.new()
		shape.size = Vector3(w, h, t)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.transform = building * Transform3D(Basis(), Vector3(i * pitch + (g["door_from"] + g["door_to"]) * 0.5, h * 0.5, -t * 0.5))
		body.add_child(cs)
		_shapes.append(cs)


func add_visuals(root: Node3D, door: Callable, bay: Callable) -> void:
	var g := FurnitureCatalog.GARAGE
	for i in count:
		var mi: MeshInstance3D = door.call()
		mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		if not InstanceParam.compat():
			mi.set_instance_shader_parameter("inst_tone", 0.95 + 0.1 * fposmod(sin(float(i) * 12.9898) * 43758.5453, 1.0))
		doors.append(mi)
		var interior: MeshInstance3D = bay.call()
		if interior != null:
			interior.transform = building * Transform3D(Basis(), Vector3(i * pitch, 0.0, 0.0))
			interior.visible = false
			bays.append(interior)
		var light := OmniLight3D.new()
		light.position = building * Vector3((i + 0.5) * pitch, 3.2, -(g["front"] + g["depth"]) * 0.36)
		light.omni_range = 11.5
		light.omni_attenuation = 0.8
		light.light_energy = LIGHT_ENERGY
		light.light_color = LIGHT_COLOR
		light.light_specular = 0.0
		light.shadow_enabled = false
		light.visible = false
		# It comes on as a car nears the garage (see ShaderWarmup).
		light.set_meta(&"warmup_may_light", true)
		root.add_child(light)
		lights.append(light)
	_draw_doors()


func mouth(i: int) -> Vector3:
	return building * Vector3((i + 0.5) * pitch, 0.0, 0.0)


func bay(i: int, depth: float, nose_in: bool = true) -> Transform3D:
	var p := building * Vector3((i + 0.5) * pitch, 0.0, -depth)
	var b := building.basis if nose_in else Basis(-building.basis.x, building.basis.y, -building.basis.z)
	return Transform3D(b, p)


func bay_of(car: Car) -> int:
	var g := FurnitureCatalog.GARAGE
	var p := _inverse * car.global_position
	var i := floori(p.x / pitch)
	if i < 0 or i >= count:
		return -1
	var half := _half_length(car)
	var front: float = g["front"]
	var depth: float = g["depth"]
	if p.z > -(front + half + END_MARGIN) or p.z < -(depth - END_MARGIN):
		return -1
	if absf(p.x - (i + 0.5) * pitch) > float(g["inner_half_width"]) - SIDE_MARGIN:
		return -1
	return i


func outside(car: Car) -> bool:
	var p := _inverse * car.global_position
	return p.z > _half_length(car) or p.x < 0.0 or p.x > count * pitch


func _half_length(car: Car) -> float:
	return car.tuning.body_length * 0.5 if car.tuning != null else 2.3


func _active() -> bool:
	return drive != null and drive.car != null and drive.car.visible and not drive.menu.active \
			and (not drive.race.in_race() or drive.race.player_car == drive.car)


func _physics_process(delta: float) -> void:
	var active := _active()
	var p := _inverse * drive.car.global_position if active else Vector3.ZERO
	# The service road runs close behind the garages. A car there must
	# not open the shutters through the back wall.
	var near_front := active and p.z >= -float(FurnitureCatalog.GARAGE["depth"])
	for i in count:
		if near_front:
			var d := Vector2(p.x - (i + 0.5) * pitch, p.z).length()
			wanted[i] = 1 if d < OPEN_DIST or (wanted[i] == 1 and d < CLOSE_DIST) else 0
		else:
			wanted[i] = 0
		open[i] = move_toward(open[i], maxf(float(wanted[i]), REST.get(i, 0.0)), delta / OPEN_TIME)
		var solid := open[i] < PASS_OPEN
		if _shapes[i].disabled == solid:
			_shapes[i].set_deferred("disabled", not solid)
	if not active:
		inside = -1
		return
	var car := drive.car
	inside = bay_of(car)
	var panel := drive.tuning_panel
	if inside >= 0 and armed and not panel.visible and car.linear_velocity.length() < STOP_SPEED:
		armed = false
		opened_panel = true
		panel.visible = true
	elif opened_panel and (inside < 0 or not panel.visible):
		if inside < 0:
			panel.visible = false
		opened_panel = false
	if not armed and not opened_panel and outside(car):
		armed = true


func _process(_delta: float) -> void:
	_draw_doors()
	_place_probe()


func _place_probe() -> void:
	if doors.is_empty() or drive == null:
		return
	# The web build goes without it (Graphics.WEB).
	if not Graphics.settings.garage_probe:
		if _probe != null:
			_probe.queue_free()
			_probe = null
			_probe_bay = -1
		return
	if _probe == null:
		_probe = ReflectionProbe.new()
		_probe.update_mode = ReflectionProbe.UPDATE_ONCE
		_probe.box_projection = true
		_probe.enable_shadows = false
		_probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
		_probe.blend_distance = 0.3
		add_child(_probe)
	if _prime > 0:
		var camera := get_viewport().get_camera_3d()
		if camera != null:
			_prime -= 1
			_probe.cull_mask = 0
			_probe.size = Vector3.ONE * 0.1
			_probe.global_position = camera.global_position - camera.global_basis.z
		return
	var p := _inverse * drive.car.global_position
	var i := clampi(floori(p.x / pitch), 0, count - 1)
	if open[i] < 0.95 or i == _probe_bay:
		return
	var g := FurnitureCatalog.GARAGE
	_probe.cull_mask = Graphics.ALL_LAYERS & ~Graphics.CAR_LAYER & ~Graphics.WATCHED_LAYER
	_probe.size = Vector3(float(g["inner_half_width"]) * 2.0, 3.8, float(g["depth"]) + 0.3)
	_probe_bay = i
	_probe.transform = building * Transform3D(Basis(), Vector3((i + 0.5) * pitch, 1.95, -(float(g["front"]) + float(g["depth"])) * 0.5 - 0.1))


func _draw_doors() -> void:
	if doors.is_empty():
		return
	var h: float = FurnitureCatalog.GARAGE["door_height"]
	for i in count:
		var f := open[i]
		if is_equal_approx(f, _drawn[i]):
			continue
		_drawn[i] = f
		var e := smoothstep(0.0, 1.0, f)
		var s := lerpf(1.0, ROLLED, e)
		doors[i].transform = building * Transform3D(Basis.from_scale(Vector3(1.0, s, 1.0)), Vector3(i * pitch, h * (1.0 - s), 0.0))
		lights[i].visible = f > 0.02
		if i < bays.size():
			bays[i].visible = f > 0.02
		lights[i].light_energy = LIGHT_ENERGY * e
