class_name TrackSurfaces
extends Node3D

const HD_DIR := "res://env/hd/surfaces"
const LITE_DIR := "res://env/surfaces"
const ROAD_LIFT := 0.012
const CURB_STEP := 0.125
const CURB_COLUMNS := 10
const CURB_TILE := 64.0
const CURB_HEIGHT := 0.028
const CURB_BLOCK := 1.0
const CURB_SKIRT := 0.08
const FIELD_CELL := 0.5
const PIT_STEP := 0.5
const PIT_COLUMNS := 26
const PIT_PROFILE_STEP := 0.5
const DATA_ROWS := 4
const MATERIALS := ["asphalt", "patch", "lawn", "meadow", "dry", "dirt", "rock", "gravel", "turf"]
## The web build's daylight colours for the ground (Graphics.web_palette), set as
## material parameters, so the shaders and the native apps are untouched. Thin,
## bright, saturated patterns show every jaggy and shimmer the web has left, so
## these are calmer than the shaders' own, after the two web games the owner
## benchmarks against:
## - The lawn and meadow use a muted olive tint and subdued mowing marks.
## - Kerb and run-off red is a dark brick red. Raising its green, as ragingbot's
##   (0.44, 0.034, 0.03) does, turns it orange under this sun. The kerb white is
##   ragingbot's off-white.
## - The lines are a warm grey, which still reads as white paint: the tonemapper
##   squeezes the top of the range, so anything brighter looks no calmer than
##   pure white. The pit-box yellow is an ochre to match.
## The night keeps the shaders' values, which look right under the floodlights.
const WEB_DAY := {
	"terrain": {
		"lawn_tint": Color(0.585, 0.625, 0.84),
		"meadow_tint": Color(0.68, 0.66, 0.86),
		"mow_contrast": 0.03,
		"runoff_a": Vector3(0.5, 0.49, 0.46),
		"runoff_b": Vector3(0.26, 0.012, 0.014),
	},
	"curb": {
		"red_paint": Vector3(0.26, 0.012, 0.014),
		"white_paint": Vector3(0.62, 0.61, 0.57),
	},
	"road": {
		"paint_white": Color("#a6a198"),
		"box_yellow": Color("#bf8a30"),
	},
}

var track: RaceTrack
var road_material := ShaderMaterial.new()
var road_far_material := ShaderMaterial.new()
var curb_material := ShaderMaterial.new()
var terrain_material := ShaderMaterial.new()
var data_image: Image
var data_texture: ImageTexture
var s_at := PackedFloat32Array()
var marks: TyreMarks
var grass: VergeGrass
var pit := PackedFloat32Array()
var pad := PackedFloat64Array()
var kerbs := PackedByteArray()
# Distance from each kerb sample to both ends of its strip and taper length.
var _kerb_span := PackedVector3Array()
var _kerb_profile := PackedFloat32Array()
var _after_rain := false
var _metal_rays := false


func _init() -> void:
	apply_graphics()
	var noise := load(LITE_DIR + "/noise.webp")
	for m: ShaderMaterial in [road_material, curb_material, terrain_material]:
		m.set_shader_parameter("noise_map", noise)
		for key: String in MATERIALS:
			m.set_shader_parameter(key + "_ar", texture(key + "_ar"))
			if key != "dry":  # The shaders use only its colour.
				m.set_shader_parameter(key + "_nh", texture(key + "_nh"))


## The sky controls the wet finish on all platforms. On the web, use the
## calmer WEB_DAY colours by day and the shaders' own under the floodlights.
func set_lighting(preset: SkyPreset) -> void:
	var wet := preset.key == "rain"
	if wet != _after_rain:
		_after_rain = wet
		_apply_pavement(Graphics.far_shadow_define(not Graphics.flood))
		_ground_weather()
	if Graphics.web_palette():
		use_palette(WEB_DAY if preset.flood_energy <= 0.0 else {})


## Sets the parameters WEB_DAY names to the values in `palette`, and any it leaves
## out back to the shader's own value.
func use_palette(palette: Dictionary) -> void:
	var materials := {"terrain": terrain_material, "curb": curb_material, "road": road_material}
	for part: String in WEB_DAY:
		var values: Dictionary = palette.get(part, {})
		for key: String in WEB_DAY[part]:
			(materials[part] as ShaderMaterial).set_shader_parameter(key, values.get(key))
	_sync_road()


