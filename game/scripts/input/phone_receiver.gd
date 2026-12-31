class_name PhoneReceiver
extends Node

const MAGIC := 0x5052
const VERSION := 1
const TYPE_INPUT := 1
const TYPE_ECHO := 2
const TYPE_BUSY := 9
const TYPE_BYE := 10
const TYPE_TUNING := 3
const TYPE_COMMAND := 4
const INPUT_SIZE := 32
const INPUT_ORBIT_SIZE := 40
const INPUT_ZOOM_SIZE := 44
const INPUT_FLIGHT_SIZE := 52
const INPUT_STICK_SIZE := 60
const BOOST := 512
const FLY := 1024
const STICK := 2048
const ABSOLUTE_ROLL := 4096
const SIMULATOR := 8192
const ECHO_SIZE := 24
const ECHO_LINK_SIZE := 32
const INPUT_LINK_SIZE := 88
const FLAG_STANDBY := 1
const FLAG_CLOCK := 2
# Links by the id in the packet. See docs/CONTROLLER_LINKS.md.
const LINK_NAMES := ["", "usb", "lan", "p2p", "ble"]
const LINK_TITLES := {"usb": "USB", "p2p": "Direct Wi-Fi", "ble": "Bluetooth"}
const LATENCY_SAMPLES := 1024
const SEQ_MOD := 0x100000000
const SEQ_HALF := 0x80000000
const SESSION_RESET_BACKSTEP := 512
const MAX_PENDING_SAMPLES := 4096
# The web build's phone has no address: replies to it go back over WebRTC
# whatever address they name, so it is given this one for the code that checks.
const WEB_PEER_IP := "webrtc"
const WEB_PEER_PORT := 1
const ACTIVITY_INTERVAL_USEC := 5000000
const UNBLOCK_USEC := 2000000
## A seat is kept this long for the phone that dropped out of it.
const AWAY_USEC := 10000000
## Commands kept for players 2 to 4 until they are read, once a frame.
const MAX_WAITING_COMMANDS := 32

@export var port := 47800
@export var timeout_usec := 500000
## How many phones may drive at once, up to the number of seats. With 1, another phone is
## busy until the first goes quiet, and then takes its place.
@export_range(1, 4) var max_phones := 4

var steer_rad := 0.0
var throttle := 0.0
var brake := 0.0
var buttons := 0
var flight_angles := Vector2.ZERO
var flight_stick := Vector2.ZERO
var orbit_yaw := 0.0
var orbit_pitch := 0.0
var orbit_zoom := 1.0
var connected := false
var peer_address := ""
var peer_ip := ""
var peer_port := 0
var received := 0
var lost := 0
var out_of_order := 0
var ignored := 0
var last_packet_age_usec := -1
var link := ""
var local := OS.has_feature("ios") or OS.get_environment("PHONE_RACER_TOUCH") == "1" or WebPage.touch()

## The receiver that owns the socket and passes this one its phone's packets. Null for
## player 1's, which is that receiver.
var hub: PhoneReceiver
## Every seat shares player 1's lock, which also covers this list.
var _seats: Array[PhoneReceiver] = [self]

var _udp := PacketPeerUDP.new()
var _waker := PacketPeerUDP.new()
var _links: RefCounted
var _web: WebPhoneLink
var _thread := Thread.new()
var _mutex := Mutex.new()
var _running := false

var _seq := -1
var _steer := 0.0
var _throttle := 0.0
var _brake := 0.0
var _buttons := 0
var _flight_angles := Vector2.ZERO
var _flight_stick := Vector2.ZERO
var _orbit_yaw := 0.0
var _orbit_pitch := 0.0
var _orbit_zoom := 1.0
var _peer := ""
var _simulator := false
var _peer_ip := ""
var _peer_port := 0
## The phone's own addresses. Not the loopback ones, which any phone gets over a cable.
var _ips := PackedStringArray()
var _last_arrival := 0
var _received := 0
var _lost := 0
var _out_of_order := 0
var _ignored := 0
var _pending_samples := PackedInt64Array()
var _link := 0
var _route_seq := -1
var _route_peer := ""
var _latencies := {}
var _blocked := {}
var _blocked_routes := {}
## When phones that wait for a seat were first heard.
var _waiting := {}
var _log: FileAccess
var _outbox := []
var _commands := []
var _declares_activity := OS.has_feature("macos") and ClassDB.class_exists("NativeDevice")
var _last_activity := -ACTIVITY_INTERVAL_USEC


