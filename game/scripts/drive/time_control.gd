class_name TimeControl
extends Node

const STRIDE := 4
const HISTORY_SECONDS := 30.0
const TICKS := 120
const CAPACITY := int(HISTORY_SECONDS * TICKS / STRIDE)
const BUTTON_PAUSE := 2
const BUTTON_REWIND := 4
const TYPE_STATE := 6
const STATE_INTERVAL := 0.2
const FAST_AFTER := 2.0
const RESUME_THROTTLE := 0.3
const ARM_THROTTLE := 0.1
## Physics ticks between looks at what to tell the phones of players 2 to 4.
const OTHERS_STRIDE := 6

var drive: DriveScene
var paused := false
var rewinding := false
var frozen := false
var frame := 0
var playhead := 0.0
var hold_rewind := false

var _history: Array[Dictionary] = []
var _last_buttons := PackedInt32Array([0, 0, 0, 0])
var _held_for := 0.0
var _throttle_armed := false
var _state_timers := PackedFloat32Array([0, 0, 0, 0])
var _sent := PackedStringArray(["", "", "", ""])
var _first_empty := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Read every phone's input after the receivers (-20), before DriveScene advances the clock (-10).
	process_physics_priority = -15


func history_seconds() -> float:
	if _history.is_empty():
		return 0.0
	var oldest: int = _history[0]["frame"]
	var head := playhead if rewinding or frozen else float(frame)
	return maxf(head - oldest, 0.0) / TICKS


# Match the non-interpolated sample used for the wheels and jet plumes.
func displayed_frame() -> int:
	return _snapshot_at(playhead).get("frame", -1) if rewinding else -1


## Seconds into the lap at the moment on screen, or -1 between laps.
func shown_lap_time() -> float:
	var clock := drive._clock
	var start := drive._lap_start
	# The cars are drawn between where the last tick found them and where it left them.
	var ahead := 1.0 if get_tree().paused else Engine.get_physics_interpolation_fraction()
	if rewinding:
		var snap := _snapshot_at(playhead)
		if snap.is_empty():
			return -1.0
		clock = snap["drive"][0]
		start = snap["drive"][1]
		ahead = 1.0 + maxf(playhead - float(snap["frame"]), 0.0)
	return clock - start + ahead / TICKS if start >= 0.0 else -1.0


func history_start_frame() -> int:
	return frame if _history.is_empty() else _history.front()["frame"]


func rewind_offset() -> float:
	if not (rewinding or frozen) or _history.is_empty():
		return 0.0
	return maxf(float(frame) - playhead, 0.0) / TICKS


func toggle_pause() -> void:
	if rewinding:
		return
	if paused:
		resume()
	else:
		pause()


func pause() -> void:
	paused = true
	get_tree().paused = true


func resume() -> void:
	if rewinding:
		return
	paused = false
	frozen = false
	get_tree().paused = false


func clear() -> void:
	_history.clear()
	rewinding = false
	frozen = false
	paused = false
	get_tree().paused = false
	drive.race.clear_states()


func _physics_process(delta: float) -> void:
	var receiver := drive.receiver
	var buttons := receiver.buttons if receiver.connected else 0
	var pressed := 0
	for p in drive.players.list:
		var held := p.receiver.buttons if p.receiver.connected else 0
		pressed |= held & ~_last_buttons[p.index]
		_last_buttons[p.index] = held
	_fill_first_seat(delta)
	if drive.menu.active or drive.tuning_panel.visible:
		_send_state(delta)
		return
	if pressed & BUTTON_PAUSE:
		toggle_pause()
	var key_rewind := Input.is_physical_key_pressed(KEY_BACKSPACE) and not drive.tuning_panel.visible
	# It would take the others back too.
	var shared := drive.players.playing().size() > 1
	if shared and not rewinding and not _history.is_empty():
		_history.clear()
		drive.race.clear_states()
	var want_rewind := (buttons & BUTTON_REWIND) != 0 or key_rewind or hold_rewind
	if want_rewind and not _history.is_empty():
		_rewind_step(delta)
	elif rewinding:
		_finish_rewind()
	elif frozen:
		_watch_throttle()
	if not get_tree().paused:
		frame += 1
		if frame % STRIDE == 0 and not shared:
			_capture()
	_send_state(delta)


## Someone has to be able to use the menu once player 1's phone has gone.
func _fill_first_seat(delta: float) -> void:
	_first_empty = 0.0 if drive.receiver.connected or not drive.menu.active else _first_empty + delta
	if _first_empty * 1e6 < PhoneReceiver.AWAY_USEC:
		return
	for p in drive.players.list:
		if p.receiver.connected:
			_first_empty = 0.0
			p.seen = -1
			p.receiver.release()
			return


func _watch_throttle() -> void:
	var throttle := drive.receiver.throttle if drive.receiver.connected else 0.0
	if Input.is_physical_key_pressed(KEY_W) or (Input.is_physical_key_pressed(KEY_UP) and not drive.debugging_split()):
		throttle = 1.0
	if throttle < ARM_THROTTLE:
		_throttle_armed = true
	elif _throttle_armed and throttle > RESUME_THROTTLE:
		resume()


func _rewind_step(delta: float) -> void:
	if not rewinding:
		rewinding = true
		frozen = false
		_held_for = 0.0
		playhead = float(frame)
		paused = true
		get_tree().paused = true
	_held_for += delta
	var rate := 1.0 if _held_for < FAST_AFTER else 2.0
	var oldest := float(_history[0]["frame"])
	playhead = maxf(playhead - rate * delta * TICKS, oldest)
	var snap := _snapshot_at(playhead)
	_trim_future(snap["frame"])
	_show(playhead, snap)


