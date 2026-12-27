class_name SplitGarage
extends Node3D
## The car step of the menu while several people play: each picks a car, paint, rims and
## calipers in their own part of the screen, with their own phone's arrows. Once everyone
## is ready, player 1 goes on to the track. SplitView shows the pictures, GaragePane draws
## the controls and RaceSettings.spec holds the choices.

## Kept free above the panes for the menu's top bar, in UI units.
const BAR := 104.0
## Everyone sees the last player get ready before the screen changes.
const READY_HOLD := 0.6
## Grid boxes between two cars. An even number puts them all on the side with more room.
const SPACING := 2
const EASE := 9.0
## The car's half size as the camera sees it, and one wheel's, with some air around them.
const CAR_ROOM := Vector2(2.75, 1.3)
const WHEEL_ROOM := Vector2(0.64, 0.5)

var drive: DriveScene
var active := false
var stands: Array[Stand] = []
var _lined_up := -1
var _all_ready := 0.0


class Stand:
	var player: LocalPlayer
	var car: Car
	## Every car this player tried, by id. Player 1's belong to the showroom.
	var cars := {}
	var camera: Camera3D
	var light: SpotLight3D
	var pane: GaragePane
	## Player 1's is the menu's own.
	var focus := "car"
	var ready := false
	var chosen := []
	var yaw := 0.0
	var spin := 0.0
	## From the whole car to its wheel, 0 to 1.
	var close := 0.0


func _ready() -> void:
	name = "SplitGarage"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	process_mode = Node.PROCESS_MODE_ALWAYS
	# After the showroom changed player 1's car, before SplitView copies the cameras.
	process_priority = 10


func players() -> Array[LocalPlayer]:
	var out: Array[LocalPlayer] = []
	for s in stands:
		out.append(s.player)
	return out


func has_player(index: int) -> bool:
	return stand_of(index) != null


func stand_of(index: int) -> Stand:
	for s in stands:
		if s.player.index == index:
			return s
	return null


## The visible cars of players 2 to 4.
func cars() -> Array[Car]:
	var out: Array[Car] = []
	for s in stands:
		if s.player.index > 0 and s.car != null and s.car.visible:
			out.append(s.car)
	return out


func camera_of(index: int) -> Camera3D:
	var s := stand_of(index)
	return s.camera if s != null else null


func first_view() -> Transform3D:
	return stands[0].camera.global_transform


func spec(s: Stand) -> PlayerSpec:
	return drive.race.settings.spec(s.player.index)


func rows(s: Stand) -> Array:
	var def := spec(s).def()
	var out := ["car", "paint"]
	if not Car.Rims.options(def.id).is_empty():
		out.append("rims")
	if def.id == "roadster":
		out.append("calipers")
	return out + ["ready"]


func focus_of(s: Stand) -> String:
	return drive.menu_ui.focus if s.player.index == 0 else s.focus


func set_focus(s: Stand, row: String) -> void:
	if s.player.index == 0:
		drive.menu_ui.focus = row
	else:
		s.focus = row


## An arrow or button of player 2 to 4's phone. Player 1's go through the menu.
func navigate(index: int, action: String, held := false) -> void:
	var s := stand_of(index)
	if s == null:
		return
	var list := rows(s)
	match action:
		"up", "down":
			s.focus = list[clampi(list.find(s.focus) + (1 if action == "down" else -1), 0, list.size() - 1)]
		"left", "right":
			if s.focus != "ready":
				drive.menu.step_spec(index, s.focus, 1 if action == "right" else -1)
		"select":
			if not held:
				select(s, s.focus)
		"back":
			s.ready = false


## Confirms a choice, which leads to Ready.
func select(s: Stand, row: String) -> void:
	set_focus(s, "ready")
	s.pane.springs.kick("press:" + row, 0.9)
	if row == "ready":
		s.ready = not s.ready


func pick(s: Stand, row: String, i: int) -> void:
	set_focus(s, row)
	drive.menu.pick_spec(s.player.index, row, i)


