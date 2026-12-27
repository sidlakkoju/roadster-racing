class_name FrontEnd
extends Node

const AI_LEVELS := AiSkill.LEVEL_NAMES
const SCREENS := ["car", "track", "mode"]
## The drawing screen opens from the track step; it is not one of the numbered steps.
const DRAW := "draw"
## The phone's name for the car step while several players pick (SplitGarage).
const SPEC := "spec"
## How long the track choice has to rest before the scene is rebuilt around it, so
## stepping through the list doesn't rebuild every track on the way.
const REBUILD_DELAY := 0.6
const MODE_NAMES := {"race": "Race", "free": "Free drive", "hotlap": "Hot lap", "topspeed": "Top speed"}
const MODE_DETAILS := {
	"free": "Drive freely with timed laps",
	"hotlap": "Alone on track: timed laps, live delta to your best",
	"topspeed": "Standing start at the end of a 4-mile runway",
}
const TYPE_MENU := 7
const TYPE_TRACKS := 8
const TRACKS_CHUNK := 900
const OUTLINE_SEND := 64
const SKETCH_OUTLINE_SEND := 80
const SKETCH_MAX_CHUNKS := 64
const BEAT := 1.0
const SAVE_DELAY := 0.6
const MAX_OPPONENTS := 11
const MAX_LAPS := 20

## The mode chosen before a track that doesn't have it. It comes back with the next one that does.
var _other_mode := ""
var drive: DriveScene
var screen := ""
## Counts on when the scene is rebuilt: the phone ignores a revision it has already passed.
static var rev := 0
var active := false

var _beat := 0.0
var _save_in := -1.0
var _sender_ip := ""
var _sender_port := 0
var _rebuild_in := -1.0
var _rebuild_frames := -1
var _rebuild_to := ["track", ""]
var _tracks_at := -1
var _tracks_rev := 0
var _sketch_parts := {}
var _sketch_sid := -1
var _sketch_size := Vector2.ONE


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_CLOSE_REQUEST:
		return
	# A choice made just before closing may still be waiting for SAVE_DELAY.
	_flush_save()
	# After a launch that compiled shaders, the engine finishes compiling and saves its
	# cache before it exits. That takes seconds, so don't leave a frozen window up.
	if OS.has_feature("linux") or OS.has_feature("windows"):
		get_window().mode = Window.MODE_MINIMIZED


func settings() -> RaceSettings:
	return drive.race.settings


func open(to := "car") -> void:
	var entering := not active
	active = true
	screen = to if to in SCREENS or to == DRAW else "car"
	if entering:
		drive.enter_menu()
		_fix_choices()
	_bump()


func close() -> void:
	if not active:
		return
	active = false
	screen = ""
	drive.exit_menu()
	_bump()


func set_screen(to: String) -> void:
	if active and (to in SCREENS or to == DRAW) and to != screen:
		screen = to
		_bump()


func next() -> void:
	if rebuilding():
		return
	if screen == DRAW:
		return
	var i := SCREENS.find(screen)
	if screen == "track" and needs_rebuild():
		_rebuild("mode")
	elif i < SCREENS.size() - 1:
		set_screen(SCREENS[i + 1])
	else:
		start()


func back() -> void:
	if screen == DRAW:
		set_screen("track")
		return
	var i := SCREENS.find(screen)
	if i > 0:
		set_screen(SCREENS[i - 1])


func start() -> void:
	if not active or rebuilding():
		return
	_flush_save()
	if needs_rebuild():
		_rebuild("mode", mode())
		return
	# The web build may still be downloading what the drive needs (WebContent), and warms
	# its shaders up for a new lighting or a car that just arrived (see ShaderWarmup).
	if drive.fetch_first(start):
		return
	if drive.warm_up_first(start):
		return
	drive.start_mode(mode(), track_id())


## The chosen track differs from the one the scene was built with.
func needs_rebuild() -> bool:
	var want := scene_track_id()
	return want != drive.built_track_id() and not (drive.built_track_id() == "sketch" and want == "circuit")


## The track the scene is built around for the chosen entry: the playground sits beside
## the hillside circuit, so it needs that scene rather than one of its own.
func scene_track_id() -> String:
	return "circuit" if track_id() == "playground" else track_id()


