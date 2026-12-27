class_name RefillPad
extends Node3D
## The blue pad where a Roadster refills its COPVs: stop on it for five seconds. The rule
## and its clock live in the simulated car (Car::refill), so rewind restores them.
##
## With a pit lane the pad covers two pit boxes near the middle of the garages. A drawn
## track without one gets a lay-by on the verge after the start straight (see lay_by).

const SECONDS := 5.0
const HALF_LENGTH := 6.0
## Laterals from the centre line: the working lane in front of the garages, which starts
## 6.5 m into the pit lane and ends at the doors.
const BOX_FROM := 6.5
const BOX_WIDTH := 6.0
const LAY_BY_WIDTH := 5.0
const LAY_BY_FROM := RaceTrack.HALF_WIDTH + 0.5
const LAY_BY_CURVATURE := 1.0 / 100.0
## Another stretch of road closer than this pulls the barrier in over a lay-by, or closer
## than the second where that road has a run-off area.
const LAY_BY_CLEAR := 26.0
const LAY_BY_CLEAR_RUN_OFF := 46.0
const LIFT := 0.02
const GLOW_HEIGHT := 6.0
## How far the floor's glow spreads past the pad.
const HALO := 0.8
const SIGN_HEIGHT := 3.0
const SIGN_FROM := 14.0
const BOUNCE := 0.22
const BOUNCE_SECONDS := 0.95
## A car counts as on the pad with its middle this far inside the edges (across, along).
const MARGIN := Vector2(0.9, 1.8)
const MIX_RATE := 22050

var drive: DriveScene
## Pad centre on the ground, -Z along the track.
var place := Transform3D()
var half := Vector2(BOX_WIDTH * 0.5, HALF_LENGTH)

var _paint: ShaderMaterial
var _sign: Node3D
var _time := 0.0
var _hiss: AudioStreamPlayer
var _chime: AudioStreamPlayer
var _last := {}


## Where a track without a pit lane has room for a pad: [point index, side, inner lateral,
## width]. Called before the grass is planted, which leaves the spot bare. The barrier
## stands 2.5 m from the road along the start straight and 14 m from its centre line
## elsewhere, so this takes the first clear verge after that straight, away from bridges
## and tunnels (see _by_crossing). If there is none, the pad straddles the edge of the road
## past the line.
static func lay_by(t: RaceTrack) -> Array:
	var n := t.points.size()
	var zones := t.native.zones()
	var straight := 0
	while straight < n and absf(t.curvature[straight]) < TrackFurniture.STRAIGHT_CURVATURE and zones[straight * 2] == 0:
		straight += 1
	var reach := ceili(HALF_LENGTH / RaceTrack.SAMPLE_SPACING) + 2
	var by_crossing := _by_crossing(t)
	# On a track that is all corners, settle for the ground behind a kerb.
	for kerbs: bool in [false, true]:
		var inner := LAY_BY_FROM + (RaceTrack.CURB_WIDTH if kerbs else 0.0)
		for i in range(straight + reach, n - straight, 4):
			if by_crossing[i] == 1:
				continue
			for side: int in [1, -1]:
				if _verge_open(t, zones, i, side, reach, kerbs) and _verge_clear(t, zones, i, side):
					return [i, side, inner, LAY_BY_WIDTH]
	var at := mini(10, n - 1)
	for i in range(at, n - reach):
		if by_crossing[i] == 0:
			at = i
			break
	return [at, 1, RaceTrack.HALF_WIDTH - 2.1, 4.4]


