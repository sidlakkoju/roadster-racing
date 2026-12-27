extends SceneTree

## Walks every run of modules the game places (bridge and tunnel kit, trackside barriers)
## on the built-in circuit and on a set of drawn tracks, and reports:
##
##   - joints: the distance between the end of one module and the start of the next, on
##     the front and the back face, top and bottom (a gap or an overlap either way);
##   - collision: stretches of a wall's face with no WALL_LAYER box behind them;
##   - ground: pieces whose base floats above the ground or is buried in it, walls whose
##     foot shows, unsupported edges of the embankment, pieces standing on the road;
##   - ends: parapets that do not meet a barrier;
##   - room: tunnels whose roof comes too close to the road.
##
##   PHONE_RACER_PORT=0 godot --headless --path game --script res://tests/structure_audit.gd
##
## TRACKS=trefoil,limacon picks tracks, VARIANTS=beam+box,steel+brick the kits forced on
## them (bridge+tunnel), LENGTH=1600 the drawn tracks' length, VERBOSE=1 lists every
## finding instead of the worst of each kind. SKETCH_TRACK=<stroke.json> audits that
## stroke instead. Exits 1 if anything is over tolerance.
##
## RIGID=1 is a control: it measures the joints as if every kit module were placed with
## one rigid transform along its chord and every barrier tile left untrimmed, which is
## how they were placed before RunBend. It shows what the audit catches.

## A joint is open (or overlapping) beyond this.
const JOINT_TOL := 0.01
## Trackside barrier tiles are rigid, so on a bend their backs fan open or overlap. This
## is the most the back of a joint may open; the front must meet within JOINT_TOL.
const BACK_TOL := 0.01
## A stretch of wall face longer than this with no collision box behind it is a hole.
const COLLISION_TOL := 0.06
const FLOAT_TOL := 0.05
## A barrier tile is flat-bottomed and is let into a slope until no corner floats; it
## counts as buried when the ground stands this far up it.
const SINK_TOL := 0.6
## Large flat-based buildings on their pads.
const BUILDING_FLOAT_TOL := 0.12
## The ground may stand this far up a post, pole or board, whose base is small.
const POST_SINK_TOL := 1.6
const END_TOL := 0.3
## The least room between the road and a tunnel's roof, at its middle.
const TUNNEL_ROOM := 3.1

const TRACKS := ["circuit", "oval", "figure_eight", "shallow_eight", "trefoil", "limacon", "stacked"]
const VARIANT_SETS := ["beam+box", "steel+brick", "arch+green"]

var failures := 0
var findings := {}
var verbose := false
var rigid := false
var world: Node3D
var track: RaceTrack
var _boxes: Array = []
var _parapet_ends: Array[Vector3] = []
var _aabbs := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	verbose = OS.get_environment("VERBOSE") == "1"
	rigid = OS.get_environment("RIGID") == "1"
	var tracks := Array(OS.get_environment("TRACKS").split(",", false)) if OS.get_environment("TRACKS") != "" else TRACKS
	var sets := Array(OS.get_environment("VARIANTS").split(",", false)) if OS.get_environment("VARIANTS") != "" else VARIANT_SETS
	var length := OS.get_environment("LENGTH").to_float() if OS.get_environment("LENGTH") != "" else 2400.0
	if OS.get_environment("SKETCH_TRACK") != "":
		tracks = ["SKETCH_TRACK"]
	for name: String in tracks:
		var first := true
		for vs: String in sets:
			await _build(name, vs, length)
			if track == null:
				break
			var label := name if track.crossings.is_empty() else "%s [%s]" % [name, ",".join(track.structures.variants)]
			print("\n== %s: %d crossings, %d structure runs, %d furniture items" % [label, track.crossings.size() / 5, track.structures.runs.size() if track.structures != null else 0, track.furniture.items.size()])
			findings = {}
			_audit_structures()
			if first:
				_audit_furniture()
			_report()
			first = false
			var crossings := track.crossings.size()
			world.queue_free()
			await process_frame
			# The five-level stack only has open spans, independent of the kit override.
			if crossings == 0 or name == "stacked":
				break
	print("\nstructure audit: %s" % ("PASS" if failures == 0 else "FAIL, %d findings over tolerance" % failures))
	quit(0 if failures == 0 else 1)