## True for the two frames between asking for a rebuild and handing it to the scene, which
## then builds the track in the background (see building()).
func rebuilding() -> bool:
	return _rebuild_frames >= 0


## True while the chosen track is being built in the background. The menu stays usable.
func building() -> bool:
	return drive.track_building()


func rebuild_pending() -> bool:
	return _rebuild_in > 0.0 or rebuilding() or building()


## Rebuild now (after two frames, so the "Building track" card is on screen first).
func _rebuild(to_screen := "track", then_mode := "") -> void:
	_rebuild_in = -1.0
	_rebuild_to = [to_screen, then_mode]
	_rebuild_frames = 2
	_bump()


## The chosen track is the one already here, so forget any other on its way.
func _keep_track() -> void:
	_rebuild_in = -1.0
	_rebuild_frames = -1
	drive.cancel_build()


func show_saved_track(id: String) -> void:
	set_value("track", id)
	screen = "track"
	if needs_rebuild():
		_rebuild("track")
	_bump()


func rename_track(id: String, new_name: String) -> bool:
	var ok := UserTracks.rename(id, new_name)
	if ok:
		if drive.built_track_id() == id:
			var structures := drive.track.structures
			if structures != null and structures.signs != null:
				structures.signs.set_title(TrackCatalog.display_name(id))
		_bump()
	return ok


func delete_track(id: String) -> bool:
	if not UserTracks.is_user_id(id) or not UserTracks.remove(id):
		return false
	if settings().track == id:
		settings().track = TrackCatalog.id_at(0)
		_save_in = SAVE_DELAY
	if needs_rebuild():
		_rebuild("track")
	else:
		_keep_track()
	_bump()
	return true


func car_index() -> int:
	return clampi(roundi(settings().car), 0, CarCatalog.count() - 1)


func car_def() -> CarDefinition:
	return CarCatalog.get_car(car_index())


func paint_index() -> int:
	return settings().paint_for(car_index())


func caliper_index() -> int:
	return maxi(Car.Brakes.IDS.find(settings().roadster_calipers), 0)


func rim_options() -> Dictionary:
	return Car.Rims.options(car_def().id)


func rim_index() -> int:
	return maxi(rim_options().keys().find(settings().rims_for(car_def().id)), 0)


func track_id() -> String:
	return settings().track if TrackCatalog.index_of(settings().track) >= 0 else TrackCatalog.id_at(0)


func modes() -> Array:
	return TrackCatalog.modes(track_id())


func mode() -> String:
	var m := settings().mode
	return m if m in modes() else String(modes()[0])


func lighting_index() -> int:
	return clampi(roundi(settings().lighting), 0, Lighting.count() - 1)


func graphics_index() -> int:
	return clampi(roundi(settings().graphics), 0, Graphics.tier_count() - 1)


func units_index() -> int:
	return maxi(SpeedUnits.IDS.find(settings().units), 0)


func ghost_index() -> int:
	return maxi(GhostRacer.MODES.find(settings().ghost), 0)


func split_index() -> int:
	return maxi(LocalPlayers.DIRECTIONS.find(settings().split_direction), 0)


## 1 while the web's motion blur is on, else 0.
func motion_blur_index() -> int:
	return 1 if MotionBlur.wanted(settings().motion_blur, MotionBlur.reduced_motion()) else 0


## Keep this device preference local. The controller can send any set_value key.
func set_metal_rays(enabled: bool) -> void:
	if not drive.metal_rays_available() or settings().metal_rays == enabled:
		return
	settings().auto_quality = false
	drive.set_metal_rays(enabled)
	_save_in = SAVE_DELAY


func save_display() -> void:
	_save_in = SAVE_DELAY
	_flush_save()


