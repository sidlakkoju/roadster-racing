class_name LocalPlayers
extends Node3D
## Who is playing at this computer. A phone that pairs while another is connected becomes
## the next player (PhoneReceiver.seat). Each one gets a car, a camera, a HUD and haptics
## here; the drive scene keeps player 1's. In a race they join at the next start.

signal changed

const MAX := 4
## RaceSettings.split_direction. Horizontal puts the halves one above the other.
const AUTO := "auto"
const HORIZONTAL := "horizontal"
const VERTICAL := "vertical"
const DIRECTIONS := [AUTO, HORIZONTAL, VERTICAL]
## A phone that drops out keeps its car this long in free drive.
const LEAVE_MSEC := 10000
const GAP := Vector2(3.6, 8.0)

var drive: DriveScene
var list: Array[LocalPlayer] = []
var _shown := 1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = -9
	# Alone on the phone and the web, so there is nothing to follow.
	set_physics_process(can_split())
	for i in MAX if can_split() else 1:
		var p := LocalPlayer.new()
		p.index = i
		p.receiver = drive.receiver.seat(i)
		list.append(p)
	var one := list[0]
	one.car = drive.car
	one.camera = drive.camera
	one.hud = drive.hud
	one.feedback = drive.feedback
	one.haptics = drive.haptics
	one.guard = drive.guard
	one.playing = true


## Has a phone, or is forced by the debug panel. Player 1 always counts: they may be on
## the keyboard.
func present(i: int) -> bool:
	if i == 0:
		return true
	if SplitDebug.players > 0:
		return i < SplitDebug.players
	return paired(i)


## Has a phone, or had one a moment ago.
func paired(i: int) -> bool:
	var p := list[i]
	# A phone that was disconnected, rather than lost, has no address left.
	return p.receiver.connected or (p.receiver.peer_address != "" and p.seen >= 0 and Time.get_ticks_msec() - p.seen < LEAVE_MSEC)


## Those whose phone is connected now.
func phones() -> Array[LocalPlayer]:
	return list.filter(func(p: LocalPlayer) -> bool: return p.receiver.connected)


## The web build can pair only one phone, and the phone's own game none.
func can_split() -> bool:
	return not drive.receiver.local and not Graphics.web()


func can_add() -> bool:
	return can_split() and phones().size() < MAX


func disconnect_phone(i: int) -> void:
	list[i].receiver.disconnect_phone()
	list[i].seen = -1


func present_count() -> int:
	var n := 0
	for i in list.size():
		n += int(present(i))
	return n


## Those sharing the screen, player 1 first.
func playing() -> Array[LocalPlayer]:
	return list.filter(func(p: LocalPlayer) -> bool: return p.playing)


func splitting() -> bool:
	return playing().size() > 1 and not drive.menu.active and drive.watched == null \
		and not (drive.showroom != null and drive.showroom.active)


## The cars of players 2 to 4.
func cars() -> Array[Car]:
	var out: Array[Car] = []
	for p in playing():
		if p.index > 0:
			out.append(p.car)
	return out


func player_of(car: Car) -> LocalPlayer:
	for p in list:
		if p.car == car and car != null:
			return p
	return null


## Takes everyone present into the drive that is about to start.
func gather() -> void:
	for p in list:
		p.clear_laps()
		if p.guard != null:
			p.guard.cancel()
		if p.index > 0:
			_set_playing(p, present(p.index))


func leave_all() -> void:
	for p in list:
		if p.index > 0:
			_set_playing(p, false)


## Lines the others up around player 1's place.
func place(at: Transform3D) -> void:
	for p in list:
		if p.index > 0 and p.playing:
			_place(p, at)


func take_competitors() -> void:
	for p in list:
		p.competitor = drive.race.competitor_of(p.car) if p.playing else null
		if p.playing:
			p.camera.snap()


func _place(p: LocalPlayer, at: Transform3D) -> void:
	var offset := Vector3(GAP.x * (p.index % 2), 0, GAP.y * (p.index / 2))
	var to := at.translated_local(offset)
	if drive.in_playground():
		to.origin.y = drive.playground.ground_height(to.origin.x, to.origin.z, at.origin.y + 1.5) + 0.7
	else:
		to.origin.y = drive.track.surface_height(to.origin.x, to.origin.z) + 0.7
	p.car.reset_to(to)
	p.car.hold = false
	p.restart_lap()
	p.camera.snap()


