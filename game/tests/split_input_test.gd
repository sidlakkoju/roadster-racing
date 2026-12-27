extends SceneTree
## Several phones over real UDP: each gets its own seat, controls and replies, and one
## phone alone is always player 1.

const STATE := TimeControl.TYPE_STATE

var drive: DriveScene
var receiver: PhoneReceiver
var phones: Array[Phone] = []
var failures := 0


class Phone:
	var udp := PacketPeerUDP.new()
	var session := 0
	var seq := 0
	var throttle := 0.0
	var steer := 0.0
	var buttons := 0
	var sending := true
	var echoes := 0
	var busy := 0
	var byes := 0
	var states: Array[Dictionary] = []
	var menus := 0

	func _init(port: int, id: int) -> void:
		udp.bind(0, "127.0.0.1")
		udp.set_dest_address("127.0.0.1", port)
		session = id

	func send() -> void:
		seq += 1
		var p := PackedByteArray([0x52, 0x50, PhoneReceiver.VERSION, PhoneReceiver.TYPE_INPUT])
		p.resize(PhoneReceiver.INPUT_LINK_SIZE)
		p.encode_u32(4, seq)
		p.encode_u64(8, Time.get_ticks_usec())
		p.encode_float(16, steer)
		p.encode_float(20, throttle)
		p.encode_u32(28, buttons)
		p.encode_float(40, 1.0)
		p.encode_u64(60, session)
		p[68] = 2
		udp.put_packet(p)

	func command(msg: Dictionary) -> void:
		var p := PackedByteArray([0x52, 0x50, PhoneReceiver.VERSION, PhoneReceiver.TYPE_COMMAND])
		p.append_array(JSON.stringify(msg).to_utf8_buffer())
		udp.put_packet(p)

	func read() -> void:
		while udp.get_available_packet_count() > 0:
			var p := udp.get_packet()
			match int(p[3]):
				PhoneReceiver.TYPE_ECHO: echoes += 1
				PhoneReceiver.TYPE_BUSY: busy += 1
				PhoneReceiver.TYPE_BYE: byes += 1
				TimeControl.TYPE_STATE: states.append(JSON.parse_string(p.slice(4).get_string_from_utf8()))
				FrontEnd.TYPE_MENU: menus += 1

	func forget() -> void:
		read()
		echoes = 0
		busy = 0
		byes = 0
		menus = 0
		states.clear()

	func state() -> Dictionary:
		return states[-1] if not states.is_empty() else {}


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	get_root().add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


## Real time, as the receiver's timeouts are: --fixed-fps runs frames faster than that.
func _for(msec: int) -> void:
	var end := Time.get_ticks_msec() + msec
	while Time.get_ticks_msec() < end:
		for p in phones:
			if p.sending:
				p.send()
		OS.delay_msec(5)
		await physics_frame
		for p in phones:
			p.read()
	await physics_frame


func _join(id: int) -> Phone:
	var p := Phone.new(receiver._udp.get_local_port(), id)
	phones.append(p)
	return p


func _seat_of(p: Phone) -> int:
	for i in LocalPlayers.MAX:
		var s := receiver.seat(i)
		if s.connected and s.peer_port == p.udp.get_local_port():
			return i
	return -1


func _seats() -> Array:
	return phones.map(_seat_of)


## Lets every seat go quiet for good, as if nobody had played for a while.
func _empty() -> void:
	for p in phones:
		p.sending = false
	await _for(20)
	phones.clear()
	for i in LocalPlayers.MAX:
		receiver.seat(i).release()
		drive.players.list[i].seen = -1
	await _for(20)


func _run() -> void:
	for i in 20:
		await physics_frame
	receiver = drive.receiver
	await _alone()
	await _together()
	await _drive_scene()
	await _limit()
	print("FAILED %d" % failures if failures else "all ok")
	quit(1 if failures else 0)