func _build(name: String, variant_set: String, length: float) -> void:
	RaceTrack.sketch_stroke = _stroke(name)
	RaceTrack.sketch_length = length
	OS.set_environment("STRUCTURE_VARIANT", variant_set.replace("+", ","))
	world = Node3D.new()
	var ground := ProvingGround.new()
	world.add_child(ground)
	track = RaceTrack.new()
	world.add_child(track)
	get_root().add_child(world)
	await process_frame
	if name != "circuit" and not track.custom:
		print("\n== %s: the stroke was rejected" % (OS.get_environment("SKETCH_TRACK") if name == "SKETCH_TRACK" else name))
		failures += 1
		track = null
		world.queue_free()
		await process_frame
		return
	_boxes.clear()
	for body: Node in [track.structures.get_node("StructureWalls") if track.structures != null else null, track.furniture.get_node_or_null("Walls")]:
		if body == null:
			continue
		for cs in body.get_children():
			var shape := (cs as CollisionShape3D).shape as BoxShape3D
			if shape != null:
				_boxes.append([(cs as CollisionShape3D).transform.affine_inverse(), shape.size * 0.5, (cs as CollisionShape3D).transform.origin, shape.size.length() * 0.5])


func _stroke(name: String) -> PackedVector2Array:
	var out := PackedVector2Array()
	var count := 240 if name == "stacked" else 300
	for i in count:
		var t := TAU * i / count
		match name:
			"oval":
				out.append(Vector2(300.0 * cos(t) + 40.0 * sin(3.0 * t), 150.0 * sin(t)))
			"figure_eight":
				out.append(Vector2(320.0 * sin(t), 170.0 * sin(2.0 * t)))
			"shallow_eight":
				out.append(Vector2(360.0 * sin(t), 60.0 * sin(2.0 * t)))
			"trefoil":
				out.append(Vector2(100.0 * (sin(t) + 2.0 * sin(2.0 * t)), 100.0 * (cos(t) - 2.0 * cos(2.0 * t))))
			"stacked":
				var radius := 300.0 * sin(2.5 * t)
				out.append(Vector2(radius * cos(0.5 * t), radius * sin(0.5 * t)))
			"limacon":
				# Both roads are still turning where they cross: a curved deck over a curved tunnel.
				var r := 110.0 * (1.0 + 2.0 * cos(t))
				out.append(Vector2(r * cos(t), r * sin(t) * 1.25))
	return out


# ---------------------------------------------------------------------------------------
# Bridge and tunnel kit


func _aabb(asset: String) -> AABB:
	if not _aabbs.has(asset):
		var mesh: Mesh = FurnitureCatalog.asset(asset).get("lod0")
		_aabbs[asset] = mesh.get_aabb() if mesh != null else AABB(Vector3.ZERO, Vector3(2, 1, 0.5))
	return _aabbs[asset]


## The four corners of a module's section at its start (end = false) or end, in the
## world: [front bottom, front top, back bottom, back top] for a piece along X.
func _section(piece: Array, end: bool) -> Array[Vector3]:
	var box := _aabb(piece[0])
	var lo := box.position
	var hi := box.end
	var length: float = piece[4]
	var out: Array[Vector3] = []
	if rigid:
		piece = [piece[0], piece[1], Transform3D(piece[1].basis, piece[2].origin), piece[3], piece[4]]
	if piece[3] == RunBend.ALONG_X:
		for z: float in [hi.z, lo.z]:
			for y: float in [lo.y, hi.y]:
				out.append(RunBend.point(Vector3(length if end else 0.0, y, z), piece[1], piece[2], piece[3], length))
	else:
		for x: float in [lo.x, hi.x]:
			for y: float in [lo.y, hi.y]:
				out.append(RunBend.point(Vector3(x, y, -length if end else 0.0), piece[1], piece[2], piece[3], length))
	return out


