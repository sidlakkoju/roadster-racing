class_name TuningPanel
extends MenuDraw

const TAP_SLOP := 12.0


class Overlay extends MenuDraw:
	var host: TuningPanel

	func _draw() -> void:
		host._draw_confirm(self)

	func _notification(what: int) -> void:
		super._notification(what)
		if what == NOTIFICATION_VISIBILITY_CHANGED and is_visible_in_tree():
			springs.snap("confirm", 0.0)


var schema: TuningSchema
var category := 0
var selected := 0
var status := ""
var confirming := false
## The button the arrows are on, or "" for the selected setting.
var button_focus := ""
var confirm_focus := 0

var _dragging := false
var _track := Rect2()
var _grab := Rect2()
var _garage: GarageSetup
var _overlay: Overlay


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_overlay = Overlay.new()
	_overlay.name = "Confirm"
	_overlay.host = self
	_overlay.visible = false
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_overlay)


func open_garage(room: Showroom) -> void:
	_garage = GarageSetup.new(room, schema)
	room.inspection.begin()
	status = ""
	visible = true
	select_field("downforce_rear")
	room.inspection.overview(false)


func _notification(what: int) -> void:
	super._notification(what)
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		button_focus = ""
		if is_visible_in_tree():
			springs.snap("open", 0.0)
		else:
			if _garage != null:
				_garage.room.inspection.reset()
				_garage = null
				category = 0
				selected = 0
			confirming = false
			_dragging = false
			_grab = Rect2()
	elif what == NOTIFICATION_MOUSE_EXIT:
		hover = Vector2(-1, -1)


# Touch insets the panel, but clicks in its margins are still the panel's.
func _has_point(_point: Vector2) -> bool:
	return true


func _categories() -> Array:
	return _garage.groups.keys()


func _category_name() -> String:
	var cats := _categories()
	category = clampi(category, 0, cats.size() - 1)
	return cats[category]


func _rows() -> Array:
	return _garage.groups[_category_name()]


func selected_row() -> int:
	var rows := _rows()
	selected = clampi(selected, 0, rows.size() - 1)
	return rows[selected]


func select_field(field_name: String) -> void:
	var i := schema.find_row(field_name)
	if i < 0:
		return
	button_focus = ""
	category = _garage.section_of(i)
	selected = _rows().find(i)
	_garage.room.inspection.focus(self)


func set_category(index: int) -> void:
	button_focus = ""
	category = posmod(index, _categories().size())
	selected = 0
	_garage.room.inspection.focus(self)


func _select(pos: int) -> void:
	button_focus = ""
	selected = pos
	_garage.room.inspection.focus(self)


## The buttons above the settings that work now, in rows from the top.
func _buttons() -> Array:
	var top := ["save", "close"]
	if _can_reset_all():
		top.push_front("reset_all")
	return [top, (["replay"] if _garage.room.inspection.group != "" else []) + ["view", "zoom_out", "zoom_in"]]


func _can_reset_all() -> bool:
	return range(schema.rows.size()).any(schema.changed)


## Up and Down go through the open section, then on into the next one down the list. The
## buttons at the top come between the last setting and the first.
func _walk(dir: int) -> void:
	if button_focus != "":
		var rows := _buttons()
		var to_row := (0 if button_focus in rows[0] else 1) + dir
		if to_row in [0, 1]:
			button_focus = "save" if to_row == 0 else "view"
			return
		category = 0 if dir > 0 else _categories().size() - 1
		_select(0 if dir > 0 else _rows().size() - 1)
		return
	var to := selected + dir
	if to < 0 or to >= _rows().size():
		var next := category + dir
		if next < 0 or next >= _categories().size():
			button_focus = "view" if dir < 0 else "save"
			return
		category = next
		to = 0 if dir > 0 else _rows().size() - 1
	_select(to)


func _press_button() -> void:
	springs.kick("press:" + button_focus, 0.9)
	match button_focus:
		"reset_all":
			_ask_reset()
		"save":
			_save()
		"close":
			visible = false
		"replay":
			_garage.room.inspection.replay()
		"view":
			_toggle_view()
		"zoom_out":
			_garage.room.inspection.zoom(1.16)
		"zoom_in":
			_garage.room.inspection.zoom(0.86)


