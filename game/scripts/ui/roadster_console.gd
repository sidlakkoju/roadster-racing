class_name RoadsterConsole
extends "res://scripts/car/roadster_display.gd"

## The same dashboard enlarged for pointer input. Keep the driving view and
## touch pedals intact, just as when opening the tuning inspector.
const Studio := preload("res://scripts/car/roadster_preview.gd")
const DOCK := ["Home", "Vehicle", "Listen", "Navigate", "Track"]
const VIEWS := ["Dynamics", "Lights", "Display", "Powertrain"]
const ANGLES := {"wing": 2.54, "trunk": 2.29, "flap": 0.5, "headlights": 0.6,
	"door_l": 1.38, "door_r": -1.38, "bargeboards": 1.38, "fans": 2.95}
const PREVIEW := Rect2(0, 36, 1024, 480)

var page := "Home"
var selected := ""
var hits := {}
var studio: Studio
var _resume := false
var _docked := false
var _pointer := -1
var _start := Vector2.ZERO
var _previous := Vector2.ZERO
var _pressed := ""
var _dragging := false
var _hover := ""
var _floor := PackedVector2Array()
var _model_rect := PREVIEW
var _fade := 1.0
var _custom := {}
var _editing_custom := false
## A controller is choosing, so a new page starts with something under its arrows.
var _guided := false
var _source: CarModel


func open(scene: DriveScene, initial: String) -> void:
	name = "RoadsterDisplay"
	drive = scene
	car = scene.car
	_source = car.model()
	if drive.roadster_radio == null:
		drive.roadster_radio = RoadsterRadio.new()
		drive.add_child(drive.roadster_radio)
	map_center = MAP_CENTER
	map_size = MAP_SIZE
	page = initial
	_resume = not drive.time.paused
	if car.model()._instruments != null:
		var panel := car.model()._instruments.get_child(0)
		acceleration = panel.acceleration
		if is_instance_valid(panel.docked):
			panel.docked.queue_free()
	drive.time.pause()
	drive.car_controls.open_id = ""


func _ready() -> void:
	super()
	set_physics_process(false)
	for row in 21:
		var k := row / 20.0
		var gap := lerpf(10, 47, k)
		for i in range(-floori(510 / gap), floori(510 / gap) + 1):
			var p := Vector2(512 + gap * i, 242 + k * (74 + 210 * k))
			_floor.append(p)
			_floor.append(p + Vector2(1.6, 0))
	_layout()
	_page(page)


func close(resume := true) -> void:
	drive.roadster_console = null
	if resume and _resume:
		drive.time.resume()
	set_process_input(false)
	var vp := car.model()._instruments if car.model() != null else null
	if resume and page != "Track" and vp != null and absf(car.speed) < 1.0:
		# Leave the selected page on the actual centre glass at rest.
		# The live track dashboard takes over again when pulling away.
		_docked = true
		_hover = ""
		_pointer = -1
		transform = Transform2D.IDENTITY
		vp.get_child(0).docked = self
		reparent(vp, false)
		queue_redraw()
	else:
		hide()
		queue_free()


func _layout() -> void:
	var safe := get_viewport_rect() if drive.touch == null else drive.touch.safe_rect()
	scale = Vector2.ONE * minf(safe.size.x / SIZE.x, safe.size.y / SIZE.y)
	position = safe.get_center() - Vector2(SIZE) * scale * 0.5


func _page(next: String) -> void:
	page = next
	selected = ""
	hits.clear()
	_hover = ""
	_fade = 0.0
	if _show_model():
		if studio == null:
			studio = Studio.new()
			add_child(studio)
			studio.build(car)
		studio.target_yaw = {"Lights": 0.6, "Powertrain": 1.56, "Dynamics": 2.17}.get(page, 1.12)
		studio.target_pitch = 0.15
	if studio != null:
		studio.render_target_update_mode = SubViewport.UPDATE_ONCE if _show_model() else SubViewport.UPDATE_DISABLED
	queue_redraw()


