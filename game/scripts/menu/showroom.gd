class_name Showroom
extends Node3D

const SPIN_DECAY := 2.5
const CAMERA_EASE := 3.2
const FLY_SPEED := 0.05
const FLY_RADIUS := 340.0
const FLY_HEIGHT := 210.0
const GRID_FIRST := 8.0
const GRID_STEP := 7.5
const GRID_SIDE := 2.8
const GRID_NOSE := 0.4

var drive: DriveScene
var camera: Camera3D
var display: Car
var grid_cars: Array[Car] = []
var key_light: SpotLight3D
var active := false
var yaw := 0.0
var spin := 0.0
var zoom := 1.0
var lineup := false
var rims_open := false:
	set(value):
		rims_open = value
		if not value and brakes_visible():
			show_brakes(false)
var _hidden_rim: MeshInstance3D
var rim_detail := true
var _rim_angle := 0.0
var _rim_zoom := 1.0
var inspection := GarageInspection.new()
var _parked := {}
var _pan := 0.0
var _wide := 0.0
var _rear := 0.0
var _at_cars := false
# Stop the drag's momentum while working a part.
var hold_spin := false

var _car_index := -1
## The models of the cars loaded a piece at a time (see _load_car), kept so they load once.
var _models := {}
var _paint_index := -1
var _grid_def: CarDefinition
var _grid_paint := -1
var _grid_setup := []
var _t := 0.0
var _snap := true


func _ready() -> void:
	name = "Showroom"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera = Camera3D.new()
	camera.name = "MenuCamera"
	camera.fov = 42.0
	camera.far = 6000.0
	add_child(camera)
	key_light = SpotLight3D.new()
	key_light.name = "KeyLight"
	key_light.spot_range = 14.0
	key_light.spot_angle = 38.0
	key_light.shadow_enabled = true
	# A shadowed light: the web draws it too bright without the gain (Graphics.WEB.sun_gain).
	key_light.light_energy = 1.6 * Graphics.shadowed_light_gain()
	key_light.visible = false
	add_child(key_light)
	visible = false


func activate() -> void:
	active = true
	visible = true
	_snap = true
	_t = 0.0
	camera.make_current()


func deactivate() -> void:
	inspection.reset()
	active = false
	lineup = false
	rims_open = false
	visible = false
	key_light.visible = false


func brakes_visible() -> bool:
	return is_instance_valid(_hidden_rim)


func show_brakes(on: bool) -> void:
	if is_instance_valid(_hidden_rim):
		_hidden_rim.visible = true
	_hidden_rim = null
	if on and display != null and display.definition.id == "roadster":
		_hidden_rim = Car.Rims.active(display.wheels[3])
		if _hidden_rim != null:
			_hidden_rim.visible = false


func show_rims(detail: bool) -> void:
	show_brakes(false)
	lineup = false
	rims_open = true
	rim_detail = detail
	_rim_angle = 0.32 if detail else 0.58
	_rim_zoom = 1.0


func spin_by(dx: float) -> void:
	if rims_open:
		_rim_angle += dx * 0.005
		if rim_detail:
			_rim_angle = clampf(_rim_angle, -1.0, 1.0)
		return
	spin = clampf(dx * 0.35, -8.0, 8.0)
	yaw += dx * 0.006


func zoom_by(k: float) -> void:
	if rims_open:
		_rim_zoom = clampf(_rim_zoom * k, 0.72, 1.4)
		return
	zoom = clampf(zoom * k, 0.7, 1.6)


func cars() -> Array:
	var out := []
	if display != null and display.visible:
		out.append(display)
	for c: Car in _parked.values():
		if c.visible:
			out.append(c)
	if drive.garage != null:
		out.append_array(drive.garage.cars())
	for c in grid_cars:
		if c.visible:
			out.append(c)
	return out


## A car that only stands there to be looked at. ShaderWarmup prepares the same one.
static func parked_car(def: CarDefinition, paint: Color) -> Car:
	var c := Car.new()
	c.definition = def
	c.tuning = def.load_tuning()
	c.body_color = paint
	c.contact_shadow = false
	c.process_mode = Node.PROCESS_MODE_DISABLED
	c.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	c.freeze = true
	c.collision_layer = 0
	c.collision_mask = 0
	return c


func _make_car(def: CarDefinition, paint: Color) -> Car:
	var c := parked_car(def, paint)
	add_child(c)
	_settle(c)
	return c