## Each ring of a tunnel's lining has its origin at the crown, over the road's centre line.
func _tunnel_room(run: Dictionary) -> void:
	var under := int(track.crossings[5 * int(run["crossing"]) + 1])
	var pieces: Array = run["pieces"]
	var room := INF
	for i in pieces.size() + 1:
		var frame: Transform3D = pieces[i][1] if i < pieces.size() else pieces[-1][2]
		var road := track.points[posmod(under - pieces.size() / 2 + i, track.points.size())]
		room = minf(room, frame.origin.y - road.y)
	print("   tunnel %d: %.1f m of room" % [run["crossing"], room])
	if room < TUNNEL_ROOM:
		_fail("room: tunnel roof too low", "crossing %d, %.2f m above the road" % [run["crossing"], room], TUNNEL_ROOM - room)


func _audit_structures() -> void:
	if track.structures == null:
		return
	var s := track.structures
	for i in s.variants.size():
		var crossing := s.get_node("Crossing%d_%s" % [i, s.variants[i]])
		# Only a retained bridge (0) or a tunnel (1) needs banks.
		# An open flyover can use the same deck kit without any fill.
		if int(track.crossings[5 * i + 2]) not in [0, 1]:
			if crossing.has_node("SponsorLeft") or crossing.has_node("SponsorRight"):
				_fail("sign on open flyover", crossing.name, 1.0)
			continue
		_crossing_signs(crossing, int(track.crossings[5 * i + 1]))
		var ground := crossing.get_node_or_null("Ground") as MeshInstance3D
		if ground == null:
			_fail("missing embankment", "crossing %d" % i, 1.0)
		else:
			_bank_edges(ground, i)
	var parapet_ends: Array = []
	var parapet_faces: Array[Transform3D] = []
	var link_faces: Array[Transform3D] = []
	var barrier_ends: Array = []
	_parapet_ends.clear()
	for run: Dictionary in s.runs:
		if run["name"] == "lining":
			_tunnel_room(run)
		if run["name"] == "parapet":
			_parapet_ends.append((run["pieces"][0][1] as Transform3D).origin)
			_parapet_ends.append((run["pieces"][run["pieces"].size() - 1][2] as Transform3D).origin)
	for run: Dictionary in s.runs:
		var pieces: Array = run["pieces"]
		var where := "crossing %d %s" % [run["crossing"], run["name"]]
		for i in pieces.size() - 1:
			var a := _section(pieces[i], true)
			var b := _section(pieces[i + 1], false)
			var worst := 0.0
			for c in 4:
				var d := a[c] - b[c]
				if run["deep"]:
					# Tops may step at a pilaster and the feet are buried; the plan must still close.
					d.y = 0.0
				worst = maxf(worst, d.length())
			if worst > JOINT_TOL:
				_fail("joint: " + run["name"], "%s, pieces %d-%d of %d (%s)" % [where, i, i + 1, pieces.size(), pieces[i][0]], worst)
		match run["name"]:
			"parapet":
				_face_collision(run, 0.5, where)
				parapet_ends.append(_section(pieces[0], false)[0])
				parapet_ends.append(_section(pieces[pieces.size() - 1], true)[0])
				parapet_faces.append(pieces[0][1])
				parapet_faces.append(pieces[pieces.size() - 1][2])
			"barrier link":
				link_faces.append(pieces[0][1])
				link_faces.append(pieces[pieces.size() - 1][2])
				_face_collision(run, 0.5, where)
				barrier_ends.append(_section(pieces[0], false)[0])
				barrier_ends.append(_section(pieces[pieces.size() - 1], true)[0])
				_link_ground(run, where)
			"wall":
				_wall_collision(run, where)
				_wall_feet(run, where)
			"return wall":
				_wall_feet(run, where)
			"lining":
				_lining(run, where)
			"deck":
				_deck_cover(run, where)
	if track.furniture != null:
		for run: Array in track.furniture.runs:
			var first: Transform3D = run[0][2]
			var last: Transform3D = run[run.size() - 1][2]
			barrier_ends.append(first.origin)
			barrier_ends.append(last * Vector3(FurnitureCatalog.TILE.get(run[run.size() - 1][3], 4.0), 0.0, 0.0))
	# A barrier that takes over from a parapet starts square to the parapet's end.
	for p: Transform3D in parapet_faces:
		for q: Transform3D in link_faces:
			if p.origin.distance_to(q.origin) > END_TOL:
				continue
			var fp := Vector3(p.basis.z.x, 0.0, p.basis.z.z).normalized()
			var fq := Vector3(q.basis.z.x, 0.0, q.basis.z.z).normalized()
			var open := fp.cross(fq).length() * 0.6
			if open > JOINT_TOL:
				_fail("joint: parapet to barrier", "at (%.0f, %.0f)" % [p.origin.x, p.origin.z], open)
	for p: Vector3 in parapet_ends:
		var best := INF
		for q: Vector3 in barrier_ends:
			best = minf(best, Vector2(p.x - q.x, p.z - q.z).length())
		if best > END_TOL:
			_fail("open end: parapet", "at (%.0f, %.0f), nearest barrier end %.2f m away" % [p.x, p.z, best], best)