func _ready() -> void:
	if hub != null:
		local = false
		return
	var log_path := OS.get_environment("PHONE_RACER_LOG")
	if not log_path.is_empty():
		_log = FileAccess.open(log_path, FileAccess.WRITE)
		if _log:
			_log.store_line("arrival_us,seq,phone_us,peer,link,latency_us")
	var port_override := OS.get_environment("PHONE_RACER_PORT")
	if port_override.is_valid_int():
		port = port_override.to_int()
	if local:
		return
	# Browsers have no UDP sockets: the web build reaches the phone over WebRTC,
	# polled from _physics_process on the main thread.
	if OS.has_feature("web"):
		_web = WebPhoneLink.new()
		_running = true
		return
	var err := _udp.bind(port, "*")
	if err != OK:
		push_error("PhoneReceiver could not bind UDP port %d (error %d)" % [port, err])
		return
	var bound := _udp.get_local_port()
	_waker.set_dest_address("127.0.0.1", bound)
	_running = true
	_thread.start(_receive_loop, Thread.PRIORITY_HIGH)
	_start_links(bound, port_override.is_valid_int())


func _exit_tree() -> void:
	_running = false
	if _links != null:
		_links.call("stop")
	if _thread.is_started():
		_wake()
		_thread.wait_to_finish()
	_udp.close()
	if _web != null:
		_web.close()
	if _log:
		_log.close()


func _physics_process(delta: float) -> void:
	if local:
		connected = true
		return
	if _web != null:
		_poll_web(delta)
	_mutex.lock()
	# Under the lock: a packet that arrived after `now` would have a negative age and
	# count as a lost phone, which releases every control for a tick.
	var now := Time.get_ticks_usec()
	steer_rad = _steer
	throttle = _throttle
	brake = _brake
	buttons = _buttons
	flight_angles = _flight_angles
	flight_stick = _flight_stick
	orbit_yaw = _orbit_yaw
	orbit_pitch = _orbit_pitch
	orbit_zoom = _orbit_zoom
	link = LINK_NAMES[_link]
	peer_address = LINK_TITLES.get(link, "%s:%d" % [_peer_ip, _peer_port]) if not _peer.is_empty() else ""
	peer_ip = _peer_ip
	peer_port = _peer_port
	received = _received
	lost = _lost
	out_of_order = _out_of_order
	ignored = _ignored
	last_packet_age_usec = now - _last_arrival if _last_arrival > 0 else -1
	_mutex.unlock()
	connected = last_packet_age_usec >= 0 and last_packet_age_usec < timeout_usec
	if connected and _web != null:
		WebPage.count("pair-phone")
	if connected and _declares_activity and now - _last_activity >= ACTIVITY_INTERVAL_USEC:
		_last_activity = now
		NativeDevice.declare_user_activity()
	if not connected:
		throttle = 0.0
		brake = 0.0


## Player `i + 1`'s phone. Each has its own input, connection and replies.
func seat(i: int) -> PhoneReceiver:
	while _seats.size() <= i:
		var next := PhoneReceiver.new()
		next.name = "Seat%d" % (_seats.size() + 1)
		next.hub = self
		next.process_physics_priority = process_physics_priority
		next.timeout_usec = timeout_usec
		next._mutex = _mutex
		_mutex.lock()
		_seats.append(next)
		_mutex.unlock()
		add_child(next)
	return _seats[i]


func drain_samples() -> PackedInt64Array:
	_mutex.lock()
	var samples := _pending_samples
	_pending_samples = PackedInt64Array()
	_mutex.unlock()
	return samples


func feed(steer: float, throttle_in: float, brake_in: float, held: int, yaw := 0.0, pitch := 0.0, zoom := 1.0) -> void:
	steer_rad = steer
	throttle = clampf(throttle_in, 0.0, 1.0)
	brake = clampf(brake_in, 0.0, 1.0)
	buttons = held
	orbit_yaw = yaw
	orbit_pitch = pitch
	orbit_zoom = zoom if zoom > 0.0 else 1.0


