class_name MenuUi
extends MenuDraw

const TOP := 130.0
const BOTTOM := 150.0
const LEFT_W := 500.0
const CARD_W := 440.0
const BAR_H := 72.0
const LIST_BOTTOM := 42.0
## How far the garage's row of cars is above the bottom.
const CARS_UP := 322.0
const BRIDGE := Color(0.29, 0.64, 1.0)
const TUNNEL := Color(1.0, 0.48, 0.27)
const MODE_TAGS := {"race": "Grid + AI", "free": "Timed laps", "hotlap": "Live delta", "topspeed": "4-mile runway"}

## Left and Right change these.
const VALUES := ["car", "paint", "calipers", "difficulty", "ghost", "ai_level", "opponents", "laps", "lighting"]
const ROW_TITLES := {"difficulty": "Difficulty", "ghost": "Ghost", "ai_level": "AI level", "opponents": "Opponents", "laps": "Laps", "lighting": "Lighting"}

# One square per style in Car.Rims order. The Roadster starts with two
# brake layers so its thumbnails can follow the selected caliper paint.
const WHEEL_ICONS := {
	"gt3rs": preload("res://ui/wheels/gt3rs.png"),
	"roadster": preload("res://ui/wheels/roadster.png"),
}

static var _infos := {}
static var _circuit_km := 0.0
static var _thumbs := {}

var drive: DriveScene
## What the arrows are on: a spot in lanes(), or the "manage" button of a drawn track.
var focus := "car":
	get:
		return _focus.get(place(), "")
	set(value):
		_focus[place()] = value
var _focus := {}
var _lane_spot := {}
## The mode the arrows are on. Enter picks it, because the choice decides which rows follow.
var mode_focus := ""
var _mode_seen := ""
var dialog := {}
var dialog_focus := 0
var _dragging := false
var _drag_moved := 0.0
var _scroll_drag := false
var _scroll_acc := 0.0
var _press_at := Vector2.ZERO
var _toast := ""
var _toast_t := 0.0
var _screen_seen := ""
var _list_top := 0
var _sel_seen := ""
var _name_edit: LineEdit
var _was_visible := false
var pair_open := false
## The pairing card was opened with a phone already connected: it stays while more join.
var adding := false
var pair_presence := 0.0
var phone_open := false
var _under := 1.0
## Where the build card was last drawn (in the viewport) and its title, for the page's
## busy card that stands in for it while the game can't draw (see WebPage.busy).
var build_card := Rect2()
var build_title := ""


func _ready() -> void:
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func menu() -> FrontEnd:
	return drive.menu


## Where the focus is kept: the screen, or what covers it.
func place() -> String:
	if phone_open:
		return "phone"
	if drive.picking_cars():
		return "garage"
	if drive.showroom.rims_open:
		return "rims"
	return "lineup" if drive.showroom.lineup else menu().screen


## What the arrows can reach, in lanes from top to bottom as on the screen, each from left
## to right. A list that runs down the screen is one spot: Up and Down go through it first.
func lanes() -> Array:
	var top := ["gear"] if drive.receiver.local else ["phone", "gear"]
	var roadster := menu().car_def().id == "roadster"
	match place():
		"phone":
			var out := drive.players.phones().map(func(p: LocalPlayer) -> Array: return ["disconnect:%d" % p.index])
			if drive.players.can_add():
				# As drawn: above Disconnect for one phone, below the list for more.
				out.insert(0 if _single_phone() else out.size(), ["add"])
			return out
		"rims":
			return [["rims"], ["calipers"], ["done", "brakes", "view"]] if roadster else [["rims"], ["done", "view"]]
		"lineup":
			return [top, ["car"], ["lineup"]]
		"garage":
			# Player 1's part of the screen. The others' phones move only in their own.
			var rows: Array = drive.garage.rows(drive.garage.stand_of(0))
			return [top] + rows.map(func(key: String) -> Array: return [key, "tune"] if key == "ready" else [key])
		"car":
			var buttons := ["lineup", "tune", "next"]
			if not menu().rim_options().is_empty():
				buttons.insert(1, "wheels")
			return [top, ["car"], ["paint"], buttons]
		"track":
			return [top, ["track"], ["draw"], ["next"]]
		"mode":
			return [top, ["mode"]] + _setup_rows().map(func(key: String) -> Array: return [key]) + [["next"]]
	return []


## The rows below the modes. Nothing helps the driver on the playground.
func _setup_rows() -> Array:
	if menu().mode() == "race":
		return ["difficulty", "ai_level", "opponents", "laps", "lighting"]
	if menu().track_id() == "playground":
		return ["lighting"]
	return ["difficulty", "ghost", "lighting"] if menu().mode() == "free" else ["difficulty", "lighting"]


## The columns beside a list: where an arrow goes that the lanes don't say.
func _beside(dir: String) -> String:
	var drawn := TrackCatalog.is_drawn(menu().track_id())
	match place() + ":" + focus + ":" + dir:
		"track:track:right":
			return "manage" if drawn else "next"
		"track:manage:left":
			return "track"
		"track:next:left":
			return "draw"
		"track:manage:down", "track:draw:right", "mode:mode:right":
			return "next"
		"track:manage:up":
			return "gear"
		"track:next:up":
			return "manage" if drawn else "draw"
		"mode:next:left":
			return "mode"
	return ""


## The rows can change under the focus: another car, mode, track or phone.
func _keep_focus() -> void:
	if focus == "manage" and place() == "track" and TrackCatalog.is_drawn(menu().track_id()):
		return
	for lane: Array in lanes():
		if focus in lane:
			return
	match place():
		"phone":
			# Never start on Disconnect. With nothing else, Select closes the card.
			focus = "add" if drive.players.can_add() else ""
		"lineup", "garage":
			focus = "car"
		_:
			focus = place()


func _go(dir: String) -> void:
	_keep_focus()
	var to := _beside(dir)
	if to != "":
		focus = to
		return
	var dy := int(dir == "down") - int(dir == "up")
	var dx := int(dir == "right") - int(dir == "left")
	if dy != 0 and _step_list(dy):
		return
	if dx != 0 and (focus in VALUES or (focus == "rims" and place() == "garage")):
		_change(focus, dx)
		return
	var list := lanes()
	var at := -1
	for i in list.size():
		if focus in list[i]:
			at = i
	if dx != 0:
		if at >= 0:
			focus = list[at][clampi((list[at] as Array).find(focus) + dx, 0, list[at].size() - 1)]
			_lane_spot[str(list[at])] = focus
	elif at + dy >= 0 and at + dy < list.size():
		var lane: Array = list[at + dy]
		focus = _lane_spot.get(str(lane), "gear" if "gear" in lane else lane[0])
		if focus == "track":
			_sel_seen = "" # Scroll back to it.


## True while a vertical list has another entry that way.
func _step_list(dy: int) -> bool:
	match focus:
		"track":
			var ids := TrackCatalog.ids()
			var i := ids.find(menu().track_id()) + dy
			if i >= 0 and i < ids.size():
				menu().set_value("track", ids[i])
				return true
		"mode":
			var modes := FrontEnd.MODE_NAMES.keys().filter(func(m: String) -> bool: return m in menu().modes())
			var i := modes.find(mode_focus) + dy
			if i >= 0 and i < modes.size():
				mode_focus = modes[i]
				return true
		"rims" when place() == "rims":
			var i := menu().rim_index() + dy
			if i >= 0 and i < menu().rim_options().size():
				_change("rims", dy)
				return true
	return false