## The two prints must face opposite approaches, read left to right and
## use different sponsors. Check the actual mesh, including skew decks.
func _crossing_signs(crossing: Node, under: int) -> void:
	var previous := 0.0
	var brand := -1
	for side in ["SponsorLeft", "SponsorRight"]:
		var panel := crossing.get_node_or_null(side) as MeshInstance3D
		if panel == null or panel.material_override != track.structures.signs.material:
			_fail("missing crossing sign", crossing.name, 1.0)
			continue
		var arrays := panel.mesh.surface_get_arrays(0)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var rows: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		var normal: Vector3 = arrays[Mesh.ARRAY_NORMAL][0]
		var facing := normal.dot(track.tangents[under])
		if absf(facing) < 0.1 or facing * previous > 0.0:
			_fail("sign faces away from approach", crossing.name, 1.0)
		if (points[2] - points[1]).dot(Vector3.UP.cross(normal)) * (uv[2].x - uv[1].x) <= 0.0:
			_fail("mirrored sponsor", crossing.name, 1.0)
		if int(rows[0].x) == brand or int(rows[0].x) not in CrossingSigns.BRANDS:
			_fail("repeated or missing sponsor", crossing.name, 1.0)
		previous = facing
		brand = int(rows[0].x)


## A boundary of the fill must be buried or inside the retaining structure.
## Count shared edges by vertex index so this catches open seams as well as
## a long unsupported ledge at the end of the bank.
func _bank_edges(ground: MeshInstance3D, crossing: int) -> void:
	if ground.material_override != track.surfaces.terrain_material:
		_fail("embankment material", "crossing %d" % crossing, 1.0)
	var arrays := ground.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	# The headwall over the opening has no collision box. Each end frame
	# of the lining is centred at the crown on the front of that wall.
	var portals: Array[Transform3D] = []
	for run: Dictionary in track.structures.runs:
		if run.crossing == crossing and run.name == "lining":
			portals = [run.pieces.front()[1].affine_inverse(), run.pieces.back()[2].affine_inverse()]
	var edges := {}
	for i in indices.size():
		var a := indices[i]
		var b := indices[i - 2 if i % 3 == 2 else i + 1]
		var edge := Vector2i(mini(a, b), maxi(a, b))
		edges[edge] = edges.get(edge, 0) + 1
	for edge: Vector2i in edges:
		if edges[edge] != 1:
			continue
		for t: float in [0.0, 0.5, 1.0]:
			var p := vertices[edge.x].lerp(vertices[edge.y], t)
			var h := p.y - track.surface_height(p.x, p.z)
			if h <= FLOAT_TOL or _covered(p):
				continue
			var inside := false
			for portal in portals:
				var q := portal * p
				if absf(q.z) < 0.8 and absf(q.x) <= TrackStructures.TUNNEL_HALF and q.y > 0.0 and q.y < TrackStructures.HEAD:
					inside = true
			if not inside:
				_fail("floating fill", "crossing %d at %s" % [crossing, p], h)


