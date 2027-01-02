class_name TouchControls
extends MenuDraw

enum FlightMode { ABSOLUTE, RELATIVE, IMU }

const BUTTON_RESET := 1
const PULSE := 0.2
const PULSE_GAP := 0.05
const LOST_RELEASE := 40.0
const MAX_CAMERA_ROLL := deg_to_rad(70.0)
const CAMERA_ROLL_RATE := 45.0
const RADIANS_PER_POINT := 0.009
const ZOOM_MIN := 0.125
const ZOOM_MAX := 8.0
const DRAG_START := 8.0
const PINCH_START := 0.06
## Without a tilt sensor, a pedal thumb steers: this far sideways, in points, is full lock.
const THUMB_TRAVEL := 110.0
## The phone's roll when it is held the way a sideways page is drawn (WebPage.sideways).
const SIDEWAYS_ROLL := -PI * 0.5
const PEDAL_SPLIT := 0.42
const PEDAL_REST := 0.10
const PEDAL_FULL := 0.68
const PEDAL_HEIGHT_LIMIT := 450.0
const PEDAL_BADGE_WIDTH := 44.0
const HOLD_LOOK_BACK := 0.25
const TAP_TRAVEL := 24.0
const DOUBLE_TAP := 0.32
const INCIDENT_SECONDS := 5.0
const SPIN_ANGLE := 50.0
const SPIN_SPEED := 6.0
const CRASH_DECEL := 30.0
const PAUSE_SIZE := 44.0
const ROCKET_WIDTH := 132.0
const COACH_RUNS := 3
const TOUCH_PREFS := "user://touch_coach.cfg"
const UI_HEIGHT := 720
const HUD_SCALE := 0.8
const BRAKE_COL := Color(1.0, 0.231, 0.188)
const THROTTLE_COL := Color(0.224, 0.851, 0.541)
const TILES := [
	["rewind", "Rewind"],
	["restart", "Restart"],
	["reset", "Reset car"],
	["camera", "Camera"],
	["line", "Racing line"],
	["center", "Re-centre"],
	["modes", "Modes"],
	["tune", "Tune car"],
	["settings", "Settings"],
	["menu", "Main menu"],
]
const MODE_ITEMS := [
	["race", "Start race"],
	["track", "Free drive"],
	["hotlap", "AI hot lap (Alien)"],
	["hotlap_level", "AI hot lap (race level)"],
	["watch_next", "Watch next car"],
	["watch_mine", "Watch my car"],
]

var drive: DriveScene
var steer := 0.0
var throttle := 0.0
var brake := 0.0
var buttons := 0
var submenu := ""
var inspect := false

var _raw := 0.0
var _center := NAN
## Steering comes from the thumbs: a browser without tilt, or that wasn't allowed it.
var thumbs := false
var _turned := false
var _touches := {}
var _pulses := {}
var _clock := 0.0
var _active := false
var _l := {}
var _yaw := 0.0
var _pitch := 0.0
var _zoom := 1.0
var _held := false
var _view := {}
var _view_live := false
var _view_travel := 0.0
var _pending_move := Vector2.ZERO
var _pending_scale := 1.0
var _last_look_tap := -10.0
var _last_look_at := Vector2.ZERO
var _mouse_index := -1
var _pulse_fed := {}
var _pulse_queue := {}
var _incident_until := -1.0
var _prev_speed := 0.0
var _countdown_seen := false
var _toast := ""
var _toast_until := -1.0
var flight_mode := FlightMode.ABSOLUTE
var _coach_left := COACH_RUNS
var _coach_done := false
var _brake_full := false
var _toast_text := ""
var _inspect_mode := -1


static func apply_ui_scale(root: Window) -> void:
	root.content_scale_size = Vector2i(roundi(UI_HEIGHT * 16.0 / 9.0), UI_HEIGHT)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_load_preferences()


func active() -> bool:
	return drive.roadster_console == null and not drive.menu.active and not drive.settings_panel.visible and not drive.tuning_panel.visible


func paused() -> bool:
	return drive.time.paused


func sheet_open() -> bool:
	var t := drive.time
	return t.paused and not t.rewinding and not t.frozen


func inspecting() -> bool:
	return inspect and sheet_open()


func look_around() -> void:
	HapticsLink.tap()
	submenu = ""
	inspect = true
	var cam := drive.camera
	if cam.mode in [ChaseCamera.HOOD, ChaseCamera.COCKPIT, ChaseCamera.BUMPER]:
		_inspect_mode = cam.mode
		cam.set_mode(ChaseCamera.CHASE)


func end_look_around() -> void:
	if not inspect:
		return
	inspect = false
	springs.snap("sheet", 0.0)
	if _inspect_mode >= 0:
		drive.camera.set_mode(_inspect_mode)
	_inspect_mode = -1


func recenter() -> void:
	if WebPage.sideways() and not _turned:
		return
	_center = _raw


## Steering angle from how far the pedal thumbs have slid sideways since they landed.
func thumb_steer() -> float:
	var slide := 0.0
	for t: Dictionary in _touches.values():
		if t["owner"] in ["throttle", "brake"]:
			var x: float = (t["pos"] as Vector2).x - (t["start"] as Vector2).x
			if absf(x) > absf(slide):
				slide = x
	return clampf(slide / (THUMB_TRAVEL * float(_l.get("u", 1.0))), -1.0, 1.0) * MAX_CAMERA_ROLL


func rewind_offered() -> bool:
	if sheet_open():
		return false
	return drive.time.frozen or drive.time.rewinding or _clock < _incident_until


func coach_showing() -> bool:
	return _active and _coach_left > 0 and not _coach_done and not paused()


func _update(delta: float) -> void:
	_clock += delta
	var roll := _read_tilt(delta)
	var on := active()
	if not on or paused():
		roll = 0.0
	drive.camera.device_roll = lerpf(drive.camera.device_roll, roll, 1.0 - exp(-CAMERA_ROLL_RATE * delta))
	if on != _active:
		_active = on
		_release_all()
	visible = on
	if not sheet_open():
		submenu = ""
		end_look_around()
		if _held and not _owned("look"):
			_end_look()
	_l = _layout()
	_inset_hud(on)
	_inset_menus()
	_promote_holds()
	_watch_incidents(delta)
	_watch_countdown()
	_feed()


func _inset_menus() -> void:
	if size.x <= 0.0:
		return
	var safe := safe_rect()
	var side := maxf(safe.position.x, size.x - safe.end.x)
	side = maxf(side - MenuDraw.MARGIN * 0.5, 0.0)
	for c: Control in [drive.menu_ui, drive.track_sketch, drive.pause_menu, drive.settings_panel, drive.tuning_panel]:
		if not is_equal_approx(c.offset_left, side):
			c.offset_left = side
			c.offset_right = -side


func _inset_hud(on: bool) -> void:
	var hud := drive.hud
	if drive.split != null and drive.split.active:
		return
	if not on or _l.is_empty():
		hud.compact = false
		if hud.scale != Vector2.ONE:
			hud.scale = Vector2.ONE
			hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		return
	hud.compact = true
	var left: float = _l["left"]
	var right: float = _l["right"]
	var top: float = _l["top"]
	hud.set_anchors_preset(Control.PRESET_TOP_LEFT)
	hud.scale = Vector2(HUD_SCALE, HUD_SCALE)
	hud.position = Vector2(left - DriveHud.M * HUD_SCALE, top - DriveHud.TOP * HUD_SCALE)
	hud.size = Vector2((size.x - left - right) / HUD_SCALE + DriveHud.M * 2.0, (size.y - hud.position.y) / HUD_SCALE)


