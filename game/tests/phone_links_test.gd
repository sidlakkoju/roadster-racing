extends SceneTree
## A phone that reaches the game over several links at once: one controller, no input
## used twice or lost while it changes links, and replies on the link it chose.

const SESSION := 0x1234567890ABCDEF
const STANDBY := PhoneReceiver.FLAG_STANDBY
const CLOCK := PhoneReceiver.FLAG_CLOCK

var failures := 0
var receiver := PhoneReceiver.new()
var usb := PacketPeerUDP.new()
var lan := PacketPeerUDP.new()


func _initialize() -> void:
	get_root().add_child(receiver)
	_run()


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _packet(seq: int, throttle: float, session := SESSION, link := 0, flags := 0, event := 0, offset := 0) -> PackedByteArray:
	var p := PackedByteArray()
	p.resize(PhoneReceiver.INPUT_LINK_SIZE if session != 0 else PhoneReceiver.INPUT_ZOOM_SIZE)
	p.encode_u16(0, PhoneReceiver.MAGIC)
	p[2] = PhoneReceiver.VERSION
	p[3] = PhoneReceiver.TYPE_INPUT
	p.encode_u32(4, seq)
	p.encode_u64(8, Time.get_ticks_usec())
	p.encode_float(20, throttle)
	p.encode_float(40, 1.0)
	if session != 0:
		p.encode_u64(60, session)
		p[68] = link
		p[69] = flags
		p.encode_u64(72, event)
		p.encode_s64(80, offset)
	return p


## Sends, gives the game's receiver a moment, and returns what came back.
func _send(from: PacketPeerUDP, packet: PackedByteArray) -> Array[PackedByteArray]:
	from.put_packet(packet)
	return await _replies(from)


func _replies(from: PacketPeerUDP) -> Array[PackedByteArray]:
	# --fixed-fps runs frames faster than time passes.
	OS.delay_msec(15)
	for i in 2:
		await physics_frame
	var got: Array[PackedByteArray] = []
	while from.get_available_packet_count() > 0:
		got.append(from.get_packet())
	return got


## A tick that has to wait for the lock while a packet is taken in.
func _packet_during_tick() -> void:
	var r := PhoneReceiver.new()
	r._take_input(_packet(1, 0.5, SESSION, 1), "127.0.0.1", 1, Time.get_ticks_usec())
	var locked := Semaphore.new()
	var reader := Thread.new()
	reader.start(func() -> void:
		r._mutex.lock()
		locked.post()
		OS.delay_msec(20)
		r._take_input(_packet(2, 0.6, SESSION, 1), "127.0.0.1", 1, Time.get_ticks_usec())
		r._mutex.unlock()
	)
	locked.wait()
	r._physics_process(1.0 / 120)
	reader.wait_to_finish()
	_check(r.connected and is_equal_approx(r.throttle, 0.6), "a packet that arrives during a tick keeps the phone connected (age %d us)" % r.last_packet_age_usec)
	r.free()


func _of_type(packets: Array[PackedByteArray], type: int) -> int:
	return packets.filter(func(p: PackedByteArray) -> bool: return p[3] == type).size()


## Advance the arrival clock without sleeping through each dropout.
func _timeouts() -> void:
	var r := PhoneReceiver.new()
	var ip := "127.0.0.1"
	var press := _packet(0xfffffffe, 0.75, SESSION, 2)
	var release := _packet(0xffffffff, 0.0, SESSION, 4)
	r._take_input(press, ip, 1, 1)
	r._take_input(release, ip, 2, 2)
	r.drain_samples()
	var now := 2 + r.timeout_usec + 1
	var reply := r._take_input(press, ip, 1, now)
	_check(reply == PhoneReceiver.TYPE_ECHO and not r._alive(now) and r._throttle == 0.0 and r._peer_port == 2, "a late Wi-Fi press is echoed but cannot undo a Bluetooth release after timeout")
	now += r.timeout_usec + 1
	r._take_input(release, ip, 2, now)
	_check(not r._alive(now) and r.drain_samples().is_empty(), "a duplicate does not reconnect the phone or add an input sample")

	r._take_input(_packet(0, 0.5, SESSION, 2, STANDBY), ip, 1, now + 1)
	_check(r._alive(now + 1) and r._throttle == 0.5 and r._peer_port == 2 and r._received == 1 and r._lost == 0, "a fresh standby packet reconnects across wrap without moving replies")
	r._take_input(_packet(0, 0.5, SESSION, 2), ip, 1, now + 2)
	_check(r._peer_port == 1 and r._received == 1, "the chosen copy still moves replies without applying input twice")

	now += r.timeout_usec + 3
	r._take_input(_packet(0, 0.25, SESSION + 1, 2), ip, 1, now)
	_check(r._throttle == 0.25, "a new session can start with the same sequence number")
	now += r.timeout_usec + 1
	r._take_input(_packet(1000, 0.25, 0), ip, 1, now)
	now += r.timeout_usec + 1
	r._take_input(_packet(999, 0.5, 0), ip, 1, now)
	_check(r._throttle == 0.5, "an older phone can count back after timeout")
	r._take_input(_packet(1, 0.75, 0), ip, 1, now + 1)
	_check(r._throttle == 0.75, "an older phone can still restart its counter while connected")
	r.free()


