class_name TrackStructures
extends Node3D

## Bridges and tunnels where a drawn track crosses itself.
##
## Physically both kinds are the same. The road on top runs on a deck (the triangles in
## Track::deck, raycast by the wheels like the terrain), and the ground follows the road
## underneath. Everything here is looks and walls: a kit of 2 m modules (built by
## art/env/scripts/build_structures.py) is tiled along the deck and along the lower
## road. Every run is a list of joint frames, and each module is bent between the two
## frames at its ends (RunBend), so neighbours meet exactly on both faces on any curve,
## skew, bank and crest. `runs` records every run for tests/structure_audit.gd.
##
## The ground between the two roads is a cliff: the terrain steps from the embankment of
## the upper road down to the lower road, 11 to 14 m from the lower road's centre line,
## and flares away from it at about 45 degrees beyond the deck. `Crossing.trace` finds the foot
## of that step on each side of the lower road, and the abutments, tunnel walls and wing
## walls stand on it, as tall as the step, so the cliff never shows.
##
## Collision contract: parapets and every wall beside the lower road are boxes on
## Car.WALL_LAYER with friction 0.3. The wheels raycast only the ground layer, so none
## of this acts as ground.

const DECK_HALF := RaceTrack.HALF_WIDTH + RaceTrack.CURB_WIDTH + 1.0
const PARAPET_HEIGHT := 1.0
const PARAPET_THICK := 0.45
## Tunnel walls stand this far from the under road's centre line.
const TUNNEL_HALF := RaceTrack.HALF_WIDTH + RaceTrack.CURB_WIDTH + 2.0
## Bridge abutments stand at least this far from it (the arch's half span).
const ABUTMENT_HALF := TUNNEL_HALF
## The nearest a beam bridge's abutment comes to the lower road's centreline.
const BEAM_HALF := 9.2
## How far the tunnel runs beyond the deck on each side of the upper road.
const TUNNEL_EXTRA := 6.0
const WALL_FRICTION := 0.3
const MODULE := 2.0
const BARRIER_TILE := 4.0
## Trackside barriers start this many track points beyond a deck's end, which leaves
## the link from the parapet room to swing out to their line.
const LINK_POINTS := 6
## Track points over which the rails below a flyover swing back out to their usual line.
const FLYOVER_TAPER := 18
## Modules baked into one mesh. Each mesh fades between detail levels as a whole, so a
## long run is cut into stretches this many modules long.
const BAKE_CHUNK := 8
const WALL_THICK := 0.6
const WALL_DEPTH := 12.0 # DEEP in build_structures.py
## Deck points beyond the span that still carry the deck (Track::build_deck).
const DECK_OVERLAP := 2
## NativeTrack.crossings marks overlapping structures separately from isolated
## bridges (0) and tunnels (1). Only an open span fits above another deck.
const FLYOVER := 2
## Portal headwall above the crown of the tunnel roof, and the roof's build-up under the
## lowest point of the upper road (slab and fill).
const HEAD := 3.0
const ROOF_DEPTH := 1.15
## Headroom the tunnel roof aims for, and how fast it may climb per 2 m ring to get it.
const ROOF_WANT := 4.8
const ROOF_SLOPE := 0.16
const ARCH_RISE := 2.6
## Stations (2 m track points) searched each way along the lower road for the cliff.
const TRACE_REACH := 40
const TRACE_FROM := 8.4
const TRACE_STEP := 0.5
const TRACE_COUNT := 60
const LOD_RANGE := [110.0, 320.0, 4000.0]
const BANK_WIDTH := 12
const ROOF_COLS := 12

const DECKS := ["deck_slab", "steel_deck"]
## Where the kit's footway ends on the road side, and where the game moves that edge to.
const KIT_FOOTWAY_EDGE := 7.5
const FOOTWAY_EDGE := RaceTrack.HALF_WIDTH - 0.15

const BRIDGES := ["beam", "steel", "arch"]
const TUNNELS := ["box", "brick", "green"]
const VARIANTS := {
	"beam": {"tunnel": false, "wall": "concrete", "parapet": "parapet_concrete", "deck": "deck_slab", "seat": 1.6, "skirt": 0.78},
	"steel": {"tunnel": false, "wall": "stone", "parapet": "plate_girder", "deck": "steel_deck", "seat": 1.5, "skirt": 1.2, "rail": 1.25},
	"arch": {"tunnel": false, "wall": "concrete", "parapet": "parapet_concrete", "deck": "deck_slab", "seat": 0.0, "skirt": 0.78},
	"box": {"tunnel": true, "wall": "concrete", "parapet": "parapet_concrete", "lining": "lining_box", "portal": "portal_box", "half": 11.2, "lamp": Color(0.86, 0.93, 1.0)},
	"brick": {"tunnel": true, "wall": "brick", "parapet": "parapet_brick", "lining": "lining_brick", "portal": "portal_brick", "half": 11.4, "lamp": Color(1.0, 0.74, 0.42)},
	"green": {"tunnel": true, "wall": "stone", "parapet": "parapet_stone", "lining": "lining_precast", "portal": "portal_green", "half": 11.4, "lamp": Color(1.0, 0.95, 0.84)},
}

var track: RaceTrack
var signs: CrossingSigns
## The variant built at each crossing, in crossing order.
var variants: PackedStringArray = []
## What covers the lower road at each crossing, for the sound (TunnelAcoustics), in
## crossing order: under-road point, covered half-length along it in metres, roof height
## above the road, and the wall's distance from its centre line.
var covers: Array[Dictionary] = []
## Every run of modules laid, for tests/structure_audit.gd. Each is a Dictionary:
## `crossing` (index), `name`, `deep` (pieces that hang far below their top edge, whose
## heights may step at a pilaster) and `pieces`, each [asset, frame a, frame b, RunBend
## axis, module length].
var runs: Array[Dictionary] = []
## Per side (-1, 1), 1 for every track point where the structure is the barrier: beside
## a deck and its parapets, and beside the lower road where the tunnel, abutments and
## wing walls stand. TrackFurniture lays no trackside barrier there; `link_barriers`
## joins the parapets to where its barriers begin.
var keep_clear := {}
## 1 where the rail hugs a flyover, fading to 0 on either approach.
var flyover_blend := PackedFloat32Array()
## Only the upper runs and their links. The wider blend also covers
## lower roads and can reach an unrelated bridge or tunnel.
var flyover_decks := PackedByteArray()
## Level pile caps, also used to locate the disturbed earth on the bank.
var footings: Array[Transform3D] = []
var _lower_walls := {}
## Crossing offset -> first and last parapet joint. Several crossings may
## share a single deck, with just two sets of barrier links between them.
var _deck_ends := {}
static var _deck_meshes := {}
var _body: StaticBody3D
var _n := 0
var _items := {}
var _bent := {}
var _crossing := 0
var _turf: SurfaceTool
var _tufts: Array[Transform3D] = []
var _warps: Array[Color] = []
var _root: Node3D
var _lamps: Array[OmniLight3D] = []
var _rng := RandomNumberGenerator.new()
var _lamp_energy := 0.0


## Also used to request the kit models while the track is still being built.
static func variant_for(layout: int, k: int, kind: int) -> String:
	if kind == FLYOVER:
		return "steel"
	var tunnel := kind == 1
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([layout, k, 9173])
	var pool := TUNNELS if tunnel else BRIDGES
	var variant: String = pool[rng.randi() % pool.size()]
	# One name forces every crossing to it. Of several, each crossing takes its own kind.
	var names := OS.get_environment("STRUCTURE_VARIANT").split(",", false)
	for name in names:
		if VARIANTS.has(name) and (names.size() == 1 or bool(VARIANTS[name]["tunnel"]) == tunnel):
			variant = name
	return variant