func _read_tilt(delta: float) -> float:
	var g := WebPage.gravity() if WebPage.active() else Input.get_gravity()
	thumbs = WebPage.active() and g.length_squared() < 0.01
	if thumbs:
		steer = thumb_steer()
		return 0.0
	if g.length_squared() < 0.01:
		return 0.0
	# Integrate angular velocity around world up, independent of landscape grip.
	var up := -g.normalized()
	var angles := drive.receiver.flight_angles
	angles.x = asin(clampf(up.z, -1.0, 1.0))
	angles.y = wrapf(angles.y + Input.get_gyroscope().dot(up) * delta, -PI, PI)
	drive.receiver.flight_angles = angles
	_raw = atan2(g.x, -g.y)
	if is_nan(_center):
		_center = roundf(_raw / (PI * 0.5)) * PI * 0.5
	if WebPage.sideways() and not _turned:
		# The player turns the phone only once they see the game sideways. Until then, go
		# straight. If the browser rotates after all, the centre is found again above.
		_turned = absf(wrapf(_raw - SIDEWAYS_ROLL, -PI, PI)) < PI * 0.25
		_center = SIDEWAYS_ROLL if _turned else NAN
		if not _turned:
			steer = 0.0
			return 0.0
	steer = wrapf(_raw - _center, -PI, PI)
	# Use the calibrated angle before steering sensitivity or deadzone. Gravity
	# barely projects onto a screen held flat, so fade out the noisy angle.
	var projection := Vector2(up.x, up.y).length()
	return clampf(steer, -MAX_CAMERA_ROLL, MAX_CAMERA_ROLL) * smoothstep(0.08, 0.25, projection)


func _watch_countdown() -> void:
	var race := drive.race
	var counting := race.in_race() and race.state == RaceDirector.State.COUNTDOWN
	if counting and not _countdown_seen:
		recenter()
	_countdown_seen = counting


func _watch_incidents(delta: float) -> void:
	var car := drive.car
	var race := drive.race
	var fresh := drive.time.history_seconds() < 1.0
	if fresh or (race.in_race() and race.state == RaceDirector.State.COUNTDOWN):
		_incident_until = -1.0
	if not _active or paused() or delta <= 0.0:
		_prev_speed = 0.0
		return
	var v := car.linear_velocity
	var speed := v.length()
	var decel := (_prev_speed - speed) / delta
	_prev_speed = speed
	var hit := decel > CRASH_DECEL
	var flat := Vector2(v.x, v.z)
	var fwd := -car.global_basis.z
	var nose := Vector2(fwd.x, fwd.z)
	if flat.length() > SPIN_SPEED and nose.length_squared() > 0.01:
		hit = hit or rad_to_deg(absf(flat.angle_to(nose))) > SPIN_ANGLE
	hit = hit or car.wheels.any(func(w) -> bool: return w.grounded and w.surface < 0.8)
	if hit and not fresh:
		_incident_until = _clock + INCIDENT_SECONDS


func _feed() -> void:
	var held := 0
	if _active:
		if drive.rocket_available() and not paused():
			if flight_mode != FlightMode.IMU:
				held |= PhoneReceiver.STICK
				if flight_mode == FlightMode.ABSOLUTE:
					held |= PhoneReceiver.ABSOLUTE_ROLL
			if _owned("boost"):
				held |= PhoneReceiver.BOOST
			if _owned("fly"):
				held |= PhoneReceiver.FLY
		if _owned("rewind"):
			held |= TimeControl.BUTTON_REWIND
		if _owned("look_back"):
			held |= ChaseCamera.BUTTON_LOOK_BACK
		if _held:
			held |= ChaseCamera.BUTTON_ORBIT
		for bit: int in _pulse_queue.keys():
			if _clock >= float(_pulses.get(bit, -1.0)) + PULSE_GAP:
				_pulse_queue.erase(bit)
				_pulse(bit)
		for bit: int in _pulses:
			if _clock < float(_pulses[bit]) or not _pulse_fed.get(bit, true):
				held |= bit
				_pulse_fed[bit] = true
		throttle = _pedal("throttle")
		brake = _pedal("brake")
		if brake > 0.99 and not _brake_full:
			HapticsLink.tap()
		_brake_full = brake > 0.99
	else:
		throttle = 0.0
		brake = 0.0
	buttons = held
	drive.receiver.flight_stick = _stick_input()
	drive.receiver.feed(steer, throttle, brake, held, _yaw if _held else 0.0, _pitch if _held else 0.0, _zoom if _held else 1.0)


func _stick_input() -> Vector2:
	for t: Dictionary in _touches.values():
		if t.owner != "stick":
			continue
		var r := _r("stick")
		if flight_mode == FlightMode.IMU or not r.has_area():
			# Keep this finger off the pedal until it lifts, even across a landing.
			t.owner = "released"
			break
		var displacement: Vector2 = t.pos - r.get_center()
		return (displacement / (r.size.x * 0.34)).limit_length()
	return Vector2.ZERO


func _pulse(bit: int) -> void:
	var until := float(_pulses.get(bit, -1.0))
	if _clock >= until + PULSE_GAP:
		_pulses[bit] = _clock + PULSE
		_pulse_fed[bit] = false
	else:
		_pulse_queue[bit] = true


func _owned(owner: String) -> bool:
	for t: Dictionary in _touches.values():
		if t["owner"] == owner:
			return true
	return false


# Use landscape height up to a large phone's logical height. On tablets
# both stops stay the same distance from the bottom, regardless of density.
static func pedal_track(height: float, u: float, x: float) -> Rect2:
	var reach := minf(height, PEDAL_HEIGHT_LIMIT * u)
	return Rect2(x - 6.0 * u, height - PEDAL_FULL * reach, 12.0 * u, (PEDAL_FULL - PEDAL_REST) * reach)


func pedal_value(t: Dictionary) -> float:
	var track := _r(t["owner"] + "_track")
	var y: float = (t["pos"] as Vector2).y
	return clampf((track.end.y - y) / track.size.y, 0.0, 1.0)


func _pedal(owner: String) -> float:
	var v := 0.0
	for t: Dictionary in _touches.values():
		if t["owner"] == owner:
			v = maxf(v, pedal_value(t))
	return v


# Input arrives before physics, but _feed runs after all the frame's ticks.
# Publish just the pedals here so tilt, button pulses and haptics stay on
# their usual schedule. _feed still samples again after layout changes.
func _publish_pedals() -> void:
	drive.receiver.throttle = _pedal("throttle")
	drive.receiver.brake = _pedal("brake")


func _unit() -> float:
	var win := Vector2(DisplayServer.window_get_size())
	if win.y <= 0.0 or size.y <= 0.0:
		return 1.0
	var scale := DisplayServer.screen_get_scale()
	if scale <= 0.0:
		scale = 1.0
	return size.y / (win.y / scale)


func safe_rect() -> Rect2:
	var win := Vector2(DisplayServer.window_get_size())
	var full := Rect2(Vector2.ZERO, size)
	var fake := OS.get_environment("PHONE_RACER_SAFE_INSET")
	if fake.is_valid_float():
		var inset := fake.to_float() * _unit()
		return Rect2(Vector2(inset, 0.0), Vector2(size.x - inset * 2.0, size.y - inset * 0.34))
	if win.x <= 0.0:
		return full
	var area := DisplayServer.get_display_safe_area()
	if area.size.x <= 0 or area.size.y <= 0:
		return full
	var k := size / win
	var safe := Rect2(Vector2(area.position) * k, Vector2(area.size) * k)
	return safe.intersection(full)


