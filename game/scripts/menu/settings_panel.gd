class_name SettingsPanel
extends MenuDraw

const ROWS := ["graphics", "lighting", "units", "steering_sensitivity", "tuning", "back"]
const DESKTOP_ROWS := ["graphics", "native_resolution", "lighting", "units", "steering_sensitivity", "tuning", "back"]
const MOBILE_ROWS := ["graphics", "frame_rate", "lighting", "units", "steering_sensitivity", "tuning", "back"]
const FLIGHT_MODES := ["STICK · ABSOLUTE", "STICK · RELATIVE", "FULL IMU"]
const SPLIT_NAMES := ["AUTO", "HORIZONTAL", "VERTICAL"]
const RATES := [60, 120]
const WIDTH := 620.0
## The App Store requires a link to the privacy policy inside the app.
const PRIVACY_URL := "https://sidlakkoju.github.io/roadster-racing/privacy/"
const SUPPORT_URL := "https://sidlakkoju.github.io/roadster-racing/support/"
const SUPPORT_EMAIL := "roadsterracing.support@gmail.com"

var drive: DriveScene
var focus := 0
var graphics_panel: MenuDraw
var _sensitivity_bar := Rect2()
var _sliding := false
## The mouse moved or clicked since the last frame. A resting mouse leaves the choice to the keys.
var _pointed := false
var _maintenance := ""
static var _checked_updates := false


func _setup_maintenance() -> void:
	if OS.has_feature("editor") or DisplayServer.get_name() == "headless":
		return
	var folder := OS.get_config_dir().path_join("Roadster Racing Maintenance")
	var helper := "Roadster Maintenance"
	var installed := ""
	match OS.get_name():
		"macOS":
			helper = "Roadster Setup.app/Contents/MacOS/Setup"
			installed = "/Applications/Roadster Racing.app/Contents/MacOS/Roadster Racing"
		"Linux":
			installed = OS.get_environment("HOME").path_join(".local/share/roadster-racing/Roadster Racing.x86_64")
		"Windows":
			helper += ".exe"
			installed = OS.get_environment("LOCALAPPDATA").path_join("Programs/Roadster Racing/Roadster Racing.exe")
		_:
			return
	if OS.get_executable_path() != installed.simplify_path() or not FileAccess.file_exists(folder.path_join("installed.json")):
		return
	if FileAccess.file_exists(folder.path_join(helper)):
		_maintenance = folder.path_join(helper)
		if not _checked_updates and FileAccess.file_exists(folder.path_join("automatic")):
			_checked_updates = true
			OS.create_process(_maintenance, ["--auto", str(OS.get_process_id())])


func _ready() -> void:
	_setup_maintenance()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	# The desktop tools aren't shipped with the web or mobile exports.
	if not Graphics.mobile() and not Graphics.web() and DisplayServer.get_name() != "headless" \
			and RenderingServer.get_current_rendering_method() == "forward_plus" \
			and ResourceLoader.exists("res://tools/desktop/graphics_panel.gd"):
		graphics_panel = load("res://tools/desktop/graphics_panel.gd").new(drive)
		graphics_panel.name = "Graphics"
		add_child(graphics_panel)


func rows() -> Array:
	var list: Array = (MOBILE_ROWS if Graphics.mobile() else DESKTOP_ROWS).duplicate()
	if graphics_panel != null:
		list = ROWS.duplicate()
		list[0] = "display"
	elif Graphics.web():
		# The page can pace to 60 or 120 only on a fast display.
		list = (MOBILE_ROWS if WebPage.display_hz() > 90 else ROWS).duplicate()
		if MotionBlur.built():
			list.insert(list.find("lighting") + 1, "motion_blur")
	if graphics_panel == null and drive.metal_rays_available():
		list.insert(list.find("lighting"), "metal_rays")
	if touch_ui():
		list.insert(list.find("tuning"), "flight")
	elif not Graphics.mobile() and not Graphics.web():
		list = list.duplicate()
		list.insert(list.find("lighting") + 1, "split_direction")
	if drive.ghost != null and drive.ghost.offered():
		list.insert(list.find("units"), "ghost")
	if not _maintenance.is_empty():
		list.insert(list.find("back"), "maintenance")
	return list


func open() -> void:
	focus = 0
	springs.snap("open", 0.0)
	visible = true


func close() -> void:
	if graphics_panel != null:
		graphics_panel.hide()
	_sliding = false
	visible = false