func _alone() -> void:
	var a := _join(0xa1)
	await _for(60)
	_check(_seat_of(a) == 0, "the first phone is player 1")
	# Its app is launched again, at once and then after the old one timed out.
	a.sending = false
	phones.clear()
	var b := _join(0xa2)
	await _for(250)
	_check(_seat_of(b) == -1 and b.busy > 0, "a phone that may be the same one waits while the first is quiet")
	await _for(500)
	_check(_seats() == [0] and not receiver.seat(1).connected, "and is player 1 again")
	b.sending = false
	await _for(900)
	phones.clear()
	var c := _join(0xa3)
	await _for(60)
	_check(_seats() == [0] and c.busy == 0, "so is one launched again a second later")
	await _empty()

	# Two addresses on the network are two phones, without waiting for each other.
	var now := Time.get_ticks_usec()
	receiver._mutex.lock()
	receiver._seq = 1
	receiver._peer = "phone 1"
	receiver._last_arrival = now
	receiver._ips = PackedStringArray(["192.168.1.5"])
	_check(receiver._seat_for("phone 2", "192.168.1.6", false, now) == receiver.seat(1), "another address gets the next seat at once")
	_check(receiver._seat_for("phone 3", "192.168.1.5", false, now) == null, "the same address waits")
	_check(receiver._seat_for("phone 3", "192.168.1.5", false, now + 600000) == receiver, "and gets its seat back")
	receiver.seat(1)._seq = 1
	receiver.seat(1)._peer = "phone 2"
	receiver.seat(1)._last_arrival = now + 600000
	receiver.seat(1)._ips = PackedStringArray(["192.168.1.6"])
	_check(receiver._seat_for("phone 2", "192.168.1.6", false, now + 600000) == receiver.seat(1), "player 2 stays there while player 1 is away for a moment")
	_check(receiver._seat_for("phone 4", "192.168.1.7", false, now + 600000) == receiver.seat(2), "and a new phone doesn't get player 1's seat")
	_check(receiver._seat_for("phone 5", "192.168.1.9", true, now + 600000) == null, "a Simulator waits while a phone plays")
	receiver.seat(1)._simulator = true
	_check(receiver._seat_for("phone 4", "192.168.1.7", false, now + 600000) == receiver.seat(1), "and gives its seat to a phone")
	receiver._mutex.unlock()
	await _empty()


func _together() -> void:
	for i in 4:
		var p := _join(0xb0 + i)
		p.throttle = 0.2 * (i + 1)
		p.steer = 0.1 * (i + 1)
		await _for(40)
	_check(_seats() == [0, 1, 2, 3], "four phones get four seats, in order %s" % [_seats()])
	var right := true
	for i in 4:
		var s := receiver.seat(i)
		right = right and is_equal_approx(s.throttle, phones[i].throttle) and is_equal_approx(s.steer_rad, phones[i].steer) and s.lost == 0
	_check(right, "each seat has its own phone's controls, with nothing lost")

	var fifth := _join(0xb9)
	fifth.throttle = 1.0
	await _for(100)
	_check(fifth.echoes == 0 and fifth.busy > 0 and _seat_of(fifth) == -1, "a fifth phone is busy")
	phones.pop_back()

	for p in phones:
		p.forget()
	for i in 4:
		var s := receiver.seat(i)
		s.send_message(s.peer_ip, s.peer_port, STATE, ('{"to":%d}' % i).to_utf8_buffer())
	await _for(30)
	var own := true
	for i in 4:
		var got := phones[i].states.filter(func(m: Dictionary) -> bool: return m.has("to"))
		own = own and got.size() == 1 and int(got[0]["to"]) == i
	_check(own, "a message goes to its seat's phone only")

	phones[0].sending = false
	phones[2].sending = false
	await _for(700)
	_check(_seats() == [-1, 1, -1, 3], "two drop out and the others stay %s" % [_seats()])
	# A delayed repeat of player 3's last held pedal, with its release lost.
	phones[2].forget()
	phones[2].seq -= 1
	phones[2].send()
	await _for(30)
	_check(phones[2].echoes == 1 and _seats() == [-1, 1, -1, 3] and receiver.seat(2).throttle == 0.0, "a duplicate is echoed without reviving a timed-out player's throttle")
	phones[2].sending = true
	await _for(40)
	phones[0].sending = true
	await _for(40)
	_check(_seats() == [0, 1, 2, 3], "both return to their seats")

	for p in phones:
		p.forget()
	receiver.seat(1).disconnect_phone()
	await _for(60)
	_check(_seats() == [0, -1, 2, 3] and phones[1].byes > 0 and phones[1].echoes <= 1, "disconnecting player 2 leaves the others")
	_check(phones[0].byes + phones[2].byes + phones[3].byes == 0, "who aren't told to stop")
	phones[1].session += 0x100
	await _for(60)
	_check(_seats() == [0, 1, 2, 3], "player 2 connects again to the same seat")
	await _empty()