func push_command(body: Dictionary) -> void:
	_mutex.lock()
	_commands.append({"ip": "", "port": 0, "body": JSON.stringify(body)})
	_mutex.unlock()


func send_message(ip: String, to_port: int, type: int, payload: PackedByteArray) -> void:
	if hub != null:
		hub.send_message(ip, to_port, type, payload)
		return
	if not _running:
		return
	var packet := PackedByteArray()
	packet.resize(4)
	packet.encode_u16(0, MAGIC)
	packet[2] = VERSION
	packet[3] = type
	packet.append_array(payload)
	if _web != null:
		_web.send(packet)
		return
	_mutex.lock()
	_outbox.append([ip, to_port, packet])
	_mutex.unlock()
	_wake()


## Input latency for each link, from the touch or motion sample to this receiver:
## {"usb": {"n": 1024, "p50": 0.6, "p95": 0.9, "p99": 1.4}} in milliseconds.
func latencies() -> Dictionary:
	_mutex.lock()
	var samples := _latencies.duplicate(true)
	_mutex.unlock()
	var stats := {}
	for id: int in samples:
		var sorted: PackedInt64Array = samples[id]["us"]
		sorted.sort()
		var entry := {"n": sorted.size()}
		for q: int in [50, 95, 99]:
			entry["p%d" % q] = sorted[roundi((sorted.size() - 1) * q / 100.0)] / 1000.0
		stats[LINK_NAMES[id]] = entry
	return stats


func link_title() -> String:
	return "Browser" if peer_ip == WEB_PEER_IP else str(LINK_TITLES.get(link, "Wi-Fi"))


func disconnect_phone() -> void:
	var main := hub if hub != null else self
	_mutex.lock()
	if not _peer.is_empty():
		main._blocked[_peer] = Time.get_ticks_usec()
		main._blocked_routes["%s:%d" % [_peer_ip, _peer_port]] = true
	_forget()
	_commands = []
	_mutex.unlock()
	connected = false
	link = ""
	peer_address = ""
	peer_ip = ""
	peer_port = 0
	throttle = 0.0
	brake = 0.0
	buttons = 0
	flight_angles = Vector2.ZERO
	flight_stick = Vector2.ZERO


## Gives the seat up, so its phone moves to the first free one with its next packet.
func release() -> void:
	_mutex.lock()
	_forget()
	_mutex.unlock()


func _forget() -> void:
	_peer = ""
	_peer_ip = ""
	_peer_port = 0
	_link = 0
	_route_seq = -1
	_route_peer = ""
	_seq = -1
	_simulator = false
	_ips = PackedStringArray()
	_last_arrival = 0
	_throttle = 0.0
	_brake = 0.0
	_buttons = 0
	_flight_angles = Vector2.ZERO
	_flight_stick = Vector2.ZERO
	_latencies = {}


func link_status() -> Dictionary:
	return _links.call("status") if _links != null else {}


## USB, Bluetooth and direct Wi-Fi arrive through the native library, which passes
## them on to our own UDP port. Tests pick a port, and get only UDP unless they ask.
func _start_links(bound: int, test: bool) -> void:
	var wanted := OS.get_environment("PHONE_RACER_LINKS")
	if wanted == "0" or (test and wanted != "1") or not ClassDB.class_exists("PhoneLinks"):
		return
	_links = ClassDB.instantiate("PhoneLinks")
	if not _links.call("start", bound, PairingInfo.host_id(), PairingInfo.host_key()):
		_links = null


## The receive loop sleeps until a packet arrives, so replies and the exit send one.
func _wake() -> void:
	_waker.put_packet(PackedByteArray([0]))


func take_commands() -> Array:
	_mutex.lock()
	var commands := _commands
	_commands = []
	_mutex.unlock()
	return commands