## 1 for every track point near a bridge, tunnel or flyover, on either road. The guard rail
## runs right beside the road there: parapets and their links, the walls of a cutting, and
## the rails that TrackStructures.flyover_blend draws in under and before a flyover.
static func _by_crossing(t: RaceTrack) -> PackedByteArray:
	var n := t.points.size()
	var out := PackedByteArray()
	out.resize(n)
	for c in range(0, t.crossings.size(), 5):
		var deck := int(t.crossings[c + 3]) + TrackStructures.DECK_OVERLAP + TrackStructures.LINK_POINTS
		var flyover := int(t.crossings[c + 2]) == TrackStructures.FLYOVER
		var over := deck + (TrackStructures.FLYOVER_TAPER if flyover else 0) + TrackFurniture.SMOOTH
		var under := over if flyover else maxi(over, TrackStructures.TRACE_REACH + TrackFurniture.SMOOTH)
		for road: Array in [[int(t.crossings[c]), over], [int(t.crossings[c + 1]), under]]:
			for k in range(-road[1], road[1] + 1):
				out[posmod(road[0] + k, n)] = 1
	return out


## No run-off, kerb (unless allowed), bridge or tight bend along the pad.
static func _verge_open(t: RaceTrack, zones: PackedByteArray, i: int, side: int, reach: int, kerbs: bool) -> bool:
	for k in range(-reach, reach + 1):
		var j := posmod(i + k, t.points.size())
		if zones[j * 2] != 0 and int(zones[j * 2 + 1]) - 1 == side or t.on_deck(j):
			return false
		if not kerbs and (t.curbed[j] == 1 or absf(t.curvature[j]) > LAY_BY_CURVATURE):
			return false
	return true


static func _verge_clear(t: RaceTrack, zones: PackedByteArray, i: int, side: int) -> bool:
	var n := t.points.size()
	for k: int in [-14, 0, 14]:
		var a := posmod(i + k, n)
		var q := t.points[a] + t.tangents[a].cross(Vector3.UP).normalized() * side * TrackFurniture.BASE_DIST
		for j in n:
			var gap := absi(j - a)
			var room := LAY_BY_CLEAR if zones[j * 2] == 0 else LAY_BY_CLEAR_RUN_OFF
			if mini(gap, n - gap) > 40 and Vector2(q.x - t.points[j].x, q.z - t.points[j].z).length_squared() < room * room:
				return false
	return true


## Whether a lay-by covers the ground at this point of the track (see VergeGrass).
static func covers(spot: Array, i: int, side: int, lateral: float, n: int) -> bool:
	if spot.is_empty() or side != spot[1]:
		return false
	var gap := absi(i - int(spot[0]))
	return mini(gap, n - gap) * RaceTrack.SAMPLE_SPACING < HALF_LENGTH + 2.5 \
		and lateral > spot[2] - 0.3 and lateral < spot[2] + spot[3] + 0.3


func setup(d: DriveScene) -> void:
	drive = d
	name = "RefillPad"
	var t := drive.track
	var surfaces := t.surfaces
	var s := 0.0
	var lateral := 0.0
	var pit := surfaces.pad
	if pit.size() >= 10:
		s = (pit[2] + pit[3]) * 0.5
		var g := t.furniture.garages if t.furniture != null else null
		if g != null and g.count > 1:
			# Line up with the edge between two garages, so the pad fills whole pit boxes.
			var edge := g.building * Vector3(roundf(g.count * 0.5) * g.pitch, 0.0, 0.0)
			var k := t.nearest(edge, -1)
			s = surfaces.s_at[k] + (edge - t.points[k]).dot(t.tangents[k])
		lateral = pit[0] * (pit[6] + BOX_FROM + half.x)
	else:
		var spot := t.lay_by
		s = surfaces.s_at[spot[0]]
		half.x = spot[3] * 0.5
		lateral = spot[1] * (spot[2] + half.x)
	var fr := surfaces.frame_at_fi(surfaces.fi_at_s(s))
	var origin: Vector3 = fr[0] + (fr[1] as Vector3) * lateral
	origin.y = t.surface_height(origin.x, origin.z)
	place = Transform3D(Basis.looking_at(fr[2], Vector3.UP), origin)
	_build(surfaces, s, lateral)


