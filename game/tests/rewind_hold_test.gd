extends SceneTree
## The phone's Rewind button over real UDP: holding it rewinds until it is let go, from the
## driving controls and from the pause pad, and a tap goes back a little.
##
## The app picks its screen from the state it gets, and its Rewind button lets go when that
## screen changes (controller/PhoneRacer/Screens/RewindHold.swift). So this also checks what
## the game tells the phone meanwhile.

const TICKS := TimeControl.TICKS

var drive: DriveScene
var time: TimeControl
var udp := PacketPeerUDP.new()
var seq := 0
var buttons := 0
var state := {}
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 0
	get_root().add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


## One physics tick, with the phone sending what it holds now.
func _tick() -> void:
	seq += 1
	var p := PackedByteArray([0x52, 0x50, PhoneReceiver.VERSION, PhoneReceiver.TYPE_INPUT])
	p.resize(PhoneReceiver.INPUT_LINK_SIZE)
	p.encode_u32(4, seq)
	p.encode_u64(8, Time.get_ticks_usec())
	p.encode_u32(28, buttons)
	p.encode_float(40, 1.0)
	p.encode_u64(60, 0xc0)
	p[68] = 2
	udp.put_packet(p)
	OS.delay_usec(500)
	await physics_frame
	while udp.get_available_packet_count() > 0:
		var reply := udp.get_packet()
		if reply[3] == TimeControl.TYPE_STATE:
			state = JSON.parse_string(reply.slice(4).get_string_from_utf8())


func _ticks(n: int) -> void:
	for i in n:
		await _tick()


## Until the packets on their way have arrived.
func _until(done: Callable) -> bool:
	for i in 60:
		if done.call():
			return true
		await _tick()
	return done.call()


func _hold(seconds: float, from: String) -> void:
	buttons = TimeControl.BUTTON_REWIND
	_check(await _until(func() -> bool: return time.rewinding), "%s: pressing Rewind rewinds" % from)
	var stopped := 0
	var slowest := INF
	var last := time.playhead
	for i in int(seconds * TICKS):
		await _tick()
		stopped += int(not time.rewinding)
		slowest = minf(slowest, last - time.playhead)
		last = time.playhead
	_check(stopped == 0, "%s: a held Rewind never stops (%d ticks stopped)" % [from, stopped])
	_check(slowest > 0.9, "%s: it goes back on every tick (%.2f frames at least)" % [from, slowest])
	_check(time.rewind_offset() >= seconds, "%s: %.0f s of holding goes back %.1f s" % [from, seconds, time.rewind_offset()])
	_check(state.get("rewinding", false) and state.get("nav") == "", "%s: the phone hears it is rewinding, with no panel" % from)


func _let_go(from: String) -> void:
	buttons = 0
	_check(await _until(func() -> bool: return not time.rewinding), "%s: letting go stops" % from)
	var at := time.playhead
	await _ticks(30)
	_check(time.frozen and time.paused and time.playhead == at, "%s: it stays there until the throttle" % from)


func _run() -> void:
	for i in 20:
		await physics_frame
	time = drive.time
	udp.bind(0, "127.0.0.1")
	udp.set_dest_address("127.0.0.1", drive.receiver._udp.get_local_port())
	await _ticks(12 * TICKS)
	_check(drive.receiver.connected and not time.paused, "the phone is driving")
	_check(state.get("nav") == "", "the phone shows the driving controls")

	await _hold(3.0, "driving")
	await _let_go("driving")

	time.resume()
	await _ticks(TICKS)
	time.pause()
	await _until(func() -> bool: return state.get("nav") == "pause")
	_check(state.get("nav") == "pause", "the phone shows the pause pad")
	await _hold(3.0, "paused")
	await _let_go("paused")

	time.resume()
	await _ticks(TICKS)
	var before := time.frame
	buttons = TimeControl.BUTTON_REWIND
	await _ticks(12)
	await _let_go("tap")
	var back := float(before - time.frame) / TICKS
	_check(back > -0.1 and back < 0.5, "a tap goes back a little (%.2f s)" % back)
	print("FAILED %d" % failures if failures else "all ok")
	quit(1 if failures else 0)