func _receive_loop() -> void:
	var echo := PackedByteArray()
	echo.resize(ECHO_SIZE)
	echo.encode_u16(0, MAGIC)
	echo[2] = VERSION
	echo[3] = TYPE_ECHO
	var dest_ip := ""
	var dest_port := 0
	while _running:
		_mutex.lock()
		var outgoing := _outbox
		_outbox = []
		_mutex.unlock()
		for item: Array in outgoing:
			_udp.set_dest_address(item[0], item[1])
			_udp.put_packet(item[2])
			dest_ip = ""
		if _udp.get_available_packet_count() == 0:
			if _udp.wait() != OK:
				OS.delay_msec(1)
			continue
		while _udp.get_available_packet_count() > 0:
			var packet := _udp.get_packet()
			var arrival := Time.get_ticks_usec()
			var ip := _udp.get_packet_ip()
			var from_port := _udp.get_packet_port()
			if not _is_input_packet(packet):
				_take_command(packet, ip, from_port)
				continue
			if ip != dest_ip or from_port != dest_port:
				dest_ip = ip
				dest_port = from_port
				_udp.set_dest_address(dest_ip, dest_port)
			echo[3] = _take_input(packet, ip, from_port, arrival)
			_udp.put_packet(_echo(echo, packet, arrival))


func _poll_web(delta: float) -> void:
	var echo := PackedByteArray()
	echo.resize(ECHO_SIZE)
	echo.encode_u16(0, MAGIC)
	echo[2] = VERSION
	echo[3] = TYPE_ECHO
	for packet in _web.poll(delta):
		var arrival := Time.get_ticks_usec()
		if not _is_input_packet(packet):
			_take_command(packet, WEB_PEER_IP, WEB_PEER_PORT)
			continue
		var reply := _take_input(packet, WEB_PEER_IP, WEB_PEER_PORT, arrival)
		echo[3] = TYPE_BYE if reply == TYPE_BYE else TYPE_ECHO
		_web.send(_echo(echo, packet, arrival))


func _echo(echo: PackedByteArray, packet: PackedByteArray, arrival: int) -> PackedByteArray:
	echo.encode_u32(4, packet.decode_u32(4))
	echo.encode_u64(8, packet.decode_u64(8))
	var linked := _session(packet) != 0
	echo.resize(ECHO_LINK_SIZE if linked else ECHO_SIZE)
	echo.encode_u32(16, Time.get_ticks_usec() - arrival)
	if linked:
		echo.encode_u32(20, 0)
		echo.encode_u64(24, arrival)
	return echo


func _take_command(packet: PackedByteArray, ip: String, from_port: int) -> void:
	if not _is_command_packet(packet):
		return
	_mutex.lock()
	# Only player 1's phone may change menus or tuning while anyone plays. The others'
	# commands stay with their seat, where FrontEnd takes only their own garage's.
	var now := Time.get_ticks_usec()
	if _blocked_routes.has("%s:%d" % [ip, from_port]):
		pass
	elif (ip == _peer_ip and from_port == _peer_port) or not _seats.any(func(s: PhoneReceiver) -> bool: return s._alive(now)):
		_commands.append({"ip": ip, "port": from_port, "body": packet.slice(4).get_string_from_utf8()})
	else:
		for s in _seats:
			if s != self and s._alive(now) and ip == s._peer_ip and from_port == s._peer_port and s._commands.size() < MAX_WAITING_COMMANDS:
				s._commands.append({"ip": ip, "port": from_port, "body": packet.slice(4).get_string_from_utf8()})
	_mutex.unlock()


func _take_input(packet: PackedByteArray, ip: String, from_port: int, arrival: int) -> int:
	var seq := packet.decode_u32(4)
	var phone_time := packet.decode_u64(8)
	var session := _session(packet)
	# One phone may use several links at once, each with its own address.
	var peer := "%s:%d" % [ip, from_port] if session == 0 else "phone %x" % session
	var link_id := clampi(packet[68], 0, LINK_NAMES.size() - 1) if session != 0 else 0
	var latency := _latency(packet, arrival) if session != 0 else -1
	if _log:
		_log.store_line("%d,%d,%d,%s:%d,%s,%d" % [arrival, seq, phone_time, ip, from_port, LINK_NAMES[link_id], latency])
	_mutex.lock()
	if _is_blocked(peer, "%s:%d" % [ip, from_port], session, arrival):
		_mutex.unlock()
		return TYPE_BYE
	var to := _seat_for(peer, ip, (packet.decode_u32(28) & SIMULATOR) != 0, arrival)
	if to == null:
		_ignored += 1
		_mutex.unlock()
		return TYPE_BUSY
	var newest := to._ingest(packet, seq, phone_time, arrival, peer)
	var owns_input := to._peer == peer
	if owns_input:
		if not ip.begins_with("127.") and not to._ips.has(ip):
			to._ips.append(ip)
		if latency >= 0:
			to._record_latency(link_id, latency)
	if newest if session == 0 else to._is_route(packet, seq, peer):
		to._link = link_id
		to._route_seq = seq
		to._route_peer = peer
		to._peer_ip = ip
		to._peer_port = from_port
	_mutex.unlock()
	return TYPE_ECHO if owns_input else TYPE_BUSY