func _layout() -> Dictionary:
	var s := size
	var u := _unit()
	var safe := safe_rect()
	var left := maxf(safe.position.x, 12.0 * u)
	var right := maxf(s.x - safe.end.x, 12.0 * u)
	var top := maxf(safe.position.y, 12.0 * u)
	var l := {"safe": safe, "u": u, "left": left, "right": right, "top": top}
	l["pause"] = Rect2(left, top, PAUSE_SIZE * u, PAUSE_SIZE * u)
	l["brake_zone"] = Rect2(0, 0, s.x * PEDAL_SPLIT, s.y)
	l["throttle_zone"] = Rect2(s.x * (1.0 - PEDAL_SPLIT), 0, s.x * PEDAL_SPLIT, s.y)
	var inset := PEDAL_BADGE_WIDTH * 0.5 * u
	l["brake_track"] = pedal_track(s.y, u, left + inset)
	l["throttle_track"] = pedal_track(s.y, u, s.x - right - inset)
	l["center"] = Rect2(s.x * PEDAL_SPLIT, 0, s.x * (1.0 - PEDAL_SPLIT * 2.0), s.y)
	var speedo := _speedo_rect()
	l["speedo"] = drive.hud_layout.place("speedo", speedo)
	var pw := 150.0 * u
	l["rewind_pill"] = Rect2(s.x * 0.5 - pw * 0.5, speedo.position.y - 14.0 * u - 46.0 * u, pw, 46.0 * u)
	for key: String in ["brake_track", "throttle_track", "pause", "rewind_pill"]:
		l[key] = drive.hud_layout.place(key, l[key])
	if drive.rocket_available():
		var w := minf(ROCKET_WIDTH * u, s.x * 0.36 - maxf(s.x * 0.15, left + 56.0 * u))
		var y := minf(safe.end.y, s.y - 16.0 * u)
		var span := minf(186.0 * u, s.y * 0.42)
		# Boost goes between the pause button and the timer, Fly between the timer and
		# the COPV panel. Measure from their usual places, not where the player put them.
		var timer := _hud_rect(drive.hud.compact_timer_rect())
		var copv := _hud_rect(drive.hud.compact_copv_rect())
		var boost := Rect2(0, top, w, span * 0.3625)
		boost.position.x = _between(left + PAUSE_SIZE * u, timer.position.x, w, 0.71)
		var fly := Rect2(0, 0, w, span * 0.4875)
		var shown := fly.size * float(HudLayout.DEFAULT_SCALES["fly"])
		fly.position = Vector2(_between(timer.end.x, copv.position.x, shown.x, 0.373), top + 13.5 * u) - (fly.size - shown) * 0.5
		l["boost"] = drive.hud_layout.place("boost", boost)
		l["fly"] = drive.hud_layout.place("fly", fly)
		var edge := s.x - maxf(s.x * 0.15, right + 56.0 * u)
		var diameter := minf(136.0 * u, edge - s.x * 0.60)
		if flight_mode != FlightMode.IMU and drive.car.pilot_mode() != 0 and not paused():
			var stick := Rect2(edge - diameter, y - 46.0 * u - diameter, diameter, diameter)
			# A right-hand button should still be usable after takeoff.
			if stick.intersects(l.boost) or stick.intersects(l.fly):
				for alt_y: float in [y - diameter, top]:
					var alt := Rect2(stick.position.x, alt_y, diameter, diameter)
					if not alt.intersects(l.boost) and not alt.intersects(l.fly):
						stick = alt
						break
			l["stick"] = stick
	var sw := minf(540.0 * u, s.x - left - right - 24.0 * u)
	var pad := 16.0 * u
	var tile_h := 62.0 * u
	var gap := 8.0 * u
	var sh := pad + 34.0 * u + 12.0 * u + 48.0 * u + 12.0 * u + tile_h * 2.0 + gap + pad
	var sheet := Rect2(s.x * 0.5 - sw * 0.5, maxf(s.y * 0.5 - sh * 0.5, top), sw, sh)
	l["sheet"] = sheet
	var inner := sheet.grow(-pad)
	var look_w := 150.0 * u
	var layout_w := 120.0 * u
	l["resume"] = Rect2(inner.position.x, inner.position.y + 34.0 * u + 12.0 * u, inner.size.x - look_w - layout_w - gap * 2.0, 48.0 * u)
	l["look"] = Rect2((l["resume"] as Rect2).end.x + gap, (l["resume"] as Rect2).position.y, look_w, 48.0 * u)
	l["layout"] = Rect2((l["look"] as Rect2).end.x + gap, (l["resume"] as Rect2).position.y, layout_w, 48.0 * u)
	l["done"] = Rect2(left, top, 96.0 * u, PAUSE_SIZE * u)
	var ty: float = (l["resume"] as Rect2).end.y + 12.0 * u
	var tw := (inner.size.x - gap * 4.0) / 5.0
	for i in TILES.size():
		l["tile:" + String(TILES[i][0])] = Rect2(inner.position.x + (i % 5) * (tw + gap), ty + int(i / 5) * (tile_h + gap), tw, tile_h)
	l["tiles"] = Rect2(inner.position.x, ty, inner.size.x, tile_h * 2.0 + gap)
	if submenu == "modes":
		var area: Rect2 = l["tiles"]
		var iw := (area.size.x - gap) * 0.5
		var ih := (area.size.y - gap * 2.0) / 3.0
		for i in MODE_ITEMS.size():
			l["item:" + String(MODE_ITEMS[i][0])] = Rect2(area.position.x + (i % 2) * (iw + gap), area.position.y + int(i / 2) * (ih + gap), iw, ih)
	return l


func _speedo_rect() -> Rect2:
	return _hud_rect(drive.hud.speedo_rect())


func _hud_rect(r: Rect2) -> Rect2:
	var hud := drive.hud
	return Rect2(hud.position + r.position * hud.scale, r.size * hud.scale)


# Where something this wide starts when `part` of the spare room is on its left.
static func _between(from: float, to: float, width: float, part: float) -> float:
	return from + maxf(to - from - width, 0.0) * part


func _r(key: String) -> Rect2:
	return _l.get(key, Rect2())


func _has_point(_point: Vector2) -> bool:
	return visible and not _l.is_empty()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		_release_all()
		_mouse_index = -1


func _input(event: InputEvent) -> void:
	var st := event as InputEventScreenTouch
	var sd := event as InputEventScreenDrag
	if st == null and sd == null:
		return
	if visible and not _l.is_empty():
		if st != null:
			var handled := false
			if st.pressed:
				handled = _down(st.index, st.position)
			else:
				handled = _up(_released_index(st.index, st.position), st.position, st.canceled)
			if handled:
				get_viewport().set_input_as_handled()
				return
		elif _touches.has(sd.index) or _adopt(sd.index, sd.position):
			_move(sd.index, sd.position)
			get_viewport().set_input_as_handled()
			return
	if not Input.emulate_mouse_from_touch:
		_pointer(event)


func _released_index(index: int, p: Vector2) -> int:
	var reach := LOST_RELEASE * float(_l.get("u", 1.0))
	if _touches.has(index) and (_touches[index]["pos"] as Vector2).distance_to(p) <= reach:
		return index
	var near := _nearest(p, reach, -1)
	return near if near >= 0 else index