func set_value(key: String, value: Variant) -> bool:
	var s := settings()
	match key:
		"car":
			var i := CarCatalog.index_of(value) if value is String else int(value)
			if i < 0 or i >= CarCatalog.count() or not CarCatalog.available(i):
				return false
			if i == car_index():
				return true
			drive.showroom.rims_open = false
			s.select_car(i)
		"paint":
			var n := maxi(car_def().paints.size(), 1)
			s.paint = float(clampi(int(value), 0, n - 1))
		"calipers":
			if car_def().id != "roadster" or int(value) < 0 or int(value) >= Car.Brakes.IDS.size():
				return false
			s.roadster_calipers = Car.Brakes.IDS[int(value)]
		"rims":
			var ids := rim_options().keys()
			if int(value) < 0 or int(value) >= ids.size():
				return false
			drive.showroom.show_brakes(false)
			if car_def().id == "gt3rs":
				s.gt3rs_rims = ids[int(value)]
			else:
				s.roadster_rims = ids[int(value)]
		"track":
			var id := String(value) if value is String else TrackCatalog.id_at(int(value))
			if TrackCatalog.index_of(id) < 0:
				return false
			s.track = id
			if not s.mode in modes():
				_other_mode = s.mode
				s.mode = modes()[0]
			elif _other_mode in modes():
				s.mode = _other_mode
				_other_mode = ""
			if needs_rebuild():
				_rebuild_in = REBUILD_DELAY
			else:
				_keep_track()
			# The web builds the playground's pieces the first time it's shown.
			if id == "playground" and not needs_rebuild():
				drive.playground_first()
		"lighting":
			drive.set_lighting(clampi(int(value), 0, Lighting.count() - 1))
		"mode":
			if not String(value) in modes():
				return false
			_other_mode = ""
			s.mode = String(value)
		"ghost":
			var ghost: String = GhostRacer.MODES[clampi(int(value), 0, GhostRacer.MODES.size() - 1)] if value is int or value is float else String(value)
			if not ghost in GhostRacer.MODES:
				return false
			s.ghost = ghost
		"difficulty":
			var to_id: String = DifficultyPreset.IDS[clampi(int(value), 0, DifficultyPreset.IDS.size() - 1)] if value is int or value is float else String(value)
			if not to_id in DifficultyPreset.IDS:
				return false
			s.difficulty = to_id
			s.ai_level = drive.race.difficulty().opponent_level
			drive.apply_difficulty()
		"ai_level":
			s.ai_level = clampf(float(value), 1.0, float(AI_LEVELS.size()))
		"opponents":
			s.opponents = float(clampi(int(value), 0, MAX_OPPONENTS))
		"laps":
			s.laps = float(clampi(int(value), 1, MAX_LAPS))
		"graphics":
			s.auto_quality = false
			drive.set_graphics(clampi(int(value), 0, Graphics.tier_count() - 1))
		"native_resolution":
			if Graphics.web() or Graphics.mobile():
				return false
			s.auto_quality = false
			s.native_resolution = bool(value)
			drive.apply_resolution()
		"frame_rate":
			drive.set_frame_rate(120 if int(value) >= 120 else 60)
		"units":
			var u: String = SpeedUnits.IDS[clampi(int(value), 0, SpeedUnits.IDS.size() - 1)] if value is int or value is float else String(value)
			if not u in SpeedUnits.IDS:
				return false
			s.units = u
			SpeedUnits.apply(u)
		"split_direction":
			var to: String = LocalPlayers.DIRECTIONS[clampi(int(value), 0, LocalPlayers.DIRECTIONS.size() - 1)] if value is int or value is float else String(value)
			if not to in LocalPlayers.DIRECTIONS:
				return false
			s.split_direction = to
		"steering_sensitivity":
			s.steering_sensitivity = clampi(int(value), -10, 10)
		"motion_blur":
			s.motion_blur = 1.0 if (bool(value) if value is bool else int(value) > 0) else 0.0
		_:
			return false
	_save_in = SAVE_DELAY
	_bump()
	return true


