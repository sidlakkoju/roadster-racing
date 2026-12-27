class_name DriverAssist
extends RefCounted
## Turns one player's steering and pedals into what the car gets, with the help their
## difficulty gives (DifficultyPreset). Only on the circuit: the playground is left alone.

## How close the car's middle may come to the edge of the road.
const EDGE := 2.0
## How fast the place across the road follows the driver's steering, per second.
const LANE_RATE := 0.8
## Room to leave beside another car, middle to middle.
const PASS := 2.7
## Easy flying: the fastest turn (rad/s) and the cruising speed (m/s).
const AIR_TURN := 1.2
const AIR_PACE := 38.0
const NOSE := 5.5

var race: RaceDirector
## The car has been lost for as long as the preset allows. The caller puts it back.
var wants_rescue := false

var _index := -1
var _lost_for := 0.0
var _speeds := PackedFloat64Array()
var _grip := -1.0
var _follow := INF
var _wish := 0.0
var _own: CarLimits
var _own_tuning: CarTuning
var _own_wet := false


func _init(director: RaceDirector) -> void:
	race = director
	race.line_built.connect(func() -> void: _speeds.clear())


func restart() -> void:
	_index = -1
	_lost_for = 0.0
	_wish = 0.0
	wants_rescue = false


## `input` and the result are steering, throttle and brake.
func drive(car: Car, input: Vector3, delta: float) -> Vector3:
	var p := race.difficulty()
	var line := race.line
	wants_rescue = false
	if line == null or car.hold or not p.helps():
		_lost_for = 0.0
		return input
	var out := input
	_index = race.track.nearest(car.global_position, _index)
	var d := line.d_of(car.global_position, _index)
	var forward := -car.global_basis.z
	var along := Vector2(forward.x, forward.z).normalized().dot(line.tan2[_index])
	if p.auto_throttle_enabled > 0.5 and input.z < 0.05:
		out.y = 1.0
	var lost := along < -0.2 or absf(d) > RaceTrack.HALF_WIDTH + 4.0 or (out.y > 0.4 and absf(car.speed) < 1.0)
	_lost_for = _lost_for + delta if lost and p.rescue_after > 0.0 else 0.0
	if p.rescue_after > 0.0 and _lost_for > p.rescue_after:
		_lost_for = 0.0
		wants_rescue = true
	if absf(d) > RaceTrack.NEAR_TRACK:
		return out
	var s := line.s_of(car.global_position, _index)
	_follow = INF
	if car.speed > -0.5 and (p.steering_help > 0.0 or p.stay_on_track > 0.0):
		_wish = move_toward(_wish, input.x, LANE_RATE * delta)
		out.x = _steer(car, p, input.x, s, d)
	elif p.braking_help > 0.0:
		_clear_lane(car, s, d, d)
	return _pace(car, p, out, s, along)


## Where easy flying should take the car: how fast to turn right (rad/s) and how fast to go.
## Follows the road like the steering help. `free` is the playground, with no road to follow.
func fly(car: Car, input: Vector3, delta: float, free: bool) -> Vector2:
	var p := race.difficulty()
	var line := race.line
	var turn := input.x * AIR_TURN
	var pace := 0.0 if input.z > 0.05 else AIR_PACE * (1.0 if p.auto_throttle_enabled > 0.5 and not free else input.y)
	if free or line == null:
		return Vector2(turn, pace)
	_index = race.track.nearest(car.global_position, _index)
	var d := line.d_of(car.global_position, _index)
	var s := line.s_of(car.global_position, _index)
	_wish = move_toward(_wish, input.x, LANE_RATE * delta)
	var v := maxf(car.linear_velocity.length(), 8.0)
	# The push can only bend the path so far.
	var most := minf(AIR_TURN, Car.EASY_PUSH / v)
	turn = clampf(turn, -most, most)
	var own := clampf(_bend(car, s, d, v) * v, -most, most)
	# Slow enough for the bends in the next two seconds, with push left over to correct.
	for ahead in range(0, int(v * 2.0) + 10, 5):
		pace = minf(pace, sqrt(0.9 * Car.EASY_PUSH / maxf(absf(line.line_kappa[line.index_at(s + ahead)]), 0.001)))
	return Vector2(lerpf(turn, own, maxf(p.steering_help, p.stay_on_track * _leaving(car, d))), pace)


func _steer(car: Car, p: DifficultyPreset, wish: float, s: float, d: float) -> float:
	var v := maxf(car.speed, 0.0)
	var bend := _bend(car, s, d, v)
	# Never ask the tyres for more than they have, or a sudden swerve ends in a spin.
	var most := 1.3 * _limits_of(car).lateral(maxf(v, 5.0)) / maxf(v * v, 25.0)
	bend = clampf(bend, -most, most)
	var t := car.tuning
	var lock := deg_to_rad(lerpf(t.max_steer_deg, t.high_speed_steer_deg, clampf(v / t.steer_speed_ref, 0.0, 1.0)))
	var own := clampf((atan(t.wheelbase * bend) + 0.0012 * v * v * bend) / maxf(lock, 0.01), -1.0, 1.0)
	# What the driver adds shrinks with it at speed.
	return lerpf(lerpf(wish, _wish, p.steering_help), own, maxf(p.steering_help, p.stay_on_track * _leaving(car, d)))