func _set_playing(p: LocalPlayer, on: bool) -> void:
	if on:
		if p.car == null:
			_build(p)
		_dress(p)
	if p.playing == on:
		return
	p.playing = on
	p.competitor = null
	p.car.visible = on
	p.car.freeze = not on
	p.car.process_mode = Node.PROCESS_MODE_PAUSABLE if on else Node.PROCESS_MODE_DISABLED
	p.haptics.process_mode = p.car.process_mode
	p.feedback.process_mode = p.car.process_mode
	p.camera.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
	if not on:
		p.car.reset_to(DriveScene.PARK_SPAWN)
	changed.emit()


func _build(p: LocalPlayer) -> void:
	p.car = Car.new()
	p.car.name = "Player%d" % (p.index + 1)
	p.car.definition = drive.race.settings.spec(p.index).def()
	p.car.tuning = drive.car.tuning if p.car.definition == drive.car.definition else p.car.definition.load_tuning()
	p.car.track = drive.track
	add_child(p.car)
	p.feedback = CarFeedback.new()
	p.feedback.car = p.car
	add_child(p.feedback)
	p.haptics = HapticsLink.new()
	p.haptics.receiver = p.receiver
	p.haptics.feedback = p.feedback
	p.haptics.tuning = drive.haptics.tuning
	add_child(p.haptics)
	p.camera = ChaseCamera.new()
	p.camera.name = "Camera%d" % (p.index + 1)
	p.camera.receiver = p.receiver
	p.camera.time = drive.time
	p.camera.target = p.car
	p.camera.far = drive.camera.far
	p.camera.set_process_unhandled_input(false)
	add_child(p.camera)
	p.hud = DriveHud.new()
	p.hud.name = "Hud%d" % (p.index + 1)
	p.hud.player = p
	p.hud.car = p.car
	p.hud.receiver = p.receiver
	p.hud.drive = drive
	p.hud.visible = false
	drive.hud.add_sibling(p.hud)
	p.guard = BoundsGuard.new()
	p.guard.car = p.car
	p.guard.track = drive.track
	p.guard.respawn = func() -> void: drive.return_to_road(p.car, p.competitor)
	p.assist = DriverAssist.new(drive.race)
	p.guard.returned.connect(func() -> void:
		p.assist.restart()
		p.restart_lap()
		p.camera.snap())
	p.guard.cover(p.hud)
	add_child(p.guard)


## The car the player picked in the garage. In the same car as player 1 it also shares the
## setup they are tuning.
func _dress(p: LocalPlayer) -> void:
	var main := drive.car
	var spec := drive.race.settings.spec(p.index)
	if p.car.definition != spec.def():
		p.car.set_definition(spec.def())
	if p.car.definition == main.definition and p.car.tuning != main.tuning:
		p.car.tuning = main.tuning
	p.car.help = main.help
	p.car.apply_tuning()
	spec.dress(p.car)
	p.car.set_rain(main._rain)


func _physics_process(delta: float) -> void:
	var now := Time.get_ticks_msec()
	for p in list:
		if p.receiver.connected:
			p.seen = now
	if drive.menu.active or get_tree().paused:
		for p in list:
			p.last_buttons = p.receiver.buttons
		return
	if not drive.race.in_race():
		_come_and_go()
	for p in list:
		if p.index > 0 and p.playing:
			_drive(p, delta)
	if playing().size() != _shown:
		_shown = playing().size()
		changed.emit()


func _come_and_go() -> void:
	for p in list:
		if p.index == 0 or p.playing == present(p.index):
			continue
		_set_playing(p, not p.playing)
		if p.playing:
			_place(p, drive.car.global_transform.translated_local(Vector3(0, 0, GAP.y)))


func _drive(p: LocalPlayer, delta: float) -> void:
	var r := p.receiver
	var car := p.car
	var pressed := r.buttons & ~p.last_buttons
	p.last_buttons = r.buttons
	if r.connected:
		car.input_steer = drive.shaper.shape(r.steer_rad, drive.race.settings.steering_sensitivity)
		car.input_throttle = r.throttle
		car.input_brake = r.brake
		if car.pilot_mode() == 0 and not drive.in_playground():
			var helped := p.assist.drive(car, Vector3(car.input_steer, r.throttle, r.brake), delta)
			car.input_steer = helped.x
			car.input_throttle = helped.y
			car.input_brake = helped.z
			if p.assist.wants_rescue:
				p.guard.bring_back()
		p.hud.input_source = "Phone"
	elif SplitDebug.bots:
		_follow_line(p)
	else:
		car.input_steer = 0.0
		car.input_throttle = 0.0
		car.input_brake = 0.0
	p.hud.steer_input = car.input_steer
	if car.definition.id == "roadster" and not car.hold:
		_fly(p, pressed)
	if pressed & 1:
		reset(p)
	_time_lap(p)


