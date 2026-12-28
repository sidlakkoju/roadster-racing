class_name TrackSketch
extends MenuDraw

const HEADER := 110.0
const FOOTER := 150.0
const MIN_STEP := 4.0
const GRID := 40.0
## How long a finished drawing rests before its track starts building.
const AHEAD_DELAY := 0.25
const HINTS := ["drag to draw", "1 2 3 length", "⌫ clear", "⏎ save", "esc back"]

var drive: DriveScene
var stroke := PackedVector2Array()
var cleaned := PackedVector2Array()
var crossing_marks: Array = []
var length_index := 1
var drawing := false
var message := ""
var error := false
var result := {}

var _draft := UserTracks.new()
var _name_edit: LineEdit
var _shown := false
## Time until the drawing's track starts building ahead of Save, or -1.
var _ahead_in := -1.0
var _remote_scale := 1.0
var _remote_offset := Vector2.ZERO


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_name_edit = MenuUi.name_field()
	_name_edit.placeholder_text = "Track name"
	_name_edit.text_submitted.connect(func(_t: String) -> void: save())
	add_child(_name_edit)


func menu() -> FrontEnd:
	return drive.menu


func _update(delta: float) -> void:
	var show := menu().active and menu().screen == FrontEnd.DRAW and not drive.settings_panel.visible
	if show and not _shown:
		begin()
		springs.snap("open", 0.0)
	if not show and _shown:
		_name_edit.release_focus()
		_ahead_in = -1.0
		# Saving left the build for the menu to take over.
		if drive.ahead_id() != menu().scene_track_id():
			drive.drop_ahead()
	_shown = show
	visible = show
	if _ahead_in >= 0.0 and show:
		_ahead_in -= delta
		if _ahead_in < 0.0:
			drive.build_ahead(_draft.draft())
	if visible:
		var k := springs.peek("open", 1.0)
		_name_edit.position = Vector2(_name_x(), size.y - 42.0 - 64.0 + (1.0 - k) * 14.0)
		_name_edit.size = Vector2(_name_w(), 64)
		_name_edit.modulate.a = clampf(k, 0.0, 1.0)


func begin() -> void:
	clear()
	_name_edit.text = UserTracks.next_name()


func clear() -> void:
	stroke.clear()
	cleaned.clear()
	crossing_marks.clear()
	result = {}
	_draft = UserTracks.new()
	drawing = false
	message = ""
	error = false
	_ahead_in = -1.0
	drive.drop_ahead()


func set_length(i: int) -> void:
	length_index = clampi(i, 0, UserTracks.LENGTHS.size() - 1)
	if stroke.size() >= UserTracks.MIN_STROKE:
		clean()


func length() -> float:
	return UserTracks.LENGTHS[length_index]


func canvas() -> Rect2:
	return Rect2(Vector2(0, HEADER), Vector2(size.x, size.y - HEADER - FOOTER))


func clean() -> void:
	cleaned.clear()
	crossing_marks.clear()
	result = _draft.preview(stroke, length())
	_ahead_in = -1.0
	drive.drop_ahead()
	if not result["ok"]:
		message = result["error"]
		error = true
		return
	var world: PackedVector2Array = result["outline"]
	var xf := TrackCatalog.fit(TrackCatalog.bounds(world), TrackCatalog.bounds(stroke))
	cleaned = xf * world
	for m: Array in result["crossings"]:
		crossing_marks.append([xf * Vector2(m[0], m[1]), int(m[2])])
	var bridges := crossing_marks.filter(func(m: Array) -> bool: return m[1] == 0).size()
	var tunnels := crossing_marks.size() - bridges
	var parts := PackedStringArray(["%.1f km" % (float(result["length"]) / 1000.0)])
	if crossing_marks.is_empty():
		parts.append("no crossings")
	else:
		if bridges > 0:
			parts.append("%d bridge%s" % [bridges, "" if bridges == 1 else "s"])
		if tunnels > 0:
			parts.append("%d tunnel%s" % [tunnels, "" if tunnels == 1 else "s"])
	message = "  ·  ".join(parts)
	error = false
	springs.snap("reveal", 0.0)
	_ahead_in = AHEAD_DELAY


func save() -> Dictionary:
	if result.is_empty() or not result.get("ok", false):
		_flash("Draw a loop first" if stroke.is_empty() else message)
		return {"error": message}
	var rec := _draft.save_drawing(stroke, length(), _name_edit.text)
	if rec.has("error"):
		_flash(String(rec["error"]))
		return rec
	menu().show_saved_track(UserTracks.catalog_id(rec))
	_name_edit.release_focus()
	return rec


func save_as(track_name: String) -> Dictionary:
	if track_name.strip_edges() != "":
		_name_edit.text = track_name
	return save()