func step(s: Stand, row: String, dir: int) -> void:
	set_focus(s, row)
	drive.menu.step_spec(s.player.index, row, dir)


## The mouse works in every pane, also for a player without a phone.
func click(at: Vector2) -> bool:
	for s in stands:
		if s.pane.visible and s.pane.get_global_rect().has_point(at):
			return s.pane.click_at(s.pane.get_global_transform().affine_inverse() * at)
	return false


func point(at: Vector2) -> void:
	for s in stands:
		s.pane.hover = s.pane.get_global_transform().affine_inverse() * at


func spin_at(at: Vector2, dx: float) -> void:
	for s in stands:
		if s.pane.get_global_rect().has_point(at):
			s.spin = clampf(dx * 0.35, -8.0, 8.0)
			s.yaw += dx * 0.006


## Stands the other players' cars on the grid next to player 1's and returns how many.
func line_up() -> int:
	if drive.players.present_count() < 2:
		return 0
	_sync()
	_lined_up = Engine.get_process_frames()
	for i in range(1, stands.size()):
		var slot := Showroom.grid_slot(drive.track, i)
		_stand(stands[i].car, slot[0], slot[1])
	return stands.size() - 1


func _process(delta: float) -> void:
	var menu := drive.menu
	var here := menu.active and menu.screen == "car"
	active = here and not drive.tuning_panel.visible and drive.showroom.display != null and drive.players.present_count() > 1
	if not here:
		_all_ready = 0.0
		for s in stands:
			s.ready = false
	if not active:
		var lined_up := _lined_up == Engine.get_process_frames()
		for s in stands:
			s.pane.hide()
			s.light.hide()
			if s.car != null and s.player.index > 0:
				s.car.visible = lined_up
		return
	_sync()
	for i in stands.size():
		_film(stands[i], i, delta)
	if stands.all(func(s: Stand) -> bool: return s.ready):
		_all_ready += delta
		if _all_ready >= READY_HOLD:
			menu.next()
	else:
		_all_ready = 0.0


## A stand for everyone here, with the car they picked.
func _sync() -> void:
	for s in stands.duplicate():
		if not drive.players.present(s.player.index):
			_remove(s)
	for p in drive.players.list:
		if drive.players.present(p.index) and not has_player(p.index):
			_add(p)
	stands.sort_custom(func(a: Stand, b: Stand) -> bool: return a.player.index < b.player.index)
	for s in stands:
		var choice := spec(s)
		if s.player.index == 0:
			s.car = drive.showroom.display
		else:
			_show(s, choice)
		var now := choice.choices()
		if now != s.chosen:
			if not s.chosen.is_empty():
				s.ready = false
				if now[0] != s.chosen[0]:
					s.yaw = 0.0
					s.spin = 0.0
			s.chosen = now
		if s.player.index > 0 and not s.focus in rows(s):
			s.focus = "ready"


func _add(p: LocalPlayer) -> void:
	var s := Stand.new()
	s.player = p
	s.camera = Camera3D.new()
	s.camera.name = "Camera%d" % (p.index + 1)
	s.camera.far = drive.showroom.camera.far
	add_child(s.camera)
	s.light = drive.showroom.key_light.duplicate()
	s.light.name = "KeyLight%d" % (p.index + 1)
	s.light.visible = false
	add_child(s.light)
	s.pane = GaragePane.new()
	s.pane.name = "GaragePane%d" % (p.index + 1)
	s.pane.garage = self
	s.pane.stand = s
	s.pane.drive = drive
	s.pane.visible = false
	# Under the menu, whose cards cover the panes.
	var ui := drive.menu_ui.get_parent()
	ui.add_child(s.pane)
	ui.move_child(s.pane, drive.menu_ui.get_index())
	stands.append(s)


func _remove(s: Stand) -> void:
	for c: Car in s.cars.values():
		c.queue_free()
	s.camera.queue_free()
	s.light.queue_free()
	s.pane.queue_free()
	stands.erase(s)