## With a pacer (the web build) the work is spread over frames; callers await it.
func build(pacer: BuildPacer = null) -> void:
	_n = track.points.size()
	_body = StaticBody3D.new()
	_body.name = "StructureWalls"
	_body.collision_layer = Car.WALL_LAYER
	_body.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = WALL_FRICTION
	_body.physics_material_override = pm
	add_child(_body)
	for sd: int in [-1, 1]:
		var clear := PackedByteArray()
		clear.resize(_n)
		keep_clear[sd] = clear
		_lower_walls[sd] = clear.duplicate()
	flyover_blend.resize(_n)
	flyover_decks.resize(_n)
	var c := track.crossings
	var flyovers := {}
	for k in range(0, c.size(), 5):
		if pacer != null and pacer.due():
			await pacer.frame()
		var over := int(c[k])
		var under := int(c[k + 1])
		var kind := int(c[k + 2])
		var span := int(c[k + 3])
		var angle := float(c[k + 4])
		var variant := variant_for(track.layout_hash(), k, kind)
		variants.append(variant)
		_items = {}
		_bent = {}
		_crossing = k / 5
		_root = Node3D.new()
		_root.name = "Crossing%d_%s" % [k / 5, variant]
		add_child(_root)
		var x := Crossing.new(self, over, under, span, VARIANTS[variant])
		if kind != FLYOVER and signs == null:
			signs = CrossingSigns.new(track)
		if kind == FLYOVER:
			# Keep a sound cover for each road underneath, but only build
			# the continuous deck, parapets and their end links once.
			x.cover_half = DECK_HALF / x.sin_a
			x.headroom = x.op(0).y - x.up(0).y - 1.25
			x.cover_ceiling = x.headroom
			# Keep the guardrail on the level verge before the slopes
			# start, even when the trackside line would be much wider.
			var confined := span + DECK_OVERLAP + LINK_POINTS
			var taper := confined + FLYOVER_TAPER
			for m in range(-taper, taper + 1):
				var blend := 1.0 - smoothstep(confined, taper, absi(m))
				flyover_blend[x.ui(m)] = maxf(flyover_blend[x.ui(m)], blend)
				flyover_blend[x.oi(m)] = maxf(flyover_blend[x.oi(m)], blend)
			x.extend_deck()
		elif x.spec["tunnel"]:
			_tunnel(x)
		else:
			_bridge(x)
		covers.append({"under": under, "variant": variant, "half": x.cover_half, "ceiling": x.cover_ceiling, "wall": x.cover_wall})
		var ends := Vector2i(x.oi(x.first), x.oi(x.last))
		if kind == FLYOVER:
			if flyovers.has(ends):
				continue
			flyovers[ends] = true
			_flyover(x)
		_deck_ends[k] = ends
		if pacer != null and pacer.due():
			await pacer.frame()
		await _flush(pacer)
		for sd: int in [-1, 1]:
			var clear: PackedByteArray = keep_clear[sd]
			for j in range(x.first - LINK_POINTS + 1, x.last + LINK_POINTS):
				clear[x.oi(j)] = 1
				if kind == FLYOVER:
					flyover_decks[x.oi(j)] = 1
			if kind != FLYOVER:
				for m in range(-TRACE_REACH, TRACE_REACH + 1):
					if x.has_wall(sd, m) or absf(m * MODULE) <= x.cover_half + MODULE:
						clear[x.ui(m)] = 1
						_lower_walls[sd][x.ui(m)] = 1
			keep_clear[sd] = clear
		print("structure: %s (%s) at %.0f m over %.0f m, %.0f deg, clearance %.1f m, headroom %.1f m" % [
			"flyover" if kind == FLYOVER else ("tunnel" if x.spec["tunnel"] else "bridge"), variant, track.surfaces.s_at_fi(over) if track.surfaces else 0.0,
			track.surfaces.s_at_fi(under) if track.surfaces else 0.0, rad_to_deg(angle),
			track.points[over].y - track.points[under].y, x.headroom])