## Enter, or the phone's Select. On a choice it confirms it and never does more than go on
## to the next step.
func _select() -> void:
	_keep_focus()
	springs.kick("press:" + _focus_key(), 0.9)
	if place() == "garage" and focus not in ["phone", "gear", "tune"]:
		drive.garage.select(drive.garage.stand_of(0), focus)
		return
	match focus:
		"phone":
			if drive.players.phones().is_empty():
				_toggle_pairing()
			else:
				_toggle_phone()
		"gear":
			_open_settings()
		"add":
			_add_player()
		"":
			phone_open = false
		"car":
			if drive.showroom.lineup:
				drive.showroom.lineup = false
				focus = "car"
			else:
				menu().next()
		"mode":
			if _mode_pending():
				_pick("mode", mode_focus)
			else:
				menu().next()
		"paint", "difficulty", "ghost", "ai_level", "opponents", "laps", "lighting":
			focus = "next"
		"rims", "calipers", "done":
			_close_rims()
		"brakes":
			_toggle_brakes()
		"view":
			_toggle_rim_view()
		"lineup":
			_toggle_lineup()
		"wheels":
			_open_rims()
		"tune":
			_tune()
		"draw":
			open_draw()
		"manage":
			open_dialog("manage", menu().track_id())
		"track", "next":
			menu().next()
		_:
			_disconnect_phone(int(focus.get_slice(":", 1)))


func _back() -> void:
	if phone_open:
		phone_open = false
	elif drive.picking_cars():
		drive.garage.navigate(0, "back")
	elif drive.showroom.rims_open:
		_close_rims()
	elif drive.showroom.lineup:
		drive.showroom.lineup = false
	else:
		menu().back()


## The key of the focused control's hit().
func _focus_key() -> String:
	var m := menu()
	match focus:
		"phone":
			return "pair" if drive.players.phones().is_empty() else "phone"
		"car":
			return ("tag:%d" if drive.showroom.lineup else "car_list:%d") % m.car_index()
		"paint":
			return "paint:%d" % m.paint_index()
		"rims":
			return "rims:%d" % m.rim_index()
		"calipers":
			return "calipers:%d" % m.caliper_index()
		"view":
			return "rim_view"
		"track":
			return "track:" + m.track_id()
		"mode":
			return "mode_list:%d" % FrontEnd.MODE_NAMES.keys().find(mode_focus)
		"difficulty", "ghost", "ai_level", "opponents", "laps", "lighting":
			return "row:" + String(ROW_TITLES[focus])
	return focus


func _mode_pending() -> bool:
	return menu().screen == "mode" and focus == "mode" and mode_focus != menu().mode()


func _update(delta: float) -> void:
	visible = menu().active and menu().screen != FrontEnd.DRAW and not drive.settings_panel.visible and not drive.tuning_panel.visible
	if visible and not _was_visible:
		springs.snap("screen:" + menu().screen, 0.0)
		springs.snap("chrome", 0.0)
	_was_visible = visible
	if menu().screen != _screen_seen:
		var from := _screen_seen
		_screen_seen = menu().screen
		focus = "draw" if from == FrontEnd.DRAW else _screen_seen
		_mode_seen = ""
		close_dialog()
	if menu().mode() != _mode_seen:
		_mode_seen = menu().mode()
		mode_focus = _mode_seen
	if _name_edit != null:
		_name_edit.visible = visible and dialog.get("kind", "") == "rename"
		if _name_edit.visible:
			_place_name_edit()
	_keep_focus()
	var phones := drive.players.phones().size()
	if pair_open and (not drive.players.can_add() if adding else phones > 0):
		pair_open = false
	if phones == 0:
		phone_open = false
	pair_presence = spring("pair_open", 1.0 if pair_open else 0.0, 15.0, 0.86)
	_toast_t -= delta
	if drive.built_track_id() == "circuit" and drive.track != null:
		_circuit_km = drive.track.length / 1000.0


func _pairing_open() -> bool:
	return pair_open


func _toggle_pairing() -> void:
	pair_open = not pair_open
	if pair_open:
		adding = not drive.players.phones().is_empty()


func _phone_open() -> bool:
	return phone_open


func _toggle_phone() -> void:
	phone_open = not phone_open
	if phone_open:
		pair_open = false
		focus = "add" if drive.players.can_add() else ""


func _add_player() -> void:
	phone_open = false
	if not pair_open:
		_toggle_pairing()


func _disconnect_phone(index: int) -> void:
	drive.players.disconnect_phone(index)
	if drive.players.phones().is_empty():
		phone_open = false
	# PlayerToasts says when the others leave.
	if index == 0:
		toast("Phone disconnected. Reconnect from the phone")


func _left(p: float) -> float:
	return p * (1.0 - pair_presence)


func toast(s: String) -> void:
	_toast = s
	_toast_t = 2.2


func _change(key: String, dir: int) -> void:
	menu().step(key, dir)


func _pick(key: String, value: Variant) -> void:
	if key == "car":
		drive.showroom.lineup = false
	focus = key
	if key == "car" and not CarCatalog.available(int(value)):
		toast("%s is coming soon" % CarCatalog.get_car(int(value)).name_shown())
		return
	if key == "mode" and not String(value) in menu().modes():
		toast("%s needs the %s" % [FrontEnd.MODE_NAMES[value], "playground" if value == "topspeed" else "circuit"])
		return
	menu().set_value(key, value)
	if key == "mode":
		mode_focus = menu().mode()


func _unhandled_key_input(event: InputEvent) -> void:
	if not menu().active or not event.is_pressed():
		return
	var key := event as InputEventKey
	if drive.tuning_panel.visible:
		if key.physical_keycode in [KEY_ESCAPE, KEY_TAB]:
			drive.tuning_panel.visible = false
			get_viewport().set_input_as_handled()
		return
	if drive.settings_panel.visible or menu().screen == FrontEnd.DRAW:
		return
	if menu().rebuilding():
		get_viewport().set_input_as_handled()
		return
	_keys_used = true
	get_viewport().set_input_as_handled()
	var code := key.physical_keycode
	var again := key.is_echo()
	if not dialog.is_empty():
		match code:
			KEY_ESCAPE:
				close_dialog()
			KEY_LEFT:
				dialog_focus = maxi(dialog_focus - 1, 0)
			KEY_RIGHT:
				dialog_focus = mini(dialog_focus + 1, dialog_actions().size() - 1)
			KEY_ENTER, KEY_KP_ENTER:
				if not again:
					(dialog_actions()[dialog_focus] as Callable).call()
		return
	if pair_open and code in [KEY_ESCAPE, KEY_BACKSPACE, KEY_ENTER, KEY_KP_ENTER, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_W, KEY_A, KEY_S, KEY_D, KEY_R, KEY_F2, KEY_DELETE, KEY_X]:
		if code in [KEY_ESCAPE, KEY_BACKSPACE, KEY_ENTER, KEY_KP_ENTER] and not again:
			pair_open = false
		return
	match code:
		KEY_UP, KEY_W:
			_go("up")
			return
		KEY_DOWN, KEY_S:
			_go("down")
			return
		KEY_LEFT, KEY_A:
			_go("left")
			return
		KEY_RIGHT, KEY_D:
			_go("right")
			return
		KEY_ENTER, KEY_KP_ENTER:
			if not again:
				_select()
			return
		KEY_ESCAPE, KEY_BACKSPACE:
			if not again:
				_back()
			return
	# The rest are shortcuts, once a press.
	if again or phone_open:
		return
	if drive.showroom.rims_open:
		match code:
			KEY_R:
				_close_rims()
			KEY_SPACE:
				_toggle_rim_view()
			KEY_B:
				if menu().car_def().id == "roadster":
					_toggle_brakes()
			KEY_C:
				_change("calipers", -1 if key.shift_pressed else 1)
			KEY_L:
				_change("lighting", 1)
		return
	match code:
		KEY_L:
			_change("lighting", 1)
		KEY_TAB:
			drive.settings_panel.open()
	match menu().screen:
		"car" when drive.picking_cars():
			if code == KEY_T:
				_tune()
		"car":
			match code:
				KEY_R:
					if not drive.showroom.lineup and not menu().rim_options().is_empty():
						_open_rims()
				KEY_G:
					_toggle_lineup()
				KEY_T:
					_tune()
		"track":
			if code in [KEY_R, KEY_F2]:
				open_dialog("rename", menu().track_id())
			elif code in [KEY_DELETE, KEY_X]:
				open_dialog("delete", menu().track_id())


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null:
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				hover = mb.position
				_scroll_drag = touch_ui() and menu().screen == "track" and mb.position.x < MARGIN + LEFT_W and dialog.is_empty()
				_press_at = mb.position
				_scroll_acc = 0.0
				_drag_moved = 0.0
				if _scroll_drag:
					_dragging = true
					accept_event()
					return
				if click_at(mb.position) or (drive.picking_cars() and drive.garage.click(mb.position)):
					accept_event()
					return
				_dragging = true
			else:
				if _scroll_drag and _drag_moved < 12.0:
					click_at(_press_at)
				_scroll_drag = false
				_dragging = false
			accept_event()
		elif mb.pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var up := mb.button_index == MOUSE_BUTTON_WHEEL_UP
			if menu().screen == "track" and mb.position.x < MARGIN + LEFT_W:
				_list_top += -1 if up else 1
			elif menu().screen == "car" and not drive.picking_cars():
				drive.showroom.zoom_by(0.94 if up else 1.06)
			accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm != null:
		hover = mm.position
		if drive.picking_cars():
			drive.garage.point(mm.position)
			if _dragging:
				drive.garage.spin_at(mm.position, mm.position.x - _press_at.x)
				_press_at = mm.position
			accept_event()
			return
		if _dragging and _scroll_drag:
			_drag_moved += absf(mm.relative.y)
			_scroll_acc -= mm.relative.y
			while absf(_scroll_acc) >= ROW_PITCH:
				_list_top += 1 if _scroll_acc > 0.0 else -1
				_scroll_acc -= signf(_scroll_acc) * ROW_PITCH
		if _dragging and menu().screen == "car" and not drive.showroom.lineup:
			# Touch can deliver absolute positions with zero relative motion.
			var dx := mm.position.x - _press_at.x
			_press_at = mm.position
			drive.showroom.spin_by(dx)
		accept_event()