func _alive(now: int) -> bool:
	return _seq >= 0 and now - _last_arrival <= timeout_usec


## The seat a phone drives from, or null while it has to wait.
func _seat_for(peer: String, ip: String, simulator: bool, now: int) -> PhoneReceiver:
	var count := mini(max_phones, _seats.size())
	if count <= 1:
		return self
	for i in count:
		var s := _seats[i]
		# After a long absence with nobody at player 1's place, the phone starts there.
		if s._peer == peer and (now - s._last_arrival < AWAY_USEC or _alive(now)):
			return s
	var to := _free_seat(peer, ip, simulator, now, count)
	if to != null:
		_waiting.erase(peer)
		for s in _seats:
			if s != to and s._peer == peer:
				s._forget()
	return to


## A place for a phone with a new session: a different phone, or one whose app was
## launched again and should get its old seat.
func _free_seat(peer: String, ip: String, simulator: bool, now: int, count: int) -> PhoneReceiver:
	if not _waiting.has(peer) or now - int(_waiting[peer]) > timeout_usec:
		if _waiting.size() > 16:
			_waiting.clear()
		_waiting[peer] = now
	var since: int = _waiting[peer]
	var cable := ip.begins_with("127.")
	var in_use := 0
	for i in count:
		var s := _seats[i]
		# A Simulator nobody is using must not become a player next to a phone.
		if simulator and not s._simulator and s._alive(now):
			return null
		in_use += int(s._last_arrival > 0 and now - s._last_arrival < AWAY_USEC)
	var best: PhoneReceiver
	var best_rank := -1
	var wait := false
	for i in count:
		var s := _seats[i]
		var same := s._ips.has(ip)
		var maybe := same or cable or s._ips.is_empty()
		if s._alive(now) and (simulator or not s._simulator):
			# Perhaps this phone's previous run: it is another one if it is heard again.
			wait = wait or (maybe and s._last_arrival <= since)
			continue
		var rank := 1
		if same and _alive(now):
			rank = 3
		elif s._last_arrival > 0 and now - s._last_arrival < AWAY_USEC and not s._simulator:
			# Someone else's, unless it was the only player.
			rank = 3 if same else (2 if maybe or (i == 0 and in_use == 1) else 0)
		if rank > best_rank or (rank == 0 and best_rank == 0 and s._last_arrival < best._last_arrival):
			best = s
			best_rank = rank
	return null if wait and best_rank < 3 else best


func _is_blocked(peer: String, route: String, session: int, arrival: int) -> bool:
	if _blocked.is_empty():
		return false
	if _blocked.has(peer):
		var since: int = _blocked[peer]
		if session != 0 or arrival - since < UNBLOCK_USEC:
			_blocked[peer] = arrival
			_blocked_routes[route] = true
			return true
		_blocked.erase(peer)
	_blocked_routes.erase(route)
	return false


## 0 for phones from before links.
func _session(packet: PackedByteArray) -> int:
	return packet.decode_u64(60) if packet.size() >= INPUT_LINK_SIZE else 0


## Replies follow the phone's chosen link. The same packet may have come over another
## link first, so a link can become the route with a sequence number we already have.
func _is_route(packet: PackedByteArray, seq: int, peer: String) -> bool:
	if peer != _peer:
		return false
	if _route_peer != peer:
		return true
	return packet[69] & FLAG_STANDBY == 0 \
		and (seq == _seq or posmod(seq - _route_seq, SEQ_MOD) < SEQ_HALF)


func _latency(packet: PackedByteArray, arrival: int) -> int:
	if packet[69] & FLAG_CLOCK == 0:
		return -1
	var latency := arrival - packet.decode_s64(80) - packet.decode_s64(72)
	return latency if latency >= 0 and latency < 10000000 else -1


