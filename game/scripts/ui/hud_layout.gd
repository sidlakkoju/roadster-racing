class_name HudLayout
extends MenuDraw

# Placement is in viewport coordinates. A saved Vector3 is a normalized
# center and a multiplier of the widget's responsive, unmodified size.
const NAMES := {
	"brake_track": "Brake", "throttle_track": "Throttle", "pause": "Pause",
	"boost": "Boost", "fly": "Fly", "rewind_pill": "Rewind",
	"speedo": "Speedometer", "rpm": "Tachometer", "copv": "COPV",
	"map": "Minimap", "timer": "Timing", "position": "Position",
	"wheels": "Tyres", "inputs": "Inputs", "link": "Telemetry",
}
const PEDALS := ["brake_track", "throttle_track"]
# Size of a widget nobody has resized, as a part of its base. Saved layouts store a
# multiplier of the base, so change this and not the base to keep them as they are.
const DEFAULT_SCALES := {"brake_track": 0.8, "throttle_track": 0.8, "fly": 0.64}
const NONE := -2
const MOUSE := -1

var drive: DriveScene
var selected := ""
var bases := {}
var buttons := {}
var _saved := {}
var _draft := {}
var _lower := false
var _pointer := NONE
var _action := ""
var _start := Vector2.ZERO
var _origin := Rect2()
var _corner := Vector2.ZERO
var _panel := Rect2()
var _error := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	if OS.get_environment("PHONE_RACER_NO_SAVE") != "1":
		_saved = read_layout(_path())


func _path() -> String:
	return "user://hud_touch.cfg" if drive.touch != null else "user://hud_desktop.cfg"


static func read_layout(path: String) -> Dictionary:
	var cfg := ConfigFile.new()
	var result := {}
	if cfg.load(path) == OK:
		for key: String in NAMES:
			var v: Variant = cfg.get_value("layout", key, Vector3.ZERO)
			if v is Vector3 and v.is_finite() and v.z > 0.0:
				result[key] = v
	return result


static func write_layout(path: String, layout: Dictionary) -> Error:
	var cfg := ConfigFile.new()
	for key: String in layout:
		cfg.set_value("layout", key, layout[key])
	return cfg.save(path)


func open() -> void:
	bases.clear()
	buttons.clear()
	_draft = _saved.duplicate()
	_error = false
	_lower = false
	selected = "speedo" if drive.touch == null else "brake_track"
	_pointer = NONE
	if drive.touch != null:
		drive.touch._release_all()
	visible = true


func _close(save: bool) -> void:
	_pointer = NONE
	if save:
		if OS.get_environment("PHONE_RACER_NO_SAVE") != "1" and write_layout(_path(), _draft) != OK:
			_error = true
			return
		_saved = _draft
	visible = false
	bases.clear()
	buttons.clear()


func _update(_delta: float) -> void:
	if visible and (not drive.time.paused or drive.time.frozen or drive.time.rewinding or drive.menu.active or drive.tuning_panel.visible):
		_close(false)


func _notification(what: int) -> void:
	super._notification(what)
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		_pointer = NONE


func _safe() -> Rect2:
	if drive.touch != null and drive.touch._l.has("safe"):
		return drive.touch._l["safe"]
	return Rect2(Vector2.ZERO, size)


func _unit() -> float:
	return drive.touch._l.get("u", 1.0) if drive.touch != null else 1.4


func _bounds(key: String) -> Rect2:
	var area := _safe()
	var u := _unit()
	if key in PEDALS:
		# Retain the whole side as the touch target and keep the percentage
		# and endpoints out of the camera strip and display cutouts.
		var w := size.x * TouchControls.PEDAL_SPLIT
		var x := 0.0 if key == "brake_track" else size.x - w
		area = area.intersection(Rect2(x, 0, w, size.y))
		return area.grow_individual(-16 * u, -30 * u, -16 * u, -6 * u)
	if key == "speedo" and drive.touch != null:
		return area.grow_individual(-12 * u, -4 * u, -12 * u, -4 * u)
	return area.grow(-4 * u)


func _fit_rect(key: String, base: Rect2, center: Vector2, factor: float) -> Rect2:
	var area := _bounds(key)
	if not area.has_area() or not base.has_area():
		return base
	var minimum := 1.0 if key in ["pause", "rewind_pill"] else 0.5
	var limit := (area.size / base.size)
	var extent := base.size * minf(clampf(factor, minimum, 2.0), minf(limit.x, limit.y))
	var corner := (center - extent * 0.5).clamp(area.position, area.end - extent)
	return Rect2(corner, extent)