func apply_graphics() -> void:
	# The baked far shadow comes with the daylight variants on the web (FarShadow).
	var far := Graphics.far_shadow_define(not Graphics.flood)
	_apply_pavement(far)
	var terrain := "WIND_IN_GRASS" if Graphics.realistic() else far
	terrain_material.shader = Graphics.ground_shader("res://scripts/world/terrain.gdshader", not Graphics.flood, terrain)
	if grass != null:
		grass.apply_graphics()
	_ground_weather()


# Keep one terrain program when changing skies, including the runoff.
func _ground_weather() -> void:
	terrain_material.set_shader_parameter("rainfall", float(_after_rain))
	if grass != null:
		grass.set_rain(_after_rain)


## Select the ray sampler only once a native pass is available. Materials
## retain their parameters across shader changes, including texture references.
func set_metal_rays(enabled: bool) -> void:
	if enabled == _metal_rays:
		return
	if not enabled:
		for road: ShaderMaterial in [road_material, road_far_material]:
			road.set_shader_parameter("metal_eye", null)
			road.set_shader_parameter("metal_rays", null)
	_metal_rays = enabled
	_apply_pavement(Graphics.far_shadow_define(not Graphics.flood))


func set_wet_time(seconds: float) -> void:
	road_material.set_shader_parameter("wet_time", seconds)
	road_far_material.set_shader_parameter("wet_time", seconds)


func _apply_pavement(far: String) -> void:
	var shaders := pavement_shaders(_after_rain, far, _metal_rays)
	road_material.shader = shaders[0]
	road_far_material.shader = shaders[1]
	curb_material.shader = shaders[2]
	if _metal_rays:
		# Wet and dry frames encode different quantities. Wait for a new binding.
		for road: ShaderMaterial in [road_material, road_far_material]:
			road.set_shader_parameter("metal_eye", Vector4.ZERO)


## The iOS splash prepares the ordinary variants even without a ray device.
static func pavement_shaders(wet: bool, far: String, metal_rays := false) -> Array[Shader]:
	return [pavement_shader(0, wet, far, metal_rays), pavement_shader(1, wet, far, metal_rays), pavement_shader(2, wet, far, metal_rays)]


## One of them: 0 the road by the pits, 1 the rest of the road, 2 the kerbs.
static func pavement_shader(part: int, wet: bool, far: String, metal_rays := false) -> Shader:
	var flags := ("AFTER_RAIN " + far).strip_edges() if wet else far
	if Graphics.realistic():
		# The desktop water pass binds the reflected car and recent tire
		# contacts. Keep the portable shader within WebGL's sampler limit.
		flags = "PAVEMENT_DETAIL WET_ROAD" if wet else "PAVEMENT_DETAIL"
	if part == 2:
		return Graphics.ground_shader("res://scripts/world/curb.gdshader", not Graphics.flood, flags)
	if metal_rays:
		flags = ("METAL_RAYS " + flags).strip_edges()
	return Graphics.ground_shader("res://scripts/world/road.gdshader", not Graphics.flood, ("NO_PIT " + flags).strip_edges() if part == 1 else flags)


static func texture(key: String) -> Texture2D:
	var hd := "%s/%s.png" % [HD_DIR, key]
	if ResourceLoader.exists(hd):
		return load(hd)
	return load("%s/%s.webp" % [LITE_DIR, key])


## With a pacer (the web build) the work is spread over frames; callers await it.
func build(pacer: BuildPacer = null) -> void:
	var n := track.points.size()
	s_at.resize(n + 1)
	s_at[0] = 0.0
	for i in n:
		s_at[i + 1] = s_at[i] + Vector2(track.points[i].x, track.points[i].z).distance_to(Vector2(track.points[(i + 1) % n].x, track.points[(i + 1) % n].z))
	kerbs = track.native.kerbs()
	_build_data()
	if pacer != null and pacer.due():
		await pacer.frame()
	await _build_field(pacer)
	if pacer != null and pacer.due():
		await pacer.frame()
	for m: ShaderMaterial in [road_material, curb_material, terrain_material]:
		m.set_shader_parameter("track_data", data_texture)
		m.set_shader_parameter("point_count", float(n))
		m.set_shader_parameter("track_length", s_at[n])
		m.set_shader_parameter("half_width", RaceTrack.HALF_WIDTH)
		m.set_shader_parameter("curb_width", RaceTrack.CURB_WIDTH)
		m.set_shader_parameter("data_rows", float(DATA_ROWS))
	_load_pit()
	_build_road()
	if pacer != null and pacer.due():
		await pacer.frame()
	_build_pit_lane()
	_sync_road()
	if pacer != null and pacer.due():
		await pacer.frame()
	await _build_curbs(pacer)
	marks = TyreMarks.new()
	marks.name = "TyreMarks"
	add_child(marks)