func step(key: String, dir: int) -> void:
	match key:
		"car":
			var slot := CarCatalog.LINEUP.find(car_index())
			for k in CarCatalog.LINEUP.size():
				slot = posmod(slot + dir, CarCatalog.LINEUP.size())
				var i := CarCatalog.LINEUP[slot]
				if CarCatalog.available(i):
					set_value("car", i)
					break
		"paint":
			set_value("paint", posmod(paint_index() + dir, maxi(car_def().paints.size(), 1)))
		"calipers":
			set_value("calipers", posmod(caliper_index() + dir, Car.Brakes.IDS.size()))
		"rims":
			if not rim_options().is_empty():
				set_value("rims", posmod(rim_index() + dir, rim_options().size()))
		"track":
			set_value("track", TrackCatalog.id_at(posmod(TrackCatalog.index_of(track_id()) + dir, TrackCatalog.count())))
		"lighting":
			set_value("lighting", posmod(lighting_index() + dir, Lighting.count()))
		"mode":
			var list := modes()
			set_value("mode", list[posmod(list.find(mode()) + dir, list.size())])
		"ghost":
			set_value(key, posmod(ghost_index() + dir, GhostRacer.MODES.size()))
		"difficulty":
			set_value(key, clampi(DifficultyPreset.IDS.find(settings().difficulty) + dir, 0, DifficultyPreset.IDS.size() - 1))
		"ai_level":
			set_value("ai_level", clampf(roundf(settings().ai_level) + dir, 1.0, float(AI_LEVELS.size())))
		"opponents":
			set_value("opponents", int(settings().opponents) + dir)
		"laps":
			set_value("laps", int(settings().laps) + dir)
		"graphics":
			set_value("graphics", clampi(graphics_index() + dir, 0, Graphics.tier_count() - 1))
		"units":
			set_value("units", posmod(units_index() + dir, SpeedUnits.IDS.size()))
		"split_direction":
			set_value(key, posmod(split_index() + dir, LocalPlayers.DIRECTIONS.size()))


func state() -> Dictionary:
	var s := settings()
	return {
		"screen": screen,
		"car": car_def().id,
		"paint": paint_index(),
		"track": track_id(),
		"lighting": lighting_index(),
		"mode": mode(),
		"difficulty": s.difficulty,
		"ai_level": snappedf(s.ai_level, 0.01),
		"opponents": int(s.opponents),
		"laps": int(s.laps),
		# The phone catalog ends at Max, the base quality of both traced presets.
		"graphics": mini(graphics_index(), Graphics.TIERS.size() - 1),
		"rev": rev,
		"tracks_rev": tracks_rev(),
		"build": snappedf(drive.track_build_progress(), 0.01) if rebuild_pending() else -1.0,
		"build_text": build_text() if rebuild_pending() else "",
		"info": _info_pairs(track_id()),
		"sketch": {"len": drive.track_sketch.length_index, "name": UserTracks.next_name()} if screen == DRAW and drive.track_sketch != null else {},
	}


func build_text() -> String:
	var id := drive.building_track_id()
	return "Building %s…" % TrackCatalog.display_name(id if id != "" else track_id())


func ai_status(id: String) -> Dictionary:
	if not TrackCatalog.is_drawn(id):
		return {"state": "", "tag": "", "progress": 0.0}
	if drive.built_track_id() == id:
		if drive.ai_tuner.running() and drive.ai_tuner.tuning_car == car_def().id:
			var p := drive.ai_tuner.progress()
			return {"state": "tuning", "tag": "AI tuning… %d%%" % roundi(p * 100.0), "progress": p}
		if drive.race.tune != null:
			return {"state": "tuned", "tag": "AI tuned", "progress": 1.0}
	var left := AiTuner.orphan_progress(id, car_def().id)
	if left >= 0.0:
		return {"state": "tuning", "tag": "AI tuning… %d%%" % roundi(left * 100.0), "progress": left}
	var rec: Dictionary = TrackCatalog.entry(id).get("record", {})
	if car_def().id in rec.get("ai_tuned", []):
		return {"state": "tuned", "tag": "AI tuned", "progress": 1.0}
	return {"state": "untuned", "tag": "AI untuned", "progress": 0.0}


func track_facts(id: String) -> Array:
	if not TrackCatalog.is_drawn(id):
		return []
	var rec: Dictionary = TrackCatalog.entry(id).get("record", {})
	var laps: Dictionary = rec.get("best_laps", {})
	var car_id := car_def().id
	var lap_text := TimingBoard.lap_text(float(laps[car_id])) if laps.has(car_id) else "None yet in this car"
	var others := laps.size() - (1 if laps.has(car_id) else 0)
	if others > 0:
		lap_text += "   (+%d other car%s)" % [others, "" if others == 1 else "s"]
	var ai := ai_status(id)
	var ai_text := "Not tuned for this car yet"
	match String(ai["state"]):
		"tuned":
			ai_text = "Tuned for this car"
		"tuning":
			ai_text = "Tuning for this car… %d%%" % roundi(float(ai["progress"]) * 100.0)
		_:
			if drive.built_track_id() == id:
				ai_text = "Not tuned yet: tuning starts here"
	var raced := String(rec.get("last_raced", ""))
	return [
		["Best lap", lap_text],
		["Created", short_date(String(rec.get("created", "")))],
		["Last raced", short_date(raced) if raced != "" else "Never"],
		["AI", ai_text],
	]