## Geometry of one crossing: frames along both roads and the traced cliff.
class Crossing:
	var s: TrackStructures
	var over: int
	var under: int
	var span: int
	var reach: int
	var first: int
	var last: int
	var spec: Dictionary
	var centre: Vector3
	var dir_u: Vector3
	var side_u: Vector3
	var dir_o: Vector3
	var side_o: Vector3
	var sin_a: float
	## The deck's underside over the opening as a plane: `deck_low` above the crossing
	## point, tilted by `grade` (rise per metre, as a horizontal vector).
	var deck_low := INF
	var grade := Vector3.ZERO
	var headroom := 0.0
	## The covered stretch of the lower road, for the sound: half its length, the roof's
	## height above the road and the walls' distance from the centre line.
	var cover_half := 0.0
	var cover_ceiling := 5.0
	var cover_wall := TUNNEL_HALF
	## Per side (-1, 1): arrays over stations -TRACE_REACH..TRACE_REACH.
	var need := {}
	var wall_at := {}
	var top_y := {}

	func _init(owner: TrackStructures, o: int, u: int, sp: int, v: Dictionary) -> void:
		s = owner
		over = o
		under = u
		span = sp
		reach = sp + DECK_OVERLAP
		first = -reach
		last = reach
		spec = v
		centre = s.track.points[under]
		dir_u = flat(s.track.tangents[under])
		side_u = dir_u.cross(Vector3.UP)
		dir_o = flat(s.track.tangents[over])
		side_o = dir_o.cross(Vector3.UP)
		sin_a = maxf(absf(dir_u.dot(side_o)), 0.4)
		# Fit the plane under the stretch of deck that is over the opening; beyond the
		# abutments the deck is on the ground.
		var k0 := 0
		var k1 := 0
		var wide := ABUTMENT_HALF + DECK_HALF * absf(dir_u.dot(dir_o)) + 1.0
		while k0 > -reach and absf((op(k0 - 1) - centre).dot(side_u)) < wide:
			k0 -= 1
		while k1 < reach and absf((op(k1 + 1) - centre).dot(side_u)) < wide:
			k1 += 1
		var run := (op(k1) - op(k0)).dot(dir_o)
		if run > 1.0:
			grade = dir_o * ((op(k1).y - op(k0).y) / run)
		for k in range(k0, k1 + 1):
			deck_low = minf(deck_low, op(k).y - absf(s.track.bank[oi(k)]) * DECK_HALF - grade.dot(op(k) - centre))

	## Height of the deck plane above `p`.
	func deck_plane(p: Vector3) -> float:
		return deck_low + grade.x * (p.x - centre.x) + grade.z * (p.z - centre.z)

	## `v` tilted to lie in the deck plane.
	func tilted(v: Vector3) -> Vector3:
		return v + Vector3.UP * (grade.x * v.x + grade.z * v.z)

	static func flat(v: Vector3) -> Vector3:
		return Vector3(v.x, 0.0, v.z).normalized()

	func oi(k: int) -> int:
		return posmod(over + k, s._n)

	func extend_deck() -> void:
		while first > -s._n and s.track.on_deck(oi(first + DECK_OVERLAP - 1)):
			first -= 1
		while last < s._n and s.track.on_deck(oi(last - DECK_OVERLAP + 1)):
			last += 1

	func ui(m: int) -> int:
		return posmod(under + m, s._n)

	func op(k: int) -> Vector3:
		return s.track.points[oi(k)]

	func up(m: int) -> Vector3:
		return s.track.points[ui(m)]

	func uside(m: int) -> Vector3:
		return flat(s.track.tangents[ui(m)]).cross(Vector3.UP)

	func oside(k: int) -> Vector3:
		return flat(s.track.tangents[oi(k)]).cross(Vector3.UP)

	## One metre across the deck at point k: a metre to the right and the bank's rise
	## over it. The road surface is built the same way (Track::build_deck), so a piece
	## laid with this follows the road's cross-fall exactly.
	func ocross(k: int) -> Vector3:
		return oside(k) + Vector3.UP * s.track.bank[oi(k)]

	## A point on the deck surface at fractional deck point kf and lateral offset lat.
	func deck_at(kf: float, lat: float) -> Vector3:
		var k := int(floor(kf))
		var t := kf - k
		var a := op(k) + ocross(k) * lat
		var b := op(k + 1) + ocross(k + 1) * lat
		return a.lerp(b, t)

	## The joint frame of a run along the deck at fractional point kf, `lat` metres off
	## the centre line. `travel` is +1 for a run laid with the track and -1 against it;
	## the face of the run is on the right of that direction.
	func deck_frame(kf: float, lat: float, travel: float) -> Transform3D:
		var k := int(floor(kf))
		var t := kf - k
		var along := flat(s.track.tangents[oi(k)].lerp(s.track.tangents[oi(k + 1)], t)) * travel
		return RunBend.frame(deck_at(kf, lat), along, ocross(k).lerp(ocross(k + 1), t) * travel)

	## Where q sits relative to the deck: [surface height there, lateral offset, on the deck's length].
	func deck_coords(q: Vector3) -> Array:
		var best := 0
		var best_d := INF
		for k in range(-reach, reach + 1):
			var p := op(k)
			var d := (p.x - q.x) * (p.x - q.x) + (p.z - q.z) * (p.z - q.z)
			if d < best_d:
				best_d = d
				best = k
		var a := op(best)
		var fwd := flat(op(best + 1) - op(best - 1))
		var along := (q - a).dot(fwd)
		var nb := clampi(best + (1 if along >= 0.0 else -1), -reach, reach)
		var t := clampf(absf(along) / MODULE, 0.0, 1.0) if nb != best else 0.0
		var base := a.lerp(op(nb), t)
		var bank := lerpf(s.track.bank[oi(best)], s.track.bank[oi(nb)], t)
		var lat := (q - base).dot(fwd.cross(Vector3.UP))
		var inside := absf(along) <= MODULE * 0.75 or nb != best
		return [base.y + clampf(lat, -DECK_HALF, DECK_HALF) * bank, lat, inside]

	func lat_u(p: Vector3) -> float:
		return (p - centre).dot(side_u)

	## Finds the foot and the height of the terrain step on one side of the lower road.
	func trace(sd: int) -> void:
		var count := 2 * TRACE_REACH + 1
		var flat_pts := PackedVector2Array()
		flat_pts.resize(count * TRACE_COUNT)
		for mi in count:
			var m := mi - TRACE_REACH
			var p := up(m)
			var side := uside(m) * float(sd)
			for li in TRACE_COUNT:
				var q := p + side * (TRACE_FROM + li * TRACE_STEP)
				flat_pts[mi * TRACE_COUNT + li] = Vector2(q.x, q.z)
		var hs := s.track.native.heights_at(flat_pts)
		var nd := PackedByteArray()
		var w := PackedFloat32Array()
		var top := PackedFloat32Array()
		nd.resize(count)
		w.resize(count)
		top.resize(count)
		var ahead := int(2.0 / TRACE_STEP)
		for mi in count:
			var base := hs[mi * TRACE_COUNT]
			var toe := -1
			for li in range(1, TRACE_COUNT - ahead):
				var rise := hs[mi * TRACE_COUNT + li] - base
				if rise > 0.35 + 0.06 * li * TRACE_STEP and hs[mi * TRACE_COUNT + li + ahead] - base > rise + 0.9:
					toe = li
					break
			w[mi] = ABUTMENT_HALF
			top[mi] = base + 1.0
			if toe < 0:
				continue
			var li := toe
			var limit := mini(toe + int(7.0 / TRACE_STEP), TRACE_COUNT - 2)
			while li < limit and hs[mi * TRACE_COUNT + li + 1] - hs[mi * TRACE_COUNT + li] > 0.25 * TRACE_STEP:
				li += 1
			var height := hs[mi * TRACE_COUNT + li] - base
			if height < 1.3:
				continue
			nd[mi] = 1
			w[mi] = TRACE_FROM + toe * TRACE_STEP - 0.8
			top[mi] = hs[mi * TRACE_COUNT + li] + 0.12
		# Keep the one run through the crossing; bridge gaps of up to two stations.
		var lo := TRACE_REACH
		var hi := TRACE_REACH
		while lo > 1 and (nd[lo - 1] == 1 or nd[lo - 2] == 1):
			lo -= 1
		while hi < count - 2 and (nd[hi + 1] == 1 or nd[hi + 2] == 1):
			hi += 1
		for mi in count:
			if mi < lo or mi > hi:
				nd[mi] = 0
			elif nd[mi] == 0:
				nd[mi] = 1
				w[mi] = w[mi - 1]
				top[mi] = top[mi - 1]
		var ws := w.duplicate()
		for mi in range(lo + 1, hi):
			# The nearest toe of the stations around, so no spur of the cliff ends up in front.
			for o in range(-2, 3):
				if mi + o >= lo and mi + o <= hi:
					ws[mi] = minf(ws[mi], w[mi + o])
		# A wing wall only steps down as it leaves the crossing, and never juts back in.
		for dirn: int in [-1, 1]:
			var mi := TRACE_REACH + dirn * 6
			while mi > lo and mi < hi:
				top[mi + dirn] = minf(top[mi + dirn], top[mi])
				ws[mi + dirn] = maxf(ws[mi + dirn], ws[mi] - 0.4)
				mi += dirn
		var tops := top.duplicate()
		for mi in range(lo + 1, hi):
			tops[mi] = (top[mi - 1] + 2.0 * top[mi] + top[mi + 1]) * 0.25
		top = tops
		# Each end rakes down to the ground over five stations rather than stopping square.
		for dirn: int in [-1, 1]:
			var end := lo if dirn < 0 else hi
			if end == TRACE_REACH:
				continue
			for t in range(1, 6):
				var mi := end + dirn * t
				if mi < 0 or mi >= count:
					break
				var li := clampi(int((ws[end] - TRACE_FROM) / TRACE_STEP), 0, TRACE_COUNT - 1)
				nd[mi] = 1
				ws[mi] = ws[end]
				top[mi] = maxf(lerpf(top[end], hs[mi * TRACE_COUNT] + 0.7, t / 5.0), hs[mi * TRACE_COUNT + li] + 0.5)
		var floor_w: float = TUNNEL_HALF if spec["tunnel"] or spec["seat"] == 0.0 else BEAM_HALF
		for mi in count:
			ws[mi] = maxf(ws[mi], floor_w)
		need[sd] = nd
		wall_at[sd] = ws
		top_y[sd] = top

	func has_wall(sd: int, m: int) -> bool:
		return absi(m) <= TRACE_REACH and (need[sd] as PackedByteArray)[m + TRACE_REACH] == 1

	## Front-top corner of the wall at station m.
	func wall_point(sd: int, m: int) -> Vector3:
		var p := up(m) + uside(m) * float(sd) * (wall_at[sd] as PackedFloat32Array)[m + TRACE_REACH]
		p.y = (top_y[sd] as PackedFloat32Array)[m + TRACE_REACH]
		return p


# ---------------------------------------------------------------------------------------
# Bridges


func _bridge(x: Crossing) -> void:
	var spec := x.spec
	var arch: bool = spec["seat"] == 0.0
	# Everything hangs a fixed depth below the deck plane, so a bridge on a grade slopes with it.
	var drop: float = 1.55 + ARCH_RISE - 0.25 if arch else float(spec["seat"])
	x.headroom = INF
	for along: float in [-DECK_HALF / x.sin_a, 0.0, DECK_HALF / x.sin_a]:
		var q := x.centre + x.dir_u * along
		x.headroom = minf(x.headroom, x.deck_plane(q) - (1.55 if arch else 1.3) - x.s.track.surface_height(q.x, q.z))
	x.cover_half = DECK_HALF / x.sin_a
	x.cover_ceiling = x.headroom - (ARCH_RISE * 0.5 if arch else 0.0)
	x.cover_wall = ABUTMENT_HALF if arch else BEAM_HALF + 1.0
	signs.bridge(_root, x)
	_deck(x, spec["deck"])
	_parapets(x, spec["parapet"], float(spec.get("rail", PARAPET_HEIGHT)))
	var gap := {}
	for sd: int in [-1, 1]:
		x.trace(sd)
		gap[sd] = ABUTMENT_HALF if arch else (x.wall_at[sd] as PackedFloat32Array)[TRACE_REACH]
		var pts: Array[Vector3] = []
		var zone := PackedByteArray()
		var rear: Array[Vector3] = []
		var rim := {}
		for m in range(-TRACE_REACH, TRACE_REACH + 1):
			if not x.has_wall(sd, m):
				continue
			var p := x.wall_point(sd, m)
			var dc := x.deck_coords(p)
			var under_deck: bool = dc[2] and absf(dc[1]) < DECK_HALF + 0.4
			if under_deck:
				if arch:
					p = x.centre + x.dir_u * (p - x.centre).dot(x.dir_u) + x.side_u * float(sd) * ABUTMENT_HALF
				p.y = x.deck_plane(p) - drop
				var r := p + x.uside(m) * float(sd) * 0.75
				r.y = float(dc[0]) - 0.32
				rear.append(r)
			else:
				p.y = minf(p.y, float(dc[0]) + 0.6)
			rim[m] = p
			pts.append(p)
			zone.append(1 if under_deck else 0)
		_wall_line(pts, zone, sd, spec["wall"], true)
		if not arch and rear.size() > 1:
			var none := PackedByteArray()
			none.resize(rear.size())
			none.fill(1)
			_wall_line(rear, none, sd, spec["wall"], false, -1, "shelf wall")
		_embankment(x, sd, rim)
	_return_walls(x, spec["wall"], float(spec["skirt"]), gap)
	if arch:
		_arch(x)
	elif spec["deck"] == "deck_slab":
		_girders(x, gap, drop)