## Check the first tick with the button down, regardless of how long delivery took.
func _press_pause(i: int, on: bool) -> void:
	var seat := receiver.seat(i)
	phones[i].buttons = TimeControl.BUTTON_PAUSE
	for tick in 20:
		var clock := drive._clock
		phones[i].send()
		OS.delay_msec(5)
		await physics_frame
		if seat.connected and seat.buttons & TimeControl.BUTTON_PAUSE:
			_check(paused == on and drive.time.paused == on and (drive._clock == clock) == on,
				"player %d %s the drive clock on the first tick with Pause down" % [i + 1, "pauses" if on else "resumes"])
			return
	_check(false, "player %d's Pause packet reached the receiver" % (i + 1))


func _drive_scene() -> void:
	drive.goto("track")
	var one := _join(0xc1)
	await _for(400)
	_check(not drive.time._history.is_empty(), "player 1 alone can rewind")
	await _press_pause(0, true)
	one.buttons = 0
	await _for(60)
	await _press_pause(0, false)
	one.buttons = 0
	var two := _join(0xc2)
	two.throttle = 1.0
	await _for(400)
	_check(drive.players.playing().size() == 2, "a second phone puts a second player in")
	_check(two.menus == 0 and two.state().get("nav") == "" and not two.state().has("menu"), "player 2's phone shows the pedals")
	_check(two.state().get("camera") == drive.players.list[1].camera.mode_name(), "with player 2's camera")
	one.buttons = TimeControl.BUTTON_REWIND
	await _for(100)
	_check(drive.time._history.is_empty() and not drive.time.rewinding and not paused, "nobody can rewind together")
	one.buttons = 0
	two.buttons = TimeControl.BUTTON_REWIND
	await _for(60)
	_check(not drive.time.rewinding, "player 2 neither")
	await _press_pause(1, true)
	await _for(100)
	_check(drive.time.paused and one.state().get("nav") == "pause", "player 2 pauses the drive")
	_check(two.state().get("paused") == true and two.state().get("nav") == "", "and keeps a Resume button")
	two.buttons = 0
	await _for(60)
	two.command({"op": "menu_nav", "panel": "pause", "action": "back"})
	two.command({"op": "menu_open"})
	await _for(60)
	_check(drive.time.paused and not drive.menu.active, "player 2 can't use the menus")
	await _press_pause(1, false)
	await _for(100)
	_check(not drive.time.paused, "but can resume")
	two.buttons = 0
	one.command({"op": "menu_open"})
	await _for(100)
	_check(drive.menu.active, "player 1's phone opens the menu")
	await _for(60)
	_check(two.state().get("nav") == "spec", "where player 2's phone gets the arrows to pick a car")
	var mine := drive.menu.car_index()
	two.command({"op": "menu_nav", "panel": "spec", "action": "right"})
	two.command({"op": "menu_start"})
	await _for(100)
	var picked := drive.race.settings.spec(1).car
	_check(picked != mine and drive.menu.car_index() == mine, "which change only player 2's car")
	_check(drive.menu.active and drive.menu.screen == "car", "and nothing else in the menu")
	drive.menu.set_screen("track")
	await _for(100)
	_check(two.state().get("nav") == "" and String(two.state().get("camera")).contains("player 1"), "player 2's phone says who it waits for")
	two.command({"op": "menu_nav", "panel": "spec", "action": "right"})
	await _for(60)
	_check(drive.race.settings.spec(1).car == picked, "and a late press changes nothing")

	one.sending = false
	await _for(700)
	_check(_seats() == [-1, 1], "player 2 keeps the seat at first when player 1 leaves the menu")
	receiver._mutex.lock()
	receiver._last_arrival -= PhoneReceiver.AWAY_USEC
	receiver._mutex.unlock()
	drive.time._first_empty = PhoneReceiver.AWAY_USEC / 1e6
	await _for(60)
	_check(_seats() == [-1, 0], "and becomes player 1 when they stay away")
	await _empty()


func _limit() -> void:
	receiver.max_phones = 1
	var a := _join(0xd1)
	await _for(60)
	var b := _join(0xd2)
	await _for(100)
	_check(_seats() == [0, -1] and b.busy > 0 and b.echoes == 0, "with a limit of one, another phone is busy")
	a.sending = false
	await _for(700)
	_check(_seats() == [-1, 0], "and takes over when the first goes quiet")