func _info_pairs(id: String) -> Dictionary:
	var facts := track_facts(id)
	if facts.is_empty():
		return {}
	return {"facts": facts, "ai": ai_status(id)["state"]}


static func short_date(iso: String) -> String:
	return iso.substr(0, 10) if iso != "" else "—"


## The same list always gives the same number, so a phone that moves between games
## fetches the list again only when it differs.
func tracks_rev() -> int:
	var now := UserTracks.revision()
	if _tracks_at != now:
		_tracks_rev = _hash_tracks()
		_tracks_at = now
	return _tracks_rev


func _hash_tracks() -> int:
	var parts := PackedStringArray()
	for id in TrackCatalog.ids():
		var e := TrackCatalog.entry(id)
		parts.append("%s|%s|%s" % [id, e["name"], e.get("detail", "")])
	return "\n".join(parts).hash()


func track_entry(id: String) -> Dictionary:
	var e := TrackCatalog.entry(id)
	var built := drive.built_track_id() == id
	var out := {
		"id": id,
		"name": String(e["name"]),
		"detail": TrackCatalog.detail(id, drive.track if built else null),
		"modes": e["modes"],
		"drawn": TrackCatalog.is_drawn(id),
	}
	if id != "playground":
		var flat := PackedInt32Array()
		var pts := TrackCatalog.outline(id)
		var n := pts.size()
		var count := mini(n, OUTLINE_SEND)
		for k in count:
			var p := pts[int(float(k) * n / count)]
			flat.append(roundi(p.x))
			flat.append(roundi(p.y))
		out["outline"] = Array(flat)
		var marks: Array = []
		for m: Array in (e.get("record", {}) as Dictionary).get("crossings", []):
			marks.append([roundi(float(m[0])), roundi(float(m[1])), int(m[2])])
		out["cross"] = marks
	return out


func _send_tracks(ip: String, port: int) -> void:
	var entries: Array = []
	for id in TrackCatalog.ids():
		entries.append(track_entry(id))
	var r := tracks_rev()
	var start := 0
	while true:
		var end := start
		var size := 0
		while end < entries.size() and (end == start or size + JSON.stringify(entries[end]).length() < TRACKS_CHUNK):
			size += JSON.stringify(entries[end]).length() + 1
			end += 1
		var body := {"t": "tracks", "rev": r, "n": entries.size(), "o": start, "tracks": entries.slice(start, end)}
		drive.receiver.send_message(ip, port, TYPE_TRACKS, JSON.stringify(body).to_utf8_buffer())
		if end >= entries.size():
			return
		start = end


func _sketch_chunk(msg: Dictionary) -> bool:
	var sid := int(msg.get("sid", -1))
	var n := int(msg.get("n", 0))
	var k := int(msg.get("k", -1))
	if sid < 0 or n <= 0 or n > SKETCH_MAX_CHUNKS or k < 0 or k >= n or not msg.get("p") is Array:
		return false
	if sid != _sketch_sid:
		_sketch_sid = sid
		_sketch_parts = {}
	_sketch_size = Vector2(maxf(float(msg.get("w", 1.0)), 1.0), maxf(float(msg.get("h", 1.0)), 1.0))
	_sketch_parts[k] = msg["p"]
	if _sketch_parts.size() < n:
		return false
	var stroke := PackedVector2Array()
	for i in n:
		if not _sketch_parts.has(i):
			return false
		var flat: Array = _sketch_parts[i]
		for j in range(0, flat.size() - 1, 2):
			stroke.append(Vector2(float(flat[j]), float(flat[j + 1])))
	_sketch_parts = {}
	if screen != DRAW:
		set_screen(DRAW)
	drive.track_sketch.load_stroke(stroke, _sketch_size)
	return true


func _send_sketch(ip: String, port: int, extra := {}) -> void:
	var body := drive.track_sketch.remote_result(_sketch_size, SKETCH_OUTLINE_SEND)
	body["t"] = "sketch"
	body["sid"] = _sketch_sid
	body.merge(extra, true)
	drive.receiver.send_message(ip, port, TYPE_TRACKS, JSON.stringify(body).to_utf8_buffer())