func _draw() -> void:
	_begin()
	var m := menu()
	var picking := drive.picking_cars()
	if not picking:
		_vignette()
	if drive.showroom.rims_open:
		_rim_picker()
		focus_ring(_focus_key(), place())
		return
	_under = 1.0 - 0.88 * spring("dialog_dim", 0.0 if dialog.is_empty() else 1.0, 18.0, 0.9)
	var chrome := spring("chrome", 1.0, 10.0, 0.9) * _under
	layer(chrome, Vector2(0, (1.0 - chrome) * -14.0))
	top_bar(FrontEnd.SCREENS.find(m.screen), "", Callable() if m.screen == "car" else m.back)
	end_layer()
	for s: String in FrontEnd.SCREENS:
		var p := spring("screen:" + s, 1.0 if s == m.screen else 0.0, 13.0 if s == m.screen else 24.0, 0.78 if s == m.screen else 0.95)
		if p < 0.01 or (picking and s == "car"):
			continue
		match s:
			"car":
				_car_step(p, s == m.screen)
			"track":
				_track_step(p, s == m.screen)
			"mode":
				_mode_step(p, s == m.screen)
		end_layer()
	layer(chrome, Vector2(0, (1.0 - chrome) * 14.0))
	if picking:
		_spare_pane()
	else:
		_bottom_bar()
	end_layer()
	if adding and pair_presence > 0.01:
		var card := drive.pairing.get_rect()
		layer(pair_presence, Vector2.ZERO, 1.0, Vector2.ZERO, pair_open)
		button(Rect2(card.position.x, card.end.y + 14, 160, 50), "Done", _toggle_pairing)
		end_layer()
	if not phone_open and dialog.is_empty() and not pair_open:
		focus_ring(_focus_key(), place())
	_building_card()
	_toast_pill()
	_phone_card()
	if phone_open:
		focus_ring(_focus_key(), place())
	if not dialog.is_empty():
		_dialog()


## The corner nobody uses while three pick their cars.
func _spare_pane() -> void:
	var r: Rect2 = drive.split.spare
	if r.has_area() and drive.players.can_add():
		button(Rect2(r.get_center() - Vector2(130, 32), Vector2(260, 64)), "Add a player", _add_player, false, true, "add")


func _vignette() -> void:
	var full := screen_rect()
	draw_set_transform(full.position)
	var w := full.size.x
	var h := full.size.y
	var dark := Color(0, 0, 0, 0.45)
	var clear := Color(0, 0, 0, 0)
	draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(w * 0.38, 0), Vector2(w * 0.38, h), Vector2(0, h)]), PackedColorArray([dark, clear, clear, dark]))
	var right := Color(0, 0, 0, 0.35)
	draw_polygon(PackedVector2Array([Vector2(w * 0.62, 0), Vector2(w, 0), Vector2(w, h), Vector2(w * 0.62, h)]), PackedColorArray([clear, right, right, clear]))
	var top := Color(0, 0, 0, 0.74)
	draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(w, 0), Vector2(w, 235), Vector2(0, 235)]), PackedColorArray([top, top, clear, clear]))
	draw_polygon(PackedVector2Array([Vector2(0, h), Vector2(w, h), Vector2(w, h - 285), Vector2(0, h - 285)]), PackedColorArray([top, top, clear, clear]))
	draw_set_transform(Vector2.ZERO)


func _enter(p: float, pivot: Vector2, live: bool) -> void:
	layer(smoothstep(0.3, 1.0, p) * _under, Vector2(0, (1.0 - p) * 22.0), 0.97 + 0.03 * p, pivot, live and p > 0.5)


func _caption(pos: Vector2, title: String, row_key: String, screen: String) -> void:
	var focused := focus == row_key and screen == menu().screen
	var f := spring("cap:%s:%s" % [screen, row_key], 1.0 if focused else 0.0, 18.0, 0.8)
	if f > 0.01:
		draw_circle(pos + Vector2(3, -6), 3.5 * f, a(TEXT, f), true, -1.0, true)
	caps(pos + Vector2(14 * f, 0), title, DIM.lerp(TEXT, f), 15)


func _toggle_lineup() -> void:
	drive.showroom.lineup = not drive.showroom.lineup
	focus = "car" if drive.showroom.lineup else "lineup"
	pair_open = false


func _tune() -> void:
	pair_open = false
	drive.open_menu_tuning()


func _model(def: CarDefinition) -> String:
	var name_parts := def.name_shown().split(" ", false, 1)
	return name_parts[-1].to_upper() if def.show_branding else def.name_shown().to_upper()


func _car_step(p: float, live: bool) -> void:
	var m := menu()
	var def := m.car_def()
	var wide := drive.showroom.lineup
	_enter(_left(p), Vector2(MARGIN, TOP), live)
	if wide:
		headline(Vector2(MARGIN, TOP + (62 if touch_ui() else 88)), "PICK A CAR", 66 if touch_ui() else 82)
		_lineup_choices()
	else:
		_poster(def)
		_cars()
		_paints(def)
		if not m.rim_options().is_empty():
			_rim_button()
	_car_bar(wide)


func _open_rims() -> void:
	pair_open = false
	focus = "wheels"
	drive.showroom.show_rims(true)
	focus = "rims"
	_lane_spot.clear()


func _close_rims() -> void:
	drive.showroom.rims_open = false


func _toggle_rim_view() -> void:
	drive.showroom.show_rims(not drive.showroom.rim_detail)


func _toggle_brakes() -> void:
	var room := drive.showroom
	if not room.rim_detail:
		room.show_rims(true)
	room.show_brakes(not room.brakes_visible())