func _nearest(p: Vector2, reach: float, skip: int) -> int:
	var best := -1
	for i: int in _touches:
		if i == skip:
			continue
		var d := (_touches[i]["pos"] as Vector2).distance_to(p)
		if d <= reach:
			reach = d
			best = i
	return best


func _adopt(index: int, p: Vector2) -> bool:
	var near := _nearest(p, LOST_RELEASE * float(_l.get("u", 1.0)), index)
	if near < 0:
		return false
	_touches[index] = _touches[near]
	_touches.erase(near)
	if _view.has(near):
		_view[index] = _view[near]
		_view.erase(near)
	return true


func _pointer(event: InputEvent) -> void:
	var st := event as InputEventScreenTouch
	if st != null:
		if st.pressed and _mouse_index < 0:
			_mouse_index = st.index
			_push_button(st.position, true, false)
		elif not st.pressed and st.index == _mouse_index:
			_mouse_index = -1
			_push_button(st.position, false, st.canceled)
		return
	var sd := event as InputEventScreenDrag
	if sd != null and sd.index == _mouse_index:
		var m := InputEventMouseMotion.new()
		m.position = sd.position
		m.global_position = sd.position
		m.relative = sd.relative
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		get_viewport().push_input.call_deferred(m, true)


func _push_button(p: Vector2, down: bool, canceled: bool) -> void:
	var b := InputEventMouseButton.new()
	b.position = p
	b.global_position = p
	b.button_index = MOUSE_BUTTON_LEFT
	b.pressed = down
	b.canceled = canceled
	b.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	get_viewport().push_input.call_deferred(b, true)


func _claim(index: int, owner: String, p: Vector2) -> Dictionary:
	var t := {"owner": owner, "pos": p, "start": p, "at": _clock}
	_touches[index] = t
	_publish_pedals()
	return t


func _down(index: int, p: Vector2) -> bool:
	if inspecting():
		return _inspect_down(index, p)
	if sheet_open():
		return _sheet_down(index, p)
	if _r("pause").grow(8.0 * _l["u"]).has_point(p):
		_claim(index, "btn:pause", p)
		springs.kick("press:pause", 0.9)
		return true
	if rewind_offered() and _r("rewind_pill").grow(6.0 * _l["u"]).has_point(p):
		if not _owned("rewind"):
			HapticsLink.tap()
		_claim(index, "rewind", p)
		return true
	if drive.hud.map_contains(p):
		_claim(index, "map", p)
		return true
	if _r("stick").has_point(p):
		_claim(index, "released" if _owned("stick") else "stick", p)
		return true
	for key in ["fly", "boost"]:
		if _r(key).has_point(p):
			_claim(index, key, p)
			HapticsLink.tap()
			return true
	var cards := drive.car_controls
	if drive.camera.is_inside():
		if cards.open_id == "display" and cards.card_rect.has_point(p):
			_claim(index, "display_card", p)
			return true
		if not cards.display_hit(p).is_empty():
			_claim(index, "display", p)
			return true
		if cards.open_id == "display":
			cards.open_id = ""
	_drive_down(index, p)
	return true


func _drive_down(index: int, p: Vector2) -> void:
	if _r("brake_zone").has_point(p):
		_pedal_down(index, "brake", p)
	elif _r("throttle_zone").has_point(p):
		_pedal_down(index, "throttle", p)
	else:
		_claim(index, "center", p)


func _pedal_down(index: int, owner: String, p: Vector2) -> void:
	var t := _claim(index, owner, p)
	springs.snap("ring:%d" % index, 0.0)
	# A direct full-brake press already gets its tap in _feed.
	if owner != "brake" or pedal_value(t) <= 0.99:
		HapticsLink.tap()
	if not _coach_done:
		_coach_done = true
		if _coach_left > 0:
			_coach_left -= 1
			_save_preferences()


func _sheet_down(index: int, p: Vector2) -> bool:
	if _r("resume").has_point(p):
		_claim(index, "btn:resume", p)
		springs.kick("press:resume", 0.95)
		return true
	if _r("layout").has_point(p):
		_claim(index, "btn:layout", p)
		springs.kick("press:layout", 0.95)
		return true
	if _r("look").has_point(p):
		_claim(index, "btn:look", p)
		springs.kick("press:look", 0.95)
		return true
	if submenu == "modes":
		for it: Array in MODE_ITEMS:
			if _r("item:" + String(it[0])).has_point(p):
				_claim(index, "item:" + String(it[0]), p)
				return true
		if _r("sheet").has_point(p):
			submenu = ""
			_claim(index, "none", p)
			return true
	for it: Array in TILES:
		var key := String(it[0])
		if _r("tile:" + key).has_point(p):
			if key == "rewind":
				HapticsLink.tap()
				_claim(index, "rewind", p)
			else:
				_claim(index, "tile:" + key, p)
			return true
	if _r("sheet").has_point(p):
		_claim(index, "none", p)
		return true
	submenu = ""
	return _look_down(index, p)


func _inspect_down(index: int, p: Vector2) -> bool:
	if _r("done").grow(8.0 * _l["u"]).has_point(p):
		_claim(index, "btn:done", p)
		springs.kick("press:done", 0.95)
		return true
	if drive.car_controls.press_card(p):
		_claim(index, "card", p)
		return true
	return _look_down(index, p)


func _look_down(index: int, p: Vector2) -> bool:
	if _view.is_empty() and _clock - _last_look_tap < DOUBLE_TAP and p.distance_to(_last_look_at) < TAP_TRAVEL * 2.0 * float(_l["u"]):
		_reset_look()
		_claim(index, "none", p)
		return true
	_claim(index, "look", p)
	_view[index] = p
	_held = true
	return true


func _move(index: int, p: Vector2) -> void:
	var t: Dictionary = _touches[index]
	t["pos"] = p
	if t["owner"] == "look":
		_view_move(index, p)
	elif t["owner"] == "throttle" or t["owner"] == "brake":
		_publish_pedals()


func _promote_holds() -> void:
	for index: int in _touches:
		var t: Dictionary = _touches[index]
		if t["owner"] != "center" and t["owner"] != "display":
			continue
		var moved := (t["pos"] as Vector2).distance_to(t["start"]) >= TAP_TRAVEL * float(_l.get("u", 1.0))
		var held := _clock - float(t["at"]) >= HOLD_LOOK_BACK
		# The glass overlaps the pedal zone. A slide or hold still drives.
		if t["owner"] == "display" and (held or moved):
			drive.car_controls.open_id = ""
			var current: Vector2 = t["pos"]
			_drive_down(index, t["start"])
			t = _touches[index]
			t["pos"] = current
		if t["owner"] == "center" and held and not moved:
			t["owner"] = "look_back"
			HapticsLink.tap()


