class_name RaceTrack
extends Node3D

const BAKED := "res://baked_start/circuit.res"
const CONTROL_POINTS := [
	Vector2(-200, 0), Vector2(150, 0), Vector2(230, -15), Vector2(260, -70),
	Vector2(255, -130), Vector2(215, -165), Vector2(150, -170), Vector2(120, -200),
	Vector2(135, -235), Vector2(110, -270), Vector2(40, -280), Vector2(-20, -255),
	Vector2(-60, -200), Vector2(-120, -190), Vector2(-170, -230), Vector2(-215, -240),
	Vector2(-245, -210), Vector2(-235, -170), Vector2(-200, -150), Vector2(-180, -110),
	Vector2(-230, -60), Vector2(-258, -24), Vector2(-250, -2),
]
const SAMPLE_SPACING := 2.0
const HALF_WIDTH := 6.5
const NEAR_TRACK := HALF_WIDTH + 20.0
const LAYER_TOLERANCE := 3.0
const CURB_WIDTH := 1.4
const VERGE_WIDTH := 45.0
## ElevationParams::margin: how far the landscape reaches past `bounds`.
const TERRAIN_MARGIN := 250.0
const CURB_CURVATURE := 1.0 / 90.0
const ROAD_GRIP := 1.0
const CURB_GRIP := 0.92
const GRASS_GRIP := 0.62
const START_SHIFT := 150.0
const CURB_EXTEND := 6
const ELEVATION_SEED := 7
const TERRAIN_STRIDE := 2
const ROAD_STRIP := 1.0
const SHADOW_CELL := 4.0
const SHADOW_SINK := 0.35
const TERRAIN_TILE := 128.0

@export var origin_offset := Vector3(0, 0, 520)

## A hand-drawn stroke to build instead of the built-in circuit (set by the sketch screen
## before the scene loads). `SKETCH_TRACK=/path/stroke.json` does the same for tests:
## a JSON array of [x, y] points in any units.
static var sketch_stroke := PackedVector2Array()
static var sketch_length := 2400.0
## Where a drawn track goes: its control points start at z = 0, and this keeps it clear
## of the proving ground at the origin, like the built-in circuit.
const SKETCH_OFFSET := Vector3(0, 0, 240)

## The catalogue id to build ("circuit" or a saved track's "user:<id>"), set by the
## drive scene before this node is ready. Left empty, the sketch statics and the
## SKETCH_TRACK variable above still pick a drawing (tests).
var track_id := ""
## What was actually built: track_id, or "sketch" for a drawing from the statics or
## SKETCH_TRACK, or "circuit".
var built_id := "circuit"

var points := PackedVector3Array()
var tangents := PackedVector3Array()
var curvature := PackedFloat32Array()
var curbed := PackedByteArray()
var length := 0.0
var bounds := Rect2()
var bank := PackedFloat64Array()
var elevated := true
## Shared by the player, opponents and ghosts even without any rendered rain effects.
var wet := false
var native: NativeTrack
var control_points := PackedVector2Array()
var custom := false
## Five numbers per crossing (see NativeTrack.crossings) and the per-point deck mask.
var crossings := PackedFloat64Array()
var deck := PackedByteArray()
var structures: TrackStructures
var surfaces: TrackSurfaces
var furniture: TrackFurniture
## Where the refill pad goes on a track without a pit lane (see RefillPad.lay_by).
var lay_by: Array = []
## The natural edge of the world, or null for a bare track (tests and benches).
var frontier: Frontier
## On in drive.tscn.
@export var with_frontier := false