func _show_model() -> bool:
	return page == "Home" or page in VIEWS


func _process(delta: float) -> void:
	if is_queued_for_deletion():
		return
	if not is_instance_valid(_source) or car.model() != _source:
		if not _docked:
			close(false)
		else:
			queue_free()
		return
	if _docked:
		if absf(car.speed) >= 1.0:
			queue_free()
			return
		elapsed += delta
		if elapsed < REFRESH:
			return
		delta = elapsed
		elapsed = 0
	elif not drive.time.paused or not drive.can_open_roadster():
		close(false)
		return
	if not _docked:
		_layout()
		car.animate_parked(delta, true)
	_fade = minf(1.0, _fade + delta * 7)
	if _show_model():
		studio.update_view(car, delta, page in ["Powertrain", "Dynamics"])
		var target := PREVIEW
		if page in ["Lights", "Dynamics", "Display"]:
			target = Rect2(352, 132, 690, 323)
		elif selected != "":
			target = Rect2(-48, 88, 880, 412)
		var k := 1.0 - exp(-delta * 11)
		_model_rect = Rect2(_model_rect.position.lerp(target.position, k), _model_rect.size.lerp(target.size, k))
	queue_redraw()


func _hit_at(p: Vector2) -> String:
	var nearest := ""
	var dist := INF
	for id: String in hits:
		var r: Rect2 = hits[id]
		if r.has_point(p):
			var d := r.get_center().distance_squared_to(p)
			if d < dist:
				nearest = id
				dist = d
	return nearest


func _input(event: InputEvent) -> void:
	get_viewport().set_input_as_handled()
	if event is InputEventKey:
		if event.pressed and not event.echo and event.physical_keycode in [KEY_ESCAPE, KEY_I, KEY_P]:
			close()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if drive.touch == null or not Input.emulate_touch_from_mouse and event.device != InputEvent.DEVICE_ID_EMULATION:
			_press(0, to_local(event.position), event.pressed, event.canceled)
	elif event is InputEventScreenTouch:
		_press(event.index + 1, to_local(event.position), event.pressed, event.canceled)
	elif event is InputEventMouseMotion:
		_move(0, to_local(event.position))
	elif event is InputEventScreenDrag:
		_move(event.index + 1, to_local(event.position))


## Step to the nearest control in a direction, from a controller without a pointer.
func navigate(action: String) -> void:
	_guided = true
	if action == "back":
		close()
		return
	if action == "select":
		if hits.has(_hover):
			activate(_hover)
		return
	var directions := {"up": Vector2.UP, "down": Vector2.DOWN, "left": Vector2.LEFT, "right": Vector2.RIGHT}
	if not directions.has(action) or hits.is_empty():
		return
	if not hits.has(_hover):
		_start_focus()
		return
	var way: Vector2 = directions[action]
	var from := (hits[_hover] as Rect2).get_center()
	var best := INF
	for id: String in hits:
		var to := (hits[id] as Rect2).get_center() - from
		var ahead := to.dot(way)
		if ahead < 1.0:
			continue
		var cost := ahead + 2.5 * absf(to.dot(way.orthogonal()))
		if cost < best:
			best = cost
			_hover = id


## Show the arrows' place without waiting for the first press.
func guide() -> void:
	_guided = true


func _start_focus() -> void:
	_hover = "page/" + page if hits.has("page/" + page) else String(hits.keys()[0])


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		_pointer = -1
		_pressed = ""
		_hover = ""
		_resume = false


func _press(index: int, p: Vector2, down: bool, canceled: bool) -> void:
	if down and _pointer < 0:
		_pointer = index
		_start = p
		_previous = p
		_pressed = _hit_at(p)
		_dragging = false
	elif not down and _pointer == index:
		_pointer = -1
		var id := _hit_at(p)
		if not canceled and not _dragging and _start.distance_to(p) < 14 and id == _pressed:
			if id != "":
				if drive.touch != null:
					HapticsLink.tap()
				activate(id)
			elif page == "Home":
				selected = ""
		_pressed = ""