## Whether a car stands on the pad, near enough to its middle to be mostly on it.
func holds(car: Car) -> bool:
	var p := place.affine_inverse() * car.global_position
	return absf(p.x) < half.x - MARGIN.x and absf(p.z) < half.y - MARGIN.y and absf(p.y) < 2.5


func serves(car: Car) -> bool:
	return is_instance_valid(car) and car.visible and car.definition != null and car.definition.id == "roadster"


## The people driving at this computer. More than one can refill at a time.
func _players() -> Array[LocalPlayer]:
	if drive.menu.active or (drive.race.in_race() and drive.race.player_car != drive.car):
		return []
	return drive.players.playing()


func _physics_process(delta: float) -> void:
	var filling := false
	var progress := 0.0
	for p in _players():
		var car := p.car
		if not serves(car):
			continue
		car._core.refill(delta, holds(car))
		var time: float = car._core.refill_time(-1)
		var was: float = _last.get(car, 0.0)
		_last[car] = time
		filling = filling or (time > 0.0 and time < SECONDS)
		progress = maxf(progress, time / SECONDS)
		var full := time >= SECONDS and was < SECONDS
		# A tap on that player's phone as the hose connects and when the tanks are full.
		if full or (time > 0.0 and was == 0.0):
			p.feedback.bump_count += 1
		if full:
			_play(_chime)
	if filling and not _hiss.playing:
		_play(_hiss)
	elif not filling and _hiss.playing:
		_hiss.stop()
	_hiss.pitch_scale = 1.0 + 0.6 * progress
	_paint.set_shader_parameter("progress", progress)


func _process(delta: float) -> void:
	var shown := drive.players.playing().any(func(p: LocalPlayer) -> bool: return serves(p.car))
	if visible != shown:
		visible = shown
	if shown:
		_time = fposmod(_time + delta, BOUNCE_SECONDS)
		_bounce(_time)


func _play(player: AudioStreamPlayer) -> void:
	if player.stream == null:
		_hiss.stream = _hiss_sound()
		_chime.stream = _chime_sound()
	# CarAudio makes the buses, so the volume settings apply here too.
	player.bus = "Car" if AudioServer.get_bus_index("Car") >= 0 else "Master"
	player.play()


func _build(surfaces: TrackSurfaces, s: float, lateral: float) -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	const ROWS := 25
	const COLUMNS := 7
	var flat := PackedVector2Array()
	var uvs := PackedVector2Array()
	for r in ROWS:
		var along := lerpf(-half.y - HALO, half.y + HALO, float(r) / (ROWS - 1))
		var fr := surfaces.frame_at_fi(surfaces.fi_at_s(s + along))
		for c in COLUMNS:
			var across := lerpf(-half.x - HALO, half.x + HALO, float(c) / (COLUMNS - 1))
			var q: Vector3 = fr[0] + (fr[1] as Vector3) * (lateral + across)
			flat.append(Vector2(q.x, q.z))
			uvs.append(Vector2(across, along))
	var ys := drive.track.native.heights_at(flat)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	for i in flat.size():
		verts.append(Vector3(flat[i].x, ys[i] + TrackSurfaces.ROAD_LIFT + LIFT, flat[i].y))
		normals.append(Vector3.UP)
	var index := PackedInt32Array()
	for r in ROWS - 1:
		for c in COLUMNS - 1:
			var i := r * COLUMNS + c
			index.append_array([i, i + COLUMNS, i + 1, i + 1, i + COLUMNS, i + COLUMNS + 1])
	_paint = ShaderMaterial.new()
	_paint.shader = preload("res://scripts/world/refill_pad.gdshader")
	_paint.set_shader_parameter("half_size", half)
	_paint.set_shader_parameter("halo", HALO)
	# Under the cars' contact shadows (CarContactShadow).
	_paint.render_priority = -11
	_mesh("Paint", verts, normals, uvs, index, _paint)

	_build_glow(surfaces, s, lateral)

	_sign = Node3D.new()
	_sign.name = "Sign"
	add_child(_sign)
	var title := Label3D.new()
	title.text = "COPV REFILL"
	title.font = Graphite.display()
	title.font_size = 96
	title.pixel_size = 0.0085
	title.modulate = Color(0.8, 0.93, 1.0)
	title.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	title.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	title.outline_size = 24
	title.outline_modulate = Color(0.0, 0.08, 0.25, 0.9)
	title.visibility_range_begin = SIGN_FROM
	_sign.add_child(title)
	_bounce(0.0)

	_hiss = AudioStreamPlayer.new()
	_hiss.volume_db = -14.0
	add_child(_hiss)
	_chime = AudioStreamPlayer.new()
	_chime.volume_db = -8.0
	add_child(_chime)