## Progress of prepare(), from 0 to 1, and what it is doing, for the menu's build card.
var build_progress := 0.0
var build_stage := ""
## Set once prepare() has run, so _ready only does the part that must be on the main thread.
var prepared := false
## The first web menu can draw before the physics server builds the terrain
## mesh. DriveScene then finishes it during warm-up, before any car drives.
var defer_terrain_collision := false
## Building for a drawing that isn't saved yet (see DriveScene.build_ahead).
var ahead := false
## Set when nothing wants this track any more, so a build on a worker stops early.
var abandoned := false
## Set once finish() has run. Paced builds run it before the node enters the tree
## (see DriveScene._paced_build), so _ready skips it.
var finished := false
## Keep the packed scenes in ResourceLoader's cache until finish() takes their meshes.
var _models: Array[Resource] = []
## Whether to load those scenes ahead. Headless runs don't draw them; a test sets this.
static var load_ahead := DisplayServer.get_name() != "headless"
var _missing := PackedStringArray()
var _loading: LoadJob
## The worker cooking the terrain's collision (see prepare_terrain_space), empty when none.
var _cook := {}


func _ready() -> void:
	if not prepared:
		prepare()
	if not finished:
		finish()


## Exports include this generator's exact output for the stock circuit.
## Return zero for a missing or stale resource so the normal build can take over.
func restore_circuit(cps: PackedVector2Array) -> int:
	if not ResourceLoader.exists(BAKED):
		return 0
	var data: Resource = load(BAKED)
	if data == null or data.get_meta("points") != cps or data.get_meta("offset") != origin_offset or data.get_meta("seed") != ELEVATION_SEED:
		return 0
	var count := native.build(cps, origin_offset)
	if not native.restore_elevation(data.get_meta("elevation")):
		return 0
	return count


## The heavy part of building the track: the native build (elevation, terrain, crossings),
## the terrain and road meshes and their collision. It touches nothing outside this node,
## so DriveScene.rebuild_for_track runs it on a worker thread before the node enters the
## tree. On the web and iPhone it runs in slices on the main thread.
func prepare(pacer: BuildPacer = null) -> void:
	_stage(0.02, "Shaping the circuit")
	native = NativeTrack.new()
	control_points = _resolve_control_points()
	_sample()
	var cps := control_points
	_stage(0.05, "Building terrain and elevation")
	if pacer != null:
		await pacer.frame()
	# The editor runs the export bake itself and must always regenerate the samples.
	var count := restore_circuit(cps) if elevated and not custom and OS.has_feature("template") else 0
	if count == 0 and pacer != null and elevated:
		# The same track as build_elevated, a slice a frame.
		native.elevate_begin(cps, origin_offset, ELEVATION_SEED)
		while not native.elevate_step(pacer.slice_ms()):
			_stage(0.05 + 0.5 * native.elevate_progress(), "Building terrain and elevation")
			await pacer.frame()
		count = native.elevate_finish()
	elif count == 0:
		count = native.build_elevated(cps, origin_offset, ELEVATION_SEED) if elevated else native.build(cps, origin_offset)
	if abandoned:
		return
	if not native.set_paved(Playground.paved()):
		push_error("the playground's tarmac could not be set")
	if elevated:
		crossings = native.crossings()
	# Parallel scene loads can exhaust the workers Metal needs to compile
	# shaders. On iPhone, finish() loads each model as it places the scenery.
	if custom and not is_inside_tree() and pacer == null and not OS.has_feature("ios_metal") and load_ahead:
		_missing = _missing_models()
	_start_models()
	_stage(0.55, "Laying the road")
	if pacer != null:
		await pacer.frame()
	if count != points.size():
		push_error("native track sampling differs from RaceTrack")
	bank.resize(points.size())
	bank.fill(0.0)
	surfaces = TrackSurfaces.new()
	surfaces.name = "Surfaces"
	surfaces.track = self
	add_child(surfaces)
	if elevated:
		var heights := native.heights()
		bank = native.bank()
		for i in points.size():
			points[i].y = heights[i]
		deck = native.deck_mask() if crossings.size() > 0 else PackedByteArray()
	if native.paddock().is_empty():
		lay_by = RefillPad.lay_by(self)
	if elevated:
		await _build_terrain(pacer)
	_start_models()
	if not abandoned:
		await surfaces.build(pacer)
	_start_models()
	if with_frontier and elevated and not abandoned:
		_stage(0.75, "Raising mountains and filling the sea")
		if pacer != null:
			await pacer.frame()
		frontier = Frontier.new()
		add_child(frontier)
		await frontier.build(bounds.grow(TERRAIN_MARGIN), pacer)
	if _loading != null:
		_loading.finish()
		_loading = null
	else:
		_load_models()
	prepared = true
	_stage(0.8, "Placing barriers and buildings")