func _rim_button() -> void:
	var roadster := menu().car_def().id == "roadster"
	var i := menu().rim_index()
	var r := Rect2(MARGIN + 192, size.y - 120, 300 if roadster else 230, 72)
	var over := hit(r, _open_rims, "wheels")
	var rr := _scaled(r, press("wheels"))
	pill(rr, Color("#37383c") if over else INK)
	_rim_icon(rr.position + Vector2(38, 36), 29, i)
	heading(rr.position + Vector2(78, 34), "RIMS + BRAKES ↗" if roadster else "RIMS ↗", 21)
	var finish: String = menu().rim_options().values()[i][0]
	if roadster:
		finish += " / " + Car.Brakes.IDS[menu().caliper_index()]
	caps(rr.position + Vector2(78, 57), finish, Graphite.SOFT, 14)


func _rim_icon(c: Vector2, radius: float, i: int) -> void:
	MenuUi.draw_wheel(self, c, radius, menu().car_def().id, i, menu().caliper_index())


static func draw_wheel(on: MenuDraw, c: Vector2, radius: float, id: String, i: int, caliper: int) -> void:
	var sheet: Texture2D = WHEEL_ICONS[id]
	var dest := Rect2(c - Vector2.ONE * radius, Vector2.ONE * radius * 2)
	var tile := Rect2(Vector2.ZERO, Vector2.ONE * sheet.get_height())
	if id == "roadster":
		on.draw_texture_rect_region(sheet, dest, tile, on.a(Color.WHITE))
		tile.position.x += tile.size.x
		on.draw_texture_rect_region(sheet, dest, tile, on.a(Car.Brakes.COLORS[caliper]))
		tile.position.x += tile.size.x
	tile.position.x += tile.size.x * i
	on.draw_texture_rect_region(sheet, dest, tile, on.a(Color.WHITE))


func _rim_picker() -> void:
	var def := menu().car_def()
	var roadster := def.id == "roadster"
	var options := menu().rim_options().values()
	var i := menu().rim_index()
	var compact := size.y < 875
	var top := 178.0 if compact else 218.0
	var w := minf(438.0, size.x * 0.34)
	var y := size.y - 120.0
	# Reserve the caliper strip and the gap above the footer on short screens.
	var pitch := minf(104.0, (y - top - (134.0 if roadster else 16.0)) / options.size())
	stamp(Rect2(MARGIN + 10, 36, 172, 39), _model(def), 25)
	headline(Vector2(MARGIN, top - 21), "WHEELS", 74 if compact else 99)
	for j in options.size():
		var r := Rect2(MARGIN, top + pitch * j, w, pitch - 8)
		var over := hit(r, _pick.bind("rims", j), "rims:%d" % j)
		var on := j == i
		pill(r, TEXT if on else (Color("#37383c") if over else Color(INK, 0.94)))
		var at := Vector2(r.position.x, r.get_center().y)
		_rim_icon(at + Vector2(56, 0), r.size.y * 0.47, j)
		heading(at + Vector2(111, -2), options[j][0], 30, INK if on else TEXT, w - 160)
		label(at + Vector2(111, 24), options[j][1], 18, INK if on else Graphite.SOFT)
		if on:
			var check := at + Vector2(w - 34, -13)
			draw_polyline(PackedVector2Array([check + Vector2(-9, 0), check + Vector2(-3, 6), check + Vector2(10, -8)]), INK, 4, true)
	if roadster:
		_caliper_swatches(top + options.size() * pitch + 8, w)
		var brakes := "FIT WHEEL" if drive.showroom.brakes_visible() else "BRAKES"
		button(Rect2(size.x - MARGIN - 472, y, 214, 72), brakes, _toggle_brakes, false, true, "brakes")
	button(Rect2(MARGIN, y, 207, 72), "Done", _close_rims, true, true, "done")
	var view := "WHOLE CAR" if drive.showroom.rim_detail else "CLOSE-UP"
	button(Rect2(size.x - MARGIN - 246, y, 246, 72), view, _toggle_rim_view, false, true, "rim_view")
	if not touch_ui() and size.x >= 1260:
		var keys := "B Brakes    C Color    Space View    L Light" if roadster else "Space View    L Light"
		caps(Vector2(MARGIN + 247, y + 44), keys, TEXT, 16)


func _caliper_swatches(y: float, w: float) -> void:
	var selected := menu().caliper_index()
	var sw := w / Car.Brakes.IDS.size()
	pill(Rect2(MARGIN, y, w, 110), Color(INK, 0.92))
	heading(Vector2(MARGIN + 23, y + 34), "CALIPERS", 21)
	caps_r(Vector2(MARGIN + w - 18, y + 33), Car.Brakes.IDS[selected].to_upper(), TEXT, 17)
	for i in Car.Brakes.IDS.size():
		var cell := Rect2(MARGIN + i * sw, y + 43, sw, 65)
		var over := hit(cell, _pick.bind("calipers", i), "calipers:%d" % i)
		var chip := cell.grow_individual(-7, -6, -7, -9)
		var on := i == selected
		pill(chip, TEXT if on or over else Color(1, 1, 1, 0.34))
		if on:
			pill(chip.grow(-3), INK)
		pill(chip.grow(-6 if on else -1), Car.Brakes.COLORS[i])


func _poster(def: CarDefinition) -> void:
	var stats: Dictionary = _info(def).stats
	var brand := def.name_shown().get_slice(" ", 0) if def.show_branding and " " in def.name_shown() else "Roadster Racing"
	var model := _model(def)
	var fs := Graphite.display_size(model, 144, size.x * 0.45)
	var sc := minf(size.y / 900.0, 1.12)
	draw_set_transform_matrix(_xf * Transform2D(0.0, Vector2.ONE * sc, 0.0, Vector2(MARGIN, 157.0 * sc)))
	headline(Vector2(-2, 40), brand, 52, Color.WHITE)
	headline(Vector2(-fs * 0.05, 62 + fs * 0.72), model, fs, Color.WHITE)
	var power := "%s  /  %s" % [String(stats.power).to_upper(), String(stats.top).to_upper()]
	Graphite.over_scene(self, Vector2(-1, 118 + fs * 0.72), power, Graphite.title(680), 32, a(TEXT))
	draw_set_transform_matrix(_xf)
	var specs := "%s   /   %s  %s" % [stats.weight, CarStats.zero_label(), stats.zero_100]
	# On wide phones keep the stats close to the cars, below the next grid box.
	var gap := lerpf(12.0, 38.0, smoothstep(760.0, 900.0, size.y))
	Graphite.over_scene(self, Vector2(MARGIN, size.y - CARS_UP - gap), specs.to_upper(), Graphite.title(680), 23, a(TEXT))


## The rows are cars, then paints, then the buttons, so Left and Right never change the
## car or its paint on the way to a button.
func _cars() -> void:
	var count := CarCatalog.LINEUP.size()
	var cell := minf(212.0, (size.x * 0.42 - MARGIN) / count)
	for slot in count:
		var i := CarCatalog.LINEUP[slot]
		var on := i == menu().car_index()
		var r := Rect2(MARGIN + cell * slot, size.y - CARS_UP, cell, 60)
		var over := hit(r, _pick.bind("car", i), "car_list:%d" % i)
		var bg := TEXT if on else (Color("#333438") if over else INK)
		stamp(r, "%02d   %s" % [slot + 1, _model(CarCatalog.get_car(i))], 26, bg, INK if on else TEXT)


func _paints(def: CarDefinition) -> void:
	var y := size.y - 238.0
	var sw := minf(53.0, (size.x * 0.39 - MARGIN) / maxi(1, def.paints.size()))
	var pi := menu().paint_index()
	for i in def.paints.size():
		var cell := Rect2(MARGIN + i * sw, y, sw, 58)
		var over := hit(cell.grow_individual(0, 6, 0, 6), _pick.bind("paint", i), "paint:%d" % i)
		var border := 2.0 if sw < 38.0 else 3.0
		var chip := cell.grow(-1.0 - border)
		pill(chip, TEXT if pi == i else Color(1, 1, 1, 0.7 if over else 0.34))
		if pi == i:
			pill(chip.grow(-border), INK)
		pill(chip.grow(-2.0 * border if pi == i else -1), def.paints[i])
	Graphite.over_scene(self, Vector2(MARGIN, y + 95), def.paint_name(pi).to_upper(), Graphite.title(750), 19, a(TEXT))