## Light rising from a rounded outline just inside the pad's edge, high enough to see over
## the pit wall.
func _build_glow(surfaces: TrackSurfaces, s: float, lateral: float) -> void:
	const TURN := 8
	var radius := minf(2.0, half.x - 0.4)
	var core := half - Vector2.ONE * (radius + 0.25)
	var flat := PackedVector2Array()
	var facing := PackedVector3Array()
	for corner in 4:
		var middle := Vector2(core.x if corner in [0, 3] else -core.x, core.y if corner < 2 else -core.y)
		for k in TURN + 1:
			var out := Vector2.from_angle(PI * 0.5 * (corner + float(k) / TURN))
			var at := middle + out * radius
			var fr := surfaces.frame_at_fi(surfaces.fi_at_s(s + at.y))
			var q: Vector3 = fr[0] + (fr[1] as Vector3) * (lateral + at.x)
			flat.append(Vector2(q.x, q.z))
			facing.append(((fr[1] as Vector3) * out.x + (fr[2] as Vector3) * out.y).normalized())
	flat.append(flat[0])
	facing.append(facing[0])
	var ys := drive.track.native.heights_at(flat)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	for k in flat.size():
		for h: float in [0.0, GLOW_HEIGHT]:
			verts.append(Vector3(flat[k].x, ys[k] + h, flat[k].y))
			normals.append(facing[k])
			uvs.append(Vector2(k, h))
		if k > 0:
			var i := k * 2
			index.append_array([i - 2, i - 1, i, i, i - 1, i + 1])
	var glow := ShaderMaterial.new()
	glow.shader = preload("res://scripts/world/refill_glow.gdshader")
	glow.set_shader_parameter("height", GLOW_HEIGHT)
	glow.set_shader_parameter("middle", place.origin)
	_mesh("Glow", verts, normals, uvs, index, glow)


## The sign hops in place, like a light ball.
func _bounce(time: float) -> void:
	var hop := absf(sin(time * PI / BOUNCE_SECONDS))
	_sign.position = place.origin + Vector3.UP * (SIGN_HEIGHT + BOUNCE * hop)


func _mesh(title: String, verts: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array, index: PackedInt32Array, material: Material) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var mi := MeshInstance3D.new()
	mi.name = title
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


static func _wav(samples: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.data = data
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_end = samples.size()
	return wav


static func _hiss_sound() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var out := PackedFloat32Array()
	out.resize(MIX_RATE / 2)
	var low := 0.0
	for i in out.size():
		var white := rng.randf_range(-1.0, 1.0)
		low += (white - low) * 0.35
		out[i] = (white - low) * 0.5
	return _wav(out, true)


## Two rising notes.
static func _chime_sound() -> AudioStreamWAV:
	var out := PackedFloat32Array()
	out.resize(int(MIX_RATE * 0.7))
	for i in out.size():
		var t := float(i) / MIX_RATE
		var v := sin(TAU * 880.0 * t) * exp(-t * 9.0)
		if t > 0.13:
			v += sin(TAU * 1318.5 * t) * exp(-(t - 0.13) * 6.0)
		out[i] = v * 0.45 * minf(t * 300.0, 1.0)
	return _wav(out, false)