func _run() -> void:
	_timeouts()
	await process_frame
	for peer: PacketPeerUDP in [usb, lan]:
		peer.bind(0, "127.0.0.1")
		peer.set_dest_address("127.0.0.1", receiver._udp.get_local_port())

	var got := await _send(lan, _packet(1, 0.1, 0))
	_check(got.size() == 1 and got[0].size() == 24 and got[0][3] == 2, "an older phone gets the short echo")
	_check(is_equal_approx(receiver.throttle, 0.1) and receiver.link == "", "and it drives")
	receiver.send_message(receiver.peer_ip, receiver.peer_port, 6, "{}".to_utf8_buffer())
	_check(_of_type(await _replies(lan), 6) == 1, "a message goes out while no packets arrive")
	OS.delay_msec(550)

	var before := Time.get_ticks_usec()
	got = await _send(lan, _packet(10, 0.2, SESSION, 2, STANDBY))
	_check(got.size() == 1 and got[0].size() == 32, "a phone with links gets the long echo")
	var arrival := got[0].decode_u64(24)
	_check(arrival >= before and arrival <= Time.get_ticks_usec(), "with the arrival on the game's clock")
	_check(receiver.link == "lan", "a new phone gets replies even before it picks a link")

	await _send(usb, _packet(11, 0.3, SESSION, 1))
	_check(is_equal_approx(receiver.throttle, 0.3) and receiver.link == "usb", "the chosen link takes over at once")
	_check(receiver.peer_port == usb.get_local_port() and receiver.peer_address == "USB", "and gets the replies")
	var count := receiver.received
	got = await _send(lan, _packet(11, 0.9, SESSION, 2, STANDBY))
	_check(got.size() == 1 and receiver.received == count and is_equal_approx(receiver.throttle, 0.3), "a copy on another link is echoed but not used twice")
	await _send(lan, _packet(12, 0.4, SESSION, 2, STANDBY))
	_check(is_equal_approx(receiver.throttle, 0.4) and receiver.link == "usb", "newer input on a standby link is used without moving replies")

	# The cable is pulled: inputs that were lost with it also went out on Wi-Fi.
	await _send(lan, _packet(13, 0.5, SESSION, 2, STANDBY))
	_check(is_equal_approx(receiver.throttle, 0.5), "input continues on Wi-Fi before the phone has switched")
	await _send(lan, _packet(14, 0.6, SESSION, 2))
	_check(receiver.link == "lan" and receiver.connected and receiver.lost == 0, "then Wi-Fi becomes the link, with nothing lost")
	await _send(usb, _packet(13, 0.0, SESSION, 1))
	_check(receiver.link == "lan" and is_equal_approx(receiver.throttle, 0.6), "a late packet from the old link changes nothing")

	# A link that stalled for seconds delivers what it held back.
	await _send(lan, _packet(1000, 0.6, SESSION, 2))
	count = receiver.received
	await _send(usb, _packet(14, 0.0, SESSION, 1, STANDBY))
	_check(is_equal_approx(receiver.throttle, 0.6) and receiver.received == count, "nor does one held back for seconds")
	await _send(lan, _packet(1001, 0.65, SESSION, 2))
	_check(is_equal_approx(receiver.throttle, 0.65), "and new input still arrives after it")

	# Plugged in again: Wi-Fi is quicker this once, so the same packet arrives there first.
	lan.put_packet(_packet(1002, 0.7, SESSION, 2, STANDBY))
	OS.delay_msec(20)
	await _send(usb, _packet(1002, 0.7, SESSION, 1))
	_check(receiver.link == "usb", "a link becomes the route even if its packet came second")

	await _send(lan, _packet(1900, 1.0, 77, 2))
	_check(is_equal_approx(receiver.throttle, 0.7) and receiver.link == "usb", "another phone can't take over from a live one")

	count = receiver.received
	for at in [16, 20, 24]:
		for bad: float in [NAN, INF]:
			var broken := _packet(1003, 0.2, SESSION, 1)
			broken.encode_float(at, bad)
			await _send_quick(usb, broken)
	_check(receiver.received == count and is_finite(receiver.steer_rad) and is_equal_approx(receiver.throttle, 0.7), "an input that isn't a number is dropped")

	_packet_during_tick()

	receiver._mutex.lock()
	receiver._latencies = {}
	receiver._mutex.unlock()
	var shift := 5000000
	for i in 40:
		await _send_quick(usb, _packet(1010 + i, 0.5, SESSION, 1, CLOCK, Time.get_ticks_usec() - 4000 - shift, shift))
	var stats: Dictionary = receiver.latencies().get("usb", {})
	_check(stats.get("n", 0) == 40 and stats["p50"] >= 4.0 and stats["p50"] < 6.0, "input latency counts from the touch, on the game's clock (%s)" % stats)

	receiver.disconnect_phone()
	_check(not receiver.connected and receiver.peer_ip == "", "disconnecting drops the phone at once")
	got = await _send(usb, _packet(1100, 0.8, SESSION, 1))
	_check(_of_type(got, PhoneReceiver.TYPE_BYE) == 1 and not receiver.connected and receiver.throttle == 0.0, "its next input is told to stop and not used")
	got = await _send(lan, _packet(1101, 0.8, SESSION, 2))
	_check(_of_type(got, PhoneReceiver.TYPE_BYE) == 1 and not receiver.connected, "on its other links too")
	receiver.take_commands()
	var command := PackedByteArray([0x52, 0x50, PhoneReceiver.VERSION, PhoneReceiver.TYPE_COMMAND])
	command.append_array("{}".to_utf8_buffer())
	await _send(usb, command)
	_check(receiver.take_commands().is_empty(), "nor can it send commands")
	got = await _send(usb, _packet(1102, 0.4, SESSION + 1, 1))
	_check(_of_type(got, PhoneReceiver.TYPE_ECHO) == 1 and receiver.connected and is_equal_approx(receiver.throttle, 0.4), "a new session connects straight away")
	await _send(usb, command)
	_check(receiver.take_commands().size() == 1, "and its commands work again")

	receiver.disconnect_phone()
	await _send(usb, _packet(1, 0.5, 0))
	_check(receiver.connected, "an older phone can take over from a disconnected one")
	receiver.disconnect_phone()
	got = await _send(usb, _packet(2, 0.5, 0))
	_check(_of_type(got, PhoneReceiver.TYPE_BYE) == 1 and not receiver.connected, "and stays out while it keeps sending")
	OS.delay_usec(PhoneReceiver.UNBLOCK_USEC + 100000)
	await _send(usb, _packet(3, 0.5, 0))
	_check(receiver.connected, "until it has been silent for a while")

	var info := PairingInfo.pairing_url(47800)
	var id := PairingInfo.host_id()
	_check(id.size() == 8 and PairingInfo.host_key().size() == 8 and id != PairingInfo.host_key(), "the computer has an id and a key")
	_check(info.contains("&id=" + id.hex_encode()) and info.contains("&key=" + PairingInfo.host_key().hex_encode()), "the QR code carries both")
	var windows: Array = []
	for ip: String in ["172.28.48.1", "192.168.56.1", "192.168.137.1", "100.90.1.2", "192.168.1.20"]:
		windows.append({"name": "{%s}" % ip.md5_text(), "friendly": "", "addresses": ["fe80::1", ip]})
	var hosts := PairingInfo.pick_hosts(windows)
	_check(hosts.size() == 3 and hosts[0] == "192.168.1.20", "a Windows PC gives its Wi-Fi address before its virtual adapters' (%s)" % ", ".join(hosts))
	hosts = PairingInfo.pick_hosts([{"name": "docker0", "addresses": ["172.17.0.1"]}, {"name": "wlan0", "addresses": ["10.0.0.1"]}])
	_check(hosts == PackedStringArray(["10.0.0.1", "172.17.0.1"]), "Linux and macOS go by the adapter's name")
	var longest := "phoneracer://pair?hosts=192.168.100.100,192.168.200.200,100.100.100.100&port=47800&id=%s&key=%s" % ["f".repeat(16), "f".repeat(16)]
	_check(QrCode.encode(longest) != null, "the longest pairing address fits the QR code")

	var closing := Time.get_ticks_msec()
	get_root().remove_child(receiver)
	_check(Time.get_ticks_msec() - closing < 200, "the receiver closes promptly while it waits for packets")
	receiver.queue_free()
	print("%d failures" % failures)
	quit(1 if failures > 0 else 0)


func _send_quick(from: PacketPeerUDP, packet: PackedByteArray) -> void:
	from.put_packet(packet)
	OS.delay_msec(2)
	await physics_frame