func set_line(line: RacingLine) -> void:
	if line == null or line.line_d.size() != track.points.size():
		return
	var n := track.points.size()
	var v := line.line_v
	for i in n:
		var c := data_image.get_pixel(i, 0)
		c.r = line.line_d[i]
		var brake := 0.0
		var traction := 0.0
		if v.size() == n:
			var ds := maxf(s_at[i + 1] - s_at[i], 0.1)
			var a := (v[(i + 1) % n] * v[(i + 1) % n] - v[i] * v[i]) / (2.0 * ds)
			brake = clampf(-a / 9.8 - 0.4, 0.0, 1.0)
			traction = clampf(a / 9.8 - 0.15, 0.0, 1.0) * clampf(1.0 - v[i] / 45.0, 0.0, 1.0)
		c.b = brake
		c.a = traction
		data_image.set_pixel(i, 0, c)
	_smooth_row(0, 2, 6)
	_smooth_row(0, 3, 4)
	if OS.has_feature("ios") and InstanceParam.compat():
		# The simulator's OpenGL driver may choose a different texture
		# format for RGBAF. Replace its storage when the line changes.
		data_texture.set_image(data_image)
	else:
		data_texture.update(data_image)


func _smooth_row(row: int, channel: int, radius: int, peak_weight := 0.6) -> void:
	var n := data_image.get_width()
	var src := PackedFloat32Array()
	src.resize(n)
	for i in n:
		src[i] = data_image.get_pixel(i, row)[channel]
	for i in n:
		var acc := 0.0
		var peak := 0.0
		for k in range(-radius, radius + 1):
			var v := src[posmod(i + k, n)]
			acc += v
			peak = maxf(peak, v)
		var c := data_image.get_pixel(i, row)
		c[channel] = maxf(acc / (2 * radius + 1), peak * peak_weight)
		data_image.set_pixel(i, row, c)


func _build_data() -> void:
	var n := track.points.size()
	data_image = Image.create(n, DATA_ROWS, false, Image.FORMAT_RGBAF)
	var edges: PackedFloat32Array = track.native.zone_edges()
	for i in n:
		var k := absf(track.curvature[i])
		var corner := clampf((k - 1.0 / 300.0) * 60.0, 0.0, 1.0)
		data_image.set_pixel(i, 0, Color(0.0, 0.0, 0.0, 0.0))
		var zone := Color(1.0, 1.0, 1.0, s_at[i])
		if edges.size() >= n * 3:
			zone = Color(edges[i * 3], edges[i * 3 + 1], edges[i * 3 + 2], s_at[i])
		data_image.set_pixel(i, 2, zone)
		var kerb := float(kerbs[i])
		var turf := 0.0 if absf(zone.b) > RaceTrack.HALF_WIDTH + 0.3 else kerb
		# Keep red exact for the runoff paint. Green blends the worn edge over
		# kerb ends, blue tapers the turf before both kerb ends and paved runoff.
		data_image.set_pixel(i, 1, Color(kerb, kerb, turf, signf(track.curvature[i]) * corner))
		data_image.set_pixel(i, 3, Color(0.0, 0.0, 0.0, 0.0))
	_smooth_row(1, 1, 1, 0.0)
	_smooth_row(1, 2, 3, 0.0)
	data_texture = ImageTexture.create_from_image(data_image)


func _build_field(pacer: BuildPacer = null) -> void:
	var f: Array
	if pacer != null:
		# The same field, a slice a frame.
		track.native.surface_coords_begin(FIELD_CELL)
		while not track.native.surface_coords_step(pacer.slice_ms()):
			await pacer.frame()
		f = track.native.surface_coords_finish()
	else:
		f = track.native.surface_coords(FIELD_CELL)
	if f.size() < 3:
		return
	var origin: Vector4 = f[0]
	var dims: Vector2i = f[1]
	var data: PackedFloat32Array = f[2]
	var img := Image.create_from_data(dims.x, dims.y, false, Image.FORMAT_RGF, data.to_byte_array())
	var tex := ImageTexture.create_from_image(img)
	terrain_material.set_shader_parameter("field", tex)
	terrain_material.set_shader_parameter("field_origin", Vector2(origin.x, origin.y))
	terrain_material.set_shader_parameter("field_size", Vector2((dims.x - 1) * origin.z, (dims.y - 1) * origin.z))
	terrain_material.set_shader_parameter("field_texel", Vector2(1.0 / dims.x, 1.0 / dims.y))
	# Phones and WebGL cull a shorter, narrower strip to limit overdraw.
	if not Graphics.software_gl() and DisplayServer.get_name() != "headless":
		grass = VergeGrass.new()
		add_child(grass)
		await grass.build(self, img, origin, pacer)
		_ground_weather()


