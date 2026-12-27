class_name PlayerToasts
extends MenuDraw
## Says when player 2, 3 or 4 joins or leaves. In the menu its own toast shows it.

const HOLD := 2.2
## A track change builds a new scene, where phones that were connected come back quietly.
const SETTLE := 3.0

var drive: DriveScene
var message := ""
var _dot := ACCENT
var _left := 0.0
var _age := 0.0
var _here: Array[bool] = [false, false, false, false]


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _update(delta: float) -> void:
	_age += delta
	_left -= delta
	for i in range(1, LocalPlayers.MAX):
		var here := drive.players.paired(i)
		if here != _here[i]:
			_here[i] = here
			if _age > SETTLE:
				_say(drive.players.list[i], here)


func _say(p: LocalPlayer, here: bool) -> void:
	message = "%s %s" % [p.title(), "joined" if here else "left"]
	if here and drive.race.in_race() and not p.playing:
		message = "%s joins at the next start" % p.title()
	_dot = p.color()
	if here and drive.menu.active and drive.menu.screen != "car":
		message = "%s joined. Go back to Car to pick theirs" % p.title()
	if drive.menu.active:
		drive.menu_ui.toast(message)
	else:
		_left = HOLD


func _draw() -> void:
	_begin()
	var k := spring("toast", 1.0 if _left > 0.0 and not drive.menu.active else 0.0, 18.0, 0.8)
	if k > 0.01:
		# Below the pause menu and the pairing card.
		toast_pill(message, k, 130.0, _dot)