func _show(s: Stand, choice: PlayerSpec) -> void:
	var def := choice.def()
	if s.car == null or s.car.definition != def:
		if s.car != null:
			s.car.visible = false
		if not s.cars.has(def.id):
			var c := drive.showroom._make_car(def, def.paint(choice.paint()))
			c.name = "Player%d_%s" % [s.player.index + 1, def.id]
			s.cars[def.id] = c
			Graphics.apply_car(c, true)
		s.car = s.cars[def.id]
	choice.dress(s.car)


func _stand(c: Car, ground: Vector3, forward: Vector3) -> void:
	c.visible = true
	drive.showroom._place(c, ground, forward)


func _film(s: Stand, place: int, delta: float) -> void:
	var car := s.car
	var slot := Showroom.grid_slot(drive.track, place * SPACING)
	var ground: Vector3 = slot[0]
	var fwd: Vector3 = slot[1]
	var side := fwd.cross(Vector3.UP).normalized()
	var wheels := focus_of(s) in ["rims", "calipers"]
	s.close = lerpf(s.close, 1.0 if wheels else 0.0, 1.0 - exp(-delta * EASE))
	s.spin *= exp(-delta * Showroom.SPIN_DECAY)
	s.yaw = wrapf(s.yaw + s.spin * delta, -PI, PI)
	if wheels:
		s.yaw = lerp_angle(s.yaw, 0.0, 1.0 - exp(-delta * EASE))
		s.spin = 0.0
	_stand(car, ground, fwd.rotated(Vector3.UP, s.yaw))
	if s.player.index > 0:
		car.animate_parked(delta)
	# Angle around the car from its nose, distance and height, and what it looks at: right,
	# up and back from the middle of the car. The close-up is of the right rear wheel.
	var t := car.tuning
	var hub := Vector3(t.track_rear * 0.5 + t.wheel_width_rear * 0.5, t.wheel_radius_rear, t.wheelbase * 0.5)
	var eye_at := Vector2(hub.x, hub.z) + Vector2.from_angle(0.32) * 2.3
	var angle := lerpf(0.715, PI * 0.5 + eye_at.angle(), s.close)
	var dist := lerpf(7.45, eye_at.length(), s.close)
	var up := lerpf(1.52, 0.59, s.close)
	# The nose is nearer the camera and looks longer than the tail.
	var look := Vector3(0, 0.62, -0.45).lerp(hub, s.close)
	var eye := ground + (fwd * cos(angle) + side * sin(angle)) * dist + Vector3.UP * up
	var aim := ground + side * look.x + Vector3.UP * look.y - fwd * look.z
	s.camera.global_transform = Transform3D(Basis.looking_at(aim - eye, Vector3.UP), eye)
	var laid_out: bool = drive.split.active and drive.split.garage_shown and drive.split.shown.has(s.player)
	s.pane.visible = laid_out and not drive.settings_panel.visible
	if laid_out:
		s.pane.fit(drive.split.pane(s.player.index))
		_frame(s.camera, eye.distance_to(aim), CAR_ROOM.lerp(WHEEL_ROOM, s.close), s.pane)
	s.light.visible = drive.lighting().index != 0
	if s.light.visible:
		var above := ground + Vector3.UP * 9.0 - side * 2.0
		s.light.global_transform = Transform3D(Basis.looking_at(Vector3.DOWN, fwd), above)
		if wheels:
			var at := ground + side * hub.x + Vector3.UP * hub.y - fwd * hub.z
			s.light.look_at_from_position(at + side * 2.3 + Vector3.UP * 1.5 - fwd * 1.4, at)


## Fits `room` around the middle of the picture into the part the controls leave free.
static func _frame(cam: Camera3D, dist: float, room: Vector2, pane: GaragePane) -> void:
	var free := pane.free_part()
	var aspect := pane.size.x / maxf(pane.size.y, 1.0)
	var half := maxf(room.y / (dist * free.size.y), room.x / (dist * aspect * free.size.x))
	cam.fov = rad_to_deg(atan(half)) * 2.0
	var off := (free.get_center() - Vector2(0.5, 0.5)) * 2.0
	cam.h_offset = -off.x * half * aspect * dist
	cam.v_offset = off.y * half * dist