# Called by the HUD and the touch hit tests, including while previewing edits.
func place(key: String, base: Rect2) -> Rect2:
	if visible:
		bases[key] = base
	var layout := _draft if visible else _saved
	if not layout.has(key):
		if DEFAULT_SCALES.has(key):
			return _fit_rect(key, base, base.get_center(), DEFAULT_SCALES[key])
		# The rev strip travels with the speedometer until moved separately.
		if key == "rpm" and layout.has("speedo"):
			var hud := drive.hud
			var speed := hud.speedo_rect()
			var original := Rect2(hud.position + speed.position * hud.scale, speed.size * hud.scale)
			var moved := place("speedo", original)
			var k := moved.size / original.size
			return Rect2(moved.position + (base.position - original.position) * k, base.size * k)
		return base
	var v: Vector3 = layout[key]
	return _fit_rect(key, base, Vector2(v.x, v.y) * size, v.z)


func widget(key: String) -> Rect2:
	return place(key, bases[key]) if bases.has(key) else Rect2()


func _place_at(key: String, center: Vector2, factor: float) -> void:
	var base: Rect2 = bases[key]
	var r := _fit_rect(key, base, center, factor)
	var c := r.get_center() / size
	_draft[key] = Vector3(c.x, c.y, r.size.y / base.size.y)


func _factor(key: String) -> float:
	return widget(key).size.y / (bases[key] as Rect2).size.y


func _act(id: String) -> void:
	match id:
		"save", "cancel":
			_close(id == "save")
		"reset":
			_draft.clear()
		"default":
			_draft.erase(selected)
		"panel":
			_lower = not _lower
		"middle":
			for key: String in PEDALS:
				_place_at(key, Vector2(widget(key).get_center().x, size.y * 0.5), _factor(key))
		"prev", "next":
			var keys := bases.keys()
			selected = keys[posmod(keys.find(selected) + (1 if id == "next" else -1), keys.size())]
		"minus", "plus":
			_place_at(selected, widget(selected).get_center(), _factor(selected) + (0.1 if id == "plus" else -0.1))


func _down(index: int, p: Vector2) -> void:
	if _pointer != NONE or not bases.has(selected):
		return
	_pointer = index
	_start = p
	_action = ""
	for id: String in buttons:
		if (buttons[id] as Rect2).has_point(p):
			_action = id
			return
	if _panel.has_point(p):
		return
	var keys := bases.keys()
	keys.erase(selected)
	keys.push_front(selected)
	for key: String in keys:
		var r := widget(key)
		var pad := ((Vector2.ONE * 44.0 * _unit() - r.size) * 0.5).max(Vector2.ZERO)
		if Rect2(r.position - pad, r.size + pad * 2.0).grow(5.0 * _unit()).has_point(p):
			var was_selected := selected == key
			selected = key
			_origin = r
			_action = "move"
			if key in PEDALS:
				var edge := minf(22.0 * _unit(), r.size.y * 0.25)
				if p.y < r.position.y + edge:
					_action = "top"
				elif p.y > r.end.y - edge:
					_action = "bottom"
			elif was_selected:
				var delta := p - r.get_center()
				var distance := (delta.abs() - r.size * 0.5).abs()
				if maxf(distance.x, distance.y) < 14.0 * _unit():
					_corner = delta.sign()
					_action = "resize"
			return


func _drag(index: int, p: Vector2) -> void:
	if index != _pointer or not bases.has(selected):
		return
	var offset := p - _start
	var base: Rect2 = bases[selected]
	if _action == "move":
		_place_at(selected, _origin.get_center() + offset, _origin.size.y / base.size.y)
	elif _action == "resize":
		var fixed := _origin.get_center() - _origin.size * _corner * 0.5
		var factor := base.size.dot(_origin.size + offset * _corner) / base.size.length_squared()
		var extent := _fit_rect(selected, base, fixed, factor).size
		_place_at(selected, fixed + extent * _corner * 0.5, factor)
	elif _action in ["top", "bottom"]:
		var top := _action == "top"
		var dir := -1.0 if top else 1.0
		var fixed := _origin.end.y if top else _origin.position.y
		var area := _bounds(selected)
		var limit := fixed - area.position.y if top else area.end.y - fixed
		var h := clampf(_origin.size.y + dir * offset.y, base.size.y * 0.5, minf(base.size.y * 2.0, limit))
		_place_at(selected, Vector2(_origin.get_center().x, fixed + dir * h * 0.5), h / base.size.y)


func _up(index: int, p: Vector2, canceled: bool) -> void:
	if index != _pointer:
		return
	_pointer = NONE
	if not canceled and buttons.has(_action) and (buttons[_action] as Rect2).has_point(p):
		_act(_action)


func navigate(action: String) -> void:
	if action in ["back", "select"]:
		_close(action == "select")
	elif bases.has(selected):
		if action in ["next", "plus", "minus"]:
			_act(action)
		elif action == "reset":
			_act("default")
		elif action == "reset_all":
			_act("reset")
		else:
			var directions := {"up": Vector2.UP, "down": Vector2.DOWN, "left": Vector2.LEFT, "right": Vector2.RIGHT}
			if directions.has(action):
				_place_at(selected, widget(selected).get_center() + directions[action] * 12, _factor(selected))