## The panel for the phone of player `index + 1`. Players 2 to 4 only pick their car.
func player_screen(index: int) -> String:
	if index == 0:
		return phone_screen()
	return SPEC if drive.picking_cars() and not drive.settings_panel.visible and drive.garage.has_player(index) else ""


## Reads what the other players' phones pressed. Everything but their own garage is
## dropped: a delayed Select mustn't reach the next screen.
func _take_player_commands() -> void:
	for p in drive.players.list:
		if p.index == 0:
			continue
		for command: Dictionary in p.receiver.take_commands():
			var msg: Variant = JSON.parse_string(command["body"])
			if msg is Dictionary and msg.get("op") == "menu_nav" and msg.get("panel") == SPEC and player_screen(p.index) == SPEC:
				drive.garage.navigate(p.index, String(msg.get("action", "")), bool(msg.get("held", false)))


## Changes what one player drives (PlayerSpec.step), and saves it.
func step_spec(index: int, key: String, dir: int) -> void:
	if index == 0:
		step(key, dir)
		return
	settings().spec(index).step(key, dir)
	_save_in = SAVE_DELAY


func pick_spec(index: int, key: String, i: int) -> void:
	if index == 0:
		set_value(key, i)
		return
	settings().spec(index).pick(key, i)
	_save_in = SAVE_DELAY


# The phone follows the topmost panel. An empty screen means driving.
func phone_screen() -> String:
	if drive.roadster_console != null:
		return "display"
	if drive.hud_layout.visible:
		return "layout"
	if drive.settings_panel.visible:
		var graphics := drive.settings_panel.graphics_panel
		return "graphics" if graphics != null and graphics.visible else "settings"
	if drive.tuning_panel.visible:
		if drive.tuning_panel.confirming:
			return "confirm"
		# The phone's Select saves while it's on a setting, so the buttons are a panel of their own.
		return "tuning_buttons" if drive.tuning_panel.button_focus != "" else "tuning"
	if active:
		if not drive.menu_ui.dialog.is_empty():
			return String(drive.menu_ui.dialog["kind"])
		if screen != DRAW and (drive.menu_ui.pair_open or drive.menu_ui.phone_open):
			return "pair" if drive.menu_ui.pair_open else "phone"
		if drive.picking_cars():
			return SPEC
		if drive.showroom.rims_open:
			return "rims"
		if drive.showroom.lineup:
			return "lineup"
		return screen
	if drive.pause_menu.wanted():
		return "pair" if drive.pause_menu.pair_open else "pause"
	if drive.hud.results_ready():
		return "results"
	return ""


const PHONE_KEYS := {
	"up": KEY_UP, "down": KEY_DOWN, "left": KEY_LEFT, "right": KEY_RIGHT,
	"select": KEY_ENTER, "back": KEY_ESCAPE, "settings": KEY_TAB,
	"rims": KEY_R, "lineup": KEY_G, "tune": KEY_T, "category": KEY_TAB,
	"brakes": KEY_B, "color": KEY_C, "view": KEY_SPACE,
	"rename": KEY_F2, "delete": KEY_DELETE, "reset": KEY_DELETE,
}


func _navigate(msg: Dictionary) -> void:
	var panel := phone_screen()
	var action := String(msg.get("action", ""))
	# A delayed Select must never activate the next screen or reach driving.
	if panel.is_empty() or panel != msg.get("panel", ""):
		return
	if panel == "layout":
		drive.hud_layout.navigate(action)
		return
	if panel == "display":
		drive.roadster_console.navigate(action)
		return
	if panel == "results":
		drive.hud.navigate_results(action)
		return
	if panel == "pause" and action == "display":
		drive.open_roadster()
		if drive.roadster_console != null:
			drive.roadster_console.guide()
		return
	if panel == DRAW:
		if action == "back":
			drive.track_sketch.back()
		return
	if panel == "tuning" and action == "reset_section":
		drive.tuning_panel._reset_section()
		return
	if not PHONE_KEYS.has(action):
		return
	# Dispatch only to the active UI. Never press global keys or steering inputs.
	var key := InputEventKey.new()
	key.pressed = true
	key.physical_keycode = PHONE_KEYS[action]
	# A held arrow repeats. Older apps don't say so.
	key.echo = bool(msg.get("held", false))
	match panel:
		"pause":
			if action == "back":
				drive.time.resume()
			else:
				drive.pause_menu._unhandled_key_input(key)
		"graphics":
			drive.settings_panel.graphics_panel._unhandled_key_input(key)
		"settings":
			drive.settings_panel._unhandled_key_input(key)
		"tuning", "tuning_buttons", "confirm":
			drive.tuning_panel._unhandled_key_input(key)
		_:
			if active:
				drive.menu_ui._unhandled_key_input(key)
			else:
				drive.pause_menu._unhandled_key_input(key)