func _heights(flat: PackedVector2Array, near_y := PackedFloat32Array()) -> PackedFloat64Array:
	if track.elevated and track.crossings.size() > 0 and near_y.size() == flat.size():
		var q := PackedVector3Array()
		q.resize(flat.size())
		for k in flat.size():
			q[k] = Vector3(flat[k].x, near_y[k], flat[k].y)
		return track.native.layered_heights_at(q)
	if track.elevated:
		return track.native.heights_at(flat)
	var z := PackedFloat64Array()
	z.resize(flat.size())
	return z


func _build_road() -> void:
	var n := track.points.size()
	var hw := RaceTrack.HALF_WIDTH
	var cols := int(ceil(hw * 2.0 / RaceTrack.ROAD_STRIP)) + 1
	var rows := n + 1
	var flat := PackedVector2Array()
	flat.resize(rows * cols)
	var near_y := PackedFloat32Array()
	near_y.resize(rows * cols)
	for r in rows:
		var i := r % n
		var side := track.tangents[i].cross(Vector3.UP).normalized()
		for c in cols:
			var d := lerpf(-hw, hw, float(c) / (cols - 1))
			var p := track.points[i] + side * d
			flat[r * cols + c] = Vector2(p.x, p.z)
			near_y[r * cols + c] = track.points[i].y
	var ys := _heights(flat, near_y)
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	verts.resize(rows * cols)
	uvs.resize(rows * cols)
	uv2s.resize(rows * cols)
	for r in rows:
		for c in cols:
			var k := r * cols + c
			verts[k] = Vector3(flat[k].x, ys[k] + ROAD_LIFT, flat[k].y)
			uvs[k] = Vector2(s_at[r], lerpf(-hw, hw, float(c) / (cols - 1)))
			uv2s[k] = Vector2(float(r), 0.0)
	var mesh := _grid_mesh(verts, uvs, uv2s, rows, cols, road_far_material, road_material, _pit_cells(rows, cols))
	var mi := MeshInstance3D.new()
	mi.name = "Road"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _pit_cells(rows: int, cols: int) -> PackedByteArray:
	var cells := PackedByteArray()
	if pad.size() < 20 or pit.size() < 8:
		return cells
	cells.resize((rows - 1) * (cols - 1))
	var n := track.points.size()
	var length := s_at[n]
	var hw := RaceTrack.HALF_WIDTH
	var side := pad[0]
	var lo := minf(minf(pad[1], pad[2] - 25.0), pad[11]) - 3.0
	var hi := maxf(pad[4], pad[3]) + 3.0
	for c in cols - 1:
		var d0 := lerpf(-hw, hw, float(c) / (cols - 1)) * side
		var d1 := lerpf(-hw, hw, float(c + 1) / (cols - 1)) * side
		if maxf(d0, d1) < hw - 0.3:
			continue
		for r in rows - 1:
			var a := s_at[r] if s_at[r] < length * 0.5 else s_at[r] - length
			var b := s_at[r + 1] if s_at[r + 1] < length * 0.5 else s_at[r + 1] - length
			if maxf(a, b) >= lo and minf(a, b) <= hi:
				cells[r * (cols - 1) + c] = 1
	return cells


func _sync_road() -> void:
	for u: Dictionary in road_material.shader.get_shader_uniform_list():
		var key: String = u["name"]
		road_far_material.set_shader_parameter(key, road_material.get_shader_parameter(key))


func pit_band(s: float) -> Vector4:
	if pit.size() < 8:
		return Vector4.ZERO
	var count := int(pit[2])
	var u := (s - pit[0]) / pit[1]
	if u < 0.0 or u > count - 1:
		return Vector4.ZERO
	var a := mini(int(u), count - 2)
	var f := u - a
	var o := 4 + a * 4
	return Vector4(lerpf(pit[o], pit[o + 4], f), lerpf(pit[o + 1], pit[o + 5], f), lerpf(pit[o + 2], pit[o + 6], f), lerpf(pit[o + 3], pit[o + 7], f))