## Loads the missing models beside the track build. A launch loads its cars at first, so
## this asks again after each step, and prepare() loads them itself if there was never room.
func _start_models() -> void:
	if _loading == null and not _missing.is_empty() and LoadJob.has_room():
		_loading = LoadJob.new(_load_models, "Load track models")


func _load_models() -> void:
	for path in _missing:
		_models.append(load(path))


## In a worker build, overlap loading the large venue and crossing models
## with the road meshes. The usual catalogue still decides what gets placed.
func _missing_models() -> PackedStringArray:
	var names := []
	if OS.get_environment("FURNITURE") != "0" and OS.get_environment("FURNITURE_HD") != "0":
		var pad := native.paddock()
		if pad.size() > 21:
			var venue: Dictionary = FurnitureCatalog.VENUES[TrackFurniture.SIZE_NAMES[int(pad[21])]]
			for key in ["pit_building", "pit_wall", "paddock", "grandstand"]:
				names.append(venue[key])
		else:
			names.append("grandstand_small")
		# A long straight can substitute the covered stand at any venue.
		names.append("grandstand_large")
	for k in range(0, crossings.size(), 5):
		var variant := TrackStructures.variant_for(layout_hash(), k, int(crossings[k + 2]))
		if int(crossings[k + 2]) == TrackStructures.FLYOVER:
			names.append("flyover_pier")
			names.append("flyover_footing")
		var spec: Dictionary = TrackStructures.VARIANTS[variant]
		for key in ["portal", "lining", "parapet", "deck"]:
			if spec.has(key):
				names.append(spec[key])
	return FurnitureCatalog.missing_models(names)


## Structures and furniture. They make many rendering calls, each of which would wait a
## frame on a worker thread. Track changes pace these calls before tree entry.
func finish(pacer: BuildPacer = null) -> void:
	if crossings.size() > 0:
		_stage(0.82, "Building bridges and tunnels")
		structures = TrackStructures.new()
		structures.name = "Structures"
		structures.track = self
		add_child(structures)
		await structures.build(pacer)
	if OS.get_environment("FURNITURE") != "0":
		_stage(0.9, "Placing barriers and buildings")
		furniture = TrackFurniture.new()
		furniture.name = "Furniture"
		furniture.track = self
		add_child(furniture)
		await furniture.build(pacer)
		if furniture.hd and ResourceLoader.exists(Woodland.ATLAS):
			await Woodland.build(furniture, pacer)
		if furniture.garages != null:
			surfaces.set_pit_boxes(furniture.garages)
	if structures != null:
		structures.link_barriers(furniture)
	if pacer != null and furniture != null and not Graphics.web() and not Graphics.mobile():
		await furniture.prepare_entry(pacer)
	# Without a pacer, tree entry waits for the rest of the cook.
	while pacer != null and not _cook.get("done", true):
		await pacer.frame()
	_models.clear()
	finished = true
	_stage(1.0, "Done")


## Waits for the web's packs that hold `paths` (models furniture and structures are about
## to place), saying so in the build's stage. Returns at once when they're in.
func fetch(paths: PackedStringArray) -> void:
	if WebContent.has_all(paths):
		return
	var was := build_stage
	build_stage = "Downloading track parts"
	# Without them for long, the track is built without those parts.
	if not await WebContent.need(paths, WebContent.PATIENCE):
		push_warning("RaceTrack: building without parts that didn't download")
	build_stage = was


func _stage(p: float, what: String) -> void:
	build_progress = p
	build_stage = what