## What the button above the car says it does.
func _toggle_view() -> void:
	var view := _garage.room.inspection
	if view.whole and view.can_focus():
		view.focus(self)
	else:
		view.overview()


func _ask_reset() -> void:
	confirming = true
	confirm_focus = 0


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	_keys_used = true
	var key := event as InputEventKey
	if confirming:
		match key.physical_keycode:
			KEY_LEFT:
				confirm_focus = 0
			KEY_RIGHT:
				confirm_focus = 1
			KEY_ENTER, KEY_KP_ENTER:
				if key.is_echo():
					pass
				elif confirm_focus == 1:
					_reset_all()
				else:
					confirming = false
			KEY_ESCAPE:
				confirming = false
		get_viewport().set_input_as_handled()
		return
	if button_focus != "" and key.physical_keycode in [KEY_LEFT, KEY_RIGHT, KEY_ENTER, KEY_KP_ENTER]:
		if key.physical_keycode in [KEY_ENTER, KEY_KP_ENTER]:
			if not key.is_echo():
				_press_button()
		else:
			var rows := _buttons()
			var lane: Array = rows[0] if button_focus in rows[0] else rows[1]
			var to := lane.find(button_focus) + (1 if key.physical_keycode == KEY_RIGHT else -1)
			button_focus = lane[clampi(to, 0, lane.size() - 1)]
		get_viewport().set_input_as_handled()
		return
	match key.physical_keycode:
		KEY_UP:
			_walk(-1)
		KEY_DOWN:
			_walk(1)
		KEY_LEFT, KEY_RIGHT:
			var row := selected_row()
			if not _fixed_shift(row):
				var scale := 10.0 if key.shift_pressed else (0.1 if key.alt_pressed else 1.0)
				schema.nudge(row, -1.0 if key.physical_keycode == KEY_LEFT else 1.0, scale)
				status = ""
		KEY_SPACE:
			if not key.is_echo():
				_toggle_view()
		KEY_TAB:
			set_category(category + (-1 if key.shift_pressed else 1))
		KEY_BRACKETLEFT:
			set_category(category - 1)
		KEY_BRACKETRIGHT:
			set_category(category + 1)
		KEY_BACKSPACE, KEY_DELETE:
			_reset_row(selected_row())
		KEY_ENTER, KEY_KP_ENTER:
			_save()
		KEY_ESCAPE:
			visible = false
		_:
			return
	get_viewport().set_input_as_handled()


func _save() -> void:
	status = schema.save()


func _reset_row(row: int) -> void:
	if not _fixed_shift(row):
		schema.reset(row)
		status = ""


func _reset_section() -> void:
	for row: int in _rows():
		_reset_row(row)
	status = ""


func _reset_all() -> void:
	for row in schema.rows.size():
		_reset_row(row)
	confirming = false
	status = "Everything back to default (not saved)"


func _update(_delta: float) -> void:
	if not visible:
		return
	if button_focus != "" and _garage != null and not button_focus in _buttons()[0] + _buttons()[1]:
		button_focus = "save" if button_focus == "reset_all" else "view"
	_overlay.visible = confirming
	_overlay.position = Vector2.ZERO
	_overlay.size = size


func _draw() -> void:
	_begin()
	var k := spring("open", 1.0, 15.0, 0.75)
	_fade = clampf(k, 0.0, 1.0)
	_live = not confirming
	_draw_garage()
	if not confirming:
		focus_ring(button_focus)