func load_stroke(points: PackedVector2Array, source: Vector2) -> void:
	if not _shown:
		begin()
		_shown = true
	clear()
	var c := canvas().grow(-24.0)
	_remote_scale = minf(c.size.x / maxf(source.x, 1.0), c.size.y / maxf(source.y, 1.0))
	_remote_offset = c.get_center() - source * 0.5 * _remote_scale
	for p in points:
		stroke.append(p * _remote_scale + _remote_offset)
	if stroke.size() < UserTracks.MIN_STROKE:
		clear()
		_flash("Draw a longer loop.")
		return
	clean()


func remote_result(source: Vector2, max_points: int) -> Dictionary:
	var to_phone := func(p: Vector2) -> Vector2: return (p - _remote_offset) / maxf(_remote_scale, 1e-6)
	var flat: Array = []
	var n := cleaned.size()
	var count := mini(n, max_points)
	for k in count:
		var q: Vector2 = to_phone.call(cleaned[int(float(k) * n / count)])
		flat.append(roundi(clampf(q.x, -source.x, source.x * 2.0)))
		flat.append(roundi(clampf(q.y, -source.y, source.y * 2.0)))
	var marks: Array = []
	for m: Array in crossing_marks:
		var q: Vector2 = to_phone.call(m[0])
		marks.append([roundi(q.x), roundi(q.y), int(m[1])])
	return {
		"ok": bool(result.get("ok", false)),
		"msg": message,
		"error": error,
		"len": length_index,
		"outline": flat,
		"cross": marks,
	}


func back() -> void:
	_name_edit.release_focus()
	menu().back()


func _flash(s: String) -> void:
	message = s
	error = true
	springs.kick("shake", 1.0)


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		hover = mb.position
		if mb.pressed:
			_name_edit.release_focus()
			if click_at(mb.position):
				accept_event()
				return
			if canvas().has_point(mb.position):
				_start_stroke(mb.position)
		elif drawing:
			_end_stroke()
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm != null:
		hover = mm.position
		if drawing:
			_extend(mm.position)
		accept_event()


func _start_stroke(p: Vector2) -> void:
	clear()
	drawing = true
	stroke.append(p)


func _extend(p: Vector2) -> void:
	var c := canvas()
	p = p.clamp(c.position, c.end)
	if stroke[stroke.size() - 1].distance_to(p) >= MIN_STEP:
		stroke.append(p)


func _end_stroke() -> void:
	drawing = false
	if stroke.size() < UserTracks.MIN_STROKE:
		clear()
		return
	clean()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	var key := event as InputEventKey
	var typing := _name_edit.has_focus()
	match key.physical_keycode:
		KEY_ESCAPE:
			if _phone_open():
				_toggle_phone()
			elif typing:
				_name_edit.release_focus()
			elif not key.is_echo():
				back()
		KEY_ENTER, KEY_KP_ENTER:
			if not key.is_echo():
				save()
		KEY_1, KEY_2, KEY_3:
			if not typing:
				set_length(key.physical_keycode - KEY_1)
		KEY_LEFT, KEY_RIGHT:
			if not typing:
				set_length(length_index + (1 if key.physical_keycode == KEY_RIGHT else -1))
		KEY_DELETE, KEY_BACKSPACE, KEY_C:
			if not typing and not key.is_echo():
				clear()
		KEY_N, KEY_TAB:
			if not typing:
				_name_edit.grab_focus()
				_name_edit.select_all()
		_:
			return
	get_viewport().set_input_as_handled()


func _seg_x() -> float:
	return MARGIN + 140 + 24


func _name_x() -> float:
	return _seg_x() + 420 + 16


func _name_w() -> float:
	return clampf(size.x - MARGIN - 250 - 16 - _name_x(), 180.0, 380.0)