func _up(index: int, p: Vector2, canceled: bool) -> bool:
	if not _touches.has(index):
		return false
	var t: Dictionary = _touches[index]
	_touches.erase(index)
	_publish_pedals()
	var owner: String = t["owner"]
	var u: float = _l.get("u", 1.0)
	if owner == "look":
		_view.erase(index)
		if not _view_live and (t["start"] as Vector2).distance_to(p) < TAP_TRAVEL * u and not canceled:
			if inspecting() and drive.car_controls.tap(t["start"]):
				_last_look_tap = -10.0
			else:
				_last_look_tap = _clock
				_last_look_at = p
		if _view.is_empty():
			_view_live = false
			_view_travel = 0.0
			_pending_move = Vector2.ZERO
			_pending_scale = 1.0
		return true
	if canceled:
		return true
	var grow := 12.0 * u
	if owner == "map":
		if p.distance_to(t["start"]) < TAP_TRAVEL * u and drive.hud.map_contains(p):
			drive.hud.cycle_map()
	elif owner == "display" and p.distance_to(t["start"]) < TAP_TRAVEL * u:
		drive.car_controls.tap(t["start"])
	elif owner == "display_card" and p.distance_to(t["start"]) < TAP_TRAVEL * u:
		if drive.car_controls.open_id == "display":
			drive.car_controls.press_card(p)
	elif owner == "center":
		if p.distance_to(t["start"]) < TAP_TRAVEL * u:
			HapticsLink.tap()
			_pulse(ChaseCamera.BUTTON_NEXT_VIEW)
			_show_toast("camera")
	elif owner.begins_with("btn:"):
		var key := owner.substr(4)
		if _r(key).grow(grow).has_point(p):
			_press(key)
	elif owner.begins_with("tile:"):
		if _r(owner).grow(grow).has_point(p):
			_tile(owner.substr(5))
	elif owner.begins_with("item:"):
		if _r(owner).grow(grow).has_point(p):
			_item(owner.substr(5))
	return true


func _show_toast(kind: String) -> void:
	_toast = kind
	_toast_until = _clock + 1.3


func _press(key: String) -> void:
	HapticsLink.tap()
	match key:
		"pause", "resume":
			_pulse(TimeControl.BUTTON_PAUSE)
		"layout":
			drive.hud_layout.open()
		"look":
			look_around()
		"done":
			end_look_around()


func _tile(key: String) -> void:
	HapticsLink.tap()
	match key:
		"restart":
			drive.goto(drive.place)
		"reset":
			_pulse(TimeControl.BUTTON_PAUSE)
			_pulse(BUTTON_RESET)
		"camera":
			_pulse(ChaseCamera.BUTTON_NEXT_VIEW)
		"line":
			drive.toggle_racing_line()
		"center":
			recenter()
			_show_toast("centered")
		"modes":
			submenu = "modes"
		"tune":
			drive.tuning_panel.visible = true
		"settings":
			drive.settings_panel.open()
		"menu":
			drive.menu.open("car")


func _item(key: String) -> void:
	HapticsLink.tap()
	submenu = ""
	match key:
		"race", "hotlap", "hotlap_level", "track":
			drive.goto(key)
		"watch_next":
			drive.watch(1)
		"watch_mine":
			drive.watch(0)


func _view_metrics() -> Array:
	if _view.is_empty():
		return [Vector2.ZERO, 0.0]
	var c := Vector2.ZERO
	for p: Vector2 in _view.values():
		c += p
	c /= _view.size()
	var spread := 0.0
	for p: Vector2 in _view.values():
		spread += p.distance_to(c)
	return [c, spread / _view.size()]


func _view_move(index: int, p: Vector2) -> void:
	var before := _view_metrics()
	_view[index] = p
	var after := _view_metrics()
	var u: float = _l["u"]
	var move: Vector2 = ((after[0] as Vector2) - (before[0] as Vector2)) / u
	var scale := 1.0
	if _view.size() >= 2 and float(before[1]) > 4.0 * u and float(after[1]) > 4.0 * u:
		scale = float(after[1]) / float(before[1])
	if not _view_live:
		_pending_move += move
		_pending_scale *= scale
		_view_travel += move.length()
		if _view_travel > DRAG_START or absf(log(_pending_scale)) > PINCH_START:
			_view_live = true
			_view_drag(_pending_move, _pending_scale)
		return
	_view_drag(move, scale)


func _view_drag(move: Vector2, scale: float) -> void:
	_yaw += move.x * RADIANS_PER_POINT
	_pitch += move.y * RADIANS_PER_POINT
	_zoom = clampf(_zoom * scale, ZOOM_MIN, ZOOM_MAX)


func _reset_look() -> void:
	_end_look()
	_pulse(ChaseCamera.BUTTON_CAMERA_RESET)
	HapticsLink.tap()


func _end_look() -> void:
	_held = false
	_yaw = 0.0
	_pitch = 0.0
	_zoom = 1.0
	_view.clear()
	_view_live = false
	_view_travel = 0.0
	_pending_move = Vector2.ZERO
	_pending_scale = 1.0


func _release_all() -> void:
	_touches.clear()
	_publish_pedals()
	_pulse_queue.clear()
	_end_look()
	submenu = ""


func _load_preferences() -> void:
	var cfg := ConfigFile.new()
	if OS.get_environment("PHONE_RACER_NO_SAVE") == "1" or cfg.load(TOUCH_PREFS) != OK:
		return
	_coach_left = int(cfg.get_value("coach", "fixed_pedals_left", COACH_RUNS))
	var saved := int(cfg.get_value("flight", "mode", FlightMode.ABSOLUTE))
	if saved in FlightMode.values():
		flight_mode = saved as FlightMode


func set_flight_mode(mode: FlightMode) -> void:
	flight_mode = mode
	_save_preferences()


func _save_preferences() -> void:
	if OS.get_environment("PHONE_RACER_NO_SAVE") == "1":
		return
	var cfg := ConfigFile.new()
	cfg.set_value("coach", "fixed_pedals_left", _coach_left)
	cfg.set_value("flight", "mode", flight_mode)
	cfg.save(TOUCH_PREFS)


func _px(pt: float) -> int:
	return maxi(int(round(pt * float(_l.get("u", 1.0)))), 1)


func _draw() -> void:
	_begin()
	if _l.is_empty():
		return
	if drive.hud_layout.visible:
		_draw_feedback()
		_draw_rocket_buttons()
		_draw_pause_button()
		_draw_rewind_pill()
		return
	if inspecting():
		_draw_inspect()
		return
	if sheet_open():
		_draw_sheet()
		return
	if drive.hud.showing_results():
		_draw_pause_button()
		return
	_draw_coach()
	_draw_feedback()
	_draw_rocket_buttons()
	_draw_stick(_l.u)
	_draw_pause_button()
	_draw_rewind_pill()
	_draw_toast()


func _draw_rocket_buttons() -> void:
	for key: String in ["boost", "fly"]:
		var r := _r(key)
		if not r.has_area():
			continue
		var u := r.size.x / ROCKET_WIDTH
		var on := _owned(key)
		var lift := key == "fly"
		var ink := INK if lift or on else Color.WHITE
		var fill := Graphite.CREAM if lift else Color(INK, 0.78)
		Graphite.pill(self, r, Graphite.AMBER if on else fill, 12.0 * u)
		var c := r.get_center()
		var dir := Vector2.UP if lift else Vector2.RIGHT
		var side := dir.orthogonal()
		for i: int in [-1, 1]:
			var tip := c + Vector2(-23 if lift else -32, 0) * u + dir * (2.0 + i * 3.0) * u
			var base := tip - dir * 4.0 * u
			draw_polyline(PackedVector2Array([base + side * 5 * u, tip, base - side * 5 * u]), ink, 2.5 * u, true)
		label_c(c + Vector2(10, 6 if lift else 5) * u, key.to_upper(), roundi((18 if lift else 15) * u), ink, 800)