## One continuous half-through steel bridge. The flat ground below is often
## another bridge approach, so check every lower road before planting a pier.
func _flyover(x: Crossing) -> void:
	_deck(x, x.spec["deck"])
	_parapets(x, x.spec["parapet"], x.spec["rail"])
	var mid := (x.first + x.last) / 2
	var placed: Array[int] = []
	for offset in range(maxi(mid - x.first, x.last - mid)):
		for k: int in [mid - offset, mid + offset + 1]:
			if k < x.first + 6 or k > x.last - 6:
				continue
			if placed.any(func(j: int) -> bool: return absi(j - k) < 14):
				continue
			var p := x.op(k)
			var h := p.y - track.surface_height(p.x, p.z)
			if h < 3.0 or not _pier_clear(x, k):
				continue
			placed.append(k)
			var along := Crossing.flat(track.tangents[x.oi(k)])
			_emit("flyover_pier", Transform3D(Basis(x.ocross(k), Vector3.UP, -along), p))
			# The bearing seats follow the camber. The foundation stays
			# level and can be partially buried on the uphill side.
			if h > 4.4:
				var top := p - Vector3.UP * maxf(h - 0.48, 4.4)
				var footing := Transform3D(Basis(x.oside(k), Vector3.UP, -along), top)
				footings.append(footing)
				_emit("flyover_footing", footing)
			_collide(Vector3(4.0, h, 2.4), Transform3D(Basis(x.oside(k), Vector3.UP, -along), p - Vector3.UP * (h * 0.5 + 2.0)))


func _pier_clear(x: Crossing, k: int) -> bool:
	var p := x.op(k)
	var side := x.oside(k)
	for q in track.points:
		if q.y > p.y - 2.0:
			continue
		# The hammerhead spans the deck. Leave the lower road, kerbs and
		# parapets clear of its full width, including on the inside of a bend.
		var delta := q - p
		var nearest := side * clampf(delta.dot(side), -DECK_HALF, DECK_HALF)
		var d := delta - nearest
		if d.x * d.x + d.z * d.z < 11.0 * 11.0:
			return false
	return true


func _deck(x: Crossing, asset: String) -> void:
	var frames: Array[Transform3D] = []
	for k in range(x.first, x.last + 1):
		frames.append(x.deck_frame(k, 0.0, 1.0))
	_lay("deck", asset, frames)


func _parapets(x: Crossing, asset: String, height: float) -> void:
	for sd: int in [-1, 1]:
		# The road-side face is on the right of the laying direction.
		var frames: Array[Transform3D] = []
		for k in range(x.first, x.last + 1):
			frames.append(x.deck_frame(k, float(sd) * (DECK_HALF - PARAPET_THICK), -float(sd)))
		if sd > 0:
			frames.reverse()
		_lay("parapet", asset, frames)
		for i in frames.size() - 1:
			var a := frames[i].origin
			var b := frames[i + 1].origin
			var ortho := Basis((b - a).normalized(), Vector3.UP, frames[i].basis.z.lerp(frames[i + 1].basis.z, 0.5)).orthonormalized()
			_collide(Vector3((b - a).length() + 0.05, height + 0.4, PARAPET_THICK), Transform3D(ortho, (a + b) * 0.5 + Vector3.UP * (height - 0.4) * 0.5 - ortho.z * PARAPET_THICK * 0.5))


## Walls under both deck edges outside the abutments, so the embankment's end under
## the approach slab never shows from the side.
func _return_walls(x: Crossing, finish: String, drop: float, gap: Dictionary) -> void:
	for sd: int in [-1, 1]:
		var lat := float(sd) * (DECK_HALF - 0.05)
		var pieces: Array = []
		var ks := range(-x.reach, x.reach)
		if sd < 0:
			ks.reverse()
		for k: int in ks:
			var k0 := float(k if sd > 0 else k + 1)
			var k1 := float(k + 1 if sd > 0 else k)
			# Open between the abutments (or tunnel walls); a piece that straddles one is cut at it.
			var la := x.lat_u(x.deck_at(k0, lat))
			var lb := x.lat_u(x.deck_at(k1, lat))
			var ea := absf(la) - float(gap[1 if la > 0.0 else -1]) - 0.3
			var eb := absf(lb) - float(gap[1 if lb > 0.0 else -1]) - 0.3
			if ea < 0.0 and eb < 0.0:
				_lay_pieces("return wall", "wall_" + finish, pieces, true)
				pieces = []
				continue
			if ea < 0.0:
				k0 = lerpf(k0, k1, ea / (ea - eb))
			elif eb < 0.0:
				k1 = lerpf(k1, k0, eb / (eb - ea))
			if absf(k1 - k0) * MODULE < 0.15:
				continue
			var a := x.deck_frame(k0, lat, float(sd))
			var b := x.deck_frame(k1, lat, float(sd))
			a.origin.y -= drop
			b.origin.y -= drop
			pieces.append([a, b])
		_lay_pieces("return wall", "wall_" + finish, pieces, true)


func _girders(x: Crossing, gap: Dictionary, drop: float) -> void:
	for lat: float in [-7.2, -4.3, -1.45, 1.45, 4.3, 7.2]:
		var from := NAN
		var to := NAN
		var prev := 0.0
		for k in range(-x.reach, x.reach + 1):
			var lu := x.lat_u(x.deck_at(k, lat))
			var d := absf(lu) - (float(gap[1 if lu > 0.0 else -1]) + 0.75)
			if k > -x.reach and (prev > 0.0) != (d > 0.0):
				var kf := k - 1 + prev / (prev - d)
				if is_nan(from):
					from = kf
				else:
					to = kf
			prev = d
		if is_nan(from) or is_nan(to):
			continue
		# A joint at each end and at every deck joint between, so the girder bends with the deck.
		var frames: Array[Transform3D] = [x.deck_frame(from, lat, 1.0)]
		for k in range(int(ceil(from + 0.3)), int(floor(to - 0.3)) + 1):
			frames.append(x.deck_frame(k, lat, 1.0))
		frames.append(x.deck_frame(to, lat, 1.0))
		_lay("girder", "girder", frames)
		for end: float in [from + 0.2, to - 0.2]:
			var p := x.deck_at(end, lat)
			var bottom := p.y - 1.3
			var seat := x.deck_plane(p) - drop
			if bottom - seat > 0.05:
				var facing := x.side_u * (-1.0 if x.lat_u(p) > 0.0 else 1.0)
				var basis := Basis(Vector3.UP.cross(facing), Vector3.UP * (bottom - seat), facing)
				_emit("plinth", Transform3D(basis, Vector3(p.x, seat, p.z) - facing * 0.55))


