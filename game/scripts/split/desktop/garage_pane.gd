class_name GaragePane
extends MenuDraw
## One player's controls in SplitGarage, over the picture of their car. The menu passes
## the mouse on.

## The least a pane lays out, in UI units. Smaller panes scale it down.
const LEAST := Vector2(820, 470)
## Narrower panes have the controls below the car instead of beside it.
const BESIDE := 1.25
const COLUMN := 440.0
const EDGE := 32.0
const PITCH := 52.0
const READY_H := 58.0
const TITLES := {"car": "Car", "paint": "Paint", "rims": "Rims", "calipers": "Brakes"}
const LABEL_W := 104.0

var drive: DriveScene
var garage: SplitGarage
var stand: SplitGarage.Stand


func _ready() -> void:
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true


func fit(r: Rect2) -> void:
	var k := minf(1.0, minf(r.size.x / LEAST.x, r.size.y / LEAST.y))
	scale = Vector2(k, k)
	size = r.size / k
	position = r.position


func shows_focus() -> bool:
	return super() if stand.player.index == 0 else true


func beside() -> bool:
	return size.x >= size.y * BESIDE


func _panel_rect() -> Rect2:
	# As tall as the car with the most rows, so nothing moves with another car.
	var h := 4 * PITCH + READY_H + 34.0
	if beside():
		return Rect2(EDGE, size.y - h - minf(EDGE, (size.y - h) * 0.12), COLUMN, h)
	var w := minf(size.x - EDGE * 2.0, 640.0)
	return Rect2((size.x - w) * 0.5, size.y - h - EDGE, w, h)


## The part of the picture without controls, from 0 to 1.
func free_part() -> Rect2:
	if size.x < 1.0 or size.y < 1.0:
		return Rect2(0, 0, 1, 1)
	var p := _panel_rect()
	if beside():
		var x := p.end.x / size.x
		return Rect2(x, 0, 1.0 - x, 1)
	var top := 130.0 / size.y
	return Rect2(0, top, 1, p.position.y / size.y - top)


func _draw() -> void:
	_begin()
	var choice := garage.spec(stand)
	var def := choice.def()
	_shade()
	_title(def)
	var focus := garage.focus_of(stand)
	var p := _panel_rect()
	panel(p, 0.62)
	draw_rect(Rect2(p.position, Vector2(5, p.size.y)), a(stand.player.color()))
	var y := p.position.y + 12.0
	for row_id: String in garage.rows(stand):
		if row_id == "ready":
			continue
		var r := Rect2(p.position.x + 16, y, p.size.x - 28, PITCH - 6.0)
		hit(r, garage.set_focus.bind(stand, row_id), row_id)
		if focus == row_id:
			pill(r, Color(1, 1, 1, 0.1))
		caps(Vector2(r.position.x + 12, r.get_center().y + 6), TITLES[row_id], TEXT if focus == row_id else DIM, 16)
		var area := r.grow_individual(-LABEL_W, 0, -6, 0)
		match row_id:
			"car":
				_arrows(area, row_id, def.name_shown())
			"rims":
				var i := Car.Rims.options(def.id).keys().find(choice.rim())
				_arrows(area, row_id, Car.Rims.options(def.id)[choice.rim()][0])
				MenuUi.draw_wheel(self, area.position + Vector2(68, area.size.y * 0.5), 21, def.id, i, Car.Brakes.IDS.find(choice.calipers))
			"paint":
				_chips(area, row_id, def.paints, choice.paint())
			"calipers":
				_chips(area, row_id, Car.Brakes.COLORS, Car.Brakes.IDS.find(choice.calipers))
		y += PITCH
	_ready_button(Rect2(p.position.x + 16, p.end.y - READY_H - 12, p.size.x - 28, READY_H))
	focus_ring(focus, "pane")


func _shade() -> void:
	var dark := Color(0, 0, 0, 0.55)
	var clear := Color(0, 0, 0, 0)
	if beside():
		var w := _panel_rect().end.x + 120.0
		draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(w, 0), Vector2(w, size.y), Vector2(0, size.y)]), PackedColorArray([dark, clear, clear, dark]))
	else:
		draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(size.x, 0), Vector2(size.x, 190), Vector2(0, 190)]), PackedColorArray([dark, dark, clear, clear]))


func _title(def: CarDefinition) -> void:
	var x := EDGE if beside() else _panel_rect().position.x
	var w := COLUMN if beside() else _panel_rect().size.x
	var tag := stand.player.title()
	var tag_w := heading_width(tag, 22) + 28.0
	stamp(Rect2(x, 22, tag_w, 34), tag, 24, stand.player.color(), INK)
	var stats: Dictionary = MenuUi._info(def).stats
	Graphite.over_scene(self, Vector2(x + tag_w + 14, 46), ("%s / %s" % [stats.power, stats.top]).to_upper(), Graphite.title(680), 19, a(TEXT))
	var model := def.name_shown()
	headline(Vector2(x, 116), model, Graphite.display_size(model.to_upper(), 62, w))


func _arrows(r: Rect2, row_id: String, text: String) -> void:
	var left := Vector2(r.position.x + 20, r.get_center().y)
	var right := Vector2(r.end.x - 20, r.get_center().y)
	round_button(left, 19, "‹", garage.step.bind(stand, row_id, -1), "less:" + row_id)
	round_button(right, 19, "›", garage.step.bind(stand, row_id, 1), "more:" + row_id)
	var lead := 52.0 if row_id == "rims" else 0.0
	var room := right.x - left.x - 52.0 - lead
	var title := text.to_upper()
	var px := Graphite.display_size(title, 24, room)
	Graphite.text_c(self, Vector2((left.x + right.x + lead) * 0.5, left.y + px * 0.36), title, Graphite.display(), px, a(TEXT))


func _chips(r: Rect2, row_id: String, colors: Array, selected: int) -> void:
	var w := minf(r.size.x / maxi(colors.size(), 1), 46.0)
	for i in colors.size():
		var cell := Rect2(r.position.x + i * w, r.position.y, w, r.size.y)
		var over := hit(cell, garage.pick.bind(stand, row_id, i), "%s:%d" % [row_id, i])
		var on := i == selected
		var chip := cell.grow_individual(-1.5, -5, -1.5, -5)
		pill(chip, TEXT if on else Color(1, 1, 1, 0.7 if over else 0.3))
		if on:
			pill(chip.grow(-3), INK)
		pill(chip.grow(-5 if on else -1), colors[i])


func _ready_button(r: Rect2) -> void:
	var tune := stand.player.index == 0
	var main := r.grow_individual(0, 0, -132 if tune else 0, 0)
	if stand.ready:
		var over := hit(main, garage.select.bind(stand, "ready"), "ready")
		stamp(_scaled(main, press("ready")), _waiting(), 25, GOOD.lightened(0.15) if over else GOOD, INK)
	else:
		button(main, "Ready", garage.select.bind(stand, "ready"), true, true, "ready")
	if tune:
		button(Rect2(main.end.x + 12, r.position.y, 120, r.size.y), "Tune ↗", drive.menu_ui._tune, false, true, "tune")


func _waiting() -> String:
	var left := garage.stands.filter(func(s: SplitGarage.Stand) -> bool: return not s.ready)
	if left.is_empty():
		return "Ready"
	return "Ready / waiting for %s" % (left[0].player.title() if left.size() == 1 else "%d players" % left.size())
