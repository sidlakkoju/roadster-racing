class_name PauseMenu
extends MenuDraw

const WIDTH := 500.0

var drive: DriveScene
var focus := 0
## The mouse moved or clicked since the last frame. A resting mouse leaves the choice to the keys.
var _pointed := false
var _was_visible := false
var pair_open := false
## Whether a phone was already connected when the card opened (as in MenuUi).
var adding := false
var pair_presence := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func items() -> Array:
	var list := [
		["resume", "Resume"],
		["restart", _restart_title()],
		["line", "Racing line · %s" % ("On" if drive.line_view.visible else "Off")],
		["layout", "Edit layout"],
		["settings", "Settings"],
		["menu", "Main menu"],
	]
	if drive.players.can_add():
		list.insert(4, ["pair", "Pair phone" if drive.players.phones().is_empty() else "Add a player"])
	return list


func _restart_title() -> String:
	match drive.place:
		"race":
			return "Restart race"
		"solo":
			return "Restart hot lap"
		"hotlap", "hotlap_level":
			return "Restart AI hot lap"
	return "Back to start"


func wanted() -> bool:
	var t := drive.time
	return drive.roadster_console == null and t != null and t.paused and not t.rewinding and not t.frozen and not drive.menu.active and not drive.settings_panel.visible and not drive.tuning_panel.visible and not touch_ui() and not drive.hud_layout.visible


func _update(_delta: float) -> void:
	visible = wanted()
	# Keep the place when coming back from Settings, the layout editor or the display.
	if not drive.time.paused:
		focus = 0
	focus = mini(focus, items().size() - 1)
	if visible and not _was_visible:
		springs.snap("open", 0.0)
	if not visible or (not drive.players.can_add() if adding else not drive.players.phones().is_empty()):
		pair_open = false
	if not visible:
		_pointed = false
		springs.snap("pair_open", 0.0)
	pair_presence = spring("pair_open", 1.0 if pair_open else 0.0, 15.0, 0.86)
	_was_visible = visible


func _toggle_pairing() -> void:
	pair_open = not pair_open
	if pair_open:
		adding = not drive.players.phones().is_empty()


## Where the pairing card goes, centred with room for Done below it.
func pair_position(card: Vector2) -> Vector2:
	return Vector2((size.x - card.x) * 0.5, (size.y - card.y - 64.0) * 0.5 - 16.0 * (1.0 - pair_presence))


func choose(id: String) -> void:
	match id:
		"resume":
			drive.time.resume()
		"restart":
			drive.goto(drive.place)
		"line":
			drive.toggle_racing_line()
		"layout":
			drive.hud_layout.open()
		"pair":
			_toggle_pairing()
		"settings":
			drive.settings_panel.open()
		"menu":
			drive.menu.open("car")


func _gui_input(event: InputEvent) -> void:
	_pointed = _pointed or event is InputEventMouse
	super(event)


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	_keys_used = true
	var key := event as InputEventKey
	if pair_open:
		if not key.physical_keycode in [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_UP, KEY_DOWN]:
			return
		if not key.physical_keycode in [KEY_UP, KEY_DOWN] and not key.is_echo():
			_toggle_pairing()
		get_viewport().set_input_as_handled()
		return
	var list := items()
	match key.physical_keycode:
		KEY_UP:
			focus = posmod(focus - 1, list.size())
		KEY_DOWN:
			focus = posmod(focus + 1, list.size())
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if key.is_echo():
				return
			choose(list[focus][0])
		_:
			return
	get_viewport().set_input_as_handled()


func _draw() -> void:
	_begin()
	var k := spring("open", 1.0, 15.0, 0.75)
	_fade = clampf(k, 0.0, 1.0)
	scrim(0.35)
	_fade = 1.0
	var list := items()
	var pitch := 62.0
	var h := 100.0 + list.size() * pitch + 52.0
	var r := Rect2(Vector2(size.x * 0.5 - WIDTH * 0.5, size.y * 0.5 - h * 0.5), Vector2(WIDTH, h))
	hit(Rect2(Vector2.ZERO, size), func() -> void: pass)
	if pair_presence > 0.01:
		var card := drive.pairing.get_rect()
		layer(pair_presence, Vector2.ZERO, 1.0, Vector2.ZERO, pair_open)
		button(Rect2(card.get_center().x - 80, card.end.y + 14, 160, 50), "Done", _toggle_pairing)
		end_layer()
	k *= 1.0 - clampf(pair_presence, 0.0, 1.0)
	layer(k, Vector2(0, (1.0 - k) * 22.0), 0.95 + 0.05 * k, r.get_center(), not pair_open)
	panel(r, 0.74)
	heading(r.position + Vector2(32, 64), "PAUSED", 36)
	var y0 := r.position.y + 94.0
	var x := r.position.x + PAD
	var w := WIDTH - PAD * 2.0
	var fy := spring("focus", y0 + focus * pitch)
	pill(Rect2(Vector2(x, fy), Vector2(w, 54)), TEXT)
	for i in list.size():
		var rr := Rect2(Vector2(x, y0 + i * pitch), Vector2(w, 54))
		var over := hit(rr, choose.bind(list[i][0]), "pause:%s" % list[i][0])
		if over and _pointed:
			focus = i
		var on := clampf(1.0 - absf(fy - rr.position.y) / pitch, 0.0, 1.0)
		if i == focus and not pair_open:
			ring(Rect2(Vector2(x, fy), rr.size).grow(-5))
		var col := Color(0.9, 0.9, 0.9).lerp(Graphite.INK, on)
		heading(Vector2(rr.position.x + 20, rr.get_center().y + 7), list[i][1], 18, col, rr.size.x - 68)
		label_c(Vector2(rr.end.x - 26, rr.get_center().y + 7), "›", 22, col, 700)
	_pointed = false
	caps(Vector2(r.position.x + 32, r.end.y - 24), "↑↓ select   ⏎ choose   P or esc resume", Color(1, 1, 1, 0.55), 13)
	end_layer()