func _move(index: int, p: Vector2) -> void:
	if index == 0:
		_guided = false
		_hover = _hit_at(p)
	if _pointer != index or not _show_model():
		return
	if _pressed != "" and not _pressed.begins_with("pin/"):
		return
	if _dragging or p.distance_to(_start) > 6:
		_dragging = true
		selected = ""
		studio.drag(p - _previous)
		_previous = p


func activate(id: String) -> void:
	var args := id.split("/")
	var act := car.model().actuators
	match args[0]:
		"close":
			close()
		"page":
			_page(args[1])
		"pin":
			selected = args[1] if selected != args[1] else ""
			if selected != "":
				studio.target_yaw = ANGLES[selected]
				studio.target_pitch = 0.26
		"rotate":
			studio.target_yaw += float(args[1]) * PI * 0.5
			selected = ""
		"set":
			CarControls.apply_control(act, args[1], args[2])
		"preset":
			_editing_custom = args[1] == "Custom"
			if _preset() == "Custom":
				for key in SURFACES:
					_custom[key] = act.get_control(key)
			if args[1] == "Custom":
				for key in _custom:
					CarControls.apply_control(act, key, _custom[key])
				if page == "Dynamics":
					_page("Setup")
			else:
				for i in SURFACES.size():
					CarControls.apply_control(act, SURFACES[i], PRESETS[args[1]][i])
		"tune":
			drive.schema.nudge(drive.schema.find_row(args[1]), float(args[2]))
		"aero":
			_shift_load(int(args[1]))
		"units":
			drive.menu.set_value("units", args[1])
		"line":
			drive.toggle_racing_line()
		"hud":
			drive.hud.show_details = not drive.hud.show_details
		"radio":
			_radio_action(args)
	queue_redraw()


func _shift_load(direction: int) -> void:
	# Move load between axles without changing the total, including at limits.
	var schema := drive.schema
	var f := schema.find_row("downforce_front")
	var r := schema.find_row("downforce_rear")
	var step := clampf(direction * schema.step(f),
		maxf(-schema.value(f), schema.value(r) - schema.max_value(r)),
		minf(schema.value(r), schema.max_value(f) - schema.value(f)))
	schema.set_value(f, schema.value(f) + step)
	schema.set_value(r, schema.value(r) - step)


func _button(r: Rect2, label: String, id: String, active := false, px := 18, flat := false) -> void:
	hits[id] = r
	if not flat:
		_panel(r, active)
	if _hover == id or _pointer >= 0 and _pressed == id:
		draw_rect(r, Color(1, 0.08, 0.04, 0.14))
		draw_rect(r, RED, false, 3.0 if _guided else 1.2)
	_text(r.get_center().x, r.get_center().y + px * 0.34, label, px, RED if active or flat else MID, 0.5)


func _draw() -> void:
	if not visible or not is_instance_valid(car) or car.model() == null:
		return
	if _guided and not _docked and _hover == "" and not hits.is_empty():
		_start_focus()
	hits.clear()
	draw_rect(Rect2(-position / scale, get_viewport_rect().size / scale), Color.BLACK)
	_timing()
	_status(not _docked, page)
	if not _docked:
		_button(Rect2(909, 4, 103, 44), "Close  ×", "close", false, 18, true)
	match page:
		"Track":
			_dashboard()
			hits["page/Navigate"] = Rect2(402, 56, 404, 270)
			hits["page/Dynamics"] = Rect2(814, 56, 202, 202)
		"Setup":
			_setup()
		"Navigate":
			_navigation()
		"Listen":
			_listen()
		_:
			_vehicle()
	if page in ["Track", "Setup"]:
		_track_footer(page == "Setup")
		hits["page/Track" if page == "Setup" else "page/Setup"] = Rect2(0, 560, 202, 80)
		hits["page/Home"] = Rect2(810, 560, 214, 80)
	else:
		_dock()
	if _fade < 1.0:
		draw_rect(Rect2(0, 50, 1024, 518), Color(0, 0, 0, 0.8 * (1.0 - _fade)))