func _draw_confirm(c: MenuDraw) -> void:
	c._begin()
	var k := c.spring("confirm", 1.0, 16.0, 0.75)
	c._fade = clampf(k, 0.0, 1.0)
	# The overlay is a child of the inset panel. Cover the whole viewport.
	c.draw_rect(screen_rect(), c.a(Color(0, 0, 0, 0.55)))
	c._fade = 1.0
	c.hit(Rect2(Vector2.ZERO, c.size), func() -> void: pass)
	var w := 560.0
	var h := 250.0 if touch_ui() else 290.0
	var box := Rect2((c.size - Vector2(w, h)) * 0.5, Vector2(w, h))
	c.layer(k, Vector2(0, (1.0 - k) * 18.0), 0.96 + 0.04 * k, box.get_center())
	c.panel(box, 0.8)
	c.heading(box.position + Vector2(36, 66), "Reset everything?", 29)
	Graphite.text(c, box.position + Vector2(36, 106), "Every setting in every section goes back to its default.", Graphite.title(600), 18, c.a(Graphite.MUTED), w - 72)
	Graphite.text(c, box.position + Vector2(36, 132), "Nothing is written to disk until you save.", Graphite.title(600), 18, c.a(Graphite.MUTED), w - 72)
	var bw := (w - 72 - 14) * 0.5
	c.button(Rect2(box.position + Vector2(36, 168), Vector2(bw, 56)), "CANCEL", func() -> void: confirming = false, false, true, "confirm_cancel")
	c.warn_button(Rect2(box.position + Vector2(50 + bw, 168), Vector2(bw, 56)), "Reset all", _reset_all, "confirm_reset")
	c.focus_ring(["confirm_cancel", "confirm_reset"][confirm_focus])
	if not touch_ui():
		c.caps(Vector2(box.position.x + 36, box.end.y - 26), "←→ choose   ⏎ select   esc cancel", DIM, 13)
	c.end_layer()


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		hover = mb.position
		if mb.pressed and not confirming and _grab.has_area() and _grab.has_point(mb.position):
			_dragging = true
			_set_from_x(mb.position.x)
			accept_event()
			return
		if not mb.pressed and _dragging:
			_dragging = false
			accept_event()
			return
	var mm := event as InputEventMouseMotion
	if mm != null and _dragging:
		hover = mm.position
		if not (mm.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_dragging = false
		else:
			_set_from_x(mm.position.x)
		accept_event()
		return
	if not confirming and _garage.pointer(self, event):
		accept_event()
		return
	super._gui_input(event)


func _set_from_x(x: float) -> void:
	var i := selected_row()
	if not _track.has_area():
		return
	var lo := schema.min_value(i)
	var hi := schema.max_value(i)
	var t := clampf((x - _track.position.x) / maxf(_track.size.x, 1.0), 0.0, 1.0)
	var v := lo + t * (hi - lo)
	v = clampf(lo + snappedf(v - lo, schema.step(i)), lo, hi)
	if not is_equal_approx(v, schema.value(i)):
		schema.set_value(i, v)
	status = ""


func _step(i: int, direction: float) -> void:
	var scale := 10.0 if Input.is_key_pressed(KEY_SHIFT) else (0.1 if Input.is_key_pressed(KEY_ALT) else 1.0)
	schema.nudge(i, direction, scale)
	status = ""


func _set_toggle(v: int, i: int) -> void:
	schema.set_value(i, float(v))
	status = ""


func _draw_garage() -> void:
	var full := screen_rect()
	var dark := a(Color(INK, 0.98))
	var clear := Color(INK, 0)
	var top := full.position.y
	var bottom := full.end.y
	var left := full.position.x
	var right := full.end.x
	var split := size.x * 0.34
	draw_polygon(PackedVector2Array([Vector2(left, top), Vector2(right, top), Vector2(right, 196), Vector2(left, 196)]), PackedColorArray([dark, dark, clear, clear]))
	draw_polygon(PackedVector2Array([Vector2(left, bottom), Vector2(right, bottom), Vector2(right, bottom - 325), Vector2(left, bottom - 325)]), PackedColorArray([dark, dark, clear, clear]))
	draw_colored_polygon(PackedVector2Array([Vector2(left, top), Vector2(split, top), Vector2(split - 32, bottom), Vector2(left, bottom)]), a(INK))
	wordmark(Vector2(MARGIN, 72))
	var end := size.x - MARGIN
	var start := split + 16.0
	var avail := end - start
	var save := Rect2(end - 276, 30, 142, 58)
	button(Rect2(end - 118, 30, 118, 58), "Done", func() -> void: visible = false, false, true, "close")
	button(save, "Save", _save, true, not confirming, "save")
	button(Rect2(save.position.x - 158, 30, 142, 58), "Reset all", _ask_reset, false, _can_reset_all(), "reset_all")
	var title := status if status != "" else schema.car_name().to_upper() + ("   /   Unsaved" if schema.unsaved else "")
	headline(Vector2(start, 68), Graphite.fit(title.to_upper(), Graphite.display(), 21, avail - 460), 21, Graphite.RED if status.begins_with("Save failed") else TEXT)
	_garage.parts(self)
	_garage_menu(split - 58.0)
	_garage_editor(start, end)


func _garage_menu(end: float) -> void:
	var cats := _categories()
	var row := selected_row()
	var fields := _rows()
	var tabs := {}
	if _category_name() == "Feedback":
		for i: int in fields:
			var sub := schema.group(i)
			if not tabs.has(sub):
				tabs[sub] = []
			tabs[sub].append(i)
		fields = tabs[schema.group(row)]
	var count := fields.size()
	var limit := 4 if count > 5 else 5
	var page := fields.find(row) / limit
	var start := page * limit
	var stop := mini(start + limit, count)
	var lines := cats.size() + stop - start + int(count > limit) + int(not tabs.is_empty())
	var y := 112.0
	var pitch := minf((size.y - y - 30.0) / lines, 68.0)
	var x := MARGIN
	var w := end - x
	var px := clampi(roundi(pitch * 0.47), 19, 26)
	var small := clampi(roundi(pitch * 0.405), 17, 22)
	for j in cats.size():
		var name: String = cats[j]
		var on := j == category
		var r := Rect2(x, y, w, pitch)
		var over := hit(r, set_category.bind(j), "section:" + name)
		if on:
			pill(Rect2(-offset_left - 12, y, end + offset_left + 12, pitch), TEXT)
		elif over:
			pill(r, Color(1, 1, 1, 0.12))
		var color := INK if on else TEXT
		var base := y + pitch * 0.5
		heading(Vector2(x, base + px * 0.33), name, roundi(px * 0.9), color, w - 60)
		var list: Array = _garage.groups[name]
		var changed := list.any(schema.changed)
		var badge := ("* " if changed else "") + "%02d" % list.size()
		Graphite.text_r(self, Vector2(end - 6, base + 7), badge, Graphite.display(), 23, a(color, 0.8))
		y += pitch
		if not on:
			draw_line(Vector2(x, y), Vector2(end, y), a(Color(1, 1, 1, 0.16)))
			continue
		if not tabs.is_empty():
			var tw := w / tabs.size()
			var tx := x
			for sub: String in tabs:
				var tr := Rect2(tx, y + 3, tw, pitch - 6)
				hit(tr, select_field.bind(schema.field(tabs[sub][0])), "sub:" + sub)
				stamp(tr, GarageSetup.FEEDBACK.get(sub, sub), 18, Color("#414145") if schema.group(row) == sub else INK, TEXT)
				tx += tw
			y += pitch
		for k in range(start, stop):
			var f: int = fields[k]
			var rr := Rect2(x, y, w, pitch)
			var hovered := hit(rr, select_field.bind(schema.field(f)), "field:" + schema.field(f))
			var col := TEXT if row == f or hovered else Graphite.SOFT
			if row == f:
				pill(Rect2(x, y + pitch * 0.3, 7, pitch * 0.4), TEXT)
			var val := _garage_value(f) + (" *" if schema.changed(f) else "")
			var vw := Graphite.width(Graphite.title(700), val, small)
			var pos := Vector2(x + 18, rr.get_center().y + small * 0.35)
			var font := Graphite.title(800 if row == f else 550)
			Graphite.text(self, pos, Graphite.fit(schema.label(f), font, small, w - vw - 36.0), font, small, a(col))
			Graphite.text_r(self, Vector2(end - 6, pos.y), val, Graphite.title(700), small, a(col))
			y += pitch
			draw_line(Vector2(x, y), Vector2(end, y), a(Color(1, 1, 1, 0.16)))
		if count > limit:
			var pages := ceili(count / float(limit))
			for dir in [-1, 1]:
				var next := posmod(page + dir, pages) * limit
				var ar := Rect2(x if dir < 0 else end - w * 0.25, y + 2, w * 0.25, pitch - 4)
				hit(ar, select_field.bind(schema.field(fields[next])), "page:%d" % dir)
				stamp(ar, "←" if dir < 0 else "→", 23, Color("#222327"), TEXT)
			label_c(Vector2(x + w * 0.5, y + pitch * 0.5 + 6), "%d–%d / %d" % [start + 1, stop, count], 16, TEXT)
			y += pitch


func _fixed_shift(row: int) -> bool:
	return schema.car.tuning.gear_ratios.size() == 1 and schema.field(row) in ["shift_up_rpm", "shift_down_rpm"]


func _garage_value(row: int) -> String:
	if _fixed_shift(row):
		return "Single speed"
	if schema.field(row) in ["rear_steer_low", "rear_steer_high"]:
		return "%.1f%%" % (schema.value(row) * schema.display_scale(row))
	var unit := schema.unit(row)
	var separator := "" if unit in ["", "°", "%", "×", ":1"] else " "
	return schema.display(row) + separator + unit


func _garage_editor(x0: float, x1: float) -> void:
	var row := selected_row()
	_grab = Rect2()
	_track = Rect2()
	var w := x1 - x0
	var y := size.y - 160.0
	var value := _garage_value(row)
	# Preserve the case of units such as kN/m and N·m beside the display digits.
	var unit := schema.unit(row)
	var unit_width := 0.0
	if unit != "" and value.ends_with(" " + unit):
		value = value.trim_suffix(" " + unit)
		var font := Graphite.mono(700)
		unit_width = Graphite.width(font, unit, 24) + 12.0
		Graphite.over_scene(self, Vector2(x1 - unit_width + 6, y), unit, font, 24, a(TEXT))
	var px := Graphite.display_size(value, 46, w * 0.48 - unit_width)
	var vw := Graphite.width(Graphite.display(), value, px) + unit_width
	headline(Vector2(x1 - vw - 6, y), value, px)
	var title := schema.label(row).to_upper()
	headline(Vector2(x0, y), title, Graphite.display_size(title, 34, w - vw - 32))
	var cy := y + 49.0
	if _fixed_shift(row):
		Graphite.text(self, Vector2(x0, cy + 8), "Shift points apply to cars with multiple gears.", Graphite.title(550), 22, a(TEXT))
		return
	if schema.is_toggle(row):
		segmented("garage_toggle", Rect2(x0, cy - 26, w, 52), ["OFF", "ON"], int(schema.value(row)), _set_toggle.bind(row))
	else:
		var lo := schema.min_value(row)
		var span := maxf(0.00001, schema.max_value(row) - lo)
		_track = Rect2(x0 + 94.0, cy - 5.0, w - 188.0, 10)
		_grab = _track.grow(24)
		var frac := clampf((schema.value(row) - lo) / span, 0.0, 1.0)
		pill(_track, Color("#535357"))
		pill(Rect2(_track.position, Vector2(_track.size.x * frac, 10)), TEXT)
		var dx := _track.position.x + _track.size.x * frac
		pill(Rect2(dx - 10, cy - 22, 20, 44), INK)
		pill(Rect2(dx - 7, cy - 19, 14, 38), Color.WHITE)
		button(Rect2(x0, cy - 26, 62, 52), "−", _step.bind(row, -1.0), false, true, "less")
		button(Rect2(x1 - 62, cy - 26, 62, 52), "+", _step.bind(row, 1.0), false, true, "more")
	var lines := Graphite.wrap(schema.help(row), Graphite.title(550), 21, w - 290)
	for i in mini(2, lines.size()):
		Graphite.text(self, Vector2(x0, y + 110 + i * 25), lines[i], Graphite.title(550), 21, a(TEXT))
	button(Rect2(x1 - 267, y + 89, 100, 48), "Reset", _reset_row.bind(row), false, schema.changed(row), "reset")
	button(Rect2(x1 - 154, y + 89, 154, 48), "Reset section", _reset_section, false, true, "reset_section")