func handle_command(msg: Dictionary, ip: String, port: int) -> void:
	_sender_ip = ip
	_sender_port = port
	match String(msg.get("op", "")):
		"menu_nav":
			_navigate(msg)
		"menu_set":
			if active:
				set_value(String(msg.get("key", "")), msg.get("value"))
		"menu_screen":
			set_screen(String(msg.get("to", "")))
		"menu_start":
			start()
		"menu_open":
			open(String(msg.get("to", "car")))
		"menu_tracks":
			_send_tracks(ip, port)
		"menu_sketch":
			if active and _sketch_chunk(msg):
				_send_sketch(ip, port)
			return
		"menu_sketch_length":
			if active and drive.track_sketch != null:
				drive.track_sketch.set_length(int(msg.get("i", 1)))
				_bump()
				_send_sketch(ip, port)
		"menu_sketch_clear":
			if active and drive.track_sketch != null:
				drive.track_sketch.clear()
				_send_sketch(ip, port)
		"menu_sketch_save":
			if active and drive.track_sketch != null:
				var rec := drive.track_sketch.save_as(String(msg.get("name", "")))
				if rec.has("error"):
					_send_sketch(ip, port, {"saved": "", "msg": String(rec["error"]), "error": true})
				else:
					_send_sketch(ip, port, {"saved": UserTracks.catalog_id(rec)})
		"menu_track_rename":
			if active and rename_track(String(msg.get("id", "")), String(msg.get("name", ""))) \
					and drive.menu_ui.dialog.get("kind", "") == "rename" and drive.menu_ui.dialog["id"] == msg["id"]:
				drive.menu_ui.close_dialog()
		"menu_track_delete":
			if active:
				delete_track(String(msg.get("id", "")))
	_send_to(ip, port)


func _fix_choices() -> void:
	if not CarCatalog.available(car_index()):
		for i in CarCatalog.LINEUP:
			if CarCatalog.available(i):
				settings().select_car(i)
				break
	settings().paint = float(clampi(paint_index(), 0, maxi(car_def().paints.size() - 1, 0)))
	settings().track = track_id()
	settings().mode = mode()


func _bump() -> void:
	if WebPage.active():
		WebPage.publish("menuScreen", screen)
		WebPage.publish("menuTrack", track_id())
	rev += 1
	_beat = BEAT
	_broadcast()


func _broadcast() -> void:
	var r := drive.receiver
	if r.connected and r.peer_ip != "":
		_send_to(r.peer_ip, r.peer_port)
	elif _sender_ip != "":
		_send_to(_sender_ip, _sender_port)


func _send_to(ip: String, port: int) -> void:
	drive.receiver.send_message(ip, port, TYPE_MENU, JSON.stringify(state()).to_utf8_buffer())


func _process(delta: float) -> void:
	_take_player_commands()
	if _rebuild_in > 0.0:
		_rebuild_in -= delta
		if _rebuild_in <= 0.0:
			_rebuild(screen if screen in SCREENS else "track")
	if _rebuild_frames >= 0:
		_rebuild_frames -= 1
		if _rebuild_frames < 0:
			drive.rebuild_for_track(scene_track_id(), _rebuild_to[0], _rebuild_to[1])
			return
	if _save_in > 0.0:
		_save_in = maxf(0.0, _save_in - delta)
		if _save_in <= 0.0:
			_flush_save()
	if not active:
		return
	_beat -= delta
	if _beat <= 0.0:
		_beat = BEAT
		_broadcast()


func _flush_save() -> void:
	if _save_in < 0.0:
		return
	_save_in = -1.0
	if OS.get_environment("PHONE_RACER_NO_SAVE") == "1":
		return
	var path := SavePath.of(RaceDirector.SETTINGS_PATH)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	ResourceSaver.save(settings(), path)