func _act(row: String, dir: int) -> void:
	match row:
		"display":
			if dir == 0:
				_sliding = false
				_sensitivity_bar = Rect2()
				graphics_panel.open()
		"graphics":
			drive.menu.set_value("graphics", posmod(drive.menu.graphics_index() + dir, Graphics.tier_count()))
		"lighting":
			drive.menu.set_value("lighting", posmod(drive.menu.lighting_index() + dir, Lighting.count()))
		"native_resolution":
			drive.menu.set_value("native_resolution", not drive.menu.settings().native_resolution)
		"frame_rate":
			drive.menu.set_value("frame_rate", RATES[posmod(_rate_index() + dir, RATES.size())])
		"metal_rays":
			drive.menu.set_metal_rays(not drive.menu.settings().metal_rays)
		"units", "split_direction", "ghost":
			drive.menu.step(row, dir)
		"motion_blur":
			drive.menu.set_value("motion_blur", 1 - drive.menu.motion_blur_index())
		"steering_sensitivity":
			drive.menu.set_value(row, 0 if dir == 0 else drive.menu.settings().steering_sensitivity + dir)
		"flight":
			_set_flight(posmod(drive.touch.flight_mode + dir, FLIGHT_MODES.size()), rows().find("flight"))
		"maintenance":
			if dir == 0 and not _maintenance.is_empty():
				if OS.create_process(_maintenance, ["--manage", str(OS.get_process_id())]) == -1:
					OS.alert("Could not start maintenance. Run the installer again.", "Roadster Racing")
		"tuning":
			if dir == 0:
				close()
				if drive.menu.active:
					drive.open_menu_tuning()
				else:
					drive.tuning_panel.visible = true
		"back":
			if dir == 0:
				close()


## The rows can change while the panel is open: the web drops one when the display slows.
func _update(_delta: float) -> void:
	if visible:
		focus = mini(focus, rows().size() - 1)


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed() or (graphics_panel != null and graphics_panel.visible):
		return
	_keys_used = true
	var key := event as InputEventKey
	match key.physical_keycode:
		KEY_UP:
			focus = posmod(focus - 1, rows().size())
		KEY_DOWN:
			focus = posmod(focus + 1, rows().size())
		KEY_LEFT:
			_act(rows()[focus], -1)
		KEY_RIGHT:
			_act(rows()[focus], 1)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_act(rows()[focus], 0 if rows()[focus] in ["display", "steering_sensitivity", "tuning", "maintenance", "back"] else 1)
		KEY_ESCAPE, KEY_TAB:
			# Holding the Tab that opened the panel would close it again.
			if not key.is_echo():
				close()
		_:
			if not key.is_echo():
				return
	get_viewport().set_input_as_handled()


