class_name GarageSetup
extends RefCounted

## A view of the live schema. Field names, not positions or phone categories,
## connect the car's parts to the same rows used by the slider and keyboard.
const REAR := ["rear_steer_low", "rear_steer_high", "torque_vectoring", "rear_grip_scale"]
const SECTIONS := ["Aero", "Rear wheels", "Steering", "Tyres & brakes", "Suspension & body", "Powertrain", "Phone & assists", "Feedback", "Race", "Difficulty"]
const FEEDBACK := {"Haptics": "Haptics", "Sound": "Mix", "Engine sound": "Engine", "Electric sound": "EV"}

var room: Showroom
var groups := {}
var _held := false
var _start := Vector2.ZERO
var _last := Vector2.ZERO
var _moved := false


func _init(showroom: Showroom, schema: TuningSchema) -> void:
	room = showroom
	for section: String in SECTIONS:
		groups[section] = []
	for i in schema.rows.size():
		var name := schema.category(i)
		if schema.field(i) in REAR:
			name = "Rear wheels"
		elif name == "Controls":
			name = "Steering" if schema.group(i) == "Steering" else "Phone & assists"
		elif name == "Engine & drivetrain":
			name = "Powertrain"
		if not groups.has(name):
			groups[name] = []
		if schema.field(i) == "downforce_rear":
			groups[name].push_front(i)
		else:
			groups[name].append(i)
	for section: String in groups.keys():
		if groups[section].is_empty():
			groups.erase(section)


func section_of(row: int) -> int:
	var keys := groups.keys()
	for i in keys.size():
		if row in groups[keys[i]]:
			return i
	return -1


## Wait for release before picking. A drag starting on a pin is still an
## orbit, and a drag ending on the slider must never change its value.
func pointer(panel: TuningPanel, event: InputEvent) -> bool:
	var area := Rect2(panel.size.x * 0.34, 96, panel.size.x * 0.66, panel.size.y - 290)
	var b := event as InputEventMouseButton
	var m := event as InputEventMouseMotion
	if b != null:
		if b.button_index == MOUSE_BUTTON_LEFT and not b.pressed and _held:
			_held = false
			if not b.canceled and not _moved and _start.distance_to(b.position) < panel.TAP_SLOP:
				if not panel.click_at(_start):
					_pick_mesh(panel, _start + panel.position)
			return true
		if not b.pressed or not area.has_point(b.position):
			return false
		if b.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			room.inspection.zoom(pow(0.89 if b.button_index == MOUSE_BUTTON_WHEEL_UP else 1.12, maxf(1.0, b.factor)))
			return true
		if b.button_index == MOUSE_BUTTON_LEFT:
			_start = b.position
			_last = _start
			_held = true
			_moved = false
			return true
	if m != null and _held:
		panel.hover = m.position
		_moved = _moved or _start.distance_to(m.position) >= panel.TAP_SLOP
		if _moved:
			room.inspection.drag(m.position - _last)
			_last = m.position
		return true
	if event is InputEventMagnifyGesture and area.has_point(event.position):
		room.inspection.zoom(1.0 / maxf(0.01, event.factor))
		return true
	if event is InputEventPanGesture and area.has_point(event.position):
		room.inspection.zoom(exp(event.delta.y * 0.03))
		return true
	return false


func _pick_mesh(panel: TuningPanel, at: Vector2) -> void:
	var car := room.display
	var picker := CarPicker.for_car(car)
	if picker == null:
		return
	var hit := picker.pick_hit(room.camera, at)
	if hit.is_empty():
		return
	var mesh: Node3D = hit.mesh
	match hit.control:
		"flap", "bargeboards":
			panel.select_field("downforce_front")
		"wing":
			panel.select_field("downforce_rear")
		"aero":
			var local := car.to_local(mesh.to_global(hit.local))
			panel.select_field("downforce_front" if local.z < 0 else "downforce_rear")
		"fans":
			panel.select_field("fan_downforce")
		_:
			for wheel in car.wheels:
				if wheel.pivot.is_ancestor_of(mesh):
					panel.select_field("max_steer_deg" if wheel.front else "rear_steer_low")
					return