func _settle(c: Car) -> void:
	if c.model() != null:
		c.set_parked_suspension(c.tuning)
		return
	for w in c.wheels:
		w.compression = c.tuning.static_compression(w.front)
		w.pivot.position = w.mount - Vector3(0, c.tuning.rest_length - w.compression, 0)


func _sync_display() -> void:
	if not drive.menu.active:
		# During a drive we must inspect the current car even if the phone
		# has queued a different selection for the next session.
		var player := drive.car
		if display == null or display.definition != player.definition:
			_car_index = CarCatalog.index_of(player.definition.id)
			if display == null:
				display = _make_car(player.definition, player.body_color)
				Graphics.apply_car(display, true)
			else:
				_show_car(player.definition)
		if display.body_color != player.body_color:
			display.set_paint(player.body_color)
		_paint_index = -1
		return
	var menu := drive.menu
	var ci := menu.car_index()
	var pi := menu.paint_index()
	var def := menu.car_def()
	if display == null:
		# On the web the saved car's model may still be on its way (WebContent): one in
		# meanwhile, swapped for it once it's in.
		var shown := DriveScene.present_car(ci)
		if shown != ci:
			ci = shown
			def = CarCatalog.get_car(ci)
			pi = menu.settings().paint_for(ci)
		display = _make_car(def, def.paint(pi))
		display.name = "DisplayCar"
		_car_index = ci
		_paint_index = pi
		Graphics.apply_car(display, true)
		return
	# On the web its model may still be on its way (WebContent): keep the car shown until
	# it's in, behind the busy card.
	if ci != _car_index and WebContent.ready_for(def.model_paths(), def.name_shown()):
		_car_index = ci
		_paint_index = -1
		yaw = 0.0
		spin = 0.0
		zoom = 1.0
		if _parked.has(ci):
			_show_car(def)
			# Upgrade the parked preview in place. The previous selection
			# stays on its grid mark while the detailed model warms.
			if display.definition != def:
				drive.warm_up_change(_load_car.bind(def))
		elif ShaderWarmup.car_warm(def):
			_show_car(def)
		else:
			drive.warm_up_change(_load_car.bind(def))
	if pi != _paint_index and ci == _car_index:
		_paint_index = pi
		display.set_paint(def.paint(pi))


## Loads `def`'s model a file a frame (see PacedLoad), then shows it: its scene is set
## up on one frame and its graphics on the next. The model is kept for the session.
func _load_car(def: CarDefinition) -> void:
	_models[def.id] = await PacedLoad.model(def.model_path())
	# Picked away from while it loaded: what is picked now is shown already.
	if not is_inside_tree() or display == null or drive.menu.car_def() != def:
		return
	await display.set_definition_paced(def)
	if not is_inside_tree() or display == null or drive.menu.car_def() != def:
		return
	_settle(display)
	await get_tree().process_frame
	if is_inside_tree() and display != null:
		Graphics.apply_car(display, true)


func _show_car(def: CarDefinition) -> void:
	var old := CarCatalog.index_of(display.definition.id)
	_parked[old] = display
	display.visible = false
	if _parked.has(_car_index):
		display = _parked[_car_index]
		_parked.erase(_car_index)
	else:
		display = _make_car(def, def.paint(def.default_paint))
	Graphics.apply_car(display, true)


func _place(c: Car, ground: Vector3, forward: Vector3) -> void:
	var basis := Basis.looking_at(forward, Vector3.UP)
	c.global_transform = Transform3D(basis, ground - Vector3(0, c.visual_ground_offset(), 0))


static func track_frame(track: RaceTrack, s: float) -> Array:
	var fr := track.surfaces.frame_at_fi(track.surfaces.fi_at_s(s))
	return [fr[0], fr[2], fr[1]]


static func surface_point(track: RaceTrack, p: Vector3) -> Vector3:
	return Vector3(p.x, track.surface_height(p.x, p.z) + TrackSurfaces.ROAD_LIFT, p.z)


static func grid_view(track: RaceTrack, drift := 0.0) -> Array:
	var length := track.surfaces.s_at[track.points.size()]
	var fr := track_frame(track, length + 2.0)
	var eye: Vector3 = surface_point(track, fr[0]) - fr[2] * (6.5 + drift) + Vector3(0, 2.6, 0)
	var look: Vector3 = surface_point(track, track_frame(track, length - GRID_FIRST - GRID_STEP * 2.0)[0]) + Vector3(0, 0.2, 0)
	return [eye, look]


