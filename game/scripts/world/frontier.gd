class_name Frontier
extends Node3D
## The natural edge of the world: a sea coast, cliffs, mountains, forest, a lake and a
## canyon wrapped round the runway, the lot and the circuit's landscape. The shape comes
## from racer_core::frontier, so it fits any drawn track. This builds its meshes and its solid
## ground, and answers how far out a car is (see BoundsGuard). No invisible wall holds a car
## in: rock faces, the canyon and deep water do.

## Shared by the biomes() arrays.
enum Biome { COAST, SEA_CLIFF, MOUNTAIN, FOREST, LAKE, CANYON }

const SEED := 7
## Finest ground spacing (metres), and on phones and the web.
const CELL := 4.0
const LITE_CELL := 16.0
## Phones and the web pay more for a draw call than for hidden triangles, so there the
## tiles join up into squares this wide.
const LITE_TILE := 3000.0
## How far a camera must see for the land to meet the sky.
const VIEW_FAR := 12000.0
## Left out of the phone and web builds, like all of tools/.
const HD_DIR := "res://tools/frontier"
const SCANS := ["sandstone", "limestone", "seacliff", "scree", "beach", "redsoil"]

var native := NativeFrontier.new()
var land_material: ShaderMaterial
var water_material: ShaderMaterial
var _shapes: Array[Shape3D] = []
var scatter: FrontierScatter
var shore: FrontierShore
var wake: FrontierWake
var _night := false


## The circuit's own meadow ends just outside its woods.
static func tended(landscape: Rect2) -> Rect2:
	return landscape.grow(Woodland.BORDER - RaceTrack.TERRAIN_MARGIN + 6.0)


## `landscape` is the ground RaceTrack draws, its margin included.
func build(landscape: Rect2, pacer: BuildPacer = null) -> void:
	name = "Frontier"
	var cuts: Array[Rect2] = [Playground.RUNWAY_RECT, Playground.TAXIWAY_RECT, Playground.PAD_RECT]
	var areas: Array[Rect2] = [Playground.RUNWAY_RECT, Playground.PAD_RECT, landscape]
	native.begin(areas, cuts, LITE_CELL if Graphics.mobile() or Graphics.web() else CELL, SEED)
	while not native.step(pacer.slice_ms() if pacer != null else 0.0):
		await pacer.frame()
	_materials()
	await _tiles("Land", native.land_count(), native.land_tile, land_material, pacer)
	await _tiles("Water", native.water_count(), native.water_tile, water_material, pacer)
	for i in native.ground_count():
		_body("FrontierGround%d" % i, native.ground_piece(i), Car.GROUND_LAYER, pacer != null)
		if pacer != null and pacer.due():
			await pacer.frame()
	var meadow := ProvingGround.meadow(native.meadow_faces())
	var track := get_parent() as RaceTrack
	var home := tended(landscape)
	for material: ShaderMaterial in [meadow.material_override, land_material, track.surfaces.terrain_material]:
		material.set_shader_parameter("tended", Vector4(home.position.x, home.position.y, home.end.x, home.end.y))
	add_child(meadow)
	native.drop_meshes()
	scatter = FrontierScatter.new()
	await scatter.build(self, landscape, pacer)
	shore = FrontierShore.new()
	add_child(shore)
	await shore.build(self, Playground.RUNWAY_RECT.merge(landscape), pacer)


func _materials() -> void:
	land_material = ShaderMaterial.new()
	for key: String in ["meadow_ar", "lawn_ar", "rock_ar"]:
		land_material.set_shader_parameter(key, TrackSurfaces.texture(key))
	var noise := load(TrackSurfaces.LITE_DIR + "/noise.webp")
	land_material.set_shader_parameter("noise_map", noise)
	water_material = ShaderMaterial.new()
	water_material.set_shader_parameter("noise_map", noise)
	wake = FrontierWake.new(water_material)
	add_child(wake)
	_shade()