func _input(event: InputEvent) -> void:
	if not visible:
		return
	get_viewport().set_input_as_handled()
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_ESCAPE: _close(false)
			KEY_ENTER, KEY_KP_ENTER: _close(true)
			KEY_TAB:
				# A drag moves the selected widget, so keep the one it started on.
				if _pointer == NONE and bases.has(selected):
					_act("prev" if event.shift_pressed else "next")
	elif event is InputEventScreenTouch:
		if event.pressed:
			_down(event.index, event.position)
		else:
			_up(event.index, event.position, event.canceled)
	elif event is InputEventScreenDrag:
		_drag(event.index, event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_down(MOUSE, event.position)
		else:
			_up(MOUSE, event.position, event.canceled)
	elif event is InputEventMouseMotion:
		hover = event.position
		if _pointer == MOUSE:
			_drag(MOUSE, event.position)


func _draw() -> void:
	_begin()
	if not bases.has(selected):
		return
	var area := _safe()
	var u := minf(_unit(), minf(area.size.x / 456.0, area.size.y / 330.0))
	var dragging := _pointer != NONE and _action in ["move", "resize", "top", "bottom"]
	scrim(0.18)
	for key: String in bases:
		if key == "rpm" and not _draft.has(key) and selected != key:
			continue
		var r := widget(key)
		var active := key == selected
		var col := ACCENT if active else Color(1, 1, 1, 0.6)
		var frame := r.grow(5.0 * u)
		draw_rect(frame, Color(INK, 0.55), false, 3.0 * u)
		draw_rect(frame, col, false, (1.8 if active else 0.9) * u)
		if active:
			draw_rect(frame, Color(ACCENT, 0.08))
			for x in [frame.position.x, frame.end.x]:
				for y in [frame.position.y, frame.end.y]:
					draw_rect(Rect2(Vector2(x, y) - Vector2.ONE * 3 * u, Vector2.ONE * 6 * u), col)
		if key in PEDALS:
			var dx := (1.0 if key == "brake_track" else -1.0) * (r.size.x * 0.5 + 29 * u)
			for top in [true, false]:
				var c := Vector2(r.get_center().x + dx, r.position.y if top else r.end.y)
				Graphite.pill(self, Rect2(c - Vector2(20, 10) * u, Vector2(40, 20) * u), Color(INK, 0.85))
				label_c(c + Vector2(0, 3.5 * u), "100%" if top else "0%", roundi(10 * u), TEXT, 700)
	if not dragging:
		_draw_panel(area, u)


func _button(id: String, title: String, x: float, y: float, w: float, u: float) -> void:
	var r := Rect2(_panel.position + Vector2(x, y) * u, Vector2(w, 40) * u)
	buttons[id] = r
	var on := (_pointer != NONE and _action == id) or r.has_point(hover)
	var bg := ACCENT if id == "save" else (TEXT if on else Color(1, 1, 1, 0.11))
	var fg := INK if on or id == "save" else TEXT
	draw_rect(r, bg)
	var fs := 21 if title.length() == 1 else 13
	Graphite.text_c(self, r.get_center() + Vector2(0, fs * 0.34 * u), title, Graphite.title(750), roundi(fs * u), fg)


func _draw_panel(area: Rect2, u: float) -> void:
	buttons.clear()
	var extent := Vector2(436, 124) * u
	var c := area.get_center()
	c.y += (1.0 if _lower else -1.0) * area.size.y * 0.16
	_panel = Rect2(c - extent * 0.5, extent)
	draw_rect(_panel, Color(INK, 0.95))
	var note := "Drag to move  ·  Drag a corner to resize"
	if selected in PEDALS:
		note = "Drag the bar to move  ·  Drag either end to resize"
	if _error:
		note = "Could not save layout. Try again."
	label_c(_panel.position + Vector2(218, 19) * u, note, roundi(11 * u), ACCENT if _error else TEXT, 600)
	_button("prev", "‹", 8, 30, 40, u)
	_button("next", "›", 166, 30, 40, u)
	Graphite.text_c(self, _panel.position + Vector2(107, 55) * u, NAMES[selected], Graphite.title(800), roundi(15 * u), ACCENT)
	_button("minus", "−", 216, 30, 40, u)
	_button("plus", "+", 312, 30, 40, u)
	label_c(_panel.position + Vector2(284, 55) * u, "%d%%" % roundi(_factor(selected) * 100), roundi(13 * u), TEXT, 700)
	_button("default", "Reset", 358, 30, 70, u)
	_button("panel", "Move panel", 8, 76, 84, u)
	if drive.touch != null:
		_button("middle", "Center pedals", 97, 76, 98, u)
	_button("reset", "Reset all", 200 if drive.touch != null else 98, 76, 67 if drive.touch != null else 169, u)
	_button("cancel", "Cancel", 272, 76, 75, u)
	_button("save", "Save", 353, 76, 75, u)