# The playhead only moves back during a hold. Keep the first newer sample for
# interpolation and free the rest as we pass them, instead of all on release.
func _trim_future(selected: int) -> void:
	var keep := _history.size()
	# Resuming can capture the same frame again. Keep every copy through selected.
	while keep > 1 and _history[keep - 2]["frame"] > selected:
		keep -= 1
	if keep == _history.size():
		return
	_history.resize(keep)
	var last: Dictionary = _history.back()
	for car in last["cars"]:
		if is_instance_valid(car):
			car._core.trim_rewind_history(last["frame"])
	drive.race.native.discard_states_after(last["frame"])


func _finish_rewind() -> void:
	rewinding = false
	_restore(_snapshot_at(playhead))
	frozen = true
	paused = true
	_throttle_armed = false
	get_tree().paused = true


func _snapshot_at(head: float) -> Dictionary:
	# After trimming, the playhead is always near the end.
	for i in range(_history.size() - 1, -1, -1):
		var s := _history[i]
		if float(s["frame"]) <= head + 0.5:
			return s
	return {}


func _cars() -> Array[Car]:
	var cars: Array[Car] = [drive.car]
	if drive.race.in_race():
		for c in drive.race.ai_cars():
			if is_instance_valid(c):
				cars.append(c)
	return cars


func _capture() -> void:
	var cars := {}
	for car in _cars():
		car.save_state(frame, CAPACITY)
		cars[car] = car.capture_state()
	drive.race.save_state(frame)
	# Repeated taps can fill the buffer with copies of one frame. Share
	# identical copies between the first (interpolation) and newest (restore)
	# without changing how many slots count towards the history limit.
	if _history.size() >= 2 and _history[-2]["frame"] == frame and _history[-2] == _history[-1]:
		_history[-1] = _history[-2]
	_history.append({
		"frame": frame,
		"cars": cars,
		"drive": drive.capture_state(),
		"recorder": drive.recorder.capture_state(),
	})
	while _history.size() > CAPACITY:
		_history.pop_front()


func _show(head: float, a: Dictionary) -> void:
	var i := _history.find(a)
	var b: Dictionary = _history[i + 1] if i + 1 < _history.size() else a
	var span := float(b["frame"]) - float(a["frame"])
	var t := clampf((head - float(a["frame"])) / span, 0.0, 1.0) if span > 0.0 else 0.0
	var ca: Dictionary = a["cars"]
	var cb: Dictionary = b["cars"]
	for car in ca:
		if not is_instance_valid(car):
			continue
		var sa: Array = ca[car]
		var xa: Transform3D = sa[0]
		var xf := xa
		if cb.has(car):
			var xb: Transform3D = cb[car][0]
			xf = xa.interpolate_with(xb, t)
		car.show_state(xf, sa)


func _restore(snap: Dictionary) -> void:
	var f: int = snap["frame"]
	while not _history.is_empty() and int(_history.back()["frame"]) > f:
		_history.pop_back()
	var cars: Dictionary = snap["cars"]
	for car in cars:
		if is_instance_valid(car):
			car.restore_state(f, cars[car])
	drive.race.restore_state(f)
	drive.restore_state(snap["drive"])
	drive.recorder.restore_state(snap["recorder"])
	frame = f - 1
	playhead = float(frame)
	drive.camera.snap()


func _send_state(delta: float) -> void:
	var one := drive.receiver
	if one.connected and one.peer_ip != "":
		_send(0, one, delta, {
			"rocket": drive.car.fuel_percent() if drive.rocket_available() else -1,
			"pilot": drive.car.pilot_mode(),
			"flight_stick": true,
			"absolute_roll": true,
			"paused": paused,
			"nav": drive.menu.phone_screen(),
			"rewinding": rewinding,
			"history": snappedf(history_seconds(), 0.1),
			"race": drive.race.in_race(),
			"frozen_after_rewind": frozen,
			"line": drive.line_view.visible,
			"ai_text": drive.ai_tuner.status_text(),
			"watching": drive.watched.name if drive.watched != null else "",
			"overlay": drive.planner_view.visible,
			"hot_lap": drive.race.hot_lap,
			"menu": drive.menu.screen,
			"garage": drive.in_garage_panel(),
			"camera": drive.camera.mode_name(),
		})
	for p in drive.players.list:
		if p.index > 0 and p.receiver.connected and p.receiver.peer_ip != "" \
				and Engine.get_physics_frames() % OTHERS_STRIDE == p.index:
			_send(p.index, p.receiver, delta * OTHERS_STRIDE, _state_for(p))


## Players 2 to 4 get the arrow pad only to pick their car. Elsewhere they keep the driving
## controls: `nav` is empty even while player 1 is in the menu, and without `menu` the app
## turns off its Main menu button.
func _state_for(p: LocalPlayer) -> Dictionary:
	var driving := p.playing and not drive.menu.active
	var view := "Waiting for player 1" if drive.menu.active else "In the next race"
	return {
		"rocket": p.car.fuel_percent() if driving and p.car.definition.id == "roadster" else -1,
		"pilot": p.car.pilot_mode() if driving else 0,
		"flight_stick": true,
		"absolute_roll": true,
		"paused": paused,
		"nav": drive.menu.player_screen(p.index),
		"history": 0.0,
		"race": drive.race.in_race(),
		"camera": p.camera.mode_name() if driving else view,
	}


func _send(i: int, receiver: PhoneReceiver, delta: float, state: Dictionary) -> void:
	var body := JSON.stringify(state)
	_state_timers[i] -= delta
	if body == _sent[i] and _state_timers[i] > 0.0:
		return
	_sent[i] = body
	_state_timers[i] = STATE_INTERVAL
	receiver.send_message(receiver.peer_ip, receiver.peer_port, TYPE_STATE, body.to_utf8_buffer())