func _draw_stick(u: float) -> void:
	var stick := _r("stick")
	if not stick.has_area():
		return
	var c := stick.get_center()
	var radius := stick.size.x * 0.5
	draw_circle(c, radius, Color(INK, 0.55))
	draw_circle(c, radius, Color(Color.WHITE, 0.32), false, 1.5 * u, true)
	for dir: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		draw_line(c + dir * radius * 0.74, c + dir * radius * 0.9, Color(Color.WHITE, 0.65), 2 * u, true)
	var offset := drive.receiver.flight_stick
	draw_circle(c + offset * radius * 0.68, radius * 0.32, Graphite.CREAM if offset.is_zero_approx() else Graphite.AMBER, true, -1, true)


func _shadow_text(pos: Vector2, s: String, font: Font, size_px: int, col: Color) -> void:
	var u: float = _l["u"]
	var shade := Color(0, 0, 0, 0.45 * col.a)
	Graphite.text_c(self, pos + Vector2(0, 1.5 * u), s, font, size_px, a(shade))
	Graphite.text_c(self, pos, s, font, size_px, a(col))


func _draw_pause_button() -> void:
	var r := _r("pause")
	var u := r.size.y / PAUSE_SIZE
	var c := r.get_center()
	var rad := 20.0 * u * press("pause")
	var moving := drive.car.linear_velocity.length() > 8.0
	var k := spring("pause_a", 0.7 if moving else 1.0, 6.0, 1.0)
	var saved := _fade
	_fade = k
	pill(Rect2(c - Vector2(rad, rad), Vector2(rad, rad) * 2.0), Color(INK, 0.73))
	_icon_pause(c, 7.0 * u, Color.WHITE)
	_fade = saved


func _draw_feedback() -> void:
	var u: float = _l["u"]
	for index: int in _touches:
		var t: Dictionary = _touches[index]
		var owner: String = t["owner"]
		if owner != "throttle" and owner != "brake":
			continue
		var col := THROTTLE_COL if owner == "throttle" else BRAKE_COL
		var k := spring("ring:%d" % index, 1.0, 26.0, 0.55)
		var c: Vector2 = t["pos"]
		var v := pedal_value(t)
		draw_circle(c, 30.0 * u * k, a(Color(0, 0, 0, 0.12)), true, -1.0, true)
		draw_arc(c, 28.0 * u * k, 0.0, TAU, 48, a(Color(1, 1, 1, 0.5)), 2.0 * u, true)
		if v > 0.01:
			draw_circle(c, 22.0 * u * k * v, a(Color(col, 0.45)), true, -1.0, true)
	_draw_pedal("brake", brake, BRAKE_COL)
	_draw_pedal("throttle", throttle, THROTTLE_COL)
	var sp := _r("speedo")
	if sp.size.y <= 0.0:
		return
	for side in 2:
		var v := spring("gauge:%d" % side, brake if side == 0 else throttle, 30.0, 1.0)
		var col := BRAKE_COL if side == 0 else THROTTLE_COL
		var x := sp.position.x - 10.0 * u if side == 0 else sp.end.x + 6.0 * u
		var track := Rect2(Vector2(x, sp.position.y + 4.0 * u), Vector2(4.0 * u, sp.size.y - 8.0 * u))
		pill(track, Color(1, 1, 1, 0.2))
		if v > 0.01:
			var fh := maxf(track.size.y * v, 4.0 * u)
			pill(Rect2(Vector2(track.position.x, track.end.y - fh), Vector2(track.size.x, fh)), col)


func _draw_pedal(owner: String, value: float, col: Color) -> void:
	var u: float = _l["u"]
	var track := _r(owner + "_track")
	var x := track.get_center().x
	var y := track.end.y - track.size.y * value
	var held := _owned(owner)
	Graphite.pill(self, track.grow(2.0 * u), Color(INK, 0.65 if held else 0.44))
	Graphite.pill(self, track, Color(col, 0.22))
	Graphite.pill(self, Rect2(track.position.x, y, track.size.x, track.end.y - y), col)
	for i in range(1, 4):
		var width := (4.0 if i == 2 else 2.0) * u
		var tick := Vector2(x, track.end.y - track.size.y * i / 4.0)
		draw_line(tick - Vector2(width, 0), tick + Vector2(width, 0), Color(1, 1, 1, 0.65), 1.5 * u, true)
	var marker := Rect2(x - 10.0 * u, y - 1.5 * u, 20.0 * u, 3.0 * u)
	Graphite.pill(self, marker.grow(u), Color(INK, 0.55))
	Graphite.pill(self, marker, Color.WHITE if held else col)
	if held:
		var w := PEDAL_BADGE_WIDTH * u
		var badge := Rect2(x - w * 0.5, track.position.y - 28.0 * u, w, 20.0 * u)
		if badge.position.y < 76.0 * u or badge.intersects(_r("pause").grow(4.0 * u)):
			var dir := 1.0 if owner == "brake" else -1.0
			badge.position += Vector2(dir * (w * 0.5 + track.size.x * 0.5 + 8.0 * u), 32.0 * u)
		Graphite.pill(self, badge, Color(INK, 0.8))
		Graphite.text_c(self, badge.get_center() + Vector2(0, 4.0 * u), "%d%%" % roundi(value * 100.0), Graphite.display(), _px(11), a(Color.WHITE))


func _draw_rewind_pill() -> void:
	var u: float = _l["u"]
	var on := rewind_offered()
	var k := 1.0 if drive.hud_layout.visible else spring("rewind_pill", 1.0 if on else 0.0, 18.0, 0.62)
	var factor := _r("rewind_pill").size.y / (46.0 * u)
	u *= factor
	if k < 0.01:
		return
	var holding := _owned("rewind") or drive.time.rewinding
	var r := _scaled(_r("rewind_pill"), 0.8 + 0.2 * k)
	r.position.y += (1.0 - k) * 16.0 * u
	var saved := _fade
	_fade = clampf(k, 0.0, 1.0)
	var hk := clampf(spring("rewind_hold", 1.0 if holding else 0.0, 30.0, 0.8), 0.0, 1.0)
	pill(r, Color(INK, 0.85).lerp(ACCENT, hk))
	var disc := Vector2(r.position.x + r.size.y * 0.5, r.get_center().y)
	draw_circle(disc, r.size.y * 0.5 - 5.0 * u, a(Graphite.AMBER.lerp(Graphite.INK, hk)), true, -1.0, true)
	_icon_rewind(disc, 6.5 * u, Graphite.INK.lerp(Graphite.AMBER, hk))
	var fg := Color.WHITE.lerp(Graphite.INK, hk)
	var tx := disc.x + r.size.y * 0.5 + 2.0 * u
	Graphite.text(self, Vector2(tx, r.get_center().y - 1.0 * u), "Rewinding" if holding else "Hold to rewind", Graphite.title(), _px(13 * factor), a(fg))
	var sub := "release to stop" if holding else ("throttle to resume" if drive.time.frozen else "or from pause")
	caps(Vector2(tx, r.get_center().y + 12.0 * u), sub, Color(fg, 0.7), _px(8 * factor))
	if not holding and not drive.time.frozen:
		var life := clampf((_incident_until - _clock) / INCIDENT_SECONDS, 0.0, 1.0)
		var lw := (r.size.x - r.size.y - 8.0 * u) * life
		pill(Rect2(Vector2(tx, r.end.y - 6.0 * u), Vector2(lw, 2.0 * u)), Color(1, 1, 1, 0.45))
	_fade = saved