static func grid_slot(track: RaceTrack, k: int) -> Array:
	var length := track.surfaces.s_at[track.points.size()]
	var c := GRID_FIRST + k * GRID_STEP
	var fr := track_frame(track, length - c + GRID_NOSE)
	var lat := -GRID_SIDE if k % 2 == 0 else GRID_SIDE
	return [surface_point(track, fr[0] + fr[2] * lat), fr[1]]


func _process(delta: float) -> void:
	if not active:
		return
	_t += delta
	_sync_display()
	if display != null:
		display.set_roadster_calipers(drive.menu.settings().roadster_calipers if drive.menu.active else drive.car.roadster_calipers)
		display.set_rims(drive.menu.settings().rims_for(display.definition.id) if drive.menu.active else drive.car.rim_style)
	if display != null and display.visible:
		display.animate_parked(delta)
	if drive.picking_cars():
		_lend_display()
		return
	var screen := "car" if drive.tuning_panel.visible else drive.menu.screen
	var target := camera.global_transform
	var at_cars := screen == "car"
	if not at_cars or drive.tuning_panel.visible or drive.menu.rim_options().is_empty():
		rims_open = false
	if not at_cars:
		lineup = false
		for c: Car in _parked.values():
			c.visible = false
		camera.fov = lerpf(camera.fov, 42.0, 1.0 - exp(-delta * CAMERA_EASE))
	key_light.visible = at_cars and drive.lighting().index != 0
	match screen:
		"car":
			target = _garage(delta)
		"track":
			display.visible = false
			camera.h_offset = lerpf(camera.h_offset, 0.0, 1.0 - exp(-delta * CAMERA_EASE))
			target = _flyover()
		"mode":
			target = _grid()
	if screen != "mode":
		_show_grid(0)
	if _snap:
		_snap = false
		camera.global_transform = target
	else:
		var ease := 12.0 if at_cars and _at_cars else CAMERA_EASE
		camera.global_transform = camera.global_transform.interpolate_with(target, 1.0 - exp(-delta * ease))
	_at_cars = at_cars


## Several players pick their cars (SplitGarage): player 1's is the display car, which it
## places and films. Only that one stays here.
func _lend_display() -> void:
	lineup = false
	rims_open = false
	key_light.visible = false
	_show_grid(0)
	for c: Car in _parked.values():
		c.visible = false
	camera.global_transform = drive.garage.first_view()
	_at_cars = false
	_snap = true


func car_at(index: int) -> Car:
	return display if index == _car_index else _parked.get(index)


func _add_parked(index: int) -> void:
	var def := CarCatalog.get_car(index)
	# The split web build keeps a small model in the core for this slot.
	# Never change the catalogue definition used for driving and tuning.
	if not WebContent.has_all(def.model_paths()):
		if def.model_file == "" or not WebContent.has(def.model_file):
			return
		def = def.duplicate()
		def.detailed_model_path = ""
	var c := _make_car(def, def.paint(drive.menu.settings().paint_for(index)))
	c.set_rims(drive.menu.settings().rims_for(def.id))
	c.set_roadster_calipers(drive.menu.settings().roadster_calipers)
	Graphics.apply_car(c, true)
	c.visible = false
	_parked[index] = c


func _park_row() -> void:
	for slot in CarCatalog.LINEUP.size():
		var index := CarCatalog.LINEUP[slot]
		if drive.tuning_panel.visible and index != _car_index:
			if _parked.has(index):
				_parked[index].visible = false
			continue
		if not CarCatalog.available(index):
			continue
		var c := car_at(index)
		if c == null:
			_add_parked(index)
			c = car_at(index)
			if c == null:
				continue
		var fr := grid_slot(drive.track, slot)
		c.visible = true
		var angle := yaw if c == display else 0.0
		_place(c, fr[0], fr[1].rotated(Vector3.UP, angle))


## Use the garage's existing orbit blend to approach the right rear wheel
## from outside the car. Keep the hub in frame when dragging around it.
func _rim_view(delta: float) -> void:
	var t := display.tuning
	var aim := Vector3(t.track_rear * 0.5 + t.wheel_width_rear * 0.5, t.wheel_radius_rear, t.wheelbase * 0.5)
	var distance := 2.04
	var fov := 32.0
	if brakes_visible():
		aim.x = t.track_rear * 0.5
		distance = 1.21
	elif not rim_detail:
		aim = GarageInspection.CENTER
		distance = 7.05
		if display.definition.id == "gt3rs":
			# The Porsche's grid slot is near the catch fence. Widen the
			# lens to frame the wing while keeping the orbit inside it.
			distance = 5.25
			fov = 57.5
	var eye := Vector2(aim.x, aim.z) + Vector2.from_angle(_rim_angle) * distance
	var orbit := Vector3(PI * 0.5 + eye.angle(), eye.length(), 0.59 if rim_detail else 1.21)
	var k := 1.0 - exp(-delta * 12.0)
	inspection.orbit.x = lerp_angle(inspection.orbit.x, orbit.x, k)
	inspection.orbit.y = lerpf(inspection.orbit.y, orbit.y, k)
	inspection.orbit.z = lerpf(inspection.orbit.z, orbit.z, k)
	inspection.aim = inspection.aim.lerp(aim, k)
	inspection.fov = lerpf(inspection.fov, fov * _rim_zoom, k)