func fi_at_s(s: float) -> float:
	var n := track.points.size()
	var t := fposmod(s, s_at[n])
	var lo := 0
	var hi := n
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if s_at[mid] <= t:
			lo = mid
		else:
			hi = mid
	return lo + clampf((t - s_at[lo]) / maxf(s_at[lo + 1] - s_at[lo], 0.001), 0.0, 1.0)


func s_at_fi(fi: float) -> float:
	var n := track.points.size()
	var f := floorf(fi)
	var k := posmod(int(f), n)
	var wraps := floori(f / n)
	return s_at[k] + (s_at[k + 1] - s_at[k]) * (fi - f) + wraps * s_at[n]


func frame_at_fi(fi: float) -> Array:
	var n := track.points.size()
	var f := floorf(fi)
	var t := fi - f
	var i0 := posmod(int(f), n)
	var i1 := (i0 + 1) % n
	var p := track.points[i0].lerp(track.points[i1], t)
	var tangent := track.tangents[i0].lerp(track.tangents[i1], t)
	return [p, tangent.cross(Vector3.UP).normalized(), tangent.normalized()]


func _load_pit() -> void:
	pad = track.native.paddock()
	pit = track.native.pit_profile(PIT_PROFILE_STEP)


func _build_pit_lane() -> void:
	if pad.size() < 20 or pit.size() < 8:
		return
	var n := track.points.size()
	var length := s_at[n]
	var side := pad[0]
	var entry := pad[1]
	var exit := pad[4]
	var rows := int(ceil((exit - entry) / PIT_STEP)) + 1
	var cols := PIT_COLUMNS
	var flat := PackedVector2Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	flat.resize(rows * cols)
	uvs.resize(rows * cols)
	uv2s.resize(rows * cols)
	for r in rows:
		var s := minf(entry + r * PIT_STEP, exit)
		var fi := fi_at_s(s)
		var fr := frame_at_fi(fi)
		var b := pit_band(s)
		var inner := b.x - 0.05 if b.x <= RaceTrack.HALF_WIDTH + 0.01 else b.x
		var outer := maxf(b.y, inner)
		for c in cols:
			var a := float(c) / (cols - 1)
			var lat := lerpf(inner, outer, a if side > 0.0 else 1.0 - a)
			var d := lat * side
			var q: Vector3 = fr[0] + (fr[1] as Vector3) * d
			flat[r * cols + c] = Vector2(q.x, q.z)
			uvs[r * cols + c] = Vector2(fposmod(s, length), d)
			uv2s[r * cols + c] = Vector2(fi, 0.0)
	var ys := _heights(flat)
	var verts := PackedVector3Array()
	verts.resize(rows * cols)
	for v in verts.size():
		verts[v] = Vector3(flat[v].x, ys[v] + ROAD_LIFT * 0.5, flat[v].y)
	var mi := MeshInstance3D.new()
	mi.name = "PitLane"
	mi.mesh = _grid_mesh(verts, uvs, uv2s, rows, cols, road_material)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var count := int(pit[2])
	var prof := Image.create(count, 1, false, Image.FORMAT_RGBAF)
	for k in count:
		prof.set_pixel(k, 0, Color(pit[4 + k * 4], pit[5 + k * 4], pit[6 + k * 4], pit[7 + k * 4]))
	road_material.set_shader_parameter("pit_profile", ImageTexture.create_from_image(prof))
	road_material.set_shader_parameter("pit_span", Vector3(pit[0], pit[1], float(count)))
	road_material.set_shader_parameter("pit_side", side)
	road_material.set_shader_parameter("pit_lane", Vector4(pad[6], pad[7], pad[2], pad[3]))
	road_material.set_shader_parameter("pit_entry_full", pad[11])
	road_material.set_shader_parameter("pit_ends", Vector2(entry, exit))
	_build_attenuator(pad[13] + 1.4, pad[13] + 4.0, true)
	_build_attenuator(pad[16] - 4.0, pad[16] - 1.4, false)