func _resolve_control_points() -> PackedVector2Array:
	if UserTracks.is_user_id(track_id):
		var rec := UserTracks.find(track_id)
		var cps := UserTracks.control_points(rec) if not rec.is_empty() else PackedVector2Array()
		if cps.size() >= 8:
			custom = true
			built_id = track_id
			origin_offset = SKETCH_OFFSET
			return cps
		push_warning("saved track %s could not be rebuilt; using the built-in circuit" % track_id)
		return _builtin_points()
	if track_id != "":
		return _builtin_points()
	var stroke := sketch_stroke.duplicate()
	var length := sketch_length
	var path := OS.get_environment("SKETCH_TRACK")
	if stroke.is_empty() and path != "" and FileAccess.file_exists(path):
		if OS.get_environment("SKETCH_LENGTH") != "":
			length = OS.get_environment("SKETCH_LENGTH").to_float()
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Array:
			for p in data:
				stroke.append(Vector2(float(p[0]), float(p[1])))
	if stroke.size() >= 8:
		var cps: PackedVector2Array = native.clean_sketch(stroke, length)
		if cps.size() >= 8:
			custom = true
			built_id = "sketch"
			origin_offset = SKETCH_OFFSET
			return cps
		push_warning("sketch could not be cleaned; using the built-in circuit")
	return _builtin_points()


func _builtin_points() -> PackedVector2Array:
	built_id = "circuit"
	var out := PackedVector2Array()
	for c: Vector2 in CONTROL_POINTS:
		out.append(c)
	return out


## Identifies the layout for caches (racing line, AI tunes). The built-in circuit keeps
## the hash its shipped caches were saved with.
func layout_hash() -> int:
	return hash_of(control_points) if custom else CONTROL_POINTS.hash()


static func hash_of(cps: PackedVector2Array) -> int:
	return Array(cps).hash()


func on_deck(i: int) -> bool:
	return not deck.is_empty() and deck[i] == 1


func surface_height(x: float, z: float) -> float:
	return native.height_at(x, z) if native != null else 0.0


func start_transform() -> Transform3D:
	var i := points.size() - 15
	var p := points[i]
	var basis := Basis.looking_at(tangents[i], Vector3.UP)
	return Transform3D(basis, p + Vector3(0, 0.7, 0))


## Free drive normally rights the car in place. At a crossing the terrain
## follows the lower road, so sample from the road level the car was on.
func reset_transform(p: Vector3, basis: Basis, hint: int) -> Transform3D:
	if structures != null:
		var i := _reset_index(p, hint)
		var offset := lateral_offset(p, i)
		var side := 1 if offset > 0.0 else -1
		var confined: bool = structures.keep_clear[side][i] == 1 or structures.flyover_blend[i] == 1.0
		if confined and absf(offset) < NEAR_TRACK:
			# A shoulder here can be a parapet or a gap beside a tunnel wall.
			if absf(offset) > HALF_WIDTH:
				p = points[i]
				basis = Basis.looking_at(tangents[i], Vector3.UP)
			p.y = points[i].y
			p.y = native.layered_heights_at(PackedVector3Array([p]))[0]
			return Transform3D(basis, p + Vector3.UP * 0.7)
	p.y = surface_height(p.x, p.z)
	return Transform3D(basis, p + Vector3.UP * 0.7)


## With missing or stale progress, the upper centreline can be nearer than
## the tunnel centreline to a car against the wall. Prefer a nearby road at
## the car's height. Keep the usual progress estimate if the car is airborne.
func _reset_index(p: Vector3, hint: int) -> int:
	var i := nearest(p, hint)
	if absf(points[i].y - p.y) <= LAYER_TOLERANCE:
		return i
	var best := NEAR_TRACK * NEAR_TRACK
	for j in points.size():
		if absf(points[j].y - p.y) > LAYER_TOLERANCE:
			continue
		var d := _flat_dist2(points[j], p)
		if d < best:
			best = d
			i = j
	return i


func nearest(p: Vector3, hint: int) -> int:
	if crossings.size() > 0:
		return _nearest_layered(p, hint)
	var n := points.size()
	var best := hint if hint >= 0 and hint < n else 0
	var best_d := _flat_dist2(points[best], p)
	if hint < 0 or best_d > 900.0:
		for i in range(0, n, 4):
			var d := _flat_dist2(points[i], p)
			if d < best_d:
				best_d = d
				best = i
	var improved := true
	while improved:
		improved = false
		for step in [-1, 1]:
			var j := wrapi(best + step, 0, n)
			var d := _flat_dist2(points[j], p)
			if d < best_d:
				best_d = d
				best = j
				improved = true
	return best