func parts(panel: TuningPanel) -> void:
	var car := room.display
	var cam := room.camera
	var view := room.inspection
	var size := panel.size
	var right := size.x - panel.MARGIN
	var x := size.x * 0.34 + 16.0
	var title := "Drag to orbit"
	if view.group != "":
		var kind: String = {"wing": "Wing", "flap": "Front flap", "fans": "Fan", "aero": "Linked aero"}[view.group]
		title = ("Front aero cutaway" if view.cutaway() else kind + " preview") + "   /   Drag to orbit"
		panel.button(Rect2(right - 423, 99, 130, 50), "Replay", view.replay, false, true, "replay")
	Graphite.over_scene(panel, Vector2(x, 132), title, Graphite.title(700), 20, panel.a(panel.TEXT))
	var focus := view.whole and view.can_focus()
	var action := view.focus.bind(panel) if focus else view.overview
	var label := "Focus" if focus else ("Reset view" if view.whole else "Whole car")
	panel.button(Rect2(right - 282, 99, 148, 50), label, action, false, true, "view")
	panel.button(Rect2(right - 124, 99, 57, 50), "−", view.zoom.bind(1.16), false, true, "zoom_out")
	panel.button(Rect2(right - 57, 99, 57, 50), "+", view.zoom.bind(0.86), false, true, "zoom_in")
	if car == null or car.definition != panel.schema.car.definition or cam.is_position_behind(car.global_position):
		return
	# Keep the actual mechanism clear in a close-up. Visible meshes remain
	# pickable there, including the front ducts and the Roadster's fans.
	if not view.whole and (view.orbit.y < 5.7 or view.fov < 31.5):
		return
	var t := car.tuning
	var eye := car.to_local(cam.get_camera_transform().origin)
	var left := eye.x < 0
	var far_x := 0.88 if left else 0.44
	var near_x := 1.32 - far_x
	var high := maxf(184.0 / size.y, 0.21)
	var low := minf(0.69, 1.0 - 242.0 / size.y)
	var gt3 := car.definition.id == "gt3rs"
	var roadster := car.definition.id == "roadster"
	if eye.z > -1.0:
		var rear := Vector3(0, t.body_center_y + t.body_height * (0.42 if gt3 else 0.12), t.body_length * 0.44)
		var wing := car.find_child("wing_flap" if gt3 else "wing_main", true, false) as MeshInstance3D
		var pos := wing.global_transform * wing.get_aabb().get_center() if wing != null else car.to_global(rear)
		_pin(panel, pos, "Rear wing" if wing != null else "Rear aero", "downforce_rear", Vector2(far_x, high + 0.035), 0.13)
	if eye.z < 1.0:
		var front := Vector3(0, 0.27 if roadster else -0.2, -t.body_length * (0.395 if roadster else 0.47))
		_pin(panel, car.to_global(front), "Front aero", "downforce_front", Vector2(near_x, high + 0.035), 0.104)
	_pin(panel, car.to_global(Vector3(0, t.body_center_y + t.body_height * 0.42, 0)), "Suspension", "spring_front", Vector2(0.66, high), 0.09)
	if absf(eye.x) < 1.35:
		return
	if eye.z < -1.0:
		near_x = lerpf(near_x, 0.66, 0.48)
	for w in car.wheels:
		if w.left != left:
			continue
		if not w.front:
			_pin(panel, w.pivot.global_position, "Rear wheels", "rear_steer_low", Vector2(far_x, low), 0.094)
		elif panel._category_name() == "Tyres & brakes":
			_pin(panel, w.pivot.global_position, "Tyres & brakes", "tire_grip", Vector2(near_x, low), 0.084)
		else:
			_pin(panel, w.pivot.global_position, "Steering", "max_steer_deg", Vector2(near_x, low), 0.084)


func _pin(panel: TuningPanel, world: Vector3, title: String, field: String, fraction: Vector2, width: float) -> void:
	var i := panel.schema.find_row(field)
	if i < 0:
		return
	var p := room.camera.unproject_position(world) - panel.position
	var size := panel.size
	var bounds := Rect2(size.x * 0.34 + 6, 152, size.x * 0.66 - 12, size.y - 356)
	if not bounds.has_point(p):
		return
	var label := fraction * size
	var fs := clampi(roundi(size.x * 0.016), 20, 28)
	var box := Vector2(panel.heading_width(title, roundi(fs * 0.89)) + 34.0, 48.0)
	var r := Rect2(label - box * 0.5, box)
	var area := Vector2(size.x * width, minf(size.y * 0.14, 136.0))
	var pick := panel.select_field.bind(field)
	var on := i == panel.selected_row() or (field in REAR and panel._category_name() == "Rear wheels")
	var over := panel.hit(bounds.intersection(Rect2(p - area * 0.5, area)), pick, "part:" + field)
	if panel.hit(r, pick, "label:" + field):
		over = true
	var col := panel.TEXT if on or over else Color.WHITE
	var radius := 21.0 if on or over else 15.0
	panel.draw_line(label, p, panel.a(Graphite.BLACK, 0.6), 5, true)
	panel.draw_line(label, p, panel.a(col), 2.5, true)
	panel.draw_circle(p, radius, panel.a(Graphite.BLACK), true, -1, true)
	panel.draw_arc(p, radius - 2, 0, TAU, 40, panel.a(col), 4, true)
	panel.draw_circle(p, radius * 0.3, panel.a(col), true, -1, true)
	panel.stamp(r, title, fs, col if on or over else Graphite.BLACK, Graphite.BLACK if on or over else col)