## The deck must be closed from the road's edge to the parapet: the road mesh ends at
## HALF_WIDTH, and everything outside it is the deck module's own top surface.
func _deck_cover(run: Dictionary, where: String) -> void:
	var asset: String = run["pieces"][0][0]
	var mesh: Mesh = FurnitureCatalog.asset(asset).get("lod0")
	if mesh == null:
		return
	mesh = TrackStructures.deck_mesh(mesh)
	# Upward faces near road level, as spans of the module's width (z).
	var spans: Array = []
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for t in range(0, index.size(), 3):
			var a := verts[index[t]]
			var b := verts[index[t + 1]]
			var c := verts[index[t + 2]]
			if minf(a.y, minf(b.y, c.y)) < -0.1 or absf((b - a).cross(c - a).normalized().y) < 0.9:
				continue
			spans.append(Vector2(minf(a.z, minf(b.z, c.z)), maxf(a.z, maxf(b.z, c.z))))
	for sd: float in [-1.0, 1.0]:
		var z := RaceTrack.HALF_WIDTH
		var open := 0.0
		while z < TrackStructures.DECK_HALF - TrackStructures.PARAPET_THICK:
			var hit := false
			for span: Vector2 in spans:
				hit = hit or (sd * z >= span.x - 0.001 and sd * z <= span.y + 0.001)
			if not hit:
				open += 0.05
			z += 0.05
		if open > JOINT_TOL:
			_fail("deck: open between road and parapet", "%s (%s), %s side" % [where, asset, "left" if sd < 0.0 else "right"], open)


func _covered(p: Vector3) -> bool:
	for box: Array in _boxes:
		if (box[2] as Vector3).distance_squared_to(p) > box[3] * box[3]:
			continue
		var q: Vector3 = (box[0] as Transform3D) * p
		var h: Vector3 = box[1]
		if absf(q.x) <= h.x and absf(q.y) <= h.y and absf(q.z) <= h.z:
			return true
	return false


## Walks points just behind a face and reports the longest stretch no box covers.
func _walk(points: Array[Vector3], kind: String, where: String) -> void:
	var open := 0.0
	var worst := 0.0
	var at := Vector3.ZERO
	for i in points.size():
		if _covered(points[i]):
			open = 0.0
		elif i > 0:
			open += points[i].distance_to(points[i - 1])
			if open > worst:
				worst = open
				at = points[i]
	if worst > COLLISION_TOL:
		_fail("collision: " + kind, "%s, near (%.0f, %.0f)" % [where, at.x, at.z], worst)


func _face_collision(run: Dictionary, height: float, where: String) -> void:
	var points: Array[Vector3] = []
	for piece: Array in run["pieces"]:
		var length: float = piece[4]
		for k in 21:
			points.append(RunBend.point(Vector3(length * k / 20.0, height, -0.06), piece[1], piece[2], piece[3], length))
	_walk(points, run["name"], where)


## Abutments and wing walls, at bumper height above the ground in front of them.
func _wall_collision(run: Dictionary, where: String) -> void:
	var points: Array[Vector3] = []
	for piece: Array in run["pieces"]:
		for k in 11:
			var top := RunBend.point(Vector3(2.0 * k / 10.0, 0.0, 0.0), piece[1], piece[2], piece[3], 2.0)
			var front := RunBend.point(Vector3(2.0 * k / 10.0, 0.0, 0.3), piece[1], piece[2], piece[3], 2.0)
			var p := RunBend.point(Vector3(2.0 * k / 10.0, 0.0, -0.06), piece[1], piece[2], piece[3], 2.0)
			p.y = track.surface_height(front.x, front.z) + 0.5
			# Where a wing wall has raked down to the ground there is nothing to hit.
			if top.y > p.y + 0.2:
				points.append(p)
			elif not points.is_empty():
				_walk(points, "wall", where)
				points = []
	_walk(points, "wall", where)


