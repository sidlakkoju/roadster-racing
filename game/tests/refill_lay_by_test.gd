extends SceneTree

## Drawn tracks without a pit lane get their refill pad on the verge: it must be clear of
## the road, the barriers and every other stretch of track.
##
##   PHONE_RACER_PORT=0 godot --headless --path game --script res://tests/refill_lay_by_test.gd

const SHAPES := [["circle", 900.0], ["star", 1600.0], ["waves", 2400.0], ["eight", 1600.0], ["flyover", 1600.0], ["bridges", 1600.0]]
## Drawings whose first clear verge is beside a flyover or a bridge, where the rails come in.
## Per harmonic: x size and phase (cosine), y size and phase (sine).
const HARMONICS := {
	"flyover": [[97.0, 0.58, -376.0, 5.65], [-194.0, 2.72, 172.0, 1.97], [103.0, 0.8, -241.0, 2.68], [6.0, 6.1, -72.0, 3.09]],
	"bridges": [[99.0, 1.86, -68.0, 2.79], [-153.0, 1.23, -65.0, 0.54], [-50.0, 6.12, 99.0, 5.72], [72.0, 6.06, -81.0, 3.91]],
}

var failed := false


func _initialize() -> void:
	_go()


func _check(ok: bool, what: String) -> void:
	print("%s %s" % ["ok  " if ok else "FAIL", what])
	failed = failed or not ok


static func stroke(shape: String) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in 200:
		var t := TAU * i / 200
		var p := Vector2(cos(t), sin(t)) * 200.0
		match shape:
			"star": p *= 1.0 + 0.3 * sin(5 * t)
			"waves": p *= 1.0 + 0.125 * sin(9 * t)
			"eight": p = Vector2(sin(t) * 300.0, sin(t) * cos(t) * 270.0)
		if HARMONICS.has(shape):
			p = Vector2.ZERO
			for k: int in 4:
				var h: Array = HARMONICS[shape][k]
				p += Vector2(h[0] * cos((k + 1) * t + h[1]), h[2] * sin((k + 1) * t + h[3]))
		out.append(Vector2(700, 450) + p)
	return out


func _go() -> void:
	await process_frame
	for shape: Array in SHAPES:
		RaceTrack.sketch_stroke = stroke(shape[0])
		RaceTrack.sketch_length = shape[1]
		var t := RaceTrack.new()
		root.add_child(t)
		var what := "%s, %d m" % [shape[0], roundi(t.length)]
		_check(t.surfaces.pad.is_empty() and t.lay_by.size() == 4, "%s: no pit lane, so a lay-by" % what)
		if t.lay_by.size() == 4:
			_spot(t, what)
		t.queue_free()
		await process_frame
	RaceTrack.sketch_stroke = PackedVector2Array()
	quit(1 if failed else 0)


func _spot(t: RaceTrack, what: String) -> void:
	var i: int = t.lay_by[0]
	var side: int = t.lay_by[1]
	var inner: float = t.lay_by[2]
	var outer: float = inner + t.lay_by[3]
	_check(inner >= RaceTrack.HALF_WIDTH, "%s: beside the road, not on it (%.1f to %.1f m, %d m after the line)" % [what, inner, outer, roundi(t.surfaces.s_at[i])])
	var barrier := INF
	var near := INF
	var steep := 0.0
	var across := t.tangents[i].cross(Vector3.UP).normalized() * side
	for k in range(-4, 5):
		var j := posmod(i + k, t.points.size())
		var d: float = t.furniture.line_d[side][j]
		if d >= 0.0:
			barrier = minf(barrier, d)
	var middle := t.points[i] + across * (inner + outer) * 0.5
	for j in t.points.size():
		var gap := absi(j - i)
		if mini(gap, t.points.size() - gap) > 40:
			near = minf(near, Vector2(middle.x - t.points[j].x, middle.z - t.points[j].z).length())
	for lat: float in [inner, outer]:
		var q := t.points[i] + across * lat
		steep = maxf(steep, absf(t.surface_height(q.x, q.z) - t.points[i].y))
	_check(barrier > outer + 0.3, "%s: the barrier is behind it (%.1f m)" % [what, barrier])
	var blocked := _blocked(t, i, across, outer)
	_check(blocked == 0, "%s: no rail or wall between the road and its far edge (%d in the way)" % [what, blocked])
	_check(near > 15.0, "%s: no other road close by (%.0f m)" % [what, near])
	_check(steep < 1.0, "%s: level with the road (%.2f m)" % [what, steep])


## Collision boxes of barriers and structures standing on the way from the road onto the pad.
func _blocked(t: RaceTrack, i: int, across: Vector3, outer: float) -> int:
	var spots: Array[Vector3] = []
	for along in range(-roundi(RefillPad.HALF_LENGTH), roundi(RefillPad.HALF_LENGTH) + 1):
		var lat := RaceTrack.HALF_WIDTH
		while lat <= outer:
			var q := t.points[i] + t.tangents[i] * along + across * lat
			spots.append(Vector3(q.x, t.surface_height(q.x, q.z) + 0.5, q.z))
			lat += 0.25
	var count := 0
	for body: Node in [t.structures.get_node("StructureWalls") if t.structures != null else null, t.furniture.get_node("Walls")]:
		if body == null:
			continue
		for cs: CollisionShape3D in body.get_children():
			var inverse := cs.transform.affine_inverse()
			var half := (cs.shape as BoxShape3D).size * 0.5
			if spots.any(func(q: Vector3) -> bool: return AABB(-half, half * 2.0).has_point(inverse * q)):
				count += 1
	return count