## Matches Track::nearest in sim/core: a stretch of road far above or below
## does not count as near, so a car on a bridge never snaps to the road under it.
func _nearest_layered(p: Vector3, hint: int) -> int:
	var n := points.size()
	var best := hint if hint >= 0 and hint < n else 0
	var best_d := _layer_dist2(points[best], p)
	if hint < 0 or best_d > 900.0:
		for i in range(0, n, 2):
			var d := _layer_dist2(points[i], p)
			if d < best_d:
				best_d = d
				best = i
	var moved := true
	while moved:
		moved = false
		for step in [-1, 1]:
			var j := wrapi(best + step, 0, n)
			var d := _layer_dist2(points[j], p)
			if d < best_d:
				best_d = d
				best = j
				moved = true
	return best


static func _layer_dist2(a: Vector3, b: Vector3) -> float:
	var dy := maxf(absf(a.y - b.y) - LAYER_TOLERANCE, 0.0)
	return _flat_dist2(a, b) + 16.0 * dy * dy


func lateral_offset(p: Vector3, index: int) -> float:
	var side := tangents[index].cross(Vector3.UP).normalized()
	return (p - points[index]).dot(side)


## SAND is only beyond the circuit, where a car's own tyres report it (see ground.rs).
enum Surface { ROAD, CURB, GRASS, GRAVEL, SAND }


func surface_kind(p: Vector3, index: int) -> Surface:
	return native.surface_kind_point(p, index) as Surface


static func _flat_dist2(a: Vector3, b: Vector3) -> float:
	return (a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z)


func _sample() -> void:
	var cps: Array[Vector3] = []
	for c: Vector2 in control_points:
		cps.append(Vector3(c.x, 0, c.y) + origin_offset)
	var dense := PackedVector3Array()
	var n := cps.size()
	for i in n:
		var p0 := cps[wrapi(i - 1, 0, n)]
		var p1 := cps[i]
		var p2 := cps[wrapi(i + 1, 0, n)]
		var p3 := cps[wrapi(i + 2, 0, n)]
		var steps := maxi(8, int(p1.distance_to(p2) / 0.5))
		for s in steps:
			dense.append(_catmull_rom(p0, p1, p2, p3, float(s) / steps))
	points.clear()
	points.append(dense[0])
	var acc := 0.0
	for i in range(1, dense.size()):
		acc += dense[i].distance_to(dense[i - 1])
		if acc >= SAMPLE_SPACING:
			points.append(dense[i])
			acc = 0.0
	var shift := 0
	var run := 0.0
	while run < START_SHIFT and shift < points.size() - 1:
		run += points[shift].distance_to(points[shift + 1])
		shift += 1
	var rotated := points.slice(shift)
	rotated.append_array(points.slice(0, shift))
	points = rotated
	var count := points.size()
	tangents.resize(count)
	curvature.resize(count)
	length = 0.0
	for i in count:
		var prev := points[wrapi(i - 1, 0, count)]
		var next := points[wrapi(i + 1, 0, count)]
		tangents[i] = (next - prev).normalized()
		length += points[i].distance_to(next)
	bounds = Rect2(Vector2(points[0].x, points[0].z), Vector2.ZERO)
	for p in points:
		bounds = bounds.expand(Vector2(p.x, p.z))
	bounds = bounds.grow(VERGE_WIDTH)
	for i in count:
		var a := tangents[wrapi(i - 2, 0, count)]
		var b := tangents[wrapi(i + 2, 0, count)]
		curvature[i] = a.signed_angle_to(b, Vector3.UP) / (SAMPLE_SPACING * 4.0)
	curbed.resize(count)
	for i in count:
		var near := 0
		for k in range(-CURB_EXTEND, CURB_EXTEND + 1):
			if absf(curvature[wrapi(i + k, 0, count)]) > CURB_CURVATURE:
				near = 1
				break
		curbed[i] = near