## A wall hangs 12 m below its top edge; its foot must be in the ground on the face side.
func _wall_feet(run: Dictionary, where: String) -> void:
	var worst := 0.0
	var at := Vector3.ZERO
	for piece: Array in run["pieces"]:
		var depth := -_aabb(piece[0]).position.y
		for x: float in [0.0, 1.0, 2.0]:
			var top := RunBend.point(Vector3(x, 0.0, 0.05), piece[1], piece[2], piece[3], 2.0)
			var show := (top.y - depth) - track.surface_height(top.x, top.z)
			if show > worst:
				worst = show
				at = top
	if worst > 0.0:
		_fail("ground: wall foot above the ground", "%s, near (%.0f, %.0f)" % [where, at.x, at.z], worst)


func _link_ground(run: Dictionary, where: String) -> void:
	var flat := PackedVector3Array()
	var base: Array[Vector3] = []
	for piece: Array in run["pieces"]:
		for x: float in [0.0, 2.0, 4.0]:
			for z: float in [0.0, -0.6]:
				var p := RunBend.point(Vector3(x, 0.0, z), piece[1], piece[2], piece[3], piece[4])
				base.append(p)
				flat.append(p)
	var ys := track.native.layered_heights_at(flat)
	for i in base.size():
		var off := base[i].y - ys[i]
		# The end at the parapet's foot stands on the deck's edge, not on the ground.
		var on_deck := false
		for p: Vector3 in _parapet_ends:
			on_deck = on_deck or p.distance_to(base[i]) < 0.8
		if off > FLOAT_TOL and not on_deck:
			_fail("ground: barrier link floats", "%s, at (%.0f, %.0f)" % [where, base[i].x, base[i].z], off)
		elif -off > SINK_TOL:
			_fail("ground: barrier link buried", "%s, at (%.0f, %.0f)" % [where, base[i].x, base[i].z], -off)
		var i_near := track.nearest(base[i], -1)
		var lat := absf(track.lateral_offset(base[i], i_near))
		if lat < RaceTrack.HALF_WIDTH + RaceTrack.CURB_WIDTH:
			_fail("road: barrier link on the road", "%s, at (%.0f, %.0f)" % [where, base[i].x, base[i].z], RaceTrack.HALF_WIDTH + RaceTrack.CURB_WIDTH - lat)


## A tunnel: both walls solid from portal to portal, and reaching down into the road.
func _lining(run: Dictionary, where: String) -> void:
	for sd: float in [-1.0, 1.0]:
		var points: Array[Vector3] = []
		for piece: Array in run["pieces"]:
			for k in 11:
				var p := RunBend.point(Vector3(sd * (TrackStructures.TUNNEL_HALF + 0.06), 0.0, -2.0 * k / 10.0), piece[1], piece[2], piece[3], 2.0)
				var crown := p.y
				var inner := RunBend.point(Vector3(sd * (TrackStructures.TUNNEL_HALF - 0.5), 0.0, -2.0 * k / 10.0), piece[1], piece[2], piece[3], 2.0)
				var road := track.surface_height(inner.x, inner.z)
				if crown + _aabb(piece[0]).position.y > road - 0.1:
					_fail("ground: tunnel wall foot above the road", "%s, at (%.0f, %.0f)" % [where, p.x, p.z], crown + _aabb(piece[0]).position.y - road + 0.1)
				p.y = road + 0.5
				points.append(p)
		_walk(points, "tunnel wall", where)


# ---------------------------------------------------------------------------------------
# Trackside furniture