func _draw_toast() -> void:
	var u: float = _l["u"]
	var text := ""
	if _owned("look_back"):
		text = "Looking back"
	elif _clock < _toast_until:
		match _toast:
			"camera":
				text = "Camera · " + drive.camera.mode_name()
			"centered":
				text = "Steering centred"
	var k := spring("toast", 1.0 if text != "" else 0.0, 20.0, 0.7)
	if k < 0.01:
		return
	if text != "":
		_toast_text = text
	var w := Graphite.width(Graphite.caps(), _toast_text.to_upper(), _px(10)) + 32.0 * u
	var r := Rect2(Vector2(size.x * 0.5 - w * 0.5, float(_l["top"]) + 70.0 * u - (1.0 - k) * 8.0 * u), Vector2(w, 28.0 * u))
	var saved := _fade
	_fade = clampf(k, 0.0, 1.0)
	pill(r, Color(INK, 0.83))
	caps_c(Vector2(r.get_center().x, r.get_center().y + 4.0 * u), _toast_text, Color.WHITE, _px(10))
	_fade = saved


func _draw_coach() -> void:
	var k := spring("coach", 1.0 if coach_showing() and not _r("stick").has_area() else 0.0, 8.0, 1.0)
	# A cockpit card can sit over the throttle hint as well as the centre.
	var card := drive.car_controls.open_id != ""
	k *= 1.0 - spring("coach_card", 1.0 if card else 0.0, 20.0, 1.0)
	if k < 0.01:
		return
	var u: float = _l["u"]
	var saved := _fade
	_fade = k
	var bz := _r("brake_zone")
	var tz := _r("throttle_zone")
	var band := Color(BRAKE_COL, 0.1)
	draw_polygon(PackedVector2Array([bz.position, Vector2(bz.end.x, bz.position.y), bz.end, Vector2(bz.position.x, bz.end.y)]), PackedColorArray([a(band), a(Color(band, 0.0)), a(Color(band, 0.0)), a(band)]))
	band = Color(THROTTLE_COL, 0.1)
	draw_polygon(PackedVector2Array([tz.position, Vector2(tz.end.x, tz.position.y), tz.end, Vector2(tz.position.x, tz.end.y)]), PackedColorArray([a(Color(band, 0.0)), a(band), a(band), a(Color(band, 0.0))]))
	for side in 2:
		var track := _r("brake_track" if side == 0 else "throttle_track")
		var dir := 1.0 if side == 0 else -1.0
		var x := track.get_center().x + dir * 30.0 * u
		_shadow_text(Vector2(x, track.position.y + 3.0 * u), "100%", Graphite.mono(800), _px(11), Color.WHITE)
		_shadow_text(Vector2(x, track.end.y + 3.0 * u), "0%", Graphite.mono(800), _px(11), Color.WHITE)
		var c := track.get_center() + Vector2(dir * 96.0 * u, -4.0 * u)
		if not _r("brake_zone" if side == 0 else "throttle_zone").has_point(c + Vector2(dir * 65.0 * u, 0)):
			c.x = track.get_center().x - dir * 96.0 * u
		for key in ["fly", "boost"]:
			var button := _r(key)
			if button.intersects(Rect2(c - Vector2(65, 22) * u, Vector2(130, 46) * u)):
				c.y = button.position.y - 38 * u
		_shadow_text(c, "BRAKE" if side == 0 else "THROTTLE", Graphite.display(), _px(20), Color.WHITE)
		_shadow_text(c + Vector2(0, 19.0 * u), "SLIDE SIDEWAYS TO STEER" if thumbs else "TOUCH HIGHER FOR MORE", Graphite.caps(), _px(9), Color.WHITE)
	var mid := _r("center").get_center().x
	_shadow_text(Vector2(mid, size.y * 0.52), "MIDDLE", Graphite.caps(), _px(9), Color(1, 1, 1, 0.9))
	_shadow_text(Vector2(mid, size.y * 0.52 + 15.0 * u), "TAP · VIEW", Graphite.caps(), _px(9), Color(1, 1, 1, 0.75))
	_shadow_text(Vector2(mid, size.y * 0.52 + 30.0 * u), "HOLD · LOOK BACK", Graphite.caps(), _px(9), Color(1, 1, 1, 0.75))
	_fade = saved


func _draw_sheet() -> void:
	var u: float = _l["u"]
	var k := spring("sheet", 1.0, 15.0, 0.75)
	var saved := _fade
	_fade = clampf(k, 0.0, 1.0)
	scrim(0.22)
	var sheet := _r("sheet")
	layer(k, Vector2(0, (1.0 - k) * 18.0 * u), 0.96 + 0.04 * k, sheet.get_center())
	panel(sheet, 0.8)
	var inner := sheet.grow(-16.0 * u)
	heading(Vector2(inner.position.x, inner.position.y + 26.0 * u), "Paused", _px(26))
	caps_r(Vector2(inner.end.x, inner.position.y + 24.0 * u), _sheet_detail(), DIM, _px(9))
	var rr := _scaled(_r("resume"), press("resume"))
	pill(rr, Color.WHITE)
	Graphite.text_c(self, Vector2(rr.get_center().x, rr.get_center().y + 6.5 * u), "RESUME", Graphite.display(), _px(17), a(Graphite.INK))
	for key: String in ["look", "layout"]:
		var lr := _scaled(_r(key), press(key))
		pill(lr, Color(1, 1, 1, 0.12))
		var title := "Look around" if key == "look" else "Edit layout"
		Graphite.text_c(self, lr.get_center() + Vector2(0, 5.0 * u), title, Graphite.title(600), _px(14), a(Color.WHITE))
	if submenu == "modes":
		for it: Array in MODE_ITEMS:
			var key := String(it[0])
			var r := _r("item:" + key)
			var held := _touches.values().any(func(t: Dictionary) -> bool: return t["owner"] == "item:" + key)
			pill(r, Color(1, 1, 1, 0.2 if held else 0.09))
			Graphite.text(self, Vector2(r.position.x + 12.0 * u, r.get_center().y + 4.5 * u), Graphite.fit(String(it[1]), Graphite.title(600), _px(13), r.size.x - 20.0 * u), Graphite.title(600), _px(13), a(Color.WHITE))
	else:
		for it: Array in TILES:
			_draw_tile(String(it[0]), String(it[1]))
	end_layer()
	_fade = clampf(k, 0.0, 1.0)
	var hint := "DRAG TO LOOK AROUND · PINCH TO ZOOM · DOUBLE-TAP TO RESET"
	_shadow_text(Vector2(size.x * 0.5, size.y - 18.0 * u), hint, Graphite.caps(), _px(9), Color(1, 1, 1, 0.85))
	_fade = saved


func _draw_inspect() -> void:
	var u: float = _l["u"]
	var dr := _scaled(_r("done"), press("done"))
	pill(dr, Color(INK, 0.83))
	var c := dr.get_center()
	var k := 5.0 * u
	var cx := dr.position.x + 22.0 * u
	draw_polyline(PackedVector2Array([Vector2(cx + k * 0.45, c.y - k), Vector2(cx - k * 0.55, c.y), Vector2(cx + k * 0.45, c.y + k)]), a(Color.WHITE), 2.0 * u, true)
	Graphite.text(self, Vector2(cx + 12.0 * u, c.y + 5.0 * u), "DONE", Graphite.display(), _px(13), a(Color.WHITE))
	var parts := drive.car_controls.picker != null
	var hint := "DRAG TO LOOK AROUND · PINCH TO ZOOM · " + ("TAP A PART TO WORK IT" if parts else "DOUBLE-TAP TO RESET")
	_shadow_text(Vector2(size.x * 0.5, size.y - 18.0 * u), hint, Graphite.caps(), _px(9), Color(1, 1, 1, 0.85))