func _dock() -> void:
	draw_line(Vector2(8, 576), Vector2(1016, 576), LINE)
	for i in DOCK.size():
		var title: String = DOCK[i]
		var on := title == page or title == "Vehicle" and page in VIEWS
		var r := Rect2(107 + i * 162, 579, 162, 58)
		_button(r, "Track Mode" if title == "Track" else title, "page/" + ("Dynamics" if title == "Vehicle" else title), on, 20, true)
		if on:
			draw_rect(Rect2(r.position.x + 18, 575, r.size.x - 36, 3), RED)
	_button(Rect2(8, 580, 92, 56), SpeedUnits.label(), "units/" + (SpeedUnits.MPH if SpeedUnits.metric else SpeedUnits.KMH) + "/dock", false, 18, true)
	_button(Rect2(922, 580, 90, 56), "Setup", "page/Setup", false, 17, true)


func _vehicle() -> void:
	draw_multiline(_floor, Color("64302b"), 1.2)
	draw_texture_rect(studio.get_texture(), _model_rect, false)
	studio.lighting(self, _model_rect)
	if page == "Home":
		_home()
		_player()
		return
	if page == "Dynamics":
		for i in 4:
			var preset: String = ["Auto", "Low Drag", "High Downforce", "Custom"][i]
			_button(Rect2(30, 94 + 76 * i, 241, 64), preset, "preset/" + preset, _selected_preset() == preset, 21)
		_button(Rect2(30, 423, 241, 62), "Track setup   ›", "page/Setup/vehicle")
	elif page == "Lights":
		_text(36, 132, "Exterior lights", 27, RED)
		for i in 3:
			var mode: String = ["off", "on", "auto"][i]
			_button(Rect2(36, 166 + 78 * i, 235, 64), CarControls.OPTION_NAMES[mode], "set/headlights/" + mode, car.model().actuators.get_control("headlights") == mode, 21)
	elif page == "Display":
		_text(36, 147, "Speed units", 21)
		for i in 2:
			_button(Rect2(36 + 134 * i, 166, 124, 62), SpeedUnits.NAMES[i], "units/" + SpeedUnits.IDS[i], SpeedUnits.metric == (i == 1))
		_button(Rect2(36, 253, 258, 62), "Racing line", "line", drive.line_view.visible)
		_button(Rect2(36, 331, 258, 62), "Detailed HUD", "hud", drive.hud.show_details)
	else:
		_text(512, 94, "Battery pack   ·   Drive unit   ·   Rocket", 18, RED, 0.5)
		_text(512, 474, "%d rpm      /      %d Nm peak" % [roundi(car.engine_rpm), roundi(car.tuning.peak_torque)], 21, RED, 0.5)
	for i in VIEWS.size():
		_button(Rect2(168 + i * 172, 510, 164, 52), VIEWS[i], "page/" + VIEWS[i] + "/tab", page == VIEWS[i])