func _audit_furniture() -> void:
	var f := track.furniture
	if f == null:
		return
	var placed := {}
	for it: Array in f.items:
		placed[it] = true
	var in_run := {}
	for run: Array in f.runs:
		for k in run.size():
			var it: Array = run[k]
			in_run[it] = true
			var fam: String = it[3]
			if not placed.has(it):
				_fail("hole: barrier tile dropped", "%s tile %d of %d at (%.0f, %.0f)" % [fam, k, run.size(), (it[2] as Transform3D).origin.x, (it[2] as Transform3D).origin.z], FurnitureCatalog.TILE.get(fam, 4.0))
			_tile_ground(it)
			if k == run.size() - 1:
				continue
			var next: Array = run[k + 1]
			var xa: Transform3D = it[2]
			var xb: Transform3D = next[2]
			var la: float = FurnitureCatalog.TILE.get(fam, 4.0)
			var da: float = FurnitureCatalog.DEPTH.get(fam, 0.5)
			var db: float = FurnitureCatalog.DEPTH.get(next[3], 0.5)
			var depth := minf(da, db)
			var front := (xa * Vector3(la, 0.0, 0.0)) - xb.origin
			var back := (xa * Vector3(la, 0.0, -depth)) - (xb * Vector3(0.0, 0.0, -depth))
			var plan := Vector2(front.x, front.z).length()
			if plan > JOINT_TOL:
				_fail("joint: %s front" % _family(fam), "at (%.0f, %.0f)" % [xb.origin.x, xb.origin.z], plan)
			var step := front.y
			if it.size() > 5 and next.size() > 5 and not rigid:
				step += (it[5] as Vector4).w - (next[5] as Vector4).z
			if absf(step) > JOINT_TOL:
				_fail("joint: %s step in height" % _family(fam), "at (%.0f, %.0f)" % [xb.origin.x, xb.origin.z], absf(step))
			# Positive when the backs have opened, negative when they run into each other.
			var closed := _back_gap(f, it, next, depth)
			if absf(closed) > BACK_TOL:
				var along := Vector3(xa.basis.x.x, 0.0, xa.basis.x.z).normalized()
				var turn := rad_to_deg(along.signed_angle_to(Vector3(xb.basis.x.x, 0.0, xb.basis.x.z).normalized(), Vector3.UP))
				_fail("joint: %s back %s" % [_family(fam), "open" if closed > 0.0 else "overlapping"], "at (%.0f, %.0f), %.1f deg bend" % [xb.origin.x, xb.origin.z, turn], absf(closed))
	for it: Array in f.items:
		if f._on_road(it):
			_fail("road: furniture on the road", "%s at (%.0f, %.0f)" % [it[0], (it[2] as Transform3D).origin.x, (it[2] as Transform3D).origin.z], 1.0)
		if not in_run.has(it):
			_single_ground(it)
		if it[3] == "sponsor_board":
			# The print must clear the wall, with the wall just behind it.
			var xf: Transform3D = it[2]
			for x in [0.1, 3.0, 5.9]:
				var face := xf * Vector3(x, 0.5, 0.0)
				if _covered(face) or not _covered(face - xf.basis.z.normalized() * 0.32):
					_fail("sponsor: panel off barrier face", "%s at %s" % [it[0], face], 1.0)


func _family(fam: String) -> String:
	return FurnitureCatalog.COLLISION_FAMILY.get(fam, fam)


## The opening left at the back of the joint between two tiles, each drawn with its
## joint trim (TrackFurniture.items) the way furniture.gdshaderinc applies it: an end
## section slides along the run by its lean times its depth.
func _back_gap(f: TrackFurniture, a: Array, b: Array, depth: float) -> float:
	var xa: Transform3D = a[2]
	var xb: Transform3D = b[2]
	var la: float = FurnitureCatalog.TILE.get(a[3], 4.0)
	var ta: Vector4 = a[5] if a.size() > 5 and not rigid else Vector4.ZERO
	var tb: Vector4 = b[5] if b.size() > 5 and not rigid else Vector4.ZERO
	var end_a := xa * Vector3(la - depth * ta.y, 0.0, -depth)
	var start_b := xb * Vector3(-depth * tb.x, 0.0, -depth)
	var d := start_b - end_a
	var along := Vector3(xa.basis.x.x, 0.0, xa.basis.x.z).normalized()
	var plan := Vector3(d.x, 0.0, d.z)
	return plan.length() * (1.0 if plan.dot(along) >= 0.0 else -1.0)