## A skew arch: the vault runs along the lower road and each ring is sheared so its
## faces stay parallel to the upper road.
func _arch(x: Crossing) -> void:
	var across := x.tilted(x.dir_o / x.dir_o.dot(x.side_u))
	var half := (DECK_HALF - 0.45) / x.sin_a
	var count := maxi(1, int(ceil(2.0 * half / MODULE)))
	var step := 2.0 * half / count
	for i in count:
		var at := x.centre + x.dir_u * (-half + i * step)
		at.y = x.deck_plane(at) - 1.55
		_emit("arch_vault", Transform3D(Basis(across, Vector3.UP, x.tilted(-x.dir_u * step / MODULE)), at))
	for e: float in [-1.0, 1.0]:
		var out: Vector3 = x.dir_u * e
		var span_axis := x.tilted(x.dir_o / x.dir_o.dot(Vector3.UP.cross(out)))
		var at := x.centre + out * half
		at.y = x.deck_plane(at) - 1.55
		_emit("arch_face", Transform3D(Basis(span_axis, Vector3.UP, out), at))


# ---------------------------------------------------------------------------------------
# Tunnels


func _tunnel(x: Crossing) -> void:
	var spec := x.spec
	var cos_a := sqrt(maxf(1.0 - x.sin_a * x.sin_a, 0.0))
	var half_len := maxf((DECK_HALF + TUNNEL_EXTRA) / x.sin_a, DECK_HALF / x.sin_a + (TUNNEL_HALF + 1.0) * cos_a / x.sin_a + 3.0)
	var mp := mini(int(ceil(half_len / MODULE)), TRACE_REACH - 4)
	# The roof follows the lower road where it climbs towards a mouth, but never rises
	# into the deck: `limit` is the deck's underside wherever the deck is overhead.
	var limit := PackedFloat32Array()
	var crowns := PackedFloat32Array()
	limit.resize(2 * mp + 1)
	crowns.resize(2 * mp + 1)
	var flat_crown := INF
	for m in range(-mp, mp + 1):
		var lowest := INF
		for l: float in [-TUNNEL_HALF, -5.0, 0.0, 5.0, TUNNEL_HALF]:
			var dc := x.deck_coords(x.up(m) + x.uside(m) * l)
			if dc[2] and absf(dc[1]) < DECK_HALF + 2.0:
				lowest = minf(lowest, float(dc[0]))
		limit[m + mp] = lowest - ROOF_DEPTH
		flat_crown = minf(flat_crown, limit[m + mp])
	for i in crowns.size():
		crowns[i] = minf(limit[i], maxf(flat_crown, x.up(i - mp).y + ROOF_WANT))
	for i in range(1, crowns.size()):
		crowns[i] = minf(crowns[i], crowns[i - 1] + ROOF_SLOPE)
	for i in range(crowns.size() - 2, -1, -1):
		crowns[i] = minf(crowns[i], crowns[i + 1] + ROOF_SLOPE)
	x.headroom = INF
	_deck(x, "deck_slab")
	_parapets(x, spec["parapet"], PARAPET_HEIGHT)
	_return_walls(x, spec["wall"], 0.78, {-1: TUNNEL_HALF + 1.0, 1: TUNNEL_HALF + 1.0})
	for m in range(-mp, mp):
		var a := x.up(m)
		var b := x.up(m + 1)
		var ca := crowns[m + mp]
		var cb := crowns[m + 1 + mp]
		x.headroom = minf(x.headroom, minf(ca - a.y, cb - b.y))
		var mid := (a + b) * 0.5
		var wall_h := maxf(ca, cb) - mid.y + 1.0
		for sd: float in [-1.0, 1.0]:
			# Each box's inner face runs between the same two points as the lining's wall.
			var wa := a + x.uside(m) * sd * TUNNEL_HALF
			var wb := b + x.uside(m + 1) * sd * TUNNEL_HALF
			var wd := Crossing.flat(wb - wa)
			var at := (wa + wb) * 0.5 + wd.cross(Vector3.UP) * sd * 0.4
			at.y = mid.y - 1.0 + wall_h * 0.5
			_collide(Vector3(0.8, wall_h, Vector2(wb.x - wa.x, wb.z - wa.z).length() + 0.05), Transform3D(Basis(wd.cross(Vector3.UP), Vector3.UP, -wd), at))
	var rings: Array[Transform3D] = []
	for m in range(-mp, mp + 1):
		var p := x.up(m)
		rings.append(Transform3D(Basis(x.uside(m), Vector3.UP, -Crossing.flat(x.s.track.tangents[x.ui(m)])), Vector3(p.x, crowns[m + mp], p.z)))
	_lay("lining", spec["lining"], rings, RunBend.ALONG_NEG_Z)
	var half: float = spec["half"]
	for e: int in [-1, 1]:
		var m := e * mp
		var p := x.up(m)
		var crown := crowns[m + mp]
		var out := Crossing.flat(x.s.track.tangents[x.ui(m)]) * float(e)
		var right := Vector3.UP.cross(out)
		var portal := Transform3D(Basis(right, Vector3.UP, out), Vector3(p.x, crown, p.z))
		_emit(spec["portal"], portal)
		signs.portal(_root, e, portal, spec["portal"] == "portal_brick")
		var top := crown + HEAD
		for sd: float in [-1.0, 1.0]:
			var at: Vector3 = p + right * sd * (TUNNEL_HALF + half) * 0.5 - out * 0.4
			at.y = p.y - 1.0 + (top - p.y + 1.0) * 0.5
			_collide(Vector3(half - TUNNEL_HALF, top - p.y + 1.0, 1.9), Transform3D(Basis(right, Vector3.UP, out), at))
	for sd: int in [-1, 1]:
		x.trace(sd)
		var rim := {}
		for e: int in [-1, 1]:
			var m0 := e * mp
			var side := x.uside(m0) * float(sd)
			var base := x.up(m0)
			var top := crowns[m0 + mp] + HEAD
			var pts: Array[Vector3] = []
			var jamb := base + side * (half - 0.02)
			jamb.y = top
			pts.append(jamb)
			var w0: float = (x.wall_at[sd] as PackedFloat32Array)[m0 + TRACE_REACH]
			if x.has_wall(sd, m0) and w0 > half + 0.6:
				var corner := base + side * w0
				corner.y = top
				pts.append(corner)
			rim[m0] = pts[-1]
			var m := m0 + e
			var last := top
			while x.has_wall(sd, m):
				var p := x.wall_point(sd, m)
				p.y = minf(p.y, last)
				last = p.y
				rim[m] = p
				pts.append(p)
				m += e
			if pts.size() < 2:
				continue
			if e < 0:
				pts.reverse()
			var zone := PackedByteArray()
			zone.resize(pts.size())
			_wall_line(pts, zone, sd, spec["wall"], true, 0 if e > 0 else pts.size() - 1)
		_embankment(x, sd, rim, crowns)
	x.cover_half = mp * MODULE
	x.cover_ceiling = crowns[mp] - x.up(0).y - (ARCH_RISE * 0.5 if spec["lining"] != "lining_box" else 0.0)
	x.cover_wall = TUNNEL_HALF
	_lamps_for(x, mp, crowns[mp], spec["lamp"])


func _lamps_for(x: Crossing, mp: int, crown: float, colour: Color) -> void:
	for f: float in [-0.62, 0.0, 0.62]:
		var p := x.up(int(round(mp * f)))
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(p.x, crown - 1.1, p.z)
		lamp.omni_range = 26.0
		lamp.omni_attenuation = 1.3
		lamp.light_color = colour
		lamp.shadow_enabled = false
		lamp.light_specular = 0.4
		lamp.light_cull_mask = Graphics.ALL_LAYERS
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 220.0
		lamp.distance_fade_length = 60.0
		_root.add_child(lamp)
		_lamps.append(lamp)
	_set_lamps()


func set_lighting(preset: SkyPreset) -> void:
	_lamp_energy = preset.lamp_energy
	if signs != null:
		signs.set_lighting(preset)
	_set_lamps()


func _set_lamps() -> void:
	for lamp in _lamps:
		lamp.light_energy = lerpf(1.1, 3.6, clampf(_lamp_energy / 70.0, 0.0, 1.0))


# ---------------------------------------------------------------------------------------
# Walls