func _draw() -> void:
	_begin()
	var k := spring("open", 1.0, 13.0, 0.85)
	glass.panel(screen_rect(), 0.0, 0.74, clampf(k, 0.0, 1.0))
	layer(k, Vector2.ZERO)
	var c := canvas()
	var gx := fmod(c.get_center().x, GRID)
	var gy := c.position.y + fmod(c.size.y * 0.5, GRID)
	var dots := PackedVector2Array()
	var x := gx
	while x < size.x:
		var y := gy
		while y < c.end.y:
			dots.append(Vector2(x, y))
			dots.append(Vector2(x + 1.6, y))
			y += GRID
		x += GRID
	draw_multiline(dots, a(Color(1, 1, 1, 0.16)), 1.6)
	var reveal := spring("reveal", 1.0, 9.0, 0.95)
	if cleaned.size() > 1:
		var n := cleaned.size()
		var upto := clampi(int(ceil(n * clampf(reveal, 0.0, 1.0))), 2, n)
		var loop := cleaned.slice(0, upto)
		if upto >= n:
			loop.append(cleaned[0])
		draw_polyline(loop, a(Color(0, 0, 0, 0.5)), 24.0, true)
		draw_polyline(loop, a(Color(0.86, 0.86, 0.86)), 14.0, true)
		var t := (cleaned[1] - cleaned[0]).normalized()
		var nn := Vector2(-t.y, t.x) * 12.0
		draw_line(cleaned[0] - nn, cleaned[0] + nn, a(Graphite.RED), 5.0, true)
		var mk_a := clampf((reveal - 0.8) / 0.2, 0.0, 1.0)
		for m: Array in crossing_marks:
			var col: Color = MenuUi.BRIDGE if m[1] == 0 else MenuUi.TUNNEL
			draw_circle(m[0], 14.0, a(Color(0.055, 0.055, 0.055, 0.9), mk_a), true, -1.0, true)
			draw_circle(m[0], 10.0, a(col, mk_a), true, -1.0, true)
			var tag := "BRIDGE" if m[1] == 0 else "TUNNEL"
			var tw := Graphite.width(Graphite.caps(), tag, 13) + 24.0
			var pr := Rect2(m[0] + Vector2(20, -30), Vector2(tw, 28))
			pill(pr, Color(0.055, 0.055, 0.055, 0.85 * mk_a))
			caps(pr.position + Vector2(12, 19), tag, Color(col, mk_a), 13)
	if stroke.size() > 1:
		draw_polyline(stroke, a(Color(ACCENT, 0.9 if cleaned.is_empty() else 0.5)), 3.0, true)
	if stroke.is_empty():
		var t := "Draw one closed loop"
		heading(c.get_center() - Vector2(heading_width(t, 40) * 0.5, 8), t, 40, Color(1, 1, 1, 0.6))
		label_c(c.get_center() + Vector2(0, 32), "Where it crosses itself, one road goes over the other on a bridge or through a tunnel", 16, Color(1, 1, 1, 0.5))
	top_bar(1, "DRAW", back)
	_status(c)
	_footer()
	end_layer()
	_phone_card()


func _status(c: Rect2) -> void:
	var shake := springs.value("shake", 0.0, 30.0, 0.25)
	var r := Rect2(c.position + Vector2(MARGIN + shake * 10.0, 16), Vector2(480, 132))
	panel(r)
	caps(r.position + Vector2(28, 38), "New track", DIM, 14)
	var text := message
	if text == "":
		text = "Drawing…" if drawing else "Draw a loop on the grid"
	if error:
		draw_circle(r.position + Vector2(33, 66), 5.0, a(ACCENT), true, -1.0, true)
		caption(r.position + Vector2(48, 74), text, 20, r.size.x - 76, ACCENT)
	else:
		caption(r.position + Vector2(28, 74), text, 24, r.size.x - 56)
	var lx := r.position.x + 28
	var ly := r.position.y + 108
	for item: Array in [[MenuUi.BRIDGE, "Bridge"], [MenuUi.TUNNEL, "Tunnel"], [Graphite.RED, "Start line"]]:
		draw_circle(Vector2(lx + 6, ly - 5), 6.0, a(item[0]), true, -1.0, true)
		caps(Vector2(lx + 20, ly), item[1], DIM, 13)
		lx += 36 + Graphite.width(Graphite.caps(), String(item[1]).to_upper(), 13) + 14


func _footer() -> void:
	var y := size.y - 42.0 - 72.0
	button(Rect2(Vector2(MARGIN, y + 4), Vector2(140, 64)), "CLEAR", clear, false, not stroke.is_empty(), "clear")
	var labels := []
	for i in UserTracks.LENGTHS.size():
		labels.append("%s %.1f" % [String(UserTracks.LENGTH_NAMES[i]).to_upper(), UserTracks.LENGTHS[i] / 1000.0])
	segmented("length", Rect2(Vector2(_seg_x(), y + 4), Vector2(420, 64)), labels, length_index, set_length, [], 14)
	var ok: bool = result.get("ok", false)
	button(Rect2(Vector2(size.x - MARGIN - 250, y), Vector2(250, 72)), "Save track →", save, true, ok, "save")
	var hints: Array = ["drag to draw"] if touch_ui() else HINTS
	var hx := size.x * 0.5
	var total := 0.0
	for h: String in hints:
		total += Graphite.width(Graphite.caps(), h.to_upper(), 13) + 26.0
	hx -= (total - 26.0) * 0.5
	for h: String in hints:
		caps(Vector2(hx, y - 18), h, Color(1, 1, 1, 0.6), 13)
		hx += Graphite.width(Graphite.caps(), h.to_upper(), 13) + 26.0


func _phone_open() -> bool:
	return drive.menu_ui.phone_open


func _toggle_phone() -> void:
	drive.menu_ui._toggle_phone()


func _disconnect_phone(index: int) -> void:
	drive.menu_ui._disconnect_phone(index)


func _add_player() -> void:
	drive.menu_ui._add_player()


func _pairing_open() -> bool:
	return drive.menu_ui.pair_open


func _toggle_pairing() -> void:
	drive.menu_ui._toggle_pairing()