func _home() -> void:
	_button(Rect2(10, 106, 56, 64), "↑", "rotate/1", false, 28)
	_car_icon(Vector2(38, 242), 0.75)
	_button(Rect2(10, 315, 56, 64), "↓", "rotate/-1", false, 28)
	var pins := studio.pins(_model_rect)
	for id: String in pins:
		var p: Vector2 = pins[id]
		var hot := selected == id or _hover == "pin/" + id
		hits["pin/" + id] = Rect2(p - Vector2(23, 23), Vector2(46, 46))
		draw_set_transform(p, PI / 4)
		draw_rect(Rect2(-9, -9, 18, 18), Color("090303c6"))
		draw_rect(Rect2(-9, -9, 18, 18), RED if hot else LOW, false, 1.5)
		draw_rect(Rect2(-4, -4, 8, 8), RED)
		draw_set_transform(Vector2.ZERO)
	if not pins.has(selected):
		if not _docked:
			_text(512, 480, "Drag to rotate   ·   Select a diamond", 16, MID, 0.5)
		return
	var opts: Array = CarActuators.CONTROLS[selected].options
	var top := 255.0 - (opts.size() + 1) * 28
	draw_line(pins[selected], Vector2(783, top + 25), RED, 1, true)
	draw_rect(Rect2(783, top, 220, 50), RED)
	_text(795, top + 33, CarControls.NAMES[selected], 20, Color.BLACK)
	for i in opts.size():
		var option: String = opts[i]
		_button(Rect2(783, top + (i + 1) * 56, 220, 50), CarControls.OPTION_NAMES[option],
			"set/" + selected + "/" + option, car.model().actuators.get_control(selected) == option)


func _selected_preset() -> String:
	return "Custom" if _editing_custom else _preset()


func _setup() -> void:
	var act := car.model().actuators
	for i in 4:
		var preset: String = ["Auto", "Low Drag", "High Downforce", "Custom"][i]
		var on := preset == _selected_preset()
		var r := Rect2(46 + i * 235, 66, 226, 106)
		_button(r, "", "preset/" + preset, on)
		_text(r.position.x + 14, 94, "ACTIVE" if on else "SELECT", 13, RED if on else MID)
		_text(r.position.x + 14, 151, preset, 24, RED)
	for i in SURFACES.size():
		var key: String = SURFACES[i]
		var y := 186 + i * 71
		_panel(Rect2(46, y, 492, 64))
		_text(58, y + 38, ["Rear wing", "Hood vent", "Bargeboards", "Fans"][i], 17)
		var opts: Array = CarActuators.CONTROLS[key].options
		var width := 368.0 / opts.size()
		for j in opts.size():
			var value: String = opts[j]
			var label: String = CarControls.OPTION_NAMES[value]
			if key == "wing":
				label = ["Auto", "Stow", "High", "Low", "Brake"][j]
			_button(Rect2(164 + j * width, y + 7, width - 4, 50), label, "set/" + key + "/" + value, act.get_control(key) == value, 16)
	var t := car.tuning
	var total := t.downforce_front + t.downforce_rear
	_adjust(186, "Aero balance", t.downforce_front / total if total > 0 else -1, "aero/")
	_adjust(328, "Brake balance", t.brake_bias_front, "tune/brake_bias_front/")
	for i in 2:
		var key: String = ["abs_enabled", "tc_enabled"][i]
		var on := float(t.get(key)) > 0.5
		var title: String = ["ABS", "Traction control"][i]
		_button(Rect2(548 + i * 218, 477, 208, 66), title + ("    On" if on else "    Off"), "tune/" + key + "/1", on)
	_button(Rect2(46, 477, 238, 66), "Exterior lights", "page/Lights")
	_button(Rect2(294, 477, 244, 66), "Vehicle", "page/Dynamics")


func _adjust(y: int, title: String, front: float, key: String) -> void:
	_panel(Rect2(548, y, 426, 135))
	_text(562, y + 28, title)
	if front < 0:
		_text(761, y + 85, "No aero load", 22, RED, 0.5)
		return
	_text(958, y + 28, "Front  /  Rear", 15, MID, 1)
	_button(Rect2(560, y + 45, 67, 72), "−", key + "-1", false, 30)
	_button(Rect2(895, y + 45, 67, 72), "+", key + "1", false, 30)
	var pct := roundi(front * 100)
	_text(761, y + 92, "%d  /  %d" % [pct, 100 - pct], 42, RED, 0.5)
	draw_rect(Rect2(657, y + 109, 208, 4), LINE)
	draw_rect(Rect2(657, y + 109, 208 * front, 4), RED)