func _record_latency(link_id: int, latency: int) -> void:
	if not _latencies.has(link_id):
		_latencies[link_id] = {"at": 0, "us": PackedInt64Array()}
	var ring: Dictionary = _latencies[link_id]
	var samples: PackedInt64Array = ring["us"]
	if samples.size() < LATENCY_SAMPLES:
		samples.append(latency)
	else:
		samples[ring["at"]] = latency
	ring["us"] = samples
	ring["at"] = (ring["at"] + 1) % LATENCY_SAMPLES


func _is_command_packet(packet: PackedByteArray) -> bool:
	return packet.size() > 4 \
		and packet.decode_u16(0) == MAGIC \
		and packet[2] == VERSION \
		and packet[3] == TYPE_COMMAND


## A steer or pedal that isn't a number would stay in the car's steering until a reset.
func _is_input_packet(packet: PackedByteArray) -> bool:
	return packet.size() >= INPUT_SIZE \
		and packet.decode_u16(0) == MAGIC \
		and packet[2] == VERSION \
		and packet[3] == TYPE_INPUT \
		and is_finite(packet.decode_float(16) + packet.decode_float(20) + packet.decode_float(24))


func _ingest(packet: PackedByteArray, seq: int, phone_time: int, arrival: int, peer: String) -> bool:
	var peer_alive := _alive(arrival)
	var simulator := (packet.decode_u32(28) & SIMULATOR) != 0
	if _simulator and not simulator:
		peer_alive = false
	if peer_alive and peer != _peer:
		_ignored += 1
		return false
	# A linked phone keeps counting across timeouts. A late copy must not
	# reconnect its seat and restore controls the player already released.
	var reset_counts := not peer_alive
	if peer_alive or (peer == _peer and _session(packet) != 0):
		var ahead := posmod(seq - _seq, SEQ_MOD)
		if ahead == 0:
			return false
		if ahead >= SEQ_HALF:
			# An older phone can restart its counter at the same address.
			if SEQ_MOD - ahead > SESSION_RESET_BACKSTEP and _session(packet) == 0:
				reset_counts = true
			else:
				_out_of_order += 1
				return false
		elif peer_alive:
			_lost += ahead - 1
	if reset_counts:
		_lost = 0
		_out_of_order = 0
		_ignored = 0
		_received = 0
	if peer != _peer:
		_ips = PackedStringArray()
		_latencies = {}
	_seq = seq
	_peer = peer
	_simulator = simulator
	_last_arrival = arrival
	_received += 1
	_steer = packet.decode_float(16)
	_throttle = clampf(packet.decode_float(20), 0.0, 1.0)
	_brake = clampf(packet.decode_float(24), 0.0, 1.0)
	_buttons = packet.decode_u32(28) & ~SIMULATOR
	_flight_angles = Vector2.ZERO
	if packet.size() >= INPUT_FLIGHT_SIZE:
		var angles := Vector2(packet.decode_float(44), packet.decode_float(48))
		if angles.is_finite():
			_flight_angles = angles
	_flight_stick = Vector2.ZERO
	if _buttons & STICK and packet.size() >= INPUT_STICK_SIZE:
		var stick := Vector2(packet.decode_float(52), packet.decode_float(56))
		if stick.is_finite():
			_flight_stick = stick.clamp(Vector2(-1, -1), Vector2.ONE).limit_length()
	var has_orbit := packet.size() >= INPUT_ORBIT_SIZE
	_orbit_yaw = packet.decode_float(32) if has_orbit else 0.0
	_orbit_pitch = packet.decode_float(36) if has_orbit else 0.0
	if not (is_finite(_orbit_yaw) and is_finite(_orbit_pitch)):
		_orbit_yaw = 0.0
		_orbit_pitch = 0.0
	_orbit_zoom = packet.decode_float(40) if packet.size() >= INPUT_ZOOM_SIZE else 1.0
	if not (is_finite(_orbit_zoom) and _orbit_zoom > 0.0):
		_orbit_zoom = 1.0
	if _pending_samples.size() < MAX_PENDING_SAMPLES * 2:
		_pending_samples.append(arrival)
		_pending_samples.append(phone_time)
	return true