## The scanned textures, the 3D trees and the finer water are for the desktop's upper tiers.
func apply_graphics() -> void:
	_shade()
	scatter.apply_graphics()
	shore.apply_graphics()


func set_lighting(preset: SkyPreset) -> void:
	_night = preset.key == "night"
	var haze := 0.7 if preset.fog_depth_begin >= 0.0 else 1.0 - exp(-preset.fog_density * 1000.0)
	land_material.set_shader_parameter("haze", haze)
	water_material.set_shader_parameter("haze", haze)
	_shade()
	scatter.set_lighting(preset)
	shore.set_haze(haze)


func _shade() -> void:
	var detail := ""
	if Graphics.realistic():
		detail = "FRONTIER_HD"
		if land_material.get_shader_parameter("litter_ar") == null:
			for key: String in SCANS:
				land_material.set_shader_parameter(key + "_ar", load("%s/%s_ar.webp" % [HD_DIR, key]))
				land_material.set_shader_parameter(key + "_nh", load("%s/%s_nh.webp" % [HD_DIR, key]))
			land_material.set_shader_parameter("litter_ar", TrackSurfaces.texture("dirt_ar"))
			land_material.set_shader_parameter("litter_nh", TrackSurfaces.texture("dirt_nh"))
	land_material.shader = Graphics.shader("res://scripts/world/frontier_land.gdshader", false, detail)
	water_material.shader = water_shader(_night)


## The night scene's fog is black, so its water draws without fog.
func water_shader(night: bool) -> Shader:
	var detail := "FRONTIER_HD" if Graphics.realistic() else ""
	return Graphics.shader("res://scripts/world/frontier_water.gdshader", false, detail + (" CLEAR_AIR" if night else ""))


func _tiles(title: String, count: int, part: Callable, material: Material, pacer: BuildPacer) -> void:
	var light := Graphics.mobile() or Graphics.web()
	var joined := {}
	for i in count:
		var mesh := _mesh(part.call(i))
		if light:
			var at := mesh.get_aabb().get_center() / LITE_TILE
			var key := Vector2i(floori(at.x), floori(at.z))
			if not joined.has(key):
				joined[key] = SurfaceTool.new()
			joined[key].append_from(mesh, 0, Transform3D.IDENTITY)
		else:
			_show("%s%d" % [title, i], mesh, material)
		if pacer != null and pacer.due():
			await pacer.frame()
	for key: Vector2i in joined:
		_show("%s %d %d" % [title, key.x, key.y], joined[key].commit(), material)
		if pacer != null and pacer.due():
			await pacer.frame()


func _mesh(part: Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = part[0]
	arrays[Mesh.ARRAY_NORMAL] = part[1]
	arrays[Mesh.ARRAY_COLOR] = part[2]
	arrays[Mesh.ARRAY_TEX_UV] = part[3]
	arrays[Mesh.ARRAY_INDEX] = part[4]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _show(title: String, mesh: ArrayMesh, material: Material) -> void:
	mesh.surface_set_material(0, material)
	var mi := MeshInstance3D.new()
	mi.name = title
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## The solid ground, for a worker to cook (see RaceTrack.prepare_terrain_space).
func shapes() -> Array[Shape3D]:
	return _shapes


## `cook` readies the shape for Jolt now, inside this slice of a paced build. All of them
## at once, on entering the tree, would hold the frame.
func _body(title: String, faces: PackedVector3Array, layer: int, cook: bool) -> void:
	var body := StaticBody3D.new()
	body.name = title
	body.collision_layer = layer
	body.collision_mask = 0
	var shape := ConcavePolygonShape3D.new()
	# The scanned rocks are shells with thin places.
	shape.backface_collision = layer == Car.WALL_LAYER
	# Rock takes speed off a car that scrapes along it, but doesn't let it climb.
	body.physics_material_override = PhysicsMaterial.new()
	body.physics_material_override.friction = Playground.WALL_FRICTION
	shape.set_faces(faces)
	_shapes.append(shape)
	if cook:
		RaceTrack.cook_now(shape)
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	add_child(body)