## A wall along `pts` (front-top corners, in order of increasing station). Its face
## turns to the lower road. `zone` marks the points under the deck, which get no coping.
func _wall_line(pts: Array[Vector3], zone: PackedByteArray, sd: int, finish: String, collide: bool, skip_post := -1, name := "wall") -> void:
	if pts.size() < 2:
		return
	var order := range(pts.size())
	if sd > 0:
		order.reverse()
	var line: Array[Vector3] = []
	for o: int in order:
		line.append(pts[o])
	# Mitred at every bend, so the wall and its coping keep their thickness round it.
	var joints := RunBend.mitred(line)
	var walls: Array = []
	var copings: Array = []
	for oi in order.size() - 1:
		var ia: int = order[oi]
		var ib: int = order[oi + 1]
		var a := pts[ia]
		var b := pts[ib]
		var open := zone[ia] == 0 and zone[ib] == 0
		var flat_len := Vector2(b.x - a.x, b.z - a.z).length()
		var count := maxi(1, int(round(flat_len / MODULE)))
		for i in count:
			var p := a.lerp(b, float(i) / count)
			var q := a.lerp(b, float(i + 1) / count)
			if zone[ia] != zone[ib]:
				# The step from the bearing shelf up to the wing wall happens at a pilaster.
				p.y = maxf(a.y, b.y) if open else minf(a.y, b.y)
				q.y = p.y
			var piece := [_between(joints[oi], joints[oi + 1], float(i) / count, p), _between(joints[oi], joints[oi + 1], float(i + 1) / count, q)]
			walls.append(piece)
			if open:
				copings.append(piece)
			elif not copings.is_empty():
				_lay_pieces("coping", "coping", copings, true)
				copings = []
		if collide:
			var dir := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
			var basis := Basis(dir, Vector3.UP, dir.cross(Vector3.UP))
			var top := maxf(a.y, b.y)
			# Where the wall turns away from the road its back runs on past the corner; the
			# box goes with it, so the boxes of the two walls leave no notch between them.
			var before := maxf(0.0, WALL_THICK * joints[oi].basis.z.dot(dir))
			var after := maxf(0.0, -WALL_THICK * joints[oi + 1].basis.z.dot(dir))
			var mid := Vector3((a.x + b.x) * 0.5, top - WALL_DEPTH * 0.5, (a.z + b.z) * 0.5) + dir * (after - before) * 0.5
			_collide(Vector3(flat_len + before + after + 0.1, WALL_DEPTH, WALL_THICK), Transform3D(basis, mid - basis.z * WALL_THICK * 0.5))
	_lay_pieces(name, "wall_" + finish, walls, true)
	_lay_pieces("coping", "coping", copings, true)
	for i in pts.size():
		var edge := i == 0 or i == pts.size() - 1
		var step := not edge and (zone[i] != zone[i - 1] or zone[i] != zone[i + 1]) and zone[i] == 0
		var post := edge or step or (zone[i] == 0 and i % 4 == 0 and finish != "concrete")
		if not post or i == skip_post:
			continue
		var j := clampi(i + (-1 if sd > 0 else 1), 0, pts.size() - 1)
		var j0 := i if j != i else clampi(i - (-1 if sd > 0 else 1), 0, pts.size() - 1)
		var d := Vector3(pts[j].x - pts[j0].x, 0.0, pts[j].z - pts[j0].z).normalized()
		var p := pts[i]
		if step:
			p.y = maxf(p.y, maxf(pts[i - 1].y, pts[i + 1].y))
		_emit("pilaster_" + finish, Transform3D(Basis(d, Vector3.UP, d.cross(Vector3.UP)), p))


## One strip per side, including half the tunnel roof. Rows follow the lower
## road's cross sections instead of the normals of the zig-zagging wing walls.
## This keeps neighbouring rows in order even around a sharp return. The roof
## and the bank share their last/first vertex, including at the portal corner.
func _embankment(x: Crossing, sd: int, rim: Dictionary, crowns := PackedFloat32Array()) -> void:
	var mp := crowns.size() / 2 if not crowns.is_empty() else -1
	var prev := PackedVector3Array()
	for m in range(-TRACE_REACH, TRACE_REACH + 1):
		var roof := absi(m) <= mp
		if not roof and not rim.has(m):
			prev.clear()
			continue
		var base := x.up(m)
		var side := x.uside(m) * float(sd)
		# At a very skew bridge the first traced wall can start at m == 0.
		var end := 0
		if m <= -mp and not rim.has(m - 1):
			end = -1
		elif m >= mp and not rim.has(m + 1):
			end = 1
		var shoulder: Vector3
		if rim.has(m):
			# Start inside the concrete, just below the coping.
			shoulder = rim[m] + side * (WALL_THICK * 0.55) - Vector3.UP * 0.16
		else:
			shoulder = base + side * float(x.spec["half"])
		var row := PackedVector3Array()
		if roof:
			var crown := crowns[m + mp]
			# A skew crossing can end at a bare jamb, without a wing wall.
			# Keep its edge just inside the headwall, including the end fan.
			if absi(m) == mp:
				var inset := Crossing.flat(track.tangents[x.ui(m)]) * (0.32 * signi(m))
				base -= inset
				shoulder -= inset
				var half: float = x.spec["half"]
				if end != 0 or (shoulder - base).dot(side) < half + WALL_THICK:
					shoulder = base + side * (half - (0.25 if end != 0 else 0.02))
			var fill := crown + lerpf(ROOF_DEPTH, HEAD - 0.85, smoothstep(mp - 4.0, mp, absf(m)))
			for j in ROOF_COLS + 1:
				var q := base.lerp(shoulder, float(j) / ROOF_COLS)
				var dc := x.deck_coords(q)
				var clearance := smoothstep(DECK_HALF, DECK_HALF + 3.0, absf(dc[1])) if dc[2] else 1.0
				q.y = lerpf(float(dc[0]) - 0.4, fill, clearance)
				row.append(q)
			shoulder = row[-1]
		else:
			if end != 0 and rim.has(m - end):
				# Sit within the last post even when the wing wall turns
				# sharply away from the road at the final station.
				var inward := Crossing.flat(rim[m - end] - rim[m])
				var back := inward.cross(Vector3.UP) * float(-sd * end)
				shoulder = rim[m] + inward * 0.2 + back * 0.3 - Vector3.UP * 0.16
			row.append(shoulder)
		# Sample the whole footprint. Ease out to the actual hillside, then
		# bury the perimeter beyond the blend to allow for the terrain's coarser LOD.
		var foot := shoulder + side * BANK_WIDTH
		var far_y := minf(shoulder.y, track.surface_height(foot.x, foot.z))
		for j in range(1, BANK_WIDTH + 1):
			var q := shoulder + side * j
			var ground := track.surface_height(q.x, q.z)
			var t := float(j) / BANK_WIDTH
			var grade := lerpf(shoulder.y, far_y, smoothstep(0.0, 1.0, t))
			q.y = lerpf(grade, ground - 0.2, smoothstep(0.45, 0.92, t))
			if j == BANK_WIDTH:
				q.y = ground - 1.0
			if absf((q - x.centre).dot(x.side_o)) < DECK_HALF + 6.0:
				var dc := x.deck_coords(q)
				if dc[2] and absf(dc[1]) < DECK_HALF + 1.0:
					q.y = minf(q.y, float(dc[0]) - 0.4)
			row.append(q)
		if end != 0:
			_round_end(row, Crossing.flat(track.tangents[x.ui(m)]) * end)
		if not prev.is_empty():
			_join_rows(prev, row)
			if track.surfaces.grass != null:
				_bank_grass(x, prev, row)
		prev = row


## Roll the open end down around the last post. The only vertical
## edge is hidden inside the post, all the rest finish underground.
func _round_end(row: PackedVector3Array, along: Vector3) -> void:
	var last := row
	for k in range(1, 6):
		var toe := PackedVector3Array()
		var t := k / 5.0
		for j in BANK_WIDTH + 1:
			var q := row[-BANK_WIDTH - 1 + j] + along * t * minf(1.4 * j, 6.0)
			var ground := track.surface_height(q.x, q.z)
			q.y = lerpf(q.y, ground - 0.55, smoothstep(0.0, 1.0, t))
			# The end fan can turn across a steep cut for another road.
			# Keep its exposed toe buried just like the straight rows.
			if j == BANK_WIDTH:
				q.y = ground - 1.0
			toe.append(q)
		_join_rows(last, toe)
		last = toe