func set_pit_boxes(g: PitGarages) -> void:
	if g.count < 1 or pad.size() < 10:
		return
	var n := track.points.size()
	var ss := PackedFloat32Array()
	for i in [0, g.count - 1]:
		var q: Vector3 = g.mouth(i)
		var k := track.nearest(q, -1)
		var tan := track.tangents[k]
		var s := s_at[k] + (q - track.points[k]).dot(tan)
		if s > s_at[n] * 0.5:
			s -= s_at[n]
		ss.append(s)
	var pitch := (ss[1] - ss[0]) / maxf(g.count - 1, 1)
	road_material.set_shader_parameter("pit_boxes", Vector4(ss[0], pitch, float(g.count), 1.0))
	_sync_road()


func _build_attenuator(s0: float, s1: float, nose_at_start: bool) -> void:
	var side := pad[0]
	var lat := pad[5] + 0.15
	var a: Array = frame_at_fi(fi_at_s(s0))
	var b: Array = frame_at_fi(fi_at_s(s1))
	var p0: Vector3 = a[0] + (a[1] as Vector3) * lat * side
	var p1: Vector3 = b[0] + (b[1] as Vector3) * lat * side
	var y := minf(track.surface_height(p0.x, p0.z), track.surface_height(p1.x, p1.z))
	var x := Vector3(p1.x - p0.x, 0.0, p1.z - p0.z)
	var length := x.length()
	x /= length
	var z := x.cross(Vector3.UP)
	var root := Node3D.new()
	root.name = "Attenuator"
	root.transform = Transform3D(Basis(x, Vector3.UP, z), Vector3(p0.x, y, p0.z))
	add_child(root)
	var yellow := StandardMaterial3D.new()
	yellow.albedo_color = Color(0.93, 0.68, 0.04)
	yellow.roughness = 0.5
	var black := StandardMaterial3D.new()
	black.albedo_color = Color(0.04, 0.04, 0.045)
	black.roughness = 0.6
	var grey := StandardMaterial3D.new()
	grey.albedo_color = Color(0.32, 0.32, 0.31)
	grey.roughness = 0.85
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.95, 0.95, 0.95)
	white.roughness = 0.2
	white.metallic_specular = 1.0
	var width := 0.82
	var height := 0.86
	var base := BoxMesh.new()
	base.size = Vector3(length + 0.1, 0.06, width + 0.12)
	base.material = grey
	_part(root, base, Vector3(length * 0.5, 0.03, 0.0))
	var count := maxi(3, int((length - width * 0.5) / 0.55))
	var seg := (length - width * 0.5) / count
	for k in count:
		var mod := CylinderMesh.new()
		mod.top_radius = width * 0.5
		mod.bottom_radius = width * 0.5
		mod.height = height
		mod.radial_segments = 20
		mod.material = yellow if k % 2 == 0 else black
		var cx := width * 0.5 + (k + 0.5) * seg if nose_at_start else (k + 0.5) * seg
		var mi := _part(root, mod, Vector3(cx, 0.06 + height * 0.5, 0.0))
		mi.scale = Vector3((seg - 0.06) / width, 1.0, 1.0)
		for strap_y in [0.28, 0.66]:
			var strap := BoxMesh.new()
			strap.size = Vector3(0.06, 0.07, width + 0.02)
			strap.material = black
			_part(root, strap, Vector3(cx - seg * 0.5, strap_y, 0.0))
	var cap := CylinderMesh.new()
	cap.top_radius = width * 0.5
	cap.bottom_radius = width * 0.5
	cap.height = height
	cap.radial_segments = 24
	cap.material = yellow
	var nose_x := width * 0.5 if nose_at_start else length - width * 0.5
	_part(root, cap, Vector3(nose_x, 0.06 + height * 0.5, 0.0))
	var tip := -1.0 if nose_at_start else 1.0
	for k in 2:
		var refl := BoxMesh.new()
		refl.size = Vector3(0.02, 0.12, 0.22)
		refl.material = white
		_part(root, refl, Vector3(nose_x + tip * (width * 0.5 + 0.005), 0.35 + k * 0.3, 0.0))
	var body := StaticBody3D.new()
	body.name = "AttenuatorBody"
	body.collision_layer = Car.WALL_LAYER
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(length, height, width)
	cs.shape = shape
	cs.transform = root.transform * Transform3D(Basis(), Vector3(length * 0.5, 0.06 + height * 0.5, 0.0))
	body.add_child(cs)
	add_child(body)