func _garage(delta: float) -> Transform3D:
	var tuning := drive.tuning_panel.visible
	if tuning or lineup or rims_open:
		yaw = 0.0
		spin = 0.0
		zoom = 1.0
	else:
		spin *= exp(-delta * SPIN_DECAY * (3.0 if hold_spin else 1.0))
		yaw = wrapf(yaw + spin * delta, -PI, PI)
	_park_row()
	var slot := float(CarCatalog.LINEUP.find(_car_index))
	var wide := 1.0 if lineup and not tuning else 0.0
	var rear := 1.0 if tuning or rims_open else 0.0
	if _snap or not _at_cars:
		_pan = slot
		_wide = wide
		_rear = rear
	var k := 1.0 - exp(-delta * 8.0)
	_pan = lerpf(_pan, slot, k)
	_wide = lerpf(_wide, wide, k)
	_rear = lerpf(_rear, rear, k)
	var pull := minf(absf(_pan - slot), 1.0) * (1.0 - _wide)
	# Follow the same alternating grid boxes as the starting field. Pull back
	# over the centre line for the overview, without crossing the catch fence.
	var middle := (CarCatalog.LINEUP.size() - 1) * 0.5
	var station := GRID_NOSE - GRID_FIRST - lerpf(_pan, middle, _wide) * GRID_STEP
	var fr := track_frame(drive.track, station)
	var lateral := -cos(_pan * PI) * GRID_SIDE * (1.0 - _wide)
	var ground := surface_point(drive.track, fr[0] + fr[2] * lateral)
	var fwd: Vector3 = fr[1]
	var side: Vector3 = fr[2]
	key_light.global_transform = Transform3D(Basis.looking_at(Vector3.DOWN, fwd), ground + Vector3.UP * 9.0 - side * 2.0)
	if tuning:
		inspection.step(drive.tuning_panel, display, delta)
	elif rims_open:
		_rim_view(delta)
		if rim_detail:
			# Rake the garage light across the bevels, even on the shaded side.
			var hub := display.wheels[3].spinner.global_position
			key_light.visible = true
			key_light.look_at_from_position(hub + side * 2.3 + Vector3.UP * 1.5 - fwd * 1.4, hub)
	# Blend in polar coordinates so even a change between opposite ends of
	# the car travels around the body instead of cutting through it.
	# At pole look down the straight to keep both following cars in view.
	# Cross to the other side in Lineup so pole is on the left.
	var pole := 1.0 - smoothstep(0.0, 1.0, _pan)
	var close_angle := lerpf(0.715, 0.21, pole) + 0.37 * pull
	var angle := lerp_angle(lerpf(close_angle, -PI * 0.5, _wide), inspection.orbit.x, _rear)
	var close_dist := 7.45 + 0.55 * pole + 1.6 * pull
	var dist := lerpf(lerpf(close_dist, 12.45, _wide) * zoom, inspection.orbit.y, _rear)
	var elev := lerpf(1.52 + 10.0 * _wide + 1.55 * pull, inspection.orbit.z, _rear)
	var eye := ground + (fwd * cos(angle) + side * sin(angle)) * dist + Vector3.UP * elev
	var detail := side * inspection.aim.x + Vector3.UP * inspection.aim.y - fwd * inspection.aim.z
	var aim := ground + (Vector3.UP * (1.15 - 0.57 * _wide)).lerp(detail, _rear)
	var view := get_viewport().get_visible_rect().size
	var aspect := view.x / maxf(view.y, 1.0)
	var fit := minf(aspect, 16.0 / 9.0)
	var fov := lerpf(36.5 + 15.0 * _wide + 4.3 * pull, inspection.fov, _rear)
	# Keep the same horizontal space for the car and the menu on squarer screens.
	var half := tan(deg_to_rad(fov * 0.5)) * (16.0 / 9.0) / fit
	camera.fov = rad_to_deg(atan(half)) * 2.0
	var shift := 0.137 * (1.0 - _wide) + 0.043 * _rear - 0.03 * pull
	camera.h_offset = -shift * eye.distance_to(aim) * half * 2.0 * fit
	return Transform3D(Basis.looking_at(aim - eye, Vector3.UP), eye)