func _draw() -> void:
	_begin()
	if graphics_panel != null and graphics_panel.visible:
		return
	var k := spring("open", 1.0, 15.0, 0.75)
	_fade = clampf(k, 0.0, 1.0)
	scrim(0.45)
	_fade = 1.0
	hit(Rect2(Vector2.ZERO, size), func() -> void: pass)
	var items := rows()
	# Leave room for the home indicator with up to ten rows on the 720-high touch canvas.
	var pitch := 64.0
	if touch_ui() and items.size() > 8:
		pitch = 60.0 if items.size() < 10 else 55.0
	var h := 96.0 + items.size() * pitch + (20.0 if touch_ui() else 56.0)
	# Keep the segment widths readable when both traced presets are available.
	var extended := Graphics.tier_count() > Graphics.TIERS.size()
	var panel_width := WIDTH + 84.0 if extended else WIDTH
	var r := Rect2(Vector2(size.x * 0.5 - panel_width * 0.5, size.y * 0.5 - h * 0.5), Vector2(panel_width, h))
	layer(k, Vector2(0, (1.0 - k) * 22.0), 0.95 + 0.05 * k, r.get_center())
	panel(r, 0.76)
	heading(r.position + Vector2(32, 62), "SETTINGS", 35)
	if Graphics.mobile() and not Graphics.web():
		_draw_links(Vector2(r.end.x - 32, r.position.y + 58))
	var y0 := r.position.y + 92.0
	var x := r.position.x + PAD
	var w := panel_width - PAD * 2.0
	var fy := spring("focus", y0 + focus * pitch)
	var on_link := String(items[focus]) in ["display", "tuning", "back"]
	var link_k := spring("focus_link", 1.0 if on_link else 0.0, 18.0, 0.9)
	pill(Rect2(Vector2(x, fy), Vector2(w, 54)), Color(1, 1, 1, lerpf(0.09, 1.0, link_k)))
	ring(Rect2(Vector2(x, fy), Vector2(w, 54)).grow(-5))
	for i in items.size():
		var row_key: String = items[i]
		var rr := Rect2(Vector2(x, y0 + i * pitch), Vector2(w, 54))
		var on := clampf(1.0 - absf(fy - rr.position.y) / pitch, 0.0, 1.0)
		match row_key:
			"display":
				_link(rr, "Graphics", "Resolution, quality and upscaling", on * link_k, _act.bind(row_key, 0), i)
			"graphics":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Graphics", DIM.lerp(TEXT, on), 16)
				var labels := []
				for index in Graphics.tier_count():
					var tier := Graphics.tier_name(index)
					labels.append("ULTRA RT" if tier == "rt" else tier.to_upper())
				var width := 524.0 if extended else 356.0
				segmented("graphics", Rect2(rr.end.x - width - 4, rr.position.y + 3, width, 48), labels, drive.menu.graphics_index(), _set_row.bind("graphics", i), [], 13)
			"native_resolution":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "3D resolution", DIM.lerp(TEXT, on), 16)
				segmented("native_resolution", Rect2(Vector2(rr.end.x - 360, rr.position.y + 3), Vector2(356, 48)), ["PRESET", "NATIVE"], int(drive.menu.settings().native_resolution), _set_row.bind("native_resolution", i), [], 13)
			"frame_rate":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Frame rate", DIM.lerp(TEXT, on), 16)
				segmented("frame_rate", Rect2(Vector2(rr.end.x - 360, rr.position.y + 3), Vector2(356, 48)), ["60 FPS", "120 FPS"], _rate_index(), _set_rate.bind(i), [], 13)
			"metal_rays":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), _metal_label(), DIM.lerp(TEXT, on), 15)
				segmented("metal_rays", Rect2(Vector2(rr.end.x - 360, rr.position.y + 3), Vector2(356, 48)), ["OFF", "ON"], int(drive.menu.settings().metal_rays), _set_metal_rays.bind(i), [], 13)
			"lighting":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Lighting", DIM.lerp(TEXT, on), 16)
				segmented("lighting", Rect2(Vector2(rr.end.x - 360, rr.position.y + 3), Vector2(356, 48)), LIGHT_NAMES, drive.menu.lighting_index(), _set_row.bind("lighting", i), LIGHT_PILL, 13)
			"ghost":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Ghost", DIM.lerp(TEXT, on), 16)
				segmented("ghost", Rect2(Vector2(rr.end.x - 360, rr.position.y + 3), Vector2(356, 48)), GhostRacer.NAMES.map(func(s: String) -> String: return s.to_upper()), drive.menu.ghost_index(), _set_row.bind("ghost", i), [], 13)
			"units":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Speed", DIM.lerp(TEXT, on), 16)
				segmented("units", Rect2(Vector2(rr.end.x - 360, rr.position.y + 3), Vector2(356, 48)), SpeedUnits.NAMES, drive.menu.units_index(), _set_row.bind("units", i), [], 13)
			"split_direction":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Split screen", DIM.lerp(TEXT, on), 16)
				segmented("split_direction", Rect2(Vector2(rr.end.x - 360, rr.position.y + 3), Vector2(356, 48)), SPLIT_NAMES, drive.menu.split_index(), _set_row.bind("split_direction", i), [], 12, _split_icon)
			"motion_blur":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Motion blur", DIM.lerp(TEXT, on), 16)
				segmented("motion_blur", Rect2(Vector2(rr.end.x - 360, rr.position.y + 3), Vector2(356, 48)), ["OFF", "ON"], drive.menu.motion_blur_index(), _set_row.bind("motion_blur", i), [], 13)
			"steering_sensitivity":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Steering sensitivity", DIM.lerp(TEXT, on), 15)
				_draw_sensitivity(Rect2(rr.end.x - 360, rr.position.y, 356, rr.size.y))
			"flight":
				hit(rr, func() -> void: focus = i)
				caps(Vector2(rr.position.x + 16, rr.get_center().y + 6), "Flight", DIM.lerp(TEXT, on), 15)
				segmented("flight", Rect2(rr.end.x - 464, rr.position.y + 3, 460, 48), FLIGHT_MODES, drive.touch.flight_mode, _set_flight.bind(i), [], 12)
			"tuning":
				_link(rr, "Advanced tuning", "Car setup, steering and race sliders", on * link_k, _act.bind(row_key, 0), i)
			"maintenance":
				_link(rr, "Game maintenance", "Updates and repair", on * link_k, _act.bind(row_key, 0), i)
			"back":
				_link(rr, "Back", "", on * link_k, _act.bind(row_key, 0), i)
	if not touch_ui():
		var action := "reset" if items[focus] == "steering_sensitivity" else "open"
		caps(Vector2(r.position.x + 32, r.end.y - 26), "↑↓ select   ←→ change   ⏎ %s   esc close" % action, Color(1, 1, 1, 0.55), 13)
	_pointed = false
	end_layer()


func _draw_links(right: Vector2) -> void:
	for link: Array in [["Privacy", OS.shell_open.bind(PRIVACY_URL)], ["Contact support", _email_support]]:
		var w := Graphite.width(Graphite.caps(), String(link[0]).to_upper(), 14)
		hit(Rect2(right.x - w - 12, right.y - 40, w + 24, 58), link[1], "url:%s" % link[0])
		caps_r(right, link[0], DIM, 14)
		draw_line(right + Vector2(-w, 5), right + Vector2(0, 5), a(Color(DIM, 0.6)), 1.0)
		right.x -= w + 28