func _part(root: Node3D, mesh: Mesh, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = at
	root.add_child(mi)
	return mi


func _grid_mesh(verts: PackedVector3Array, uvs: PackedVector2Array, uv2s: PackedVector2Array, rows: int, cols: int, material: Material, alt: Material = null, alt_cells := PackedByteArray()) -> ArrayMesh:
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for r in rows:
		for c in cols:
			var k := r * cols + c
			var a := verts[mini(r + 1, rows - 1) * cols + c] - verts[maxi(r - 1, 0) * cols + c]
			var b := verts[r * cols + mini(c + 1, cols - 1)] - verts[r * cols + maxi(c - 1, 0)]
			var nrm := b.cross(a).normalized()
			if nrm.y < 0.0:
				nrm = -nrm
			normals[k] = nrm
	var split := alt != null and alt_cells.size() == (rows - 1) * (cols - 1)
	var alt_count := alt_cells.count(1) if split else 0
	var main_idx := PackedInt32Array()
	var alt_idx := PackedInt32Array()
	main_idx.resize(((rows - 1) * (cols - 1) - alt_count) * 6)
	alt_idx.resize(alt_count * 6)
	var w := 0
	var v := 0
	for r in rows - 1:
		for c in cols - 1:
			var a := r * cols + c
			var b := a + 1
			var d := a + cols
			var e := d + 1
			if split and alt_cells[r * (cols - 1) + c] == 1:
				alt_idx[v] = a
				alt_idx[v + 1] = d
				alt_idx[v + 2] = b
				alt_idx[v + 3] = b
				alt_idx[v + 4] = d
				alt_idx[v + 5] = e
				v += 6
			else:
				main_idx[w] = a
				main_idx[w + 1] = d
				main_idx[w + 2] = b
				main_idx[w + 3] = b
				main_idx[w + 4] = d
				main_idx[w + 5] = e
				w += 6
	var mesh := ArrayMesh.new()
	for part: Array in [[main_idx, material], [alt_idx, alt]]:
		var idx: PackedInt32Array = part[0]
		if idx.is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_TEX_UV2] = uv2s
		arrays[Mesh.ARRAY_INDEX] = idx
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, part[1])
	return mesh


func _curb_runs() -> Array:
	var n := track.points.size()
	var runs := []
	var start := -1
	var first := 0
	while first < n and kerbs[first] == 1:
		first += 1
	if first == n:
		return [[0, n]]
	for k in range(first, first + n + 1):
		var i := k % n
		var on := kerbs[i] == 1 and k < first + n
		if on and start < 0:
			start = k
		elif not on and start >= 0:
			runs.append([start, k])
			start = -1
	return runs


## Height of the rendered surface above the smooth suspension collider.
## The tread can straddle a kerb before the centre ray leaves the road.
## Project onto the same interpolated cross-sections used by the mesh.
func wheel_lift(p: Vector3, i: int, shoulder: Vector3) -> float:
	if i < 0 or i >= _kerb_span.size():
		return 0.0
	var hw := RaceTrack.HALF_WIDTH
	var edge := hw + RaceTrack.CURB_WIDTH
	var off := absf(track.lateral_offset(p, i))
	if off < hw - 0.4:
		return ROAD_LIFT
	if off > edge + 0.4:
		return 0.0
	# A very tight inside corner can fold the strip back over itself.
	# A tyre rides the highest of the overlapping sections. Only wheels
	# close to the kerb need this search.
	var n := track.points.size()
	var support := 0.0
	var a := posmod(i - 3, n)
	var from := (p - track.points[a]).dot(track.tangents[a])
	for step in 6:
		var b := (a + 1) % n
		var to := (p - track.points[b]).dot(track.tangents[b])
		if from * to <= 0.0 and absf(from - to) > 0.0001:
			support = maxf(support, _strip_lift(p, shoulder, a, b, from / (from - to)))
		a = b
		from = to
	return support


