class_name MenuDraw
extends Control

const TEXT := Graphite.CREAM
const INK := Graphite.BLACK
const DIM := Graphite.DIM
const FAINT := Graphite.FAINT
const ACCENT := Graphite.AMBER
const GOOD := Graphite.GREEN
const MARGIN := 60.0
const ROW_H := 50.0
const ROW_PITCH := 55.0
const PAD := 18.0
const PILL_W := 16.0
const PILL_Z := 0.62
const LIGHT_PILL := [Color(1, 1, 1), Graphite.AMBER, Graphite.NIGHT, Color("#87cdeb")]
const LIGHT_NAMES := ["SUNNY", "GOLDEN", "NIGHT", "RAIN"]

var hover := Vector2(-1, -1)
var springs := Graphite.Springs.new()
var glass: Graphite.Glass
var _hits: Array = []
var _fade := 1.0
var _xf := Transform2D.IDENTITY
var _live := true
var _ringed := ""
var _phone_chip := Rect2()
var _phone_rows: Array = []
var _phone_list: Array[LocalPlayer] = []
var _phone_rows_at := -1000
## The arrow keys were used after the mouse, so the keyboard needs to see its place too.
static var _keys_used := false


func _init() -> void:
	glass = Graphite.Glass.new(self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and glass != null:
		glass.release()


func _process(delta: float) -> void:
	springs.step(delta)
	_update(delta)
	if visible:
		queue_redraw()


func _update(_delta: float) -> void:
	pass


func touch_ui() -> bool:
	var d: DriveScene = get("drive")
	if d == null:
		d = DriveScene.current
	return d != null and d.receiver != null and d.receiver.local


func spring(key: String, target: float, omega := PILL_W, zeta := PILL_Z) -> float:
	return springs.value(key, target, omega, zeta)


func _begin() -> void:
	_hits.clear()
	glass.clear()
	Graphite.tune_glass(get_viewport())
	_fade = 1.0
	_xf = Transform2D.IDENTITY
	_live = true


func layer(alpha: float, offset: Vector2, scale_by := 1.0, pivot := Vector2.ZERO, live := true) -> void:
	_fade = clampf(alpha, 0.0, 1.0)
	_xf = Transform2D(0.0, Vector2(scale_by, scale_by), 0.0, pivot + offset - pivot * scale_by)
	_live = live
	draw_set_transform_matrix(_xf)


func end_layer() -> void:
	_fade = 1.0
	_xf = Transform2D.IDENTITY
	_live = true
	draw_set_transform_matrix(_xf)


func a(c: Color, k := 1.0) -> Color:
	return Color(c.r, c.g, c.b, c.a * _fade * k)


func hit(r: Rect2, action: Callable, key := "") -> bool:
	if not _live:
		return false
	var gr := Rect2(_xf * r.position, r.size * _xf.get_scale())
	_hits.append([gr, action, key])
	return gr.has_point(hover)


func click_at(p: Vector2) -> bool:
	for i in range(_hits.size() - 1, -1, -1):
		var h: Array = _hits[i]
		if (h[0] as Rect2).has_point(p):
			if String(h[2]) != "":
				springs.kick("press:" + String(h[2]), 0.9)
			(h[1] as Callable).call()
			return true
	return false


func over_hit(p: Vector2) -> bool:
	for h: Array in _hits:
		if (h[0] as Rect2).has_point(p):
			return true
	return false


## Whether to show what Enter or the phone's Select will press.
func shows_focus() -> bool:
	var d := DriveScene.current
	return not touch_ui() and (_keys_used or (d != null and d.receiver != null and d.receiver.connected))


## The frame around the focused control, easy to find from across the room. Draws where
## the layer is.
func ring(r: Rect2) -> void:
	if not shows_focus():
		return
	draw_rect(r.grow(7), a(INK), false, 8.0)
	draw_rect(r.grow(7), a(ACCENT), false, 4.0)


## The ring around a control drawn with hit(), by its key. It slides from one to the next.
## Call it after everything else. `group` starts it afresh where sliding makes no sense.
func focus_ring(key: String, group := "") -> void:
	if key == "" or not shows_focus():
		_ringed = ""
		return
	for i in range(_hits.size() - 1, -1, -1):
		if _hits[i][2] != key:
			continue
		var to: Rect2 = _hits[i][0]
		var parts := {"ring_x": to.position.x, "ring_y": to.position.y, "ring_w": to.size.x, "ring_h": to.size.y}
		if _ringed != "at " + group:
			_ringed = "at " + group
			for part: String in parts:
				springs.snap(part, parts[part])
		var at := {}
		for part: String in parts:
			at[part] = spring(part, parts[part], 34.0, 0.95)
		end_layer()
		ring(Rect2(at.ring_x, at.ring_y, at.ring_w, at.ring_h))
		return


func press(key: String) -> float:
	return spring("press:" + key, 1.0, 22.0, 0.45)


func label(pos: Vector2, s: String, size: int, color: Color, weight := 500, max_w := -1.0) -> void:
	var f := Graphite.mono(weight)
	Graphite.text(self, pos, Graphite.fit(s, f, size, max_w) if max_w > 0.0 else s, f, size, a(color))


func label_c(pos: Vector2, s: String, size: int, color: Color, weight := 500) -> void:
	Graphite.text_c(self, pos, s, Graphite.mono(weight), size, a(color))


func label_r(pos: Vector2, s: String, size: int, color: Color, weight := 500) -> void:
	Graphite.text_r(self, pos, s, Graphite.mono(weight), size, a(color))


func caps(pos: Vector2, s: String, color := DIM, size := 15) -> void:
	Graphite.text(self, pos, s.to_upper(), Graphite.caps(), size, a(color))


func caps_r(pos: Vector2, s: String, color := DIM, size := 15) -> void:
	Graphite.text_r(self, pos, s.to_upper(), Graphite.caps(), size, a(color))


func caps_c(pos: Vector2, s: String, color := DIM, size := 15) -> void:
	Graphite.text_c(self, pos, s.to_upper(), Graphite.caps(), size, a(color))


func heading(pos: Vector2, s: String, size: int, color := TEXT, max_w := -1.0) -> void:
	var f := Graphite.display()
	var text := s.to_upper()
	Graphite.text(self, pos, Graphite.fit(text, f, size, max_w) if max_w > 0.0 else text, f, size, a(color))


## Custom names, mixed-case units and explanatory messages use the text face.
func caption(pos: Vector2, s: String, size: int, max_w: float, color := TEXT) -> void:
	var f := Graphite.title()
	Graphite.text(self, pos, Graphite.fit(s, f, size, max_w), f, size, a(color))


func heading_width(s: String, size: int) -> float:
	return Graphite.width(Graphite.display(), s.to_upper(), size)


func panel(r: Rect2, tint := Graphite.GLASS) -> void:
	draw_rect(r, a(Color(INK, minf(0.98, tint + 0.23))))


func pill(r: Rect2, col: Color) -> void:
	Graphite.tape(self, r, a(col))


func headline(pos: Vector2, s: String, px: int, color := TEXT) -> void:
	Graphite.over_scene(self, pos, s.to_upper(), Graphite.display(), px, a(color))


func stamp(r: Rect2, text: String, px: int, bg := TEXT, fg := INK) -> void:
	pill(r, bg)
	var title := text.to_upper()
	var fs := Graphite.display_size(title, roundi(px * 0.89), r.size.x - 16.0)
	Graphite.text_c(self, r.get_center() + Vector2(0, fs * 0.36), title, Graphite.display(), fs, a(fg))


func wordmark(at: Vector2) -> void:
	headline(at + Vector2(-1, -2), "ROADSTER RACING", 33, Color.WHITE)


func screen_rect() -> Rect2:
	return Rect2(Vector2(-offset_left, -offset_top), size + Vector2(offset_left - offset_right, offset_top - offset_bottom))


func scrim(k := 0.45) -> void:
	draw_rect(screen_rect(), a(Color(0, 0, 0, k)))


func _scaled(r: Rect2, s: float) -> Rect2:
	return Rect2(r.get_center() - r.size * s * 0.5, r.size * s)


func button(r: Rect2, text: String, action: Callable, primary := false, enabled := true, key := "") -> void:
	var k := key if key != "" else text
	var over := enabled and hit(r, action, k)
	var rr := _scaled(r, press(k))
	var px := 26 if r.size.y >= 64 else (21 if r.size.y >= 50 else 17)
	if primary:
		pill(Rect2(rr.position + Vector2(0, 5), rr.size), INK)
		stamp(rr, text.to_upper(), px, (Color.WHITE if over else TEXT) if enabled else DIM)
	else:
		stamp(rr, text, px, Color("#383940") if over else Color("#24252a"), TEXT if enabled else FAINT)


func warn_button(r: Rect2, text: String, action: Callable, key := "") -> void:
	var k := key if key != "" else text
	var over := hit(r, action, k)
	var rr := _scaled(r, press(k))
	pill(Rect2(rr.position + Vector2(0, 5), rr.size), INK)
	stamp(rr, text.to_upper(), 21, ACCENT.lightened(0.12) if over else ACCENT)


func round_button(c: Vector2, radius: float, glyph: String, action: Callable, key: String) -> void:
	var r := Rect2(c - Vector2(radius, radius), Vector2(radius, radius) * 2.0)
	var over := hit(r, action, key)
	var s := press(key)
	pill(_scaled(r, s), Color(1, 1, 1, 0.2 if over else 0.12))
	Graphite.text_c(self, c + Vector2(0, 7), glyph, Graphite.mono(700), 20, a(TEXT))


func stepper(r: Rect2, title: String, value: String, focused: bool, on_left: Callable, on_right: Callable, on_focus: Callable) -> void:
	hit(r, on_focus, "row:" + title)
	var cy := r.get_center().y
	caps(Vector2(r.position.x + 16, cy + 6), title, TEXT if focused else DIM, 16)
	var right := Vector2(r.end.x - 16 - 20, cy)
	var left := Vector2(right.x - 20 - 132 - 20, cy)
	round_button(left, 20, "‹", on_left, "less:" + title)
	round_button(right, 20, "›", on_right, "more:" + title)
	label_c(Vector2((left.x + right.x) * 0.5, cy + 6), value.to_upper(), 17, TEXT, 700)


func row(r: Rect2, left: String, right: String, on: float, enabled := true, right_col := Color.TRANSPARENT, lead := 0.0) -> void:
	var cy := r.position.y + r.size.y * 0.5 + 6
	var weight := 700 if on > 0.5 else 500
	var col := row_color(on, enabled)
	var fl := Graphite.title(weight)
	var right_w := Graphite.width(fl, right, 17)
	var x := r.position.x + 20 + lead
	var max_left := r.end.x - x - 20.0 - right_w - 24.0
	var l := Graphite.fit(left, fl, 17, max_left)
	var lw := Graphite.width(fl, l, 17)
	Graphite.text(self, Vector2(x, cy), l, fl, 17, a(col))
	var rc := col if right_col.a <= 0.0 else right_col.lerp(Graphite.INK, on)
	Graphite.text(self, Vector2(r.end.x - 20 - right_w, cy), right, fl, 17, a(rc))
	if right != "":
		Graphite.leader(self, x + lw + 12, r.end.x - 20 - right_w - 12, cy - 1, a(Graphite.LEADER.lerp(Graphite.LEADER_ON, on)))


func row_color(on: float, enabled := true) -> Color:
	return (Color(0.902, 0.902, 0.902) if enabled else FAINT).lerp(Graphite.INK, on)


func data_row(x0: float, x1: float, y: float, key: String, value: String, value_col := TEXT, size := 16) -> void:
	var fk := Graphite.mono(500)
	var fv := Graphite.mono(700)
	var vw := Graphite.width(fv, value, size)
	var kw := Graphite.width(fk, key, size)
	var v := value
	if vw > x1 - x0 - kw - 24:
		v = Graphite.fit(value, fv, size, x1 - x0 - kw - 24)
		vw = Graphite.width(fv, v, size)
	Graphite.text(self, Vector2(x0, y), key, fk, size, a(DIM))
	Graphite.text(self, Vector2(x1 - vw, y), v, fv, size, a(value_col))
	Graphite.leader(self, x0 + kw + 12, x1 - vw - 12, y - 1, a(Graphite.LEADER))


func select_list(key: String, x: float, y: float, w: float, items: Array, selected: int, pick: Callable) -> float:
	var sel_y := spring(key, y + selected * ROW_PITCH)
	if selected >= 0:
		pill(Rect2(Vector2(x, sel_y), Vector2(w, ROW_H)), TEXT)
	for i in items.size():
		var it: Array = items[i]
		var r := Rect2(Vector2(x, y + i * ROW_PITCH), Vector2(w, ROW_H))
		var enabled: bool = it[2] if it.size() > 2 else true
		var over := hit(r, pick.bind(i), "%s:%d" % [key, i])
		var on := clampf(1.0 - absf(sel_y - r.position.y) / ROW_PITCH, 0.0, 1.0) if selected >= 0 else 0.0
		if over and i != selected:
			pill(r, Color(1, 1, 1, 0.07))
		row(r, String(it[0]), String(it[1]), on, enabled)
	return y + items.size() * ROW_PITCH


func segmented(key: String, r: Rect2, labels: Array, selected: int, pick: Callable, pill_cols := [], size := 15, icon := Callable()) -> void:
	pill(r, Color(INK, 0.9))
	var inner := r.grow(-4.0)
	var w := inner.size.x / labels.size()
	var px := clampf(spring(key, inner.position.x + selected * w), inner.position.x, inner.end.x - w)
	var col: Color = TEXT
	if not pill_cols.is_empty():
		var fr := clampf((px - inner.position.x) / w, 0.0, labels.size() - 1.0)
		var i0 := floori(fr)
		var i1 := mini(i0 + 1, labels.size() - 1)
		col = (pill_cols[i0] as Color).lerp(pill_cols[i1], fr - i0)
	pill(Rect2(Vector2(px, inner.position.y), Vector2(w, inner.size.y)), col)
	for i in labels.size():
		var cell := Rect2(Vector2(inner.position.x + i * w, inner.position.y), Vector2(w, inner.size.y))
		var over := hit(cell, pick.bind(i), "%s:%d" % [key, i])
		var on := clampf(1.0 - absf(px - cell.position.x) / w, 0.0, 1.0)
		var base := Color(0.81, 0.81, 0.81) if not over or i == selected else TEXT
		var c := cell.get_center()
		if icon.is_valid():
			c.x += float(icon.call(i, c, Graphite.width(Graphite.caps(), String(labels[i]), size), a(base.lerp(Graphite.INK, on))))
		Graphite.text_c(self, Vector2(c.x, c.y + size * 0.36), String(labels[i]), Graphite.caps(), size, a(base.lerp(Graphite.INK, on)))


## Draws how a split divides the screen, left of a segmented() label, and returns how far
## the label moves to make room.
func _split_icon(i: int, c: Vector2, label_w: float, col: Color) -> float:
	var direction: String = LocalPlayers.DIRECTIONS[i]
	if direction == LocalPlayers.AUTO:
		return 0.0
	var r := Rect2(c.x - label_w * 0.5 - 11.0, c.y - 6.0, 16.0, 12.0)
	draw_rect(r, col, false, 2.0)
	if direction == LocalPlayers.HORIZONTAL:
		draw_line(Vector2(r.position.x, c.y), Vector2(r.end.x, c.y), col, 2.0)
	else:
		draw_line(Vector2(r.get_center().x, r.position.y), Vector2(r.get_center().x, r.end.y), col, 2.0)
	return 11.0


func toast_pill(text: String, k: float, up := 230.0, dot := ACCENT) -> void:
	var tw := Graphite.width(Graphite.mono(700), text, 17) + 76.0
	var r := Rect2(Vector2(size.x * 0.5 - tw * 0.5, size.y - up), Vector2(tw, 54))
	layer(k, Vector2(0, (1.0 - k) * 16.0), 0.94 + 0.06 * k, r.get_center())
	pill(r, Color(INK, 0.98))
	draw_circle(Vector2(r.position.x + 30, r.get_center().y), 5.0, a(dot), true, -1.0, true)
	label(Vector2(r.position.x + 48, r.get_center().y + 6), text, 17, TEXT, 700)
	end_layer()


func top_bar(step: int, sub := "", back_action := Callable()) -> void:
	var d: DriveScene = get("drive")
	var y := 40.0
	var x := MARGIN
	if back_action.is_valid():
		_back_chevron(Rect2(x, y, 52, 52), back_action)
		x += 70.0
	else:
		wordmark(Vector2(x, y + 38))
		x += heading_width("ROADSTER RACING", 33) + 34.0
	if not d.receiver.local:
		_pair_chip(y, d.players.phones().size(), x)
	var labels := ["Car", "Track" if sub == "" else sub, "Mode"]
	var first := maxf(size.x * 0.5 - 180.0, x + 164.0)
	var pitch := minf(142.0, (size.x - MARGIN - 160.0 - first) / labels.size())
	for i in labels.size():
		var r := Rect2(first + pitch * i, y - 5.0, pitch, 60.0)
		var over := hit(r, _pick_step.bind(i), "tabs:%d" % i)
		var tw := heading_width(labels[i], 22)
		var tx := r.get_center().x - tw * 0.5
		headline(Vector2(tx, y + 34), labels[i], 22, TEXT if i == step or over else Graphite.SOFT)
		if i == step:
			pill(Rect2(tx, y + 48, tw, 5), TEXT)
	var gear := Rect2(size.x - MARGIN - 145.0, y - 5, 145, 60)
	var hovered := hit(gear, _open_settings, "gear")
	headline(Vector2(gear.position.x + 18, y + 34), "Settings", 22, Color.WHITE if hovered else TEXT)


func _back_chevron(r: Rect2, action: Callable) -> void:
	var over := hit(r, action, "top_back")
	var s := press("top_back")
	var c := r.get_center()
	pill(_scaled(r, s), Color("#383940") if over else Color(INK, 0.88))
	var k := 7.0 * s
	draw_polyline(PackedVector2Array([c + Vector2(k * 0.45, -k), c + Vector2(-k * 0.55, 0), c + Vector2(k * 0.45, k)]), a(TEXT), 3.0, true)


func _pair_chip(y: float, phones: int, tx: float) -> void:
	var linked := phones > 0
	var chip_text := "%d players" % phones if phones > 1 else ("Phone" if linked else "Pair phone")
	var chip := Rect2(Vector2(tx, y + 9), Vector2(Graphite.width(Graphite.caps(), chip_text.to_upper(), 13) + 46, 32))
	if not linked:
		var over := hit(chip, _toggle_pairing, "pair")
		var on := _pairing_open()
		pill(_scaled(chip, press("pair")), Color(1, 1, 1, 0.92 if on else (0.16 if over else 0.1)))
		draw_circle(Vector2(chip.position.x + 18, chip.get_center().y), 4.5, a(Graphite.INK if on else ACCENT), true, -1.0, true)
		caps(Vector2(chip.position.x + 31, chip.get_center().y + 5), chip_text, Graphite.INK if on else TEXT, 13)
	else:
		var over := hit(chip, _toggle_phone, "phone")
		var on := _phone_open()
		if on or over:
			pill(_scaled(chip, press("phone")), Color(1, 1, 1, 0.92 if on else 0.16))
		draw_circle(Vector2(chip.position.x + 18, chip.get_center().y), 4.5, a(Graphite.GREEN), true, -1.0, true)
		caps(Vector2(chip.position.x + 31, chip.get_center().y + 5), chip_text, Graphite.INK if on else (TEXT if over else Graphite.SOFT), 13)
	_phone_chip = chip


func _phone_card() -> void:
	var players := (get("drive") as DriveScene).players
	var phones := players.phones()
	var open := _phone_open()
	var k := spring("phone_card", 1.0 if open else 0.0, 20.0, 0.78)
	if not open and k < 0.01:
		return
	# Read the rows twice a second, and at once when someone joins or leaves. The last
	# ones stay while the card closes.
	if not phones.is_empty() and (phones != _phone_list or Time.get_ticks_msec() - _phone_rows_at > 500):
		_phone_rows_at = Time.get_ticks_msec()
		_phone_list = phones
		_phone_rows = _one_phone(phones[0].receiver) if _single_phone() else phones.map(_phone_link)
	var single := _single_phone()
	var add := players.can_add()
	var h := 156 + 34 * _phone_rows.size() if single else 78 + 48 * _phone_rows.size()
	var r := Rect2(_phone_chip.position + Vector2(0, 44), Vector2(380 if single else 500, h + (62 if add else 0)))
	var pivot := Vector2(_phone_chip.get_center().x, r.position.y)
	layer(k, Vector2(0, (1.0 - k) * -10.0), lerpf(0.94, 1.0, k), pivot, open)
	hit(screen_rect(), _toggle_phone)
	hit(r, func() -> void: pass)
	panel(r, 0.75)
	Graphite.outline(self, r, a(Graphite.HAIRLINE), 0.0)
	heading(r.position + Vector2(24, 42), "iPhone connected" if single else "%d of %d connected" % [_phone_list.size(), LocalPlayers.MAX], 22)
	var y := r.position.y + 78.0
	if single:
		for entry: Array in _phone_rows:
			data_row(r.position.x + 24, r.end.x - 24, y, entry[0], entry[1])
			y += 34.0
	else:
		for i in _phone_list.size():
			var p := _phone_list[i]
			draw_circle(Vector2(r.position.x + 32, y), 7.0, a(p.color()), true, -1.0, true)
			caps(Vector2(r.position.x + 52, y + 6), p.title(), TEXT, 16)
			label_r(Vector2(r.end.x - 164, y + 5), _phone_rows[i], 14, DIM)
			button(Rect2(r.end.x - 148, y - 18, 124, 36), "Disconnect", _disconnect_phone.bind(p.index), false, true, "disconnect:%d" % p.index)
			y += 48.0
	var action := Rect2(r.position.x + 24, r.end.y - 76, r.size.x - 48, 50)
	if single:
		warn_button(action, "Disconnect", _disconnect_phone.bind(_phone_list[0].index), "disconnect:0")
		action.position.y -= 62.0
	if add:
		button(action, "Add a player", _add_player, false, true, "add")
	end_layer()


## Alone, player 1's phone gets the card with its details.
func _single_phone() -> bool:
	return _phone_list.is_empty() or (_phone_list.size() == 1 and _phone_list[0].index == 0)


func _one_phone(receiver: PhoneReceiver) -> Array:
	var rows := [["Connection", receiver.link_title()]]
	if receiver.link_title() == "Wi-Fi":
		rows.append(["Address", receiver.peer_ip])
	var delay: Dictionary = receiver.latencies().get(receiver.link, {})
	if not delay.is_empty():
		rows.append(["Input delay", "%.1f ms" % float(delay["p50"])])
	return rows


func _phone_link(p: LocalPlayer) -> String:
	var delay: Dictionary = p.receiver.latencies().get(p.receiver.link, {})
	return p.receiver.link_title() + ("  %.1f ms" % float(delay["p50"]) if not delay.is_empty() else "")


func _phone_open() -> bool:
	return false


func _toggle_phone() -> void:
	pass


func _disconnect_phone(_index: int) -> void:
	pass


func _add_player() -> void:
	pass


func _pairing_open() -> bool:
	return false


func _toggle_pairing() -> void:
	pass


func _pick_step(i: int) -> void:
	var d: DriveScene = get("drive")
	d.menu.set_screen(FrontEnd.SCREENS[i])


func _open_settings() -> void:
	var d: DriveScene = get("drive")
	d.settings_panel.open()


func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_keys_used = false


func _gui_input(event: InputEvent) -> void:
	var mm := event as InputEventMouseMotion
	if mm != null:
		hover = mm.position
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		hover = mb.position
		if click_at(mb.position):
			accept_event()