func _navigation() -> void:
	var xf := Transform2D(0, Vector2.ONE * 1.62, 0, Vector2(512, 285) - MAP_CENTER * 1.62)
	draw_set_transform_matrix(xf)
	_map(xf)
	draw_set_transform(Vector2.ZERO)
	_button(Rect2(182, 516, 322, 50), "Racing line   " + ("On" if drive.line_view.visible else "Off"), "line", drive.line_view.visible)
	_button(Rect2(520, 516, 322, 50), "Dashboard", "page/Track")


func _radio_action(args: PackedStringArray) -> void:
	var radio := drive.roadster_radio
	match args[1]:
		"play":
			radio.toggle()
		"select":
			radio.select(int(args[2]))
		"next":
			radio.select(radio.song + int(args[2]))
		"volume":
			radio.set_level(radio.level + int(args[2]))
		"repeat":
			radio.repeat = not radio.repeat


func _player() -> void:
	var radio := drive.roadster_radio
	var link := "page/Listen/album" if page == "Home" else "radio/play/title"
	_button(Rect2(164, 501, 188, 66), radio.SONGS[radio.song], link, false, 20, true)
	for i: int in [-1, 0, 1]:
		var x := 482 + i * 82
		var action := "radio/play" if i == 0 else "radio/next/" + str(i)
		_button(Rect2(x - 35, 501, 70, 66), "", action, false, 20, true)
		if i == 0 and radio.playing:
			for side in [-1, 1]:
				draw_rect(Rect2(x + side * 5 - 2, 525, 4, 18), RED)
		else:
			var dir := -1 if i < 0 else 1
			draw_colored_polygon(PackedVector2Array([Vector2(x - 7 * dir, 525), Vector2(x - 7 * dir, 543), Vector2(x + 7 * dir, 534)]), RED)
			if i != 0:
				draw_rect(Rect2(x + i * 9 - 1, 525, 3, 18), RED)
	_text(646, 540, "%d:%02d" % [int(radio.cursor) / 60, int(radio.cursor) % 60], 17, RED)
	_button(Rect2(714, 508, 50, 51), "−", "radio/volume/-1", false, 22, true)
	_text(806, 540, "Vol  %d" % radio.level, 17, RED, 0.5)
	_button(Rect2(846, 508, 50, 51), "+", "radio/volume/1", false, 22, true)
	draw_rect(Rect2(166, 570, 726 * radio.cursor / radio.duration(), 2), RED)


func _listen() -> void:
	var radio := drive.roadster_radio
	var ink: Color = [Color("ff6935"), Color("c52cff"), Color("56acab")][radio.song]
	draw_rect(Rect2(83, 112, 270, 270), Color(ink * 0.10, 1))
	for i in 48:
		var angle := i * 0.048 + radio.cursor * 0.07
		var center := Vector2(218, 247) + Vector2.from_angle(angle) * 43
		draw_arc(center, 44 + 0.76 * i, 0, TAU, 96, Color(ink, 0.25 + i * 0.012), 1.1, true)
	_text(82, 420, radio.SONGS[radio.song], 28, RED)
	_text(83, 451, "Roadster Radio", 18, MID)
	_text(398, 135, "Listen", 26, RED)
	_button(Rect2(795, 96, 142, 50), "Repeat", "radio/repeat", radio.repeat)
	for i in radio.SONGS.size():
		_button(Rect2(399, 174 + i * 90, 538, 75), "", "radio/select/" + str(i), i == radio.song)
		_text(422, 219 + i * 90, "0%d      %s" % [i + 1, radio.SONGS[i]], 22, RED)
		_text(915, 219 + i * 90, "%d bpm" % radio.TEMPOS[i], 18, MID, 1)
	_player()