## How close the car is to leaving the road soon, 0 to 1.
func _leaving(car: Car, d: float) -> float:
	var side := race.line.side2[_index]
	var soon := d + (car.linear_velocity.x * side.x + car.linear_velocity.z * side.y) * 0.7
	return clampf((absf(soon) - RaceTrack.HALF_WIDTH + EDGE) / 1.5 + 0.3, 0.0, 1.0)


## The curve, to the right, that takes the car to its place across the road ahead.
func _bend(car: Car, s: float, d: float, v: float) -> float:
	var line := race.line
	var i := line.index_at(s + clampf(6.0 + v * 0.45, 8.0, 40.0))
	var room := maxf(minf(line.wmax_at[i], RaceTrack.HALF_WIDTH - EDGE), 1.0)
	# Full steering reaches the edge of the road on that side, and no further.
	# Swinging across the road in a corner needs grip the corner is already using.
	var load := clampf(v * v * absf(line.line_kappa[i]) / _limits_of(car).lateral(maxf(v, 5.0)), 0.0, 1.0)
	var lane := clampf(line.line_d[i] + _wish * 2.0 * room * (1.0 - load), -room, room)
	lane = clampf(_clear_lane(car, s, d, lane), -room, room)
	var to2 := line.pts[i] + line.side2[i] * lane
	var to := car.to_local(Vector3(to2.x, car.global_position.y, to2.y))
	var angle := atan2(to.x, -to.z)
	return 2.0 * (sin(angle) if absf(angle) < PI * 0.5 else signf(angle)) / maxf(Vector2(to.x, to.z).length(), 1.0)


## The place across the road nearest `lane` that misses the cars around, and in _follow
## the speed to hold behind one that is in the way.
func _clear_lane(car: Car, s: float, d: float, lane: float) -> float:
	var line := race.line
	var nearest := INF
	var out := lane
	for c in race.competitors:
		if c.car == car or c.car == null:
			continue
		var gap := line.ds(s, c.s)
		if gap < -NOSE or gap > 35.0 or (gap > NOSE and c.v_s > car.speed + 1.0):
			continue
		if gap > NOSE and absf(c.d - d) < 2.0:
			_follow = minf(_follow, maxf(c.v_s, 3.0) + (gap - NOSE - 1.5) * 0.7)
		if gap < nearest and absf(c.d - lane) < PASS:
			nearest = gap
			# Stay on this side of a car alongside. Pass one ahead where there is more road.
			var beside := signf(d - c.d) if absf(gap) <= NOSE or absf(d - c.d) > 1.0 else -signf(c.d)
			if c.d * beside > RaceTrack.HALF_WIDTH - EDGE - PASS and gap > NOSE:
				beside = -beside
			out = c.d + (beside if beside != 0.0 else 1.0) * PASS
	return out


func _pace(car: Car, p: DifficultyPreset, input: Vector3, s: float, along: float) -> Vector3:
	var out := input
	var v := car.speed
	if p.top_speed > 0.0:
		out.y = minf(out.y, clampf((p.top_speed / 3.6 - v) * 0.35 + 0.1, 0.0, 1.0))
	if p.braking_help <= 0.0:
		return out
	if _speeds.size() != race.line.n or _grip != p.corner_grip:
		_grip = p.corner_grip
		_speeds = race.native.line_speeds(_grip, _grip)
	if _speeds.is_empty():
		return out
	var fast := _speeds[race.line.index_at(s + 2.0 + maxf(v, 0.0) * 0.25)]
	var limit := minf(fast * _share_of_line(car, fast), _follow)
	if along < 0.5:
		limit = minf(limit, 7.0)
	out.y = minf(out.y, lerpf(1.0, clampf((limit - v) * 0.35 + 0.2, 0.0, 1.0), p.braking_help))
	# Braking at a standstill would select reverse.
	if v > 3.0:
		var slow := clampf((v - limit - 0.7) * 0.25, 0.0, 1.0) * p.braking_help
		out.z = maxf(out.z, slow)
		if slow > 0.05:
			out.y = 0.0
	return out


## What this car can do. The line's limits are player 1's car's, and another player may
## have picked a different one.
func _limits_of(car: Car) -> CarLimits:
	if car.tuning.car_id == race.built_car:
		return race.line.limits
	if _own == null or _own_tuning != car.tuning or _own_wet != race.track.wet:
		_own_tuning = car.tuning
		_own_wet = race.track.wet
		_own = CarLimits.new(RaceDirector.planning_tuning(car.tuning, _own_wet))
	return _own


## How much of the line's speed this car can hold, at most all of it.
func _share_of_line(car: Car, v: float) -> float:
	var own := _limits_of(car)
	var line := race.line.limits
	if own == line:
		return 1.0
	return sqrt(minf(1.0, minf(own.lateral(v) / line.lateral(v), own.braking(v) / line.braking(v))))