func _strip_lift(p: Vector3, shoulder: Vector3, i: int, j: int, f: float) -> float:
	var t := track.tangents[i]
	var hw := RaceTrack.HALF_WIDTH
	var edge := hw + RaceTrack.CURB_WIDTH
	# On a bend the centreline and its offset edge need not be parallel.
	# Solve dot(contact - centre(f), tangent(f)) = 0 before measuring width.
	var delta := track.points[j] - track.points[i]
	var turn := track.tangents[j] - t
	for step in 2:
		var tangent := t + turn * f
		var d := p - (track.points[i] + delta * f)
		var rate := delta.dot(tangent) - d.dot(turn)
		if absf(rate) > 0.001:
			f = clampf(f + d.dot(tangent) / rate, 0.0, 1.0)
	var side := (t + turn * f).cross(Vector3.UP).normalized()
	var off := absf((p - (track.points[i] + delta * f)).dot(side))
	var half := absf(shoulder.dot(side))
	var road := ROAD_LIFT if off - half <= hw + 0.0001 else 0.0
	if off + half <= hw or off - half > edge + 0.0001:
		return road
	var k := i if f < 0.5 else j
	var span := _kerb_span[k]
	if span.z == 0.0:
		return road
	var ds := (f if k == i else f - 1.0) * Vector2(delta.x, delta.z).length()
	var taper := smoothstep(0.0, span.z, minf(span.x + ds, span.y - ds))
	# Find the highest point under the tread. The profile rises to the
	# plateau and drops at the outer lip. Interpolate the actual columns.
	var crown := clampf(hw + 0.5 * RaceTrack.CURB_WIDTH, off - half, off + half)
	var col := clampf((crown - hw) * CURB_COLUMNS / RaceTrack.CURB_WIDTH, 0.0, CURB_COLUMNS)
	var a := mini(floori(col), CURB_COLUMNS - 1)
	var rise := lerpf(_kerb_profile[a], _kerb_profile[a + 1], col - a)
	return maxf(road, lerpf(0.002, ROAD_LIFT + rise, taper))


func _build_curbs(pacer: BuildPacer = null) -> void:
	# The curb has a fixed cross-section along its length. Each column is
	# [across (0..1), lateral offset, height], with a second outer edge for the skirt.
	_kerb_span.resize(track.points.size())
	_kerb_span.fill(Vector3.ZERO)
	_kerb_profile.resize(CURB_COLUMNS + 1)
	var columns := PackedFloat64Array()
	for c in CURB_COLUMNS + 2:
		var a := minf(float(c) / CURB_COLUMNS, 1.0)
		var rise := smoothstep(0.0, 0.3, a)
		var lip := 1.0 - 0.55 * smoothstep(0.86, 1.0, a)
		var height := CURB_HEIGHT * rise * lip
		if c <= CURB_COLUMNS:
			_kerb_profile[c] = height
		columns.append_array([a, RaceTrack.HALF_WIDTH + a * RaceTrack.CURB_WIDTH, height])
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var idx := PackedInt32Array()
	for run: Array in _curb_runs():
		var s0 := s_at_fi(float(run[0]) - 0.5)
		var run_len := s_at_fi(float(run[1]) - 0.5) - s0
		var steps := maxi(int(run_len / CURB_STEP), 2)
		var block := run_len / maxf(roundf(run_len / CURB_BLOCK), 1.0)
		for k in range(run[0], run[1]):
			var distance := s_at_fi(k) - s0
			_kerb_span[k % track.points.size()] = Vector3(distance, run_len - distance, block)
		var centres := PackedVector3Array()
		var sides := PackedVector3Array()
		var rows := PackedFloat64Array()
		centres.resize(steps + 1)
		sides.resize(steps + 1)
		rows.resize((steps + 1) * 3)
		# Both sides use the same frames. Each row is [distance from start,
		# fractional track index, taper]. Keep the along-track sample at f32
		# precision as in the road texture and the original curb mesh.
		for st in steps + 1:
			if pacer != null and st & 255 == 0 and pacer.due():
				await pacer.frame()
			var target := s0 + run_len * st / steps
			var fi := fi_at_s(target)
			var fr := frame_at_fi(fi)
			centres[st] = fr[0]
			sides[st] = fr[1]
			var sample := Vector2(target, fi)
			rows[st * 3] = sample.x - s0
			rows[st * 3 + 1] = sample.y
			rows[st * 3 + 2] = smoothstep(0.0, block, minf(sample.x - s0, s0 + run_len - sample.x))
		for side_sign: float in [-1.0, 1.0]:
			if pacer != null and pacer.due():
				await pacer.frame()
			var part := track.native.curb_strip(centres, sides, rows, columns, side_sign * maxf(run_len, 0.01), ROAD_LIFT, CURB_SKIRT, verts.size())
			verts.append_array(part[0])
			normals.append_array(part[1])
			uvs.append_array(part[2])
			uv2s.append_array(part[3])
			idx.append_array(part[4])
	if verts.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = idx
	if pacer != null and pacer.due():
		await pacer.frame()
	add_child(await MeshTiles.build("Curbs", arrays, curb_material, CURB_TILE, pacer))