static func _catmull_rom(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


func _build_terrain(pacer: BuildPacer = null) -> void:
	var data := native.terrain_mesh(TERRAIN_STRIDE)
	if data.size() < 4:
		return
	if pacer != null and pacer.due():
		await pacer.frame()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data[0]
	arrays[Mesh.ARRAY_NORMAL] = data[1]
	arrays[Mesh.ARRAY_TEX_UV] = data[2]
	arrays[Mesh.ARRAY_INDEX] = data[3]
	var terrain: Node3D = await MeshTiles.build("Terrain", arrays, surfaces.terrain_material, TERRAIN_TILE, pacer)
	terrain.position = Vector3(0, -0.02, 0)
	add_child(terrain)
	if pacer != null and pacer.due():
		await pacer.frame()
	_build_shadow_caster()
	if pacer != null and pacer.due():
		await pacer.frame()
	if not defer_terrain_collision:
		build_terrain_collision()


func build_terrain_collision() -> void:
	defer_terrain_collision = false
	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	body.collision_layer = Car.GROUND_LAYER
	body.collision_mask = 0
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(native.collision_faces())
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	add_child(body)


## Cook the detached terrain on a worker while the main thread places the scenery, so
## tree entry has it ready. finish() waits for it.
func prepare_terrain_space() -> void:
	var body := get_node_or_null("TerrainBody") as StaticBody3D
	if body != null:
		var shapes: Array[Shape3D] = [(body.get_child(0) as CollisionShape3D).shape]
		if frontier != null:
			shapes.append_array(frontier.shapes())
		_cook = cook_shapes(shapes)


## Waits for the cook, for a scene that is leaving for good.
func end_cook() -> void:
	if not _cook.is_empty():
		_end_cook(_cook)


## Jolt builds a mesh shape on the first thread that uses it. A query in an empty space
## of its own makes that a worker. Static, so the cook can outlive a dropped track.
## Wait for done before attaching any of the shapes to the live world.
static func cook_shapes(shapes: Array[Shape3D]) -> Dictionary:
	var space := PhysicsServer3D.space_create()
	var state := PhysicsServer3D.space_get_direct_state(space)
	var query := PhysicsShapeQueryParameters3D.new()
	var cook := {"space": space, "done": false}
	cook.task = WorkerThreadPool.add_task(func() -> void:
		for shape in shapes:
			query.shape = shape
			state.intersect_shape(query, 1)
		_end_cook.call_deferred(cook)
	, false, "Cook mesh collision")
	return cook


## The same on this thread, for the pieces of a paced build.
static func cook_now(shape: Shape3D) -> void:
	var space := PhysicsServer3D.space_create()
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	PhysicsServer3D.space_get_direct_state(space).intersect_shape(query, 1)
	PhysicsServer3D.free_rid(space)


static func _end_cook(cook: Dictionary) -> void:
	if cook.done:
		return
	cook.done = true
	WorkerThreadPool.wait_for_task_completion(cook.task)
	PhysicsServer3D.free_rid(cook.space)


func _build_shadow_caster() -> void:
	var cell := SHADOW_CELL
	var nx := int(ceil(bounds.size.x / cell)) + 1
	var nz := int(ceil(bounds.size.y / cell)) + 1
	var flat := PackedVector2Array()
	flat.resize(nx * nz)
	for j in nz:
		for i in nx:
			flat[j * nx + i] = bounds.position + Vector2(i * cell, j * cell)
	var ys := native.heights_at(flat)
	var verts := PackedVector3Array()
	verts.resize(nx * nz)
	for k in nx * nz:
		verts[k] = Vector3(flat[k].x, ys[k] - SHADOW_SINK, flat[k].y)
	var idx := PackedInt32Array()
	for j in nz - 1:
		for i in nx - 1:
			var a := j * nx + i
			idx.append_array([a, a + nx, a + 1, a + 1, a + nx, a + nx + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var caster := MeshInstance3D.new()
	caster.name = "TerrainShadow"
	caster.mesh = mesh
	var caster_mat := StandardMaterial3D.new()
	caster_mat.cull_mode = BaseMaterial3D.CULL_FRONT
	caster.material_override = caster_mat
	caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	add_child(caster)