func _sheet_detail() -> String:
	if drive.race.in_race():
		var me := drive.race.player
		if drive.race.hot_lap:
			return "AI hot lap"
		if me != null:
			return "Lap %d/%d · P%d of %d" % [clampi(me.crossings, 1, drive.race.laps), drive.race.laps, me.position, drive.race.competitors.size()]
		return "Race"
	if drive.in_playground():
		return "Top speed"
	if drive.solo_hot_lap:
		return "Hot lap"
	return "Free drive"


func _draw_tile(key: String, title: String) -> void:
	var u: float = _l["u"]
	var r := _r("tile:" + key)
	var held := _touches.values().any(func(t: Dictionary) -> bool: return t["owner"] == "tile:" + key or (key == "rewind" and t["owner"] == "rewind"))
	var on := key == "line" and drive.line_view.visible
	var rr := _scaled(r, 0.95 if held else 1.0)
	pill(rr, Color.WHITE if on else Color(1, 1, 1, 0.16 if held else 0.08))
	var fg := Graphite.INK if on else Color.WHITE
	_tile_icon(key, Vector2(rr.position.x + 16.0 * u, rr.position.y + 17.0 * u), 6.5 * u, fg)
	Graphite.text(self, Vector2(rr.position.x + 10.0 * u, rr.end.y - 19.0 * u), Graphite.fit(title, Graphite.title(600), _px(12), rr.size.x - 16.0 * u), Graphite.title(600), _px(12), a(fg))
	var sub := _tile_sub(key)
	if sub != "":
		caps(Vector2(rr.position.x + 10.0 * u, rr.end.y - 7.0 * u), Graphite.fit(sub.to_upper(), Graphite.caps(), _px(7), rr.size.x - 16.0 * u), Color(fg, 0.65), _px(7))


func _tile_sub(key: String) -> String:
	match key:
		"rewind":
			return "hold"
		"restart":
			return "race" if drive.place == "race" else ("lap" if drive.place in ["solo", "hotlap", "hotlap_level"] else "to start")
		"camera":
			return drive.camera.mode_name()
		"line":
			return "on" if drive.line_view.visible else "off"
		"center":
			return "tilt"
		"modes":
			return "race · laps"
	return ""


func _tile_icon(key: String, c: Vector2, s: float, col: Color) -> void:
	var w := maxf(s * 0.28, 1.5)
	var k := a(col)
	match key:
		"rewind":
			_icon_rewind(c, s, col)
		"restart":
			_icon_reset(c, s, col)
		"reset":
			draw_rect(Rect2(c + Vector2(-s, -s * 0.2), Vector2(s * 2.0, s * 0.8)), k, false, w)
			draw_circle(c + Vector2(-s * 0.55, s * 0.75), s * 0.28, k, true, -1.0, true)
			draw_circle(c + Vector2(s * 0.55, s * 0.75), s * 0.28, k, true, -1.0, true)
			draw_line(c + Vector2(-s * 0.5, -s * 0.2), c + Vector2(-s * 0.2, -s * 0.8), k, w, true)
			draw_line(c + Vector2(-s * 0.2, -s * 0.8), c + Vector2(s * 0.5, -s * 0.8), k, w, true)
			draw_line(c + Vector2(s * 0.5, -s * 0.8), c + Vector2(s * 0.7, -s * 0.2), k, w, true)
		"camera":
			_icon_camera(c, s, col)
		"line":
			var pts := PackedVector2Array()
			for i in 13:
				var t := i / 12.0
				pts.append(c + Vector2((t - 0.5) * s * 2.2, sin(t * TAU) * s * 0.6))
			draw_polyline(pts, k, w, true)
		"center":
			draw_arc(c, s, 0.0, TAU, 32, k, w, true)
			draw_circle(c, s * 0.3, k, true, -1.0, true)
		"modes":
			for y in 2:
				for x in 3:
					if (x + y) % 2 == 0:
						draw_rect(Rect2(c + Vector2((x - 1.5) * s * 0.66, (y - 1.0) * s * 0.66), Vector2(s * 0.66, s * 0.66)), k)
			draw_rect(Rect2(c + Vector2(-1.5, -1.0) * s * 0.66, Vector2(s * 1.98, s * 1.32)), k, false, maxf(s * 0.12, 1.0))
		"tune":
			for i in 3:
				var x := c.x + (i - 1) * s * 0.75
				draw_line(Vector2(x, c.y - s), Vector2(x, c.y + s), k, w * 0.8, true)
				draw_circle(Vector2(x, c.y + [0.4, -0.5, 0.1][i] * s), s * 0.28, k, true, -1.0, true)
		"settings":
			draw_arc(c, s * 0.5, 0, TAU, 24, k, maxf(s * 0.28, 1.5), true)
			for i in 8:
				var d := Vector2.RIGHT.rotated(i * TAU / 8.0)
				draw_line(c + d * s * 0.72, c + d * s * 1.05, k, maxf(s * 0.3, 1.5), true)
		"menu":
			for i in 3:
				draw_line(c + Vector2(-s, (i - 1) * s * 0.65), c + Vector2(s, (i - 1) * s * 0.65), k, w, true)


func _icon_pause(c: Vector2, s: float, col: Color) -> void:
	var w := s * 0.55
	pill(Rect2(c + Vector2(-s * 0.75, -s), Vector2(w, s * 2.0)), col)
	pill(Rect2(c + Vector2(s * 0.2, -s), Vector2(w, s * 2.0)), col)


func _icon_rewind(c: Vector2, s: float, col: Color) -> void:
	for i in 2:
		var x := c.x + (i - 0.5) * s * 0.95
		draw_colored_polygon(PackedVector2Array([Vector2(x + s * 0.5, c.y - s * 0.85), Vector2(x - s * 0.5, c.y), Vector2(x + s * 0.5, c.y + s * 0.85)]), a(col))


func _icon_camera(c: Vector2, s: float, col: Color) -> void:
	var body := Rect2(c + Vector2(-s, -s * 0.6), Vector2(s * 2.0, s * 1.4))
	Graphite.outline(self, body, a(col), s * 0.3, maxf(s * 0.2, 1.4))
	draw_arc(c + Vector2(0, s * 0.1), s * 0.38, 0.0, TAU, 20, a(col), maxf(s * 0.2, 1.4), true)
	draw_rect(Rect2(c + Vector2(-s * 0.35, -s * 0.85), Vector2(s * 0.7, s * 0.25)), a(col))


func _icon_reset(c: Vector2, s: float, col: Color) -> void:
	var w := maxf(s * 0.24, 1.5)
	draw_arc(c, s * 0.85, PI * 0.15, PI * 1.75, 24, a(col), w, true)
	var tip := c + Vector2.from_angle(PI * 0.15) * s * 0.85
	var dir := Vector2.from_angle(PI * 0.15 + PI * 0.5)
	var side := Vector2.from_angle(PI * 0.15)
	draw_colored_polygon(PackedVector2Array([tip - dir * s * 0.45, tip + side * s * 0.4 + dir * s * 0.1, tip - side * s * 0.4 + dir * s * 0.1]), a(col))