func _tile_ground(it: Array) -> void:
	var f := track.furniture
	var fam: String = it[3]
	var xf: Transform3D = it[2]
	var length: float = FurnitureCatalog.TILE.get(fam, 4.0)
	var depth: float = FurnitureCatalog.DEPTH.get(fam, 0.5)
	var flat := PackedVector2Array()
	var base: Array[Vector3] = []
	for x: float in [0.0, 0.5, 1.0]:
		for z: float in [0.0, 1.0]:
			var p := xf * Vector3(length * x, 0.0, -depth * z)
			base.append(p)
			flat.append(Vector2(p.x, p.z))
	var ys := f.ground(flat)
	for i in base.size():
		var off := base[i].y - ys[i]
		if off > FLOAT_TOL:
			_fail("ground: %s floats" % _family(fam), "at (%.0f, %.0f)" % [base[i].x, base[i].z], off)
		elif -off > SINK_TOL:
			_fail("ground: %s buried" % _family(fam), "at (%.0f, %.0f)" % [base[i].x, base[i].z], -off)


## Posts, boards and buildings: the ground under the footprint of each collision box
## that stands on the ground.
func _single_ground(it: Array) -> void:
	var f := track.furniture
	var xf: Transform3D = it[2]
	var flat := PackedVector2Array()
	for box: Array in FurnitureCatalog.boxes(it[3]):
		var pos: Vector3 = box[0]
		var size: Vector3 = box[1]
		if pos.y > 0.01:
			continue
		for fx: float in [0.0, 0.5, 1.0]:
			for fz: float in [0.0, 0.5, 1.0]:
				var p := xf * (pos + Vector3(size.x * fx, 0.0, size.z * fz))
				flat.append(Vector2(p.x, p.z))
	if flat.is_empty():
		return
	var ys := f.ground(flat)
	var lowest := INF
	var highest := -INF
	for y in ys:
		lowest = minf(lowest, y)
		highest = maxf(highest, y)
	var kind := FurnitureCatalog.kind(it[3])
	var big := kind in ["pit_building", "paddock", "grandstand", "pit_wall"]
	# Posts and poles are modelled with their footing carried on below the base.
	var footing := maxf(0.0, -_aabb(it[0]).position.y)
	var float_by := xf.origin.y - footing - lowest
	if float_by > (BUILDING_FLOAT_TOL if big else FLOAT_TOL):
		_fail("ground: %s floats" % kind, "at (%.0f, %.0f)" % [xf.origin.x, xf.origin.z], float_by)
	var sunk := highest - xf.origin.y
	if sunk > (1.0 if big else POST_SINK_TOL):
		_fail("ground: %s buried" % kind, "at (%.0f, %.0f)" % [xf.origin.x, xf.origin.z], sunk)


# ---------------------------------------------------------------------------------------


func _fail(kind: String, where: String, amount: float) -> void:
	failures += 1
	if not findings.has(kind):
		findings[kind] = []
	(findings[kind] as Array).append([amount, where])


func _report() -> void:
	if findings.is_empty():
		print("   clean")
		return
	var kinds := findings.keys()
	kinds.sort()
	for kind: String in kinds:
		var list: Array = findings[kind]
		list.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
		print("   %-44s %4d  worst %.3f m  %s" % [kind, list.size(), list[0][0], list[0][1]])
		if verbose:
			for k in range(1, list.size()):
				print("   %-44s       %.3f m  %s" % ["", list[k][0], list[k][1]])