func _flyover() -> Transform3D:
	if drive.menu.track_id() == "playground":
		var a := _t * FLY_SPEED * 2.0 + 0.8
		var eye := Playground.CENTER + Vector3(cos(a) * 150.0, 70.0, sin(a) * 150.0)
		var look := Playground.CENTER + Vector3(0, 6.0, 20.0)
		return Transform3D(Basis.looking_at(look - eye, Vector3.UP), eye)
	var c2 := drive.track.bounds.get_center()
	var centre := Vector3(c2.x, drive.track.surface_height(c2.x, c2.y), c2.y)
	var a := _t * FLY_SPEED + 2.2
	var eye := centre + Vector3(cos(a) * FLY_RADIUS, FLY_HEIGHT, sin(a) * FLY_RADIUS)
	return Transform3D(Basis.looking_at(centre - eye, Vector3.UP), eye)


func _grid() -> Transform3D:
	display.visible = true
	camera.h_offset = lerpf(camera.h_offset, -1.2, 1.0 - exp(-get_process_delta_time() * CAMERA_EASE))
	if drive.menu.track_id() == "playground":
		return _playground_start()
	var slots := 1 + (int(drive.menu.settings().opponents) if drive.menu.mode() == "race" else 0)
	var pole := grid_slot(drive.track, 0)
	_place(display, pole[0], pole[1])
	_show_grid(slots - 1)
	# The other players stand next to player 1, as in the race.
	var others: int = drive.garage.line_up() if drive.garage != null else 0
	for k in mini(slots - 1, grid_cars.size()):
		var slot := grid_slot(drive.track, k + 1 + others)
		_place(grid_cars[k], slot[0], slot[1])
	var view := grid_view(drive.track, sin(_t * 0.15) * 0.8)
	return Transform3D(Basis.looking_at(view[1] - view[0], Vector3.UP), view[0])


# The car on the playground's run-up, seen from behind and to the side with
# the ramp ahead of it.
func _playground_start() -> Transform3D:
	_show_grid(0)
	var start := Playground.runway_start() if drive.menu.mode() == "topspeed" else Playground.spawn_transform()
	var ground := Vector3(start.origin.x, 0.0, start.origin.z)
	_place(display, ground, -start.basis.z)
	var eye := ground + start.basis.z * 9.0 + start.basis.x * (5.0 + sin(_t * 0.15) * 0.8) + Vector3(0, 2.4, 0)
	var look := ground - start.basis.z * 40.0 + Vector3(0, 6.0, 0)
	return Transform3D(Basis.looking_at(look - eye, Vector3.UP), eye)


# A definition swap also reloads the saved tune and builds the parked car's
# lamps and graphics. Only reuse them if those inputs still match.
func _grid_setup_for(def: CarDefinition) -> Array:
	var path := SavePath.read(def.tuning_path())
	# Two saves of the small tuning file can share a timestamp.
	var saved := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	return [drive.lighting().index, Graphics.tier_index(), saved]


func _show_grid(count: int) -> void:
	# The display car's: the menu's choice can be waiting on its warm-up.
	var def := display.definition if display != null else drive.menu.car_def()
	var paint := drive.menu.paint_index()
	var adding := grid_cars.size() < count
	if count > 0 and (def != _grid_def or paint != _grid_paint):
		var setup := _grid_setup_for(def)
		var rebuild := def != _grid_def or setup != _grid_setup
		_grid_def = def
		_grid_paint = paint
		_grid_setup = setup
		for k in grid_cars.size():
			var c := grid_cars[k]
			if rebuild:
				c.set_definition(def)
				_settle(c)
			c.set_paint(def.paint(paint + 1 + k))
			if rebuild:
				Graphics.apply_car(c, false)
	elif adding and _grid_setup != _grid_setup_for(def):
		# Slots added under different settings need a full refresh on the next paint.
		_grid_setup.clear()
	if adding:
		var k := grid_cars.size()
		var c := _make_car(def, def.paint(paint + 1 + k))
		c.name = "GridCar%d" % k
		Graphics.apply_car(c, false)
		grid_cars.append(c)
	for k in grid_cars.size():
		grid_cars[k].visible = k < count