func _lineup_choices() -> void:
	var room := drive.showroom
	# The camera crosses the grid on the way out. Reveal the labels once
	# the cars are in the same left-to-right order as their columns.
	if room._wide < 0.9:
		return
	var base_fade := _fade
	_fade *= smoothstep(0.9, 0.99, room._wide)
	var cell := (size.x - MARGIN * 2) / CarCatalog.LINEUP.size()
	for slot in CarCatalog.LINEUP.size():
		var i := CarCatalog.LINEUP[slot]
		var c := room.car_at(i)
		if c == null or not c.visible or room.camera.is_position_behind(c.global_position):
			continue
		var pt := room.camera.unproject_position(c.global_position) - position
		# Reserve separate columns for the labels, even during the move out.
		var x := MARGIN + cell * (slot + 0.5)
		var near := slot % 2 == 0
		var tag := Rect2(x - 141, size.y * 0.505 - 30.0, 282, 60)
		var anchor := Vector2(pt.x, pt.y + (-44 if near else 44))
		var col := TEXT if i == menu().car_index() else Color.WHITE
		var over := hit(Rect2(pt - Vector2(cell * 0.42, 90), Vector2(cell * 0.84, 180)), _pick.bind("car", i), "model:%d" % i)
		if hit(tag, _pick.bind("car", i), "tag:%d" % i):
			over = true
		if anchor.y < tag.position.y or anchor.y > tag.end.y:
			draw_line(anchor, Vector2(x, tag.end.y if near else tag.position.y), a(col), 2.0, true)
			draw_circle(anchor, 5.0, a(col), true, -1, true)
		var active := over or i == menu().car_index()
		stamp(tag, _model(CarCatalog.get_car(i)), 30, TEXT if active else INK, INK if active else TEXT)
	_fade = base_fade


func _car_bar(wide: bool) -> void:
	var y := size.y - 120.0
	var grid := Rect2(MARGIN, y, 178, 72)
	var hover_grid := hit(grid, _toggle_lineup, "lineup")
	stamp(grid, "CLOSE" if wide else "LINEUP", 26, Color("#37383c") if hover_grid else INK, TEXT)
	if wide:
		return
	var tune := Rect2(size.x - MARGIN - 484, y, 202, 72)
	var over_tune := hit(tune, _tune, "tune")
	stamp(tune, "TUNE ↗", 32, Color("#37383c") if over_tune else INK, TEXT)


func _track_step(p: float, live: bool) -> void:
	var m := menu()
	var ids := TrackCatalog.ids()
	var x := MARGIN
	var w := LEFT_W
	var top := TOP
	var room := _list_bottom() - top - PAD * 2.0 - 40.0 - 66.0
	var fits := maxi(int((room + ROW_PITCH - ROW_H) / ROW_PITCH), 1)
	var sel := ids.find(m.track_id())
	if m.track_id() != _sel_seen:
		_sel_seen = m.track_id()
		if sel >= 0 and sel < _list_top:
			_list_top = sel
		elif sel >= _list_top + fits:
			_list_top = sel - fits + 1
	_list_top = clampi(_list_top, 0, maxi(ids.size() - fits, 0))
	var shown := mini(ids.size(), fits)
	var h := PAD + 40.0 + shown * ROW_PITCH + 66.0 + PAD - 5.0
	_enter(_left(p), Vector2(x, top), live)
	panel(Rect2(Vector2(x, top), Vector2(w, spring("track_panel_h", h, 18.0, 0.85))))
	_caption(Vector2(x + PAD + 12, top + PAD + 22), "Track", "track", "track")
	if ids.size() > fits:
		caps_r(Vector2(x + w - PAD - 12, top + PAD + 22), "%d / %d" % [sel + 1, ids.size()], DIM, 13)
	var y0 := top + PAD + 40.0
	var scroll := spring("track_scroll", _list_top * ROW_PITCH, 15.0, 0.85)
	var clip := Vector2(y0 - 4.0, y0 + shown * ROW_PITCH - ROW_PITCH + ROW_H + 4.0)
	var sel_y := spring("track_list", sel * ROW_PITCH, PILL_W, PILL_Z) + y0 - scroll
	var lw := w - PAD * 2.0
	if sel >= 0:
		var pa := _clip_alpha(sel_y, clip)
		if pa > 0.0:
			pill(Rect2(Vector2(x + PAD, sel_y), Vector2(lw, ROW_H)), Color(TEXT, pa))
	var saved_fade := _fade
	for i in ids.size():
		var ry := y0 + i * ROW_PITCH - scroll
		var ra := _clip_alpha(ry, clip)
		if ra <= 0.0:
			continue
		var r := Rect2(Vector2(x + PAD, ry), Vector2(lw, ROW_H))
		_fade = saved_fade * ra
		var over := false
		if ra > 0.6:
			over = hit(r, func() -> void: _pick("track", ids[i]), "track:%s" % ids[i])
		if over and i != sel:
			pill(r, Color(1, 1, 1, 0.07))
		var on := clampf(1.0 - absf(sel_y - ry) / ROW_PITCH, 0.0, 1.0)
		var ai := _ai_tag(ids[i])
		var tag_col: Color = Color.TRANSPARENT
		if ai[0] != "" and ai[1] != FAINT:
			tag_col = ai[1]
		var th := Rect2(Vector2(r.position.x + 16, r.position.y + 9), Vector2(52, r.size.y - 18))
		_track_thumb(th, ids[i], row_color(on))
		row(r, TrackCatalog.display_name(ids[i]).to_upper(), _track_short(ids[i]), on, true, tag_col, th.size.x + 10.0)
	_fade = saved_fade
	var dy := y0 + shown * ROW_PITCH - ROW_PITCH + ROW_H + 14.0
	_draw_entry(Rect2(Vector2(x + PAD, dy), Vector2(lw, 52.0)), focus == "draw" and live)
	_track_card(p, live)


func _track_thumb(r: Rect2, id: String, col: Color) -> void:
	if id == "playground":
		var lot := Rect2(r.get_center() - Vector2(r.size.y, r.size.y) * 0.5, Vector2(r.size.y, r.size.y)).grow(-2.0)
		Graphite.outline(self, lot, a(col), 5.0, 1.6)
		draw_line(Vector2(lot.position.x + 7, lot.end.y - 7), Vector2(lot.end.x - 7, lot.position.y + 7), a(col), 1.6, true)
		draw_circle(Vector2(lot.position.x + 7, lot.end.y - 7), 2.6, a(Graphite.RED), true, -1.0, true)
		return
	var key := "%s|%d|%d" % [id, r.size.x, r.size.y]
	var loop: PackedVector2Array = _thumbs.get(key, PackedVector2Array())
	if loop.is_empty():
		var pts := TrackCatalog.outline(id)
		if pts.size() < 2:
			return
		loop = TrackCatalog.fit(TrackCatalog.bounds(pts), Rect2(-r.size * 0.5, r.size)) * pts
		loop.append(loop[0])
		if _thumbs.size() > 64:
			_thumbs.clear()
		_thumbs[key] = loop
	var c := r.get_center()
	draw_polyline(Transform2D(0.0, c) * loop, a(col), 1.6, true)
	if not TrackCatalog.is_drawn(id):
		return
	var t := (loop[1] - loop[0]).normalized()
	var n := Vector2(-t.y, t.x) * 4.0
	draw_line(c + loop[0] - n, c + loop[0] + n, a(Graphite.RED), 2.0, true)