## An email to support that already names the device. The player sees it before sending.
static func support_mail() -> String:
	var body := "What happened?\n\n\n\nApp: Roadster Racing\nDevice: %s, %s %s" % [OS.get_model_name(), OS.get_name(), OS.get_version()]
	return "mailto:%s?subject=%s&body=%s" % [SUPPORT_EMAIL, "Roadster Racing support".uri_encode(), body.uri_encode()]


func _email_support() -> void:
	# Without a mail app, the support page still has the address.
	if OS.shell_open(support_mail()) != OK:
		OS.shell_open(SUPPORT_URL)


func _draw_sensitivity(r: Rect2) -> void:
	var track := r.grow_individual(-18, 0, -18, 0)
	_sensitivity_bar = _xf * track
	var value := drive.menu.settings().steering_sensitivity
	var t := inverse_lerp(-10.0, 10.0, value)
	var y := track.position.y + 36
	var start := Vector2(track.position.x, y)
	var end := Vector2(track.end.x, y)
	var thumb := start.lerp(end, t)
	var baseline := track.position.y + 16
	caps(Vector2(start.x, baseline), "Low", Graphite.MUTED, 13)
	caps_c(Vector2(track.get_center().x, baseline), "Default", TEXT if value == 0 else Graphite.MUTED, 13)
	caps_r(Vector2(end.x, baseline), "High", Graphite.MUTED, 13)
	draw_line(start, end, a(Graphite.LEADER), 5.0)
	draw_line(start, thumb, a(ACCENT), 5.0)
	draw_line(Vector2(track.get_center().x, y - 6), Vector2(track.get_center().x, y + 6), a(TEXT), 2.0)
	draw_circle(thumb, 12.0 if _sliding else 10.0, a(TEXT), true, -1.0, true)


func _slide(p: Vector2, pressed := false) -> void:
	var t := clampf((p.x - _sensitivity_bar.position.x) / _sensitivity_bar.size.x, 0.0, 1.0)
	var value := roundi(lerpf(-10.0, 10.0, t))
	# Give the labels larger tap targets without snapping a fine drag.
	if pressed and p.y < _sensitivity_bar.get_center().y:
		if absf(t - 0.5) <= 0.12:
			value = 0
		elif t <= 0.1 or t >= 0.9:
			value = -10 if t < 0.5 else 10
	if value != drive.menu.settings().steering_sensitivity:
		drive.menu.set_value("steering_sensitivity", value)


func _gui_input(event: InputEvent) -> void:
	_pointed = _pointed or event is InputEventMouse
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_sliding = event.pressed and _sensitivity_bar.grow_individual(18, 0, 18, 0).has_point(event.position)
		if _sliding:
			focus = rows().find("steering_sensitivity")
			_slide(event.position, true)
			accept_event()
			return
	if _sliding and event is InputEventMouseMotion:
		_sliding = event.button_mask & MOUSE_BUTTON_MASK_LEFT != 0
		if _sliding:
			_slide(event.position)
		accept_event()
		return
	super._gui_input(event)


func _set_row(j: int, key: String, i: int) -> void:
	focus = i
	drive.menu.set_value(key, j)


func _link(r: Rect2, title: String, detail: String, on: float, action: Callable, i: int) -> void:
	var over := hit(r, action, "link:%s" % title)
	if over and _pointed:
		focus = i
	var col := Color(0.9, 0.9, 0.9).lerp(Graphite.INK, on)
	caps(Vector2(r.position.x + 16, r.get_center().y + 6), title, col, 16)
	if detail != "":
		label_r(Vector2(r.end.x - 48, r.get_center().y + 6), detail, 14, Graphite.MUTED.lerp(Color(0.25, 0.25, 0.25), on))
	label_c(Vector2(r.end.x - 24, r.get_center().y + 7), "›", 22, col, 700)


func _rate_index() -> int:
	return 1 if roundi(drive.race.settings.frame_rate) >= 120 else 0


func _set_flight(j: int, i: int) -> void:
	focus = i
	drive.touch.set_flight_mode(j as TouchControls.FlightMode)


func _set_rate(j: int, i: int) -> void:
	focus = i
	drive.menu.set_value("frame_rate", RATES[j])


func _metal_label() -> String:
	var rays := drive._metal_rays
	if rays != null:
		if rays.failed:
			return "Ray tracing · failed"
		if rays.suspended:
			return "Ray tracing · paused"
	return "Ray tracing"


func _set_metal_rays(j: int, i: int) -> void:
	focus = i
	drive.menu.set_metal_rays(j == 1)