## Reuse the verge's clumps on the new soil. Skip buried rows and steep
## or twisted patches where bilinear roots could float above a triangle.
func _bank_grass(x: Crossing, a: PackedVector3Array, b: PackedVector3Array) -> void:
	for j in range(3, mini(a.size(), b.size()) - 1):
		var p := a[-j]
		var u := b[-j] - p
		var v := a[-j - 1] - p
		var basis := Basis(u, Vector3.UP, v)
		var delta := b[-j - 1] - b[-j] - v
		if absf(basis.determinant()) < 1.0 or u.length() > 3.2 or absf(v.y) > 0.8 or delta.length() > 0.2:
			continue
		var mid := p + 0.5 * (u + v)
		if mid.y < track.surface_height(mid.x, mid.z) + 0.1:
			continue
		# No patches under the deck or poking through the footway.
		var dc := x.deck_coords(mid)
		if dc[2] and absf(dc[1]) < DECK_HALF + 0.5:
			continue
		var warp := basis.inverse() * delta
		_tufts.append(Transform3D(basis, p))
		_warps.append(Color(warp.x, warp.y, warp.z, 15.0 + (hash(p) & 127) / 128.0))


func _join_rows(a: PackedVector3Array, b: PackedVector3Array) -> void:
	# Index inwards from the toe so a portal row joins both the narrower
	# approach (bank only) and the next tunnel row (bank plus roof).
	for j in range(1, mini(a.size(), b.size())):
		_turf_triangle(a[-j], a[-j - 1], b[-j - 1])
		_turf_triangle(a[-j], b[-j - 1], b[-j])


## Carries each parapet on to the trackside barrier line, which stops short of the
## crossing, with concrete barriers that swing out from the deck edge.
func link_barriers(furniture: TrackFurniture) -> void:
	for k: int in _deck_ends:
		var ends: Vector2i = _deck_ends[k]
		_items = {}
		_bent = {}
		_crossing = k / 5
		_root = get_child(1 + k / 5)
		_rng.seed = hash([track.layout_hash(), k, 331])
		for sd: int in [-1, 1]:
			for e: int in [-1, 1]:
				var inner := DECK_HALF - PARAPET_THICK
				var start := ends.x if e < 0 else ends.y
				var count := 7
				var target := inner + 2.5
				var join_decks := false
				var has_line := furniture != null and furniture.line_kind.has(sd)
				for j in range(46 if has_line else count + 1):
					var idx := posmod(start + e * j, _n)
					# The deck mask stops DECK_OVERLAP points short of the parapet.
					# Never search through another deck: the terrain there is the
					# road below, so a ground-level link would block that road.
					if track.on_deck(posmod(idx + e * DECK_OVERLAP, _n)):
						count = j
						target = inner
						join_decks = true
						break
					# A descending flyover can go straight under the next
					# bridge. Stop at its wall instead of climbing the bank
					# to a distant trackside barrier on the other side.
					if _lower_walls[sd][idx] == 1:
						count = maxi(2, j + 1)
						target = inner
						break
					if has_line and (furniture.line_kind[sd] as PackedByteArray)[idx] != 0:
						count = j
						target = (furniture.line_d[sd] as PackedFloat32Array)[idx]
						break
				# Only the forward end builds a shared link between two decks.
				if count == 0 or (join_decks and e < 0) or (not join_decks and count == 1):
					continue
				var pts: Array[Vector3] = []
				var first_face := Vector3.ZERO
				var last_face := Vector3.ZERO
				for j in count + 1:
					var idx := posmod(start + e * j, _n)
					var side := Crossing.flat(track.tangents[idx]).cross(Vector3.UP)
					var q := track.points[idx] + side * float(sd) * lerpf(inner, target, smoothstep(0.0, 1.0, float(j) / count))
					if j == 0 or (join_decks and j == count):
						# Match the bank and end section of each adjoining parapet.
						var face := (side + Vector3.UP * track.bank[idx]) * -float(sd)
						if j == 0:
							first_face = face
						else:
							last_face = face
						q.y = track.points[idx].y + track.bank[idx] * float(sd) * inner
					else:
						# On the lower of the ground under its face and under its back, so
						# it never hangs over the embankment's slope.
						var back := q + side * float(sd) * 0.6
						q.y = minf(track.surface_height(q.x, q.z), track.surface_height(back.x, back.z))
					q.y -= 0.04
					pts.append(q)
				# Lay with the road on the right of the direction of travel.
				if (e > 0) == (sd > 0):
					pts.reverse()
					_barrier_line(pts, last_face, first_face)
				else:
					_barrier_line(pts, first_face, last_face)
		_flush()


## A nonzero face fixes that end joint to a parapet. The other joints settle onto the ground.
func _barrier_line(pts: Array[Vector3], first_face: Vector3, last_face: Vector3) -> void:
	var length := 0.0
	for i in pts.size() - 1:
		length += pts[i].distance_to(pts[i + 1])
	var count := maxi(1, int(round(length / BARRIER_TILE)))
	var tile := length / count
	var at := 0
	var run := 0.0
	var line: Array[Vector3] = [pts[0]]
	for t in range(1, count + 1):
		var want := tile * t
		while at < pts.size() - 2 and run + pts[at].distance_to(pts[at + 1]) < want:
			run += pts[at].distance_to(pts[at + 1])
			at += 1
		var seg := pts[at].distance_to(pts[at + 1])
		line.append(pts[at].lerp(pts[at + 1], clampf((want - run) / maxf(seg, 0.001), 0.0, 1.0)))
	var joints := RunBend.mitred(line)
	if first_face != Vector3.ZERO:
		joints[0].basis.z = first_face
	if last_face != Vector3.ZERO:
		joints[count].basis.z = last_face
	# A tile is straight between its joints: where the ground dips under its middle, both
	# joints go down until it rests on it.
	for pass_i in 2:
		for t in count:
			var mid := line[t].lerp(line[t + 1], 0.5)
			var back := mid - joints[t].basis.z.lerp(joints[t + 1].basis.z, 0.5).normalized() * 0.6
			var over := mid.y + 0.04 - minf(track.surface_height(mid.x, mid.z), track.surface_height(back.x, back.z))
			if over <= 0.0:
				continue
			var fixed_start := t == 0 and first_face != Vector3.ZERO
			var fixed_end := t + 1 == count and last_face != Vector3.ZERO
			if not fixed_start:
				line[t].y -= over * (2.0 if fixed_end else 1.0)
			if not fixed_end:
				line[t + 1].y -= over * (2.0 if fixed_start else 1.0)
	for j in joints.size():
		joints[j].origin = line[j]
	var pieces: Array = []
	var assets: Array = []
	for t in count:
		pieces.append([joints[t], joints[t + 1]])
		assets.append(["concrete_barrier", "concrete_barrier_b", "concrete_barrier_c"][_rng.randi() % 3])
		var d := line[t + 1] - line[t]
		var dir := Vector3(d.x, 0.0, d.z).normalized()
		var front := dir.cross(Vector3.UP)
		_collide(Vector3(d.length() + 0.05, 1.4, 0.6), Transform3D(Basis(dir, Vector3.UP, front), (line[t] + line[t + 1]) * 0.5 + Vector3.UP * 0.5 - front * 0.3))
	_lay_pieces("barrier link", assets, pieces, false, BARRIER_TILE)


# ---------------------------------------------------------------------------------------
# Pieces


## The deck module with its footways widened inwards to the road's edge. The kit's
## footway starts 7.5 m from the centre line, but the road mesh ends at HALF_WIDTH and
## kerbs only run through corners, which left the deck open to the road or tunnel below
## along a 1 m slot each side. The footway's inner edge is moved under the road's edge.
static func deck_mesh(mesh: Mesh) -> Mesh:
	var key := mesh.get_instance_id()
	if _deck_meshes.has(key):
		return _deck_meshes[key]
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in verts.size():
			if absf(absf(verts[i].z) - KIT_FOOTWAY_EDGE) < 0.06 and verts[i].y > -0.1:
				verts[i].z = signf(verts[i].z) * FOOTWAY_EDGE
		arrays[Mesh.ARRAY_VERTEX] = verts
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(s, mesh.surface_get_material(s))
	_deck_meshes[key] = out
	return out