func _clip_alpha(y: float, clip: Vector2) -> float:
	# The draw button begins 10 px below the clip edge. Finish fading
	# before a scrolling track can paint over it or accept its clicks.
	return clampf(minf(y - clip.x, clip.y - (y + ROW_H)) / 10.0 + 1.0, 0.0, 1.0)


func _track_short(id: String) -> String:
	if id == "playground":
		return "RUNWAY"
	if TrackCatalog.is_drawn(id):
		var rec: Dictionary = TrackCatalog.entry(id).get("record", {})
		return "%.1f KM" % (float(rec.get("lap_length", rec.get("length", 0.0))) / 1000.0)
	if _circuit_km > 0.0:
		return "%.1f KM" % _circuit_km
	return "BUILT-IN"


func _ai_tag(id: String) -> Array:
	var st := menu().ai_status(id)
	match String(st["state"]):
		"tuning":
			return [st["tag"], ACCENT]
		"tuned":
			return [st["tag"], GOOD]
		"untuned":
			return [st["tag"], FAINT]
	return ["", DIM]


func _draw_entry(r: Rect2, focused: bool) -> void:
	var over := hit(r, open_draw, "draw")
	var rr := _scaled(r, press("draw"))
	var f := clampf(spring("draw_focus", 1.0 if focused or over else 0.0, 18.0, 0.8), 0.0, 1.0)
	var edge := Color(0.4, 0.4, 0.4).lerp(ACCENT, f)
	Graphite.tape(self, rr, a(Color(ACCENT, 0.1 * f)), a(edge), true)
	caps_c(Vector2(rr.get_center().x, rr.get_center().y + 6), "+ Draw a new track", ACCENT, 16)


func open_draw() -> void:
	focus = "draw"
	menu().set_screen(FrontEnd.DRAW)


func _track_card(p: float, live: bool) -> void:
	var m := menu()
	var id := m.track_id()
	var drawn := TrackCatalog.is_drawn(id)
	var built := drive.built_track_id() == id
	var w := CARD_W
	var lines: Array = []
	if drawn:
		for l: Array in m.track_facts(id):
			if String(l[0]) != "Created":
				lines.append(l)
	var facts_h := lines.size() * 31.0 + 18.0 if drawn else 0.0
	var map_h := clampf(size.y - BOTTOM - TOP - 128.0 - facts_h, 96.0, 170.0)
	var base_h := 128.0 + map_h
	var target_h := base_h + facts_h
	var h := spring("track_card_h", target_h, 18.0, 0.86)
	var extra := smoothstep(0.55, 1.0, clampf((h - base_h) / maxf(target_h - base_h, 1.0), 0.0, 1.0))
	var r := Rect2(Vector2(size.x - MARGIN - w, maxf(size.y - BOTTOM - h, TOP)), Vector2(w, h))
	_enter(p, r.position + Vector2(w, h), live)
	panel(r)
	var x0 := r.position.x + 30.0
	var x1 := r.end.x - 30.0
	var track_title := TrackCatalog.display_name(id)
	if drawn:
		caption(Vector2(x0, r.position.y + 58), track_title, 32, x1 - x0 - 52)
	else:
		heading(Vector2(x0, r.position.y + 58), track_title, Graphite.display_size(track_title.to_upper(), 31, x1 - x0))
	if drawn:
		round_button(Vector2(x1 - 20.0, r.position.y + 46.0), 20.0, "…", open_dialog.bind("manage", id), "manage")
	var detail := TrackCatalog.detail(id, drive.track if built else null)
	if detail == "":
		detail = "Built-in"
	label(Vector2(x0, r.position.y + 88.0), detail, 16, Graphite.MUTED, 500, x1 - x0)
	var map := Rect2(Vector2(x0, r.position.y + 106.0), Vector2(x1 - x0, map_h))
	var rec: Dictionary = TrackCatalog.entry(id).get("record", {})
	if id == "playground":
		_playground_map(map)
	elif built:
		_track_map(map)
		if drawn:
			_crossing_marks(map, rec.get("crossings", []))
	else:
		_outline(map, TrackCatalog.outline(id), rec.get("crossings", []), 4.0, TEXT, true)
	if not drawn:
		return
	var y := map.end.y + 36.0
	var ai := _ai_tag(id)
	var saved := _fade
	_fade = saved * extra
	for l: Array in lines:
		var col: Color = TEXT if l[0] != "AI" else (ai[1] if ai[1] != FAINT else TEXT)
		data_row(x0, x1, y, String(l[0]).to_upper(), String(l[1]).to_upper(), col, 15)
		y += 31.0
	_fade = saved


func _crossing_marks(r: Rect2, marks: Array) -> void:
	if marks.is_empty():
		return
	var track := drive.track
	var xf := TrackCatalog.fit(track.bounds.grow(-RaceTrack.VERGE_WIDTH + 6.0), r)
	var o := Vector2(track.origin_offset.x, track.origin_offset.z)
	for mk: Array in marks:
		var c := xf * (Vector2(float(mk[0]), float(mk[1])) + o)
		draw_circle(c, 8.0, a(Color(0.055, 0.055, 0.055, 0.9)), true, -1.0, true)
		draw_circle(c, 6.0, a(BRIDGE if int(mk[2]) == 0 else TUNNEL), true, -1.0, true)


func _outline(r: Rect2, pts: PackedVector2Array, marks: Array, width: float, col: Color, start: bool) -> void:
	if pts.size() < 2:
		return
	var xf := TrackCatalog.fit(TrackCatalog.bounds(pts), r)
	var loop: PackedVector2Array = xf * pts
	loop.append(loop[0])
	draw_polyline(loop, a(Color(0, 0, 0, 0.35)), width * 2.6, true)
	draw_polyline(loop, a(col), width, true)
	for mk: Array in marks:
		var c := xf * Vector2(float(mk[0]), float(mk[1]))
		draw_circle(c, width + 3.5, a(Color(0.055, 0.055, 0.055, 0.9)), true, -1.0, true)
		draw_circle(c, width + 1.6, a(BRIDGE if int(mk[2]) == 0 else TUNNEL), true, -1.0, true)
	if start:
		var t := (loop[1] - loop[0]).normalized()
		var n := Vector2(-t.y, t.x) * (width * 2.4)
		draw_line(loop[0] - n, loop[0] + n, a(Graphite.RED), width * 1.2, true)


func _track_map(r: Rect2) -> void:
	var track := drive.track
	var xf := TrackCatalog.fit(track.bounds.grow(-RaceTrack.VERGE_WIDTH + 6.0), r)
	var pts := PackedVector2Array()
	for i in range(0, track.points.size(), 2):
		var q := track.points[i]
		pts.append(xf * Vector2(q.x, q.z))
	pts.append(pts[0])
	draw_polyline(pts, a(Color(0, 0, 0, 0.35)), 11.0, true)
	draw_polyline(pts, a(TEXT), 4.5, true)
	var s := track.points[0]
	var t := track.tangents[0]
	var sp := xf * Vector2(s.x, s.z)
	var nrm := Vector2(-t.z, t.x).normalized() * 10.0
	draw_line(sp - nrm, sp + nrm, a(Graphite.RED), 5.0, true)


func _playground_map(r: Rect2) -> void:
	var half := Playground.PAD_SIZE * 0.5
	var fit := minf(r.size.x / Playground.PAD_SIZE.x, r.size.y / Playground.PAD_SIZE.y)
	var c := r.get_center()
	Graphite.outline(self, Rect2(c - half * fit, half * 2.0 * fit), a(Color(1, 1, 1, 0.3)), 6.0, 2.0)
	for entry in Playground.LAYOUT:
		var at: Vector3 = entry[1]
		var sz: Vector2 = entry[3] if entry.size() > 3 else Vector2(8, 20)
		var rot := -deg_to_rad(float(entry[2]))
		var pts := PackedVector2Array()
		for k: Vector2 in [Vector2(-0.5, 0.0), Vector2(0.5, 0.0), Vector2(0.5, -1.0), Vector2(-0.5, -1.0), Vector2(-0.5, 0.0)]:
			pts.append(c + (Vector2(at.x, at.z) + (k * sz).rotated(rot)) * fit)
		draw_colored_polygon(pts, a(Color(TEXT, 0.22)))
		draw_polyline(pts, a(TEXT), 2.0, true)
	var s := Playground.SPAWN
	draw_circle(c + Vector2(s.x, s.z) * fit, 6.0, a(Graphite.RED), true, -1.0, true)


