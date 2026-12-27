class_name GhostLap
extends RefCounted
## A lap to replay: the car's pose every few physics ticks, from one crossing of the start
## line to the next. The rows are laid out as in sim/core/src/ghost_lap.rs, which records
## the AI's laps.

const STRIDE: int = NativeGhostLap.STRIDE
const EVERY: int = NativeGhostLap.EVERY
const TICKS := 120.0
const STEP := EVERY / TICKS

var rows: PackedFloat32Array
var time: float
var title: String
## An AI lap's level, or 0 for the player's own.
var level := 0
## When the lap passed each track point.
var _passed := PackedFloat32Array()


func _init(p_rows: PackedFloat32Array, p_time: float, p_title: String, p_level := 0) -> void:
	rows = p_rows
	time = p_time
	title = p_title
	level = p_level


## Works out when the lap passed each of the track's `n` points. False if it skipped part
## of the track.
func measure(n: int) -> bool:
	var count := rows.size() / STRIDE
	if count < 3:
		return false
	_passed.resize(n)
	_passed.fill(0.0)
	var at := _point(0, count, n)
	var since := 0.0
	if at > n * 0.1:
		return false
	for j in range(1, count):
		var to := _point(j, count, n)
		if to <= at:
			continue
		if to - at > n * 0.1:
			return false
		var t := minf(j * STEP, time)
		for k in range(maxi(at + 1, 0), mini(to, n - 1) + 1):
			_passed[k] = lerpf(since, t, float(k - at) / (to - at))
		at = to
		since = t
	for k in range(at + 1, n):
		_passed[k] = time
	return at > n * 0.9


## The track point of a row, counting on over the start line at either end of the lap.
func _point(j: int, count: int, n: int) -> int:
	var i := int(rows[j * STRIDE + 12])
	if j * 2 < count and i > n * 0.75:
		return i - n
	if j * 2 > count and i < n * 0.25:
		return i + n
	return i


## How long the lap took to reach a track point.
func passed(point: int) -> float:
	return _passed[point] if point >= 0 and point < _passed.size() else NAN


## The row before `t`, and how far on towards the next one it is.
func _find(t: float) -> Vector2:
	var last := rows.size() / STRIDE - 1
	var i := clampi(floori(t / STEP), 0, last - 1)
	var from := i * STEP
	var span := (time if i == last - 1 else from + STEP) - from
	return Vector2(i, (t - from) / maxf(span, 0.001))


## Where the car was `t` seconds into the lap. After the finish it rolls straight on.
func pose(t: float) -> Transform3D:
	var f := _find(maxf(t, 0.0))
	var a := int(f.x) * STRIDE
	var b := a + STRIDE
	var qa := Quaternion(rows[a + 3], rows[a + 4], rows[a + 5], rows[a + 6]).normalized()
	var qb := Quaternion(rows[b + 3], rows[b + 4], rows[b + 5], rows[b + 6]).normalized()
	var from := Vector3(rows[a], rows[a + 1], rows[a + 2])
	return Transform3D(Basis(qa.slerp(qb, minf(f.y, 1.0))), from.lerp(Vector3(rows[b], rows[b + 1], rows[b + 2]), f.y))


## Steering angle and each wheel's compression at `t`.
func stance(t: float) -> PackedFloat32Array:
	var f := _find(clampf(t, 0.0, time))
	var a := int(f.x) * STRIDE + 7
	var out := PackedFloat32Array()
	for k in 5:
		out.append(lerpf(rows[a + k], rows[a + STRIDE + k], f.y))
	return out


func speed(t: float) -> float:
	var at := clampf(t, 0.0, time - STEP)
	return pose(at).origin.distance_to(pose(at + STEP).origin) / STEP