## Boost and Fly as player 1 has them, without the landing assist after ordinary jumps.
func _fly(p: LocalPlayer, pressed: int) -> void:
	var r := p.receiver
	var car := p.car
	var fresh := r.connected and r.last_packet_age_usec < 120000
	var held := p.guard.fresh_press(r.buttons & (PhoneReceiver.FLY | PhoneReceiver.BOOST))
	var fly := fresh and (held & PhoneReceiver.FLY) != 0
	if fly and pressed & PhoneReceiver.FLY and car.pilot_mode() == 0:
		car.start_flight("pilot")
	if car.pilot_mode() != 0 and car.easy_flying():
		var wish := Vector3(car.input_steer, r.throttle, r.brake) if fresh else Vector3.ZERO
		var course := p.assist.fly(car, wish, get_physics_process_delta_time(), drive.in_playground())
		car.input_steer = 0.0
		car.fly_easily(fresh and (held & PhoneReceiver.BOOST) != 0 and r.brake <= 0.0, fly, course.x, course.y, drive.flight_tune.values)
		return
	var axes := Vector3.ZERO
	if car.pilot_mode() == 0:
		p.flying = false
	else:
		car.input_steer = 0.0
		var angles := DriveScene.pilot_angles(r)
		if fresh and angles.is_finite():
			if not p.flying:
				p.neutral = angles
				p.flying = true
			axes = drive.pilot_axes(r, angles, p.neutral)
	var boost := fresh and (held & PhoneReceiver.BOOST) != 0 and car.input_brake <= 0.0
	car.pilot_input(boost, fly, drive.flight_tune.rates(axes), drive.flight_tune.values, fresh or not p.flying)


## Steers for the racing line at its speed. Only for trying layouts without phones.
func _follow_line(p: LocalPlayer) -> void:
	var car := p.car
	var line := drive.race.line
	var i := p.track_index
	if i < 0:
		return
	var n := drive.track.points.size()
	var ahead: Vector3 = drive.track.points[(i + 4 + int(car.speed * 0.25)) % n]
	var to := car.global_transform.affine_inverse() * ahead
	car.input_steer = clampf(atan2(to.x, -to.z) * 2.0, -1.0, 1.0)
	var want: float = minf(line.line_v[(i + int(car.speed * 0.5)) % line.line_v.size()] * 0.8, 45.0)
	car.input_throttle = clampf((want - car.speed) * 0.3, 0.0, 1.0)
	car.input_brake = clampf((car.speed - want) * 0.15, 0.0, 1.0)


func _time_lap(p: LocalPlayer) -> void:
	p.run_top = maxf(p.run_top, p.car.linear_velocity.length())
	if drive.in_playground():
		return
	var track := drive.track
	var n := track.points.size()
	var i := track.nearest(p.car.global_position, p.track_index)
	if p.track_index > n * 0.9 and i < n * 0.1:
		if p.lap_start >= 0.0:
			p.last_lap = drive._clock - p.lap_start
			p.best_lap = p.last_lap if p.best_lap < 0.0 else minf(p.best_lap, p.last_lap)
		p.lap_start = drive._clock
	elif p.track_index >= 0 and p.track_index < n * 0.1 and i > n * 0.9:
		p.lap_start = -1.0
	p.track_index = i
	p.lap_time = drive._clock - p.lap_start if p.lap_start >= 0.0 else -1.0


func reset(p: LocalPlayer) -> void:
	if p.index == 0:
		drive._reset_car()
		return
	if p.guard.busy():
		return
	if not p.car.hold and p.guard.outside():
		p.guard.bring_back()
		return
	if p.competitor != null and not p.car.hold:
		drive.race.rescue(p.competitor)
		p.camera.snap()
		return
	var xf := p.car.global_transform
	var heading := Vector3(-xf.basis.z.x, 0, -xf.basis.z.z)
	var basis := Basis.looking_at(heading.normalized(), Vector3.UP) if heading.length() > 0.1 else Basis()
	var held := p.car.hold
	if Playground.contains(xf.origin, 20.0):
		var ground := drive.playground.ground_height(xf.origin.x, xf.origin.z, xf.origin.y + 1.5)
		p.car.reset_to(Transform3D(basis, Vector3(xf.origin.x, ground + 0.7, xf.origin.z)))
	else:
		p.car.reset_to(drive.track.reset_transform(xf.origin, basis, p.track_index))
	p.car.hold = held
	p.restart_lap()
	p.camera.snap()