func _mode_step(p: float, live: bool) -> void:
	var m := menu()
	var s := m.settings()
	var x := MARGIN
	var w := LEFT_W
	var top := TOP
	var keys: Array = ["mode"] + _setup_rows()
	var steppers := keys.size() - 1
	# Five rows fit a phone only when they are closer together.
	var pitch := 46.0 if touch_ui() and steppers > 4 else ROW_PITCH
	var names: Array = FrontEnd.MODE_NAMES.keys()
	var h := PAD + 40.0 + names.size() * ROW_PITCH + 26.0 + steppers * pitch + PAD - 5.0
	_enter(_left(p), Vector2(x, top), live)
	panel(Rect2(Vector2(x, top), Vector2(w, spring("mode_panel_h", h, 18.0, 0.85))))
	_caption(Vector2(x + PAD + 12, top + PAD + 22), "Mode", "mode", "mode")
	var items: Array = []
	for mode: String in names:
		var ok := mode in m.modes()
		var tag: String = MODE_TAGS[mode] if ok else ("Playground only" if mode == "topspeed" else "Circuit only")
		items.append([String(FrontEnd.MODE_NAMES[mode]).to_upper(), tag.to_upper(), ok])
	var y := select_list("mode_list", x + PAD, top + PAD + 40.0, w - PAD * 2.0, items, names.find(m.mode()), func(i: int) -> void: _pick("mode", names[i]))
	draw_line(Vector2(x + PAD + 10, y + 8.0), Vector2(x + w - PAD - 10, y + 8.0), a(Color(1, 1, 1, 0.1)), 1.0)
	y += 21.0
	var fi := keys.find(focus) - 1 if live else -1
	var fy := spring("setup_focus", y + maxi(fi, 0) * pitch, PILL_W, PILL_Z)
	var fa := spring("setup_focus_a", 1.0 if fi >= 0 else 0.0, 18.0, 0.9)
	if fa > 0.01:
		pill(Rect2(Vector2(x + PAD, fy), Vector2(w - PAD * 2.0, minf(ROW_H, pitch))), Color(1, 1, 1, 0.09 * fa))
	for k in range(1, keys.size()):
		var key: String = keys[k]
		var value := ""
		match key:
			"difficulty":
				value = DifficultyPreset.named(s.difficulty).title
			"ghost":
				value = GhostRacer.NAMES[m.ghost_index()]
			"ai_level":
				value = AiSkill.level_name(s.ai_level)
			"opponents":
				value = str(int(s.opponents))
			"laps":
				value = str(int(s.laps))
			"lighting":
				value = String(LIGHT_NAMES[m.lighting_index()])
		stepper(Rect2(Vector2(x + PAD, y), Vector2(w - PAD * 2.0, minf(ROW_H, pitch))), ROW_TITLES[key], value, key == focus and live, _change.bind(key, -1), _change.bind(key, 1), func() -> void: focus = key)
		y += pitch
	_mode_card(p, live)


func _mode_card(p: float, live: bool) -> void:
	var m := menu()
	var s := m.settings()
	var def := m.car_def()
	var race := m.mode() == "race"
	var w := CARD_W - 20.0
	var ghost := m.ghost_index() if m.mode() == "free" and m.track_id() != "playground" else 0
	var h := (236.0 if race else 158.0) + (3.0 if ghost > 0 else 2.0) * 34.0 + 30.0
	var hh := spring("mode_card_h", h, 18.0, 0.86)
	var r := Rect2(Vector2(size.x - MARGIN - w, size.y - BOTTOM - hh), Vector2(w, hh))
	_enter(p, r.position + Vector2(w, hh), live)
	panel(r)
	var x0 := r.position.x + 30.0
	var x1 := r.end.x - 30.0
	var y := r.position.y + 44.0
	if race:
		caps(Vector2(x0, y), "On the grid", DIM, 15)
		var field := str(int(s.opponents) + drive.players.present_count())
		var base := Vector2(x0, y + 120.0)
		heading(base, field, 124)
		var after := x0 + heading_width(field, 124) + 14.0
		caps(Vector2(after, base.y - 12.0), "Cars · %d laps" % int(s.laps), DIM, 16)
		label(Vector2(x0, base.y + 32.0), DifficultyPreset.named(s.difficulty).blurb, 16, Graphite.MUTED, 500, x1 - x0)
		y = base.y + 72.0
	else:
		caps(Vector2(x0, y), "Mode", DIM, 15)
		heading(Vector2(x0, y + 42.0), String(FrontEnd.MODE_NAMES[m.mode()]), 34)
		label(Vector2(x0, y + 72.0), String(FrontEnd.MODE_DETAILS[m.mode()]), 15, Graphite.MUTED, 500, x1 - x0)
		y += 114.0
	var lines := [
		["CAR", def.name_shown().to_upper()],
		["TRACK", TrackCatalog.display_name(m.track_id()).to_upper()],
	]
	if ghost > 0:
		lines.append(["GHOST", GhostRacer.DETAILS[ghost].to_upper()])
	var saved := _fade
	for l: Array in lines:
		_fade = saved * clampf((r.end.y - y) / 24.0, 0.0, 1.0)
		data_row(x0, x1, y, l[0], l[1], TEXT, 15)
		y += 34.0
	_fade = saved


func _list_bottom() -> float:
	return size.y - (LIST_BOTTOM if touch_ui() else BOTTOM)


func _bottom_bar() -> void:
	var m := menu()
	var y := size.y - 42.0 - BAR_H
	if m.screen == "car":
		if drive.showroom.lineup:
			return
		var next := Rect2(size.x - MARGIN - 260, size.y - 120, 260, 72)
		var over := hit(next, m.next, "next")
		stamp(next, "TRACK ↗", 40, Color.WHITE if over else TEXT)
		return
	if not touch_ui():
		var hints := ["↑↓ select", "←→ change", "⏎ choose" if _mode_pending() or focus in ROW_TITLES else "⏎ start", "esc back", "⇥ settings"]
		if m.screen == "track":
			hints = ["↑↓ select", "⏎ next", "esc back", "⇥ settings"]
			if TrackCatalog.is_drawn(m.track_id()):
				hints = ["↑↓ select", "⏎ next", "esc back", "R rename", "⌦ delete"]
		var hx := MARGIN
		for hstr: String in hints:
			caps(Vector2(hx, y + 42.0), hstr, Color(1, 1, 1, 0.7), 14)
			hx += Graphite.width(Graphite.caps(), hstr.to_upper(), 14) + 26.0
	var text := "Next: Mode →"
	if m.screen == "mode":
		text = "Start %s →" % String(FrontEnd.MODE_NAMES[m.mode()]).to_lower()
	var tw := heading_width(text, 23) + 64.0
	var nw := spring("next_w", maxf(tw, 240.0), 16.0, 0.7)
	button(Rect2(Vector2(size.x - MARGIN - nw, y), Vector2(nw, BAR_H)), text, m.next, true, not m.rebuilding(), "next")