## Lays one module between each pair of consecutive joint frames.
func _lay(name: String, asset: String, frames: Array[Transform3D], axis := RunBend.ALONG_X) -> void:
	var pieces: Array = []
	for i in frames.size() - 1:
		pieces.append([frames[i], frames[i + 1]])
	_lay_pieces(name, asset, pieces, false, MODULE, axis)


## Lays a run of modules, each bent between its own two joint frames ([a, b]). `asset`
## is one name for the whole run or an Array with a name per piece.
func _lay_pieces(name: String, asset: Variant, pieces: Array, deep := false, length := MODULE, axis := RunBend.ALONG_X) -> void:
	if pieces.is_empty():
		return
	var rec: Array = []
	for i in pieces.size():
		var which: String = asset[i] if asset is Array else asset
		var key := [which, axis, length]
		if not _bent.has(key):
			_bent[key] = []
		var piece: Array = pieces[i]
		# UV2 carries the actual foot and cap heights through the bend. A
		# chunk's local y can be several metres off on a sloping retaining wall.
		if which in ["wall_concrete", "parapet_concrete"] or which in DECKS:
			piece = [piece[0], piece[1], _levels(which, piece[0]), _levels(which, piece[1])]
		(_bent[key] as Array).append(piece)
		rec.append([which, pieces[i][0], pieces[i][1], axis, length])
	runs.append({"crossing": _crossing, "name": name, "deep": deep, "pieces": rec})


func _levels(asset: String, frame: Transform3D) -> Vector2:
	var p := frame.origin
	if asset == "wall_concrete":
		return Vector2(track.surface_height(p.x, p.z), p.y)
	return Vector2(p.y, p.y + 0.9)


## The joint frame a fraction `t` of the way from frame a to frame b, moved to `origin`.
static func _between(a: Transform3D, b: Transform3D, t: float, origin: Vector3) -> Transform3D:
	return Transform3D(Basis(a.basis.x.lerp(b.basis.x, t), a.basis.y.lerp(b.basis.y, t), a.basis.z.lerp(b.basis.z, t)), origin)


func _emit(asset: String, xf: Transform3D) -> void:
	if not _items.has(asset):
		_items[asset] = []
	(_items[asset] as Array).append(xf)


func _turf_triangle(a: Vector3, b: Vector3, c: Vector3) -> void:
	# Godot uses clockwise fronts. Generate smooth upward normals once
	# after welding the common edges of the roof, shoulders and end fans.
	if _turf == null:
		_turf = SurfaceTool.new()
		_turf.begin(Mesh.PRIMITIVE_TRIANGLES)
	var flip := (b - a).cross(c - a).y > 0.0
	_turf.add_vertex(a)
	_turf.add_vertex(c if flip else b)
	_turf.add_vertex(b if flip else c)


func _collide(size: Vector3, xf: Transform3D) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = xf
	_body.add_child(cs)


## Turns the crossing's pieces into one MultiMesh per asset and detail level.
func _flush(pacer: BuildPacer = null) -> void:
	var names := _items.keys()
	for key: Array in _bent:
		if not names.has(key[0]):
			names.append(key[0])
	await track.fetch(FurnitureCatalog.paths_of(names))
	for asset: String in _items:
		var xfs: Array = _items[asset]
		var begin := 0.0
		for l in FurnitureCatalog.LODS:
			var mesh: Mesh = FurnitureCatalog.asset(asset).get("lod%d" % l)
			var end: float = LOD_RANGE[l]
			if mesh == null:
				continue
			FurnitureMaterials.fix_mesh(mesh, asset)
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.use_custom_data = asset in ["portal_box", "pilaster_concrete", "flyover_pier", "flyover_footing"]
			# As with the barrier trims, Compatibility needs white instance
			# colours alongside custom data to preserve the baked vertex AO.
			mm.use_colors = mm.use_custom_data and RenderingServer.get_current_rendering_method() == "gl_compatibility"
			mm.instance_count = xfs.size()
			for i in xfs.size():
				mm.set_instance_transform(i, xfs[i])
				if mm.use_custom_data:
					var p: Vector3 = xfs[i].origin
					var top := p.y
					match asset:
						"portal_box": top += HEAD
						"pilaster_concrete": top += 0.25
						"flyover_pier": top -= 1.64
					var levels := Color(track.surface_height(p.x, p.z), top, 0.0, 0.0)
					if asset == "flyover_footing":
						# Carry the slope in the spare channels so the splash
						# line climbs the side of the cap with the ground.
						levels.b = (track.surface_height(p.x + 2.0, p.z) - track.surface_height(p.x - 2.0, p.z)) * 0.25
						levels.a = (track.surface_height(p.x, p.z + 2.0) - track.surface_height(p.x, p.z - 2.0)) * 0.25
					mm.set_instance_custom_data(i, levels)
					if mm.use_colors:
						mm.set_instance_color(i, Color.WHITE)
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			# Roofs are modelled from below only, so they shadow from both faces.
			var roof := asset == "arch_vault"
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if roof else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			mi.set_meta("gfx_lod", [begin, end])
			_root.add_child(mi)
			_apply_lod(mi)
			begin = end
	for key: Array in _bent:
		var pieces: Array = _bent[key]
		var begin := 0.0
		for l in FurnitureCatalog.LODS:
			var mesh: Mesh = FurnitureCatalog.asset(key[0]).get("lod%d" % l)
			var end: float = LOD_RANGE[l]
			if mesh == null or DisplayServer.get_name() == "headless":
				continue
			FurnitureMaterials.fix_mesh(mesh, key[0])
			if key[0] in DECKS:
				mesh = deck_mesh(mesh)
			for from in range(0, pieces.size(), BAKE_CHUNK):
				if pacer != null and pacer.due():
					await pacer.frame()
				var chunk := pieces.slice(from, from + BAKE_CHUNK)
				var origin: Vector3 = (chunk[chunk.size() / 2][0] as Transform3D).origin
				var mi := MeshInstance3D.new()
				mi.mesh = RunBend.bake(mesh, chunk, key[1], key[2], origin)
				mi.position = origin
				var roof: bool = (key[0] as String).begins_with("lining_") or key[0] in ["deck_slab", "steel_deck"]
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if roof else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				mi.set_meta("gfx_lod", [begin, end])
				_root.add_child(mi)
				_apply_lod(mi)
			begin = end
	if pacer != null and pacer.due():
		await pacer.frame()
	if _turf != null:
		_finish_ground()


func _finish_ground() -> void:
	_turf.index()
	_turf.generate_normals()
	var arrays := _turf.commit_to_arrays()
	_turf = null
	# Fade the last centimetres into the terrain's central-difference normals.
	# UV2.x tells the terrain shader how far above the lower road this soil is.
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var depth := PackedVector2Array()
	for i in verts.size():
		var p := verts[i]
		var h := p.y - track.surface_height(p.x, p.z)
		depth.append(Vector2(h, 0.0))
		if h < 0.5:
			var dx := track.surface_height(p.x - 1.0, p.z) - track.surface_height(p.x + 1.0, p.z)
			var dz := track.surface_height(p.x, p.z - 1.0) - track.surface_height(p.x, p.z + 1.0)
			var n := Vector3(dx, 2.0, dz).normalized()
			normals[i] = n.lerp(normals[i], smoothstep(0.0, 0.5, h)).normalized()
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV2] = depth
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	mi.mesh = mesh
	mi.material_override = track.surfaces.terrain_material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	_root.add_child(mi)
	if not _tufts.is_empty():
		track.surfaces.grass.plant_bank(_tufts, _warps)
		_tufts.clear()
		_warps.clear()


func _apply_lod(mi: GeometryInstance3D) -> void:
	var m: Array = mi.get_meta("gfx_lod")
	TrackFurniture.fade_range(mi, Graphics.scaled_range(m[0], LOD_RANGE[2]), Graphics.scaled_range(m[1], LOD_RANGE[2]))


func apply_graphics() -> void:
	for root in get_children():
		for child in root.get_children():
			if child is GeometryInstance3D and child.has_meta("gfx_lod"):
				_apply_lod(child)
