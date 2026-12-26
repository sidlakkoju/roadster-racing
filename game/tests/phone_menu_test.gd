extends SceneTree

const LIMIT := 1200

var steps: Array[Callable] = []
var waits: Array[int] = []
var at := 0
var wait := 0
var failures: PackedStringArray = []
var phone := PacketPeerUDP.new()
var simulator := PacketPeerUDP.new()
var menus: Array = []
var tracks: Array = []
var sketches: Array = []
var biggest := 0
var nav := ""
var seq := 0
var input_timeout := 0
var _hold_finish := false
var saved_id := ""
var rev_before := 0
var saved_at := 0
var menu_rev := 0
var list_rev := 0
var dir := ""


func drive() -> DriveScene:
	return DriveScene.current


static func loop_points(n := 260, w := 760.0, h := 330.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		var t := TAU * i / n
		out.append(Vector2(w * 0.5, h * 0.5) + Vector2(sin(t) * w * 0.4, sin(t) * cos(t) * h * 0.8))
	return out


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	dir = "user://phone_menu_test_%d" % OS.get_process_id()
	OS.set_environment("PHONE_RACER_TRACKS_DIR", dir)
	phone.bind(0, "127.0.0.1")
	simulator.bind(0, "127.0.0.1")
	var d: DriveScene = load("res://scenes/drive.tscn").instantiate()
	d.open_menu = 1
	get_root().add_child(d)
	_queue(30, func() -> void:
		_pedals(0, 0, simulator)
	)
	_queue(6, func() -> void:
		_check(drive().receiver.peer_port == simulator.get_local_port(), "Simulator can control an idle game")
		_pedals(0, 0)
	)
	_queue(6, func() -> void:
		_check(drive().receiver.peer_port == phone.get_local_port(), "a physical phone takes over from Simulator")
		while simulator.get_available_packet_count() > 0:
			simulator.get_packet()
		_pedals(1, 1, simulator)
		var command := PackedByteArray([0x52, 0x50, 1, 4])
		command.append_array('{"op":"menu_screen","to":"mode"}'.to_utf8_buffer())
		simulator.put_packet(command)
		_send({"op": "menu_tracks"})
	)
	_queue(20, func() -> void:
		var busy := false
		while simulator.get_available_packet_count() > 0:
			var reply := simulator.get_packet()
			busy = busy or reply[3] == PhoneReceiver.TYPE_BUSY
		_check(busy and drive().receiver.throttle == 0 and drive().menu.screen == "car", "inactive Simulator gets a busy reply and cannot drive or navigate")
		var list := _track_list()
		var ids := list.map(func(t: Dictionary) -> String: return t["id"])
		_check(ids.has("circuit") and ids.has("playground"), "the track list has the built-in tracks (%s)" % ", ".join(ids))
		var pg: Dictionary = list[ids.find("playground")] if ids.has("playground") else {}
		_check(pg.get("modes", []) == ["free", "topspeed"], "the playground offers free drive and top speed")
		var c: Dictionary = list[ids.find("circuit")] if ids.has("circuit") else {}
		_check((c.get("outline", []) as Array).size() >= 32, "the circuit comes with an outline")
		var m := _last_menu()
		_check(m.has("tracks_rev") and m.has("build") and m.has("info"), "the menu state carries tracks_rev, build and info")
		rev_before = int(m.get("tracks_rev", 0))
		_pedals(0, 0)
		_nav("car", "settings")
	)
	_queue(8, func() -> void:
		_check(nav == "settings", "the game advertises the topmost panel")
		_nav("settings", "back")
		_nav("car", "select")
		_nav("car", "select")
	)
	_queue(8, func() -> void:
		_check(nav == "track", "a stale Select cannot skip the track step")
		_nav("track", "up")
		_nav("track", "select")
	)
	_queue(10, func() -> void:
		var m := _last_menu()
		_check(m.get("screen") == "draw" and (m.get("sketch", {}) as Dictionary).has("len"), "the phone opens the drawing screen")
		var line := PackedVector2Array()
		for i in 40:
			line.append(Vector2(20 + i * 15, 100))
		_send_stroke(1, line, Vector2(760, 330), [])
	)
	_queue(20, func() -> void:
		var s := _last_sketch()
		_check(s.get("sid") == 1 and not s.get("ok", true) and s.get("error", false), "a straight line is turned down (%s)" % s.get("msg", ""))
		_send_stroke(2, loop_points(), Vector2(760, 330), [2, 0, 1, 0])
	)
	_queue(60, func() -> void:
		var s := _last_sketch()
		_check(s.get("sid") == 2 and s.get("ok", false), "a figure eight sent in chunks, out of order and repeated, cleans (%s)" % s.get("msg", ""))
		var outline: Array = s.get("outline", [])
		_check(outline.size() >= 80, "the cleaned outline comes back (%d values)" % outline.size())
		var inside := true
		for i in range(0, outline.size(), 2):
			inside = inside and outline[i] > -40 and outline[i] < 800 and outline[i + 1] > -40 and outline[i + 1] < 370
		_check(inside, "the outline is in the phone's canvas")
		_check((s.get("cross", []) as Array).size() == 1, "the crossing is marked")
		_check(drive().track_sketch.stroke.size() >= 200, "the Mac's drawing screen shows the phone's drawing")
		_send({"op": "menu_sketch_length", "i": 2})
	)
	_queue(60, func() -> void:
		var s := _last_sketch()
		_check(s.get("len") == 2 and s.get("ok", false) and String(s.get("msg", "")).begins_with("3."), "the length changes to long (%s)" % s.get("msg", ""))
		saved_at = menus.size()
		_send({"op": "menu_sketch_save", "name": "Phone eight"})
	)
	_queue(6, func() -> void:
		var s := _last_sketch()
		saved_id = String(s.get("saved", ""))
		_check(saved_id.begins_with("user:"), "saving answers with the new track's id (%s)" % saved_id)
		var m := _last_menu()
		_check(m.get("screen") == "track" and m.get("track") == saved_id, "the menu goes back to the track step with it chosen")
		list_rev = int(m.get("tracks_rev", 0))
		menu_rev = int(m.get("rev", 0))
		_check(list_rev != rev_before, "tracks_rev changes with the list")
		var built := menus.slice(saved_at).filter(func(b: Dictionary) -> bool: return float(b.get("build", -1.0)) >= 0.0 and String(b.get("build_text", "")).contains("Phone eight"))
		_check(not built.is_empty(), "the state shows the track being built")
		_check(((m.get("info", {}) as Dictionary).get("facts", []) as Array).size() == 4, "the state carries the drawn track's facts")
	)
	_queue(30, func() -> void:
		_check(drive().built_track_id() == saved_id, "the scene is rebuilt around the drawn track")
		menus.clear()
		tracks.clear()
		_send({"op": "menu_tracks"})
	)
	_queue(20, func() -> void:
		var m := _last_menu()
		_check(int(m.get("rev", 0)) > menu_rev, "the menu revision counts on after the rebuild (%d, then %d)" % [menu_rev, m.get("rev", 0)])
		_check(int(m.get("tracks_rev", 0)) == list_rev, "an unchanged list keeps its tracks_rev")
		var list := _track_list()
		var mine := list.filter(func(t: Dictionary) -> bool: return t["id"] == saved_id)
		_check(mine.size() == 1 and mine[0]["drawn"] and mine[0]["name"] == "Phone eight", "the new track is in the list, drawn")
		_check(mine.size() == 1 and (mine[0].get("cross", []) as Array).size() == 1 and (mine[0].get("outline", []) as Array).size() >= 64, "with its outline and crossing")
		_send({"op": "menu_track_rename", "id": saved_id, "name": "Pretzel"})
	)
	_queue(10, func() -> void:
		_check(TrackCatalog.display_name(saved_id) == "Pretzel", "the phone renames it")
		_send({"op": "menu_track_delete", "id": saved_id})
	)
	_queue(10, func() -> void:
		_check(not UserTracks.exists(saved_id), "the phone deletes it")
		_check(_last_menu().get("track") == "circuit", "the choice falls back to the circuit")
		_check(int(_last_menu().get("tracks_rev", 0)) == rev_before, "and the first list gets its first tracks_rev back")
	)
	_queue(10, func() -> void:
		_send({"op": "menu_set", "key": "car", "value": "classic"})
		_send({"op": "schema", "target_car": "classic"})
	)
	_queue(15, func() -> void:
		_check(drive().car.definition.id == "classic", "phone tuning loads the selected car")
		var i := drive().schema.find_row("downforce_front")
		_send({"op": "set", "i": i, "v": 75, "target_car": "classic"})
		_send({"op": "set", "i": i, "v": 120, "target_car": "gt3rs"})
	)
	_queue(10, func() -> void:
		_check(is_equal_approx(drive().car.tuning.downforce_front, 75), "a delayed edit for another car is ignored")
		_check(biggest <= LIMIT, "largest packet %d bytes (limit %d)" % [biggest, LIMIT])
	)
	_queue(8, func() -> void:
		drive().menu.close()
		drive().time.pause()
	)
	_queue(8, func() -> void:
		_nav("pause", "down")
	)
	_queue(8, func() -> void:
		_check(drive().pause_menu.focus == 1, "phone moves the pause selection")
		_nav("pause", "back")
	)
	_queue(8, func() -> void:
		_check(not paused, "Back resumes the drive")
		# Until the dialogs are done. The phone only sends input when it changes here, and on a
		# busy computer these ticks can take longer than the timeout. That would release a pedal
		# that had already arrived, and stop the game from telling the phone what is open.
		input_timeout = drive().receiver.timeout_usec
		drive().receiver.timeout_usec = 60000000
		_pedals(0.75, 0)
	)
	_queue(6, func() -> void:
		_check(drive().car.input_throttle == 0.75 and drive().car.input_brake == 0, "UDP throttle reaches the car")
		_pedals(0, 0.5)
	)
	_queue(6, func() -> void:
		_check(drive().car.input_throttle == 0 and drive().car.input_brake == 0.5, "UDP brake and throttle release reach the car")
		_pedals(0, 0)
	)
	_dialogs()
	_dashboard()
	_results()


func _dialogs() -> void:
	var id := [""]
	_queue(8, func() -> void:
		var side := PackedVector2Array()
		for i in 60:
			side.append(Vector2(400, 300) + Vector2.from_angle(TAU * i / 60.0) * Vector2(220, 130))
		id[0] = UserTracks.catalog_id(UserTracks.create(side, 1600.0, "Phone loop"))
		drive().menu.open("track")
		drive().menu.settings().track = id[0]
	)
	_queue(8, func() -> void: _nav("track", "rename"))
	_queue(8, func() -> void:
		_check(nav == "rename", "the phone opens the rename dialog")
		_send({"op": "menu_track_rename", "id": id[0], "name": "Typed on the phone"})
	)
	_queue(8, func() -> void:
		_check(nav == "track" and TrackCatalog.display_name(id[0]) == "Typed on the phone", "a name typed on the phone renames the track and closes the dialog")
		_nav("track", "delete")
	)
	_queue(8, func() -> void:
		_check(nav == "delete", "the phone opens the delete dialog")
		_nav("delete", "select")
	)
	_queue(8, func() -> void:
		_check(nav == "track" and TrackCatalog.index_of(id[0]) >= 0, "Select starts on Cancel")
		_nav("track", "delete")
		_nav("delete", "right")
		_nav("delete", "select")
	)
	_queue(8, func() -> void:
		_check(TrackCatalog.index_of(id[0]) < 0, "moving to Delete and pressing Select deletes the track")
		drive().menu.set_value("car", "roadster")
		drive().receiver.timeout_usec = input_timeout
	)


func _dashboard() -> void:
	_queue(90, func() -> void: drive().goto("track"))
	_queue(30, func() -> void:
		# Menu commands don't refresh the timeout, so send neutral input here and at race start.
		_pedals(0, 0)
		drive().time.pause()
	)
	_queue(8, func() -> void: _nav("pause", "display"))
	_queue(30, func() -> void:
		_check(nav == "display", "the phone opens the Roadster display from Pause")
		var console := drive().roadster_console
		if console == null:
			return
		# Headless runs don't draw, so there are no buttons to find.
		console.hits = {"page/Home": Rect2(0, 500, 90, 60), "page/Vehicle": Rect2(100, 500, 90, 60), "close": Rect2(900, 0, 60, 60)}
		console.navigate("right")
		_check(console._hover == "page/Home", "the first press focuses the current page")
		console.navigate("right")
		console.navigate("select")
		_check(console.page == "Vehicle", "a direction and Select change the page")
		_nav("display", "back")
	)
	_queue(8, func() -> void:
		_check(nav == "pause", "Back returns to Pause")
		_nav("pause", "down")
		_nav("pause", "display")
	)
	_queue(20, func() -> void: _nav("display", "back"))
	_queue(8, func() -> void: _check(drive().pause_menu.focus == 1, "and keeps the row it was on"))


func _results() -> void:
	_queue(8, func() -> void:
		drive().goto("race")
		_pedals(0, 0)
	)
	_queue(30, func() -> void:
		drive().race.player.finished = true
		_check(nav == "", "the phone keeps its pedals while racing")
	)
	_queue(5, func() -> void: _hold_finish = true)
	_queue(150, func() -> void:
		_check(drive().menu.phone_screen() == "results", "the results bring up the pad")
		drive().hud._results_for = DriveHud.RESULTS_DELAY + 0.1
		_nav("results", "select")
	)
	_queue(3, func() -> void:
		_check(drive().hud.showing_results(), "a thumb leaving the throttle cannot dismiss the results")
	)
	_queue(150, func() -> void:
		_nav("results", "right")
		_nav("results", "right")
		_nav("results", "select")
	)
	_queue(8, func() -> void:
		_hold_finish = false
		_check(drive().menu.active and drive().menu.screen == "car", "Main menu opens from the results")
	)


func _nav(panel: String, action: String) -> void:
	_send({"op": "menu_nav", "panel": panel, "action": action})


func _pedals(throttle: float, brake: float, sender: PacketPeerUDP = phone) -> void:
	var packet := PackedByteArray([0x52, 0x50, 1, 1])
	packet.resize(44)
	seq += 1
	packet.encode_u32(4, seq)
	packet.encode_u64(8, Time.get_ticks_usec())
	packet.encode_float(20, throttle)
	packet.encode_float(24, brake)
	packet.encode_float(40, 1.0)
	if sender == simulator:
		packet.encode_u32(28, PhoneReceiver.SIMULATOR)
	sender.set_dest_address("127.0.0.1", drive().receiver._udp.get_local_port())
	sender.put_packet(packet)


func _send(msg: Dictionary) -> void:
	var port := drive().receiver._udp.get_local_port()
	phone.set_dest_address("127.0.0.1", port)
	var p := PackedByteArray([0x52, 0x50, 1, 4])
	p.append_array(JSON.stringify(msg).to_utf8_buffer())
	biggest = maxi(biggest, p.size())
	phone.put_packet(p)


func _send_stroke(sid: int, pts: PackedVector2Array, size: Vector2, order: Array) -> void:
	var chunks: Array = []
	var per := 100
	var n := ceili(float(pts.size()) / per)
	for k in n:
		var flat: Array = []
		for i in range(k * per, mini((k + 1) * per, pts.size())):
			flat.append(roundi(pts[i].x))
			flat.append(roundi(pts[i].y))
		chunks.append({"op": "menu_sketch", "sid": sid, "k": k, "n": n, "w": size.x, "h": size.y, "p": flat})
	if order.is_empty():
		order = range(n)
	for k: int in order:
		_send(chunks[k])


func _pump() -> void:
	# The simulation owns this flag and nobody drives a whole race here.
	if _hold_finish and drive().race.player != null:
		drive().race.player.finished = true
	while phone.get_available_packet_count() > 0:
		var p := phone.get_packet()
		biggest = maxi(biggest, p.size())
		if p.size() < 5 or p.decode_u16(0) != 0x5052 or p[3] not in [6, 7, 8]:
			continue
		var body = JSON.parse_string(p.slice(4).get_string_from_utf8())
		if typeof(body) != TYPE_DICTIONARY:
			continue
		match int(p[3]):
			6:
				nav = body.get("nav", "")
			7:
				menus.append(body)
			8:
				if body.get("t") == "tracks":
					tracks.append(body)
				elif body.get("t") == "sketch":
					sketches.append(body)


func _track_list() -> Array:
	var out: Array = []
	for t: Dictionary in tracks:
		out.append_array(t.get("tracks", []))
	return out


func _last_menu() -> Dictionary:
	return menus[-1] if not menus.is_empty() else {}


func _last_sketch() -> Dictionary:
	return sketches[-1] if not sketches.is_empty() else {}


func _queue(frames: int, f: Callable) -> void:
	waits.append(frames)
	steps.append(f)


func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		failures.append(what)


func _cleanup() -> void:
	var abs_dir := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(abs_dir):
		for f in DirAccess.get_files_at(abs_dir):
			DirAccess.remove_absolute(abs_dir + "/" + f)
		DirAccess.remove_absolute(abs_dir)


func _process(_delta: float) -> bool:
	_pump()
	if DriveScene.current == null or DriveScene.current.track_building():
		return false
	if at >= steps.size():
		_cleanup()
		print("phone_menu_test: %d failures" % failures.size())
		quit(1 if failures.size() > 0 else 0)
		return false
	wait += 1
	if wait >= waits[at]:
		wait = 0
		steps[at].call()
		at += 1
	return false