func _building_card() -> void:
	var m := menu()
	var on := m.rebuilding() or m.building()
	var k := spring("build_a", 1.0 if on else 0.0, 16.0, 0.9)
	if k < 0.01:
		return
	var text := m.build_text()
	var stage := drive.track_build_stage()
	var prog := spring("build_p", clampf(drive.track_build_progress(), 0.0, 1.0) if on else 1.0, 12.0, 0.95)
	var gap_x0 := MARGIN + LEFT_W
	var gap_x1 := size.x - MARGIN - CARD_W
	var w := minf(clampf(Graphite.width(Graphite.title(), text, 24) + 72.0, 440.0, 520.0), gap_x1 - gap_x0 - 24.0)
	var r := Rect2(Vector2((gap_x0 + gap_x1) * 0.5 - w * 0.5, size.y - 42.0 - 128.0), Vector2(w, 128))
	build_card = get_global_transform_with_canvas() * r
	build_title = text
	layer(k * _under, Vector2(0, (1.0 - k) * 18.0), 0.96 + 0.04 * k, r.get_center())
	panel(r, 0.76)
	caps(r.position + Vector2(30, 40), Graphite.fit((stage if stage != "" else "Track").to_upper(), Graphite.caps(), 14, w - 60), DIM, 14)
	caption(r.position + Vector2(30, 76), text, 24, w - 60)
	var bar := Rect2(r.position + Vector2(30, 94), Vector2(w - 60 - 64, 12))
	Graphite.dotted_bar(self, bar, a(Color(1, 1, 1, 0.3)), 12.0, 2.0)
	pill(Rect2(Vector2(bar.position.x, bar.position.y + 2), Vector2(maxf(bar.size.x * prog, 8.0), 8)), TEXT)
	label_r(Vector2(r.end.x - 30, bar.position.y + 12), "%d%%" % roundi(prog * 100.0), 15, TEXT, 700)
	end_layer()


func _toast_pill() -> void:
	var k := spring("toast_a", 1.0 if _toast_t > 0.0 and _toast != "" else 0.0, 18.0, 0.8)
	if k < 0.01 or _toast == "":
		return
	toast_pill(_toast, k)


func open_dialog(kind: String, id: String) -> void:
	if not TrackCatalog.is_drawn(id):
		return
	dialog = {"kind": kind, "id": id}
	# Deleting takes a deliberate move off Cancel.
	dialog_focus = 0 if kind == "delete" else 1
	springs.snap("dialog", 0.0)
	if kind == "rename":
		if _name_edit == null:
			_name_edit = MenuUi.name_field()
			add_child(_name_edit)
			_name_edit.text_submitted.connect(func(_t: String) -> void: confirm_dialog())
		_name_edit.text = TrackCatalog.display_name(id)
		_name_edit.visible = true
		_place_name_edit()
		_name_edit.grab_focus()
		_name_edit.select_all()


func close_dialog() -> void:
	dialog = {}
	if _name_edit != null:
		_name_edit.release_focus()
		_name_edit.visible = false


## What each button of the open dialog does, from left to right.
func dialog_actions() -> Array[Callable]:
	if dialog["kind"] == "manage":
		return [close_dialog, open_dialog.bind("rename", dialog["id"]), open_dialog.bind("delete", dialog["id"])]
	return [close_dialog, confirm_dialog]


func confirm_dialog() -> void:
	var id := String(dialog.get("id", ""))
	match String(dialog.get("kind", "")):
		"rename":
			if not menu().rename_track(id, _name_edit.text):
				toast("Give the track a name")
				return
			toast("Renamed to %s" % TrackCatalog.display_name(id))
		"delete":
			var was := TrackCatalog.display_name(id)
			if menu().delete_track(id):
				toast("Deleted %s" % was)
		"manage":
			open_dialog("rename", id)
			return
	close_dialog()


func _dialog_rect() -> Rect2:
	var w := 580.0
	var h := 256.0
	return Rect2(size * 0.5 - Vector2(w, h) * 0.5, Vector2(w, h))


func _place_name_edit() -> void:
	var d := _dialog_rect()
	var k := springs.peek("dialog", 1.0)
	_name_edit.position = d.position + Vector2(30, 88 + (1.0 - k) * 20.0)
	_name_edit.size = Vector2(d.size.x - 60, 56)
	_name_edit.modulate.a = clampf(k, 0.0, 1.0)


func _dialog() -> void:
	var id := String(dialog["id"])
	var k := spring("dialog", 1.0, 15.0, 0.72)
	_fade = clampf(k, 0.0, 1.0)
	scrim(0.5)
	_fade = 1.0
	hit(Rect2(Vector2.ZERO, size), func() -> void: pass)
	var d := _dialog_rect()
	layer(k, Vector2(0, (1.0 - k) * 20.0), 0.95 + 0.05 * k, d.get_center())
	panel(d, 0.8)
	var rename: bool = dialog["kind"] == "rename"
	if dialog["kind"] == "manage":
		_manage_dialog(d, id)
		focus_ring(["manage_close", "rename", "delete"][dialog_focus], "manage")
		end_layer()
		return
	if rename:
		heading(d.position + Vector2(30, 60), "Rename track", 30)
	else:
		caption(d.position + Vector2(30, 60), "Delete %s?" % TrackCatalog.display_name(id), 30, d.size.x - 60)
		label(d.position + Vector2(30, 104), "Its drawing and best laps go with it.", 16, Graphite.MUTED, 500, d.size.x - 60)
		label(d.position + Vector2(30, 130), "This can't be undone.", 16, Graphite.MUTED, 500, d.size.x - 60)
	var bw := 176.0
	var by := d.end.y - 30.0 - 56.0
	button(Rect2(Vector2(d.end.x - 30 - bw * 2 - 12, by), Vector2(bw, 56)), "CANCEL", close_dialog, false, true, "cancel")
	if rename:
		button(Rect2(Vector2(d.end.x - 30 - bw, by), Vector2(bw, 56)), "Save", confirm_dialog, true, true, "save")
	else:
		warn_button(Rect2(Vector2(d.end.x - 30 - bw, by), Vector2(bw, 56)), "Delete", confirm_dialog, "confirm_delete")
	focus_ring(["cancel", "save" if rename else "confirm_delete"][dialog_focus], String(dialog["kind"]))
	end_layer()


func _manage_dialog(d: Rect2, id: String) -> void:
	caption(d.position + Vector2(30, 60), TrackCatalog.display_name(id), 30, d.size.x - 60)
	var detail := TrackCatalog.detail(id, drive.track if drive.built_track_id() == id else null)
	label(d.position + Vector2(30, 98), detail, 16, Graphite.MUTED, 500, d.size.x - 60)
	var by := d.end.y - 30.0 - 56.0
	var bw := (d.size.x - 60.0 - 24.0) / 3.0
	button(Rect2(Vector2(d.position.x + 30, by), Vector2(bw, 56)), "CLOSE", close_dialog, false, true, "manage_close")
	button(Rect2(Vector2(d.position.x + 30 + bw + 12, by), Vector2(bw, 56)), "RENAME", open_dialog.bind("rename", id), false, true, "rename")
	warn_button(Rect2(Vector2(d.position.x + 30 + (bw + 12) * 2.0, by), Vector2(bw, 56)), "Delete", open_dialog.bind("delete", id), "delete")


static func name_field() -> LineEdit:
	var e := LineEdit.new()
	e.max_length = 32
	e.add_theme_font_override("font", Graphite.mono(700))
	e.add_theme_font_size_override("font_size", 19)
	e.add_theme_color_override("font_color", TEXT)
	e.add_theme_color_override("font_placeholder_color", FAINT)
	e.add_theme_color_override("caret_color", ACCENT)
	e.add_theme_color_override("selection_color", Color(ACCENT, 0.4))
	for state in ["normal", "focus", "read_only"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.1)
		sb.border_color = Color(1, 1, 1, 0.7) if state == "focus" else Color(1, 1, 1, 0.2)
		sb.set_border_width_all(2 if state == "focus" else 1)
		sb.content_margin_left = 24
		sb.content_margin_right = 24
		e.add_theme_stylebox_override(state, sb)
	return e


static func _info(def: CarDefinition) -> Dictionary:
	var key := "%s:%s" % [def.id, SpeedUnits.id()]
	if not _infos.has(key):
		_infos[key] = CarStats.describe(def)
	return _infos[key]
