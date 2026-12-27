class_name Graphics
extends RefCounted

# Keep the saved quality levels and phone controller's catalog stable.
# Desktops with ray queries can select two extra entries after Max.
const TIERS := ["low", "medium", "default", "max"]
const TRACED_TIERS := ["rt", "path"]
const ALL_TIERS := TIERS + TRACED_TIERS
const CAR_LAYER := 1 << 1
const SUN_LAYER := 1 << 17
const WEATHER_LAYER := 1 << 18
const WATCHED_LAYER := 1 << 19
const ALL_LAYERS := 0xFFFFF

const DEFAULT := {
	"aa": "metalfx",
	"scale": 0.72,
	"output": 1.0,
	"scale_mode": "bilinear",
	"mipmap_bias": 0.0,
	"aniso": 4,
	"aniso_detail": false,
	"debanding": false,
	"mesh_lod_threshold": 1.0,
	"lod_fade": true,
	"lod_scale": 1.0,
	"shadows": true,
	"shadow_atlas": 4096,
	"shadow_splits": 4,
	"shadow_split_1": 0.06,
	"shadow_split_2": 0.18,
	"shadow_split_3": 0.45,
	"shadow_blend_splits": true,
	"shadow_distance": 260.0,
	"shadow_soft_quality": 1,
	"shadow_sun_size": true,
	"shadow_bias": 0.1,
	"shadow_normal_bias": 2.0,
	"furniture_shadows_all": false,
	"positional_atlas": 4096,
	"positional_soft_quality": 3,
	"ssao": true,
	"ssao_quality": 0,
	"ssao_half": true,
	"ssao_adaptive": 0.5,
	"ssil": false,
	"ssil_quality": 1,
	"ssil_half": true,
	"ssr": false,
	"ssr_steps": 64,
	"ssr_half": true,
	"sky_radiance": 1024,
	"car_probe": false,
	"car_probe_distance": 300.0,
	"car_probe_shadows": false,
	"static_probes": false,
	"garage_probe": true,
	"glow": true,
	"glow_bicubic": false,
	"fog": true,
	"road_detail_near": 22.0,
	"road_detail_far": 34.0,
	"terrain_detail_near": 25.0,
	"terrain_detail_far": 40.0,
}

const MAX := {
	"aa": "metalfx",
	"scale": 1.0,
	"output": 1.0,
	"scale_mode": "bilinear",
	"mipmap_bias": -0.5,
	"aniso": 4,
	"aniso_detail": true,
	"debanding": true,
	"mesh_lod_threshold": 0.0,
	"lod_fade": true,
	"lod_scale": 3.0,
	"shadows": true,
	"shadow_atlas": 16384,
	"shadow_splits": 4,
	"shadow_split_1": 0.04,
	"shadow_split_2": 0.12,
	"shadow_split_3": 0.35,
	"shadow_blend_splits": true,
	"shadow_distance": 400.0,
	"shadow_soft_quality": 5,
	"shadow_sun_size": true,
	"shadow_bias": 0.03,
	"shadow_normal_bias": 1.0,
	"furniture_shadows_all": true,
	"positional_atlas": 8192,
	"positional_soft_quality": 5,
	"ssao": true,
	"ssao_quality": 4,
	"ssao_half": false,
	"ssao_adaptive": 1.0,
	"ssil": true,
	"ssil_quality": 4,
	"ssil_half": false,
	"ssr": true,
	"ssr_steps": 256,
	"ssr_half": false,
	"sky_radiance": 2048,
	# Off: the probe re-rendered the scene around the watched car every frame,
	# with coarse shadows across its 300 m reach. Near shade, such as the pit
	# building's shadow on the grid, its picture changed from frame to frame
	# and the car's paint flashed between sunlit and shaded reflections. The
	# sky, static probes and SSR give nearly the same look without flicker.
	"car_probe": false,
	"car_probe_distance": 300.0,
	"car_probe_shadows": false,
	"static_probes": true,
	"garage_probe": true,
	"glow": true,
	"glow_bicubic": true,
	"fog": true,
	"road_detail_near": 120.0,
	"road_detail_far": 180.0,
	"terrain_detail_near": 120.0,
	"terrain_detail_far": 180.0,
}

const MEDIUM := {
	"aa": "fxaa",
	"scale": 1.0,
	"output": 1.0,
	"scale_mode": "bilinear",
	"mipmap_bias": 0.0,
	"aniso": 3,
	"aniso_detail": false,
	"debanding": false,
	"mesh_lod_threshold": 1.0,
	"lod_fade": true,
	"lod_scale": 0.75,
	"shadows": true,
	"shadow_atlas": 4096,
	"shadow_splits": 2,
	"shadow_split_1": 0.15,
	"shadow_split_2": 0.18,
	"shadow_split_3": 0.45,
	"shadow_blend_splits": true,
	"shadow_distance": 200.0,
	"shadow_soft_quality": 1,
	"shadow_sun_size": true,
	"shadow_bias": 0.1,
	"shadow_normal_bias": 2.0,
	"furniture_shadows_all": false,
	"positional_atlas": 2048,
	"positional_soft_quality": 1,
	"ssao": true,
	"ssao_quality": 0,
	"ssao_half": true,
	"ssao_adaptive": 0.5,
	"ssil": false,
	"ssil_quality": 1,
	"ssil_half": true,
	"ssr": false,
	"ssr_steps": 64,
	"ssr_half": true,
	"sky_radiance": 512,
	"car_probe": false,
	"car_probe_distance": 300.0,
	"car_probe_shadows": false,
	"static_probes": false,
	"garage_probe": true,
	"glow": true,
	"glow_bicubic": false,
	"fog": true,
	"road_detail_near": 18.0,
	"road_detail_far": 28.0,
	"terrain_detail_near": 20.0,
	"terrain_detail_far": 32.0,
}

const LOW := {
	"aa": "fxaa",
	"scale": 0.75,
	"output": 1.0,
	"scale_mode": "fsr",
	"mipmap_bias": 0.0,
	"aniso": 2,
	"aniso_detail": false,
	"debanding": false,
	"mesh_lod_threshold": 2.0,
	"lod_fade": true,
	"lod_scale": 0.5,
	"shadows": true,
	"shadow_atlas": 2048,
	"shadow_splits": 2,
	"shadow_split_1": 0.15,
	"shadow_split_2": 0.18,
	"shadow_split_3": 0.45,
	"shadow_blend_splits": false,
	"shadow_distance": 120.0,
	"shadow_soft_quality": 0,
	"shadow_sun_size": false,
	"shadow_bias": 0.1,
	"shadow_normal_bias": 2.0,
	"furniture_shadows_all": false,
	"positional_atlas": 1024,
	"positional_soft_quality": 0,
	"ssao": false,
	"ssao_quality": 0,
	"ssao_half": true,
	"ssao_adaptive": 0.5,
	"ssil": false,
	"ssil_quality": 1,
	"ssil_half": true,
	"ssr": false,
	"ssr_steps": 64,
	"ssr_half": true,
	"sky_radiance": 256,
	"car_probe": false,
	"car_probe_distance": 300.0,
	"car_probe_shadows": false,
	"static_probes": false,
	"garage_probe": true,
	"glow": false,
	"glow_bicubic": false,
	"fog": true,
	"road_detail_near": 14.0,
	"road_detail_far": 22.0,
	"terrain_detail_near": 15.0,
	"terrain_detail_far": 24.0,
}

const MOBILE_SCALE := {"low": 0.5, "medium": 0.55, "default": 0.6, "max": 0.75}
const MOBILE_OUTPUT := {"low": 0.667, "medium": 0.667, "default": 0.667, "max": 0.8}
const MOBILE_CAPS := {"shadow_atlas": 4096, "positional_atlas": 2048, "sky_radiance": 512, "shadow_soft_quality": 2, "positional_soft_quality": 2, "ssao_quality": 2, "ssil_quality": 1}
const MOBILE_OFF := ["ssil", "ssr", "car_probe", "glow_bicubic"]
const SOFTWARE_GL_FAR := 90.0
const SOFTWARE_GL := {
	"aa": "none",
	"scale": 0.2,
	"aniso": 0,
	"mesh_lod_threshold": 24.0,
	"lod_scale": 0.3,
	"fog": false,
	"shadows": false,
	"ssao": false,
	"ssil": false,
	"ssr": false,
	"glow": false,
	"sky_radiance": 32,
	"static_probes": false,
}

# The web build runs on WebGL 2 (Godot's Compatibility renderer), which has no
# SSAO, SSIL, SSR, SDFGI or temporal upscalers, and caps per-instance shader
# parameters at a few hundred objects, too few for the LOD fades.
const WEB := {
	"aa": "msaa",
	"scale": 1.0,
	"output": 1.0,
	"scale_mode": "bilinear",
	"lod_fade": false,
	"ssao": false,
	"ssil": false,
	"ssr": false,
	"car_probe": false,
	"static_probes": false,
	# The garage bay's reflection probe builds a cubemap atlas and compiles its own
	# shaders the first time it comes into view, a stall of up to a second.
	"garage_probe": false,
	"glow_bicubic": false,
	"sky_radiance": 256,
	# The sun's energy on the web while it casts a shadow, and the menu's key
	# light's (see shadowed_light_gain). Compatibility draws a
	# shadowed directional light as an additive pass encoded on its own and added
	# to the sRGB-encoded base pass: srgb(base) + srgb(sun) instead of
	# srgb(base + sun), about 1.5-1.7x too bright on sunlit surfaces next to
	# Forward+. An unshadowed sun is drawn in the base pass and needs none.
	# ?GFX_SET=sun_gain=1 shows the plain sun. Tonemapping in the scene's shaders
	# instead (no glow or adjustments) would clip sunlit surfaces: that additive
	# pass is then tonemapped on its own.
	"sun_gain": 0.42,
	# FXAA on View3D's picture (scripts/world/web_post.gdshader): Compatibility
	# ignores the FXAA and SMAA settings, and its MSAA resolves before the tonemap,
	# so bright edges stay stepped. "auto" draws it by day while MSAA is below 4x
	# (phones, and the desktop once the FrameGuard cuts MSAA to 2x); at 4x it
	# barely shows and would only soften the track's grain. Never at night: it
	# dims the distant floodlights and greys the gaps in their lamp grids, for
	# little calmer edges. ?GFX_SET=post_aa=1 or =0 forces it on or off; with 0
	# the pass isn't built at all.
	"post_aa": "auto",
}

## Baseline density for desktop browsers. With no FrameGuard cuts, allow
## twice as many 3D pixels on dense displays, up to the canvas and 4K area.
const WEB_MAX_PIXEL_RATIO := 1.65
const WEB_MAX_HEIGHT := 1800.0
const WEB_DETAIL_PIXELS := 3840.0 * 2160.0
const WEB_TOUCH_DETAIL_PIXELS := 1920.0 * 1080.0

# The web build's sun shadow, merged after WEB. Each tier keeps its cascades
# and reach; what changes is how Compatibility draws them:
# - It mixes each cascade with the next, coarser one across the cascade's whole
#   depth (the desktop renderer only near its end), which put a blocky copy of
#   every shadow under the sharp one, so the cascades don't blend.
# - Its filter is one bilinear tap below quality 2, 5 taps below 4 and 13 from
#   4 up (WEB_SHADOW_FILTER), and it samples every cascade on every pixel.
# - It doesn't pull casters beyond a cascade's box onto its near plane, as the
#   desktop renderer does, so a cascade only sees casters within
#   shadow_pancake metres of it towards the sun. At the default 20 m a low sun
#   lost the stands' long shadows near the camera. The depth bias grows with
#   that range, so the bias is scaled back to keep the nearest cascade's (see
#   tweak), and the sun's disc is left out: it only widens the map here.
# - Its shade has no bounced light (the desktop's SSIL and SDFGI), so at golden
#   hour, with the sun low and the stands' long shadows over the road, shadows
#   came out about 40 levels darker than the desktop's. shadow_opacity_<sky>
#   lets part of the sun through the shade for that sky preset (see
#   shadow_opacity): 30% at golden hour matches the desktop's shade. In
#   sunshine the web's shade was already close to the desktop's (a car's shadow
#   on the road at 0.31 of the lit road, against 0.39), so 5% brings it to 0.41.
#   Only a sun corrected by WEB.sun_gain gets it: without that (sun_gain=1)
#   the sun is 2-2.5x too bright, so the shade stays whole.
# - shadow_fit holds the cascades' size while the chase camera widens its lens
#   with speed (fit_shadows); the start gantry's lattice casts its shadow from a
#   few solid boxes (FurnitureCatalog.SHADOW_BOXES), and cars cast theirs from a
#   solid stand-in (scripts/car/car_shadow.gd).
# - Past where the live shadow fades out (shadow_fade), far_shadow takes over:
#   the static scenery's shadow baked once from the sun into a map of
#   far_shadow_size texels a side (FarShadow), read by the ground's shaders.
#   ?GFX_SET=far_shadow=0 turns it off, for comparisons.
const WEB_SHADOWS := {
	"shadow_blend_splits": false,
	"shadow_sun_size": false,
	"shadow_pancake": 200.0,
	"shadow_opacity_sunny": 0.95,
	"shadow_opacity_golden": 0.7,
	"shadow_fit": true,
	"shadow_stand_ins": true,
	"car_shadow_stand_in": true,
	"far_shadow": true,
	"far_shadow_size": 4096,
	"far_shadow_sky_sunny": 0.3,
	"far_shadow_sky_golden": 0.3,
}
## The far shadow's map on phones and tablets, a side in texels (4096 elsewhere):
## one 2048 tile, 8 MB.
const WEB_TOUCH_FAR_SHADOW := 2048
## The web's shadow filter quality per tier: 13 taps on the desktop's default
## and max, 5 on low and medium (2 cascades, so 10 taps a pixel), and 5 on
## phones and tablets at any tier.
const WEB_SHADOW_FILTER := {"low": 2, "medium": 2, "default": 4, "max": 4}
const WEB_TOUCH_SHADOW_FILTER := 2
## Vertical lens, in degrees, the sun's cascades are sized for (the chase
## camera's at rest); see fit_shadows().
const SHADOW_FIT_FOV := 68.0
# The nearest cascade's depth range in metres, about, before the pancake: the
# bias is scaled so this cascade keeps the bias it has with Godot's 20 m.
const SHADOW_BIAS_DEPTH := 45.0
const DEFAULT_PANCAKE := 20.0
# The sun's cascade ends, in metres, at the SHADOW_FIT_FOV lens; empty when
# the cascades aren't fitted. _fit_lens is the lens they were last fitted to.
static var _fit_ends := PackedFloat64Array()
static var _fit_now := PackedFloat64Array()
static var _fit_blend := false
static var _fit_lens := Vector3.ZERO

static var _rt_capable := _supports_ray_queries()
static var _preset := _env_tier()
# Both traced presets use Max as their base quality.
static var tier: String:
	get:
		return "max" if ray_traced() else _preset
# The Vulkan player can replace FSR 2 with DLSS using the same viewport inputs.
static var _desktop_aa := _initial_upscaling()
static var settings := _load(_preset)
static var _variants := {}
# Native builds keep one ground shader across all three skies. flood_light()
# exits before sampling when the energy is zero. Switching shader variants at
# night otherwise compiles each ground material while the player is driving.
# WebGL still needs the daylight variants to fit its texture unit limit.
static var flood := not web()
static var view: Viewport
## The web FrameGuard's cuts: a factor on the 3D resolution, and the sun's
## shadow drawn near the camera only (1) or not at all (2).
static var guard_scale := 1.0
static var guard_shadows := 0
## The web FrameGuard's first cut: 4x MSAA drawn at 2x.
static var guard_msaa := false
## False from the web FrameGuard's last automatic level: no motion blur (MotionBlur).
static var guard_blur := true


## Whether a benchmark override names this setting: GFX_AA, GFX_SCALE or GFX_SET.
static func forced(key: String) -> bool:
	if env("GFX_" + key.to_upper()) != "":
		return true
	for pair in env("GFX_SET").split(",", false):
		if pair.begins_with(key + "="):
			return true
	return false


static func _initial_upscaling() -> String:
	if web() or mobile() or not ClassDB.class_has_method(&"RenderingDevice", &"dlss_get_status"):
		return ""
	# tools/dlss/run.sh picks what the player starts with.
	if env("GFX_DLSS") != "" or env("GFX_DLSSG") != "":
		ClassDB.class_call_static(&"RenderingDevice", &"dlss_set_mode", int(env("GFX_DLSS")) | int(env("GFX_DLSSG")) << 1)
	if forced("aa") or forced("scale"):
		return ""
	var state: Dictionary = ClassDB.class_call_static(&"RenderingDevice", &"dlss_get_status")
	return "fsr2" if int(state.available) & int(state.requested) & 1 else ""


static func _env_tier() -> String:
	var t := _supported_tier(env("GFX_TIER"))
	return t if not t.is_empty() else "default"


static func _supported_tier(name: String) -> String:
	if name in TRACED_TIERS and not _rt_capable:
		return tier_name(tier_count() - 1)
	return name if name in ALL_TIERS else ""


static func table(name: String) -> Dictionary:
	match name:
		"low":
			return LOW
		"medium":
			return MEDIUM
		"max", "rt", "path":
			return MAX
	return DEFAULT


static func tier_index() -> int:
	return ALL_TIERS.find(_preset)


static func tier_name(index: int) -> String:
	return ALL_TIERS[index]


static func tier_count() -> int:
	if mobile():
		return TIERS.size() - 1
	return ALL_TIERS.size() if _rt_capable else TIERS.size()


static func env_tier_set() -> bool:
	return env("GFX_TIER") in ALL_TIERS


static func use_tier(name: String) -> bool:
	name = _supported_tier(name)
	if name.is_empty() or name == _preset:
		return false
	_preset = name
	settings = _load(name)
	return true


static func ray_traced() -> bool:
	return _preset in TRACED_TIERS


static func path_traced() -> bool:
	return _preset == "path"


static func _supports_ray_queries() -> bool:
	if not _native_detail("max"):
		return false
	if RenderingServer.get_current_rendering_driver_name() != "vulkan":
		return false
	var rd := _rendering_device()
	return rd != null and rd.has_feature(_device_constant(&"SUPPORTS_RAY_QUERY")) \
		and rd.has_feature(_device_constant(&"SUPPORTS_BUFFER_DEVICE_ADDRESS")) \
		and ResourceLoader.exists("res://tools/desktop/rt/effect.gd")


## The renderer's RenderingDevice, or null without one. WebGL templates omit that class
## and its server bindings, so scripts the browser parses can't name them.
##
## Don't move this to a script that a static variable load()s. Godot holds its script
## lock while it sets static variables, and the threaded loader can need that lock on
## another thread to finish the load(), which freezes the loading screen for good
## (godotengine/godot#120827).
static func _rendering_device() -> Object:
	if not RenderingServer.has_method(&"get_rendering_device"):
		return null
	return RenderingServer.call(&"get_rendering_device")


static func _device_constant(name: StringName) -> int:
	return ClassDB.class_get_integer_constant(&"RenderingDevice", name)


static func mobile() -> bool:
	return (OS.has_feature("mobile") or WebPage.touch() or env("GFX_MOBILE") == "1") and not software_gl()


## Native desktop detail is loaded dynamically. Mobile and web exports omit
## tools/, and the standalone film sets up its own lighting and cameras.
static func realistic() -> bool:
	return _native_detail(tier)


static func _native_detail(name: String) -> bool:
	return name in ["default", "max"] and not web() and not mobile() \
		and RenderingServer.get_current_rendering_method() == "forward_plus" \
		and DisplayServer.get_name() != "headless" \
		and OS.get_environment("PHONE_RACER_BENCH") != "res://tools/rain/rain.gd" \
		and OS.get_environment("GFX_REALISM") != "0" \
		and ResourceLoader.exists("res://tools/rain/reflection.gd")


static func device_class() -> String:
	if not OS.has_feature("mobile"):
		return "desktop"
	return class_for_model(OS.get_model_name())


static func class_for_model(model: String) -> String:
	var m := RegEx.create_from_string("^(iPhone|iPad)(\\d+),").search(model)
	if m == null:
		return "mid"
	var major := m.get_string(2).to_int()
	if m.get_string(1) == "iPad":
		return "high" if major >= 14 else "low"
	return "high" if major >= 18 else ("mid" if major >= 16 else "low")


static func mobile_default_frame_rate(cls := "") -> int:
	return 120 if (cls if cls != "" else device_class()) == "high" else 60


static func _mobile(s: Dictionary, name: String, ios := OS.has_feature("ios")) -> void:
	# The iOS Mobile renderer draws opaque geometry in a single pass. Use
	# hardware MSAA for edges and spatial MetalFX for the final upscale.
	if ios:
		s.aa = "msaa2"
		s.ssao = false
		s.scale_mode = "metalfx_spatial"
	else:
		s.aa = "metalfx"
	s.output = MOBILE_OUTPUT.get(name, 0.667)
	s.scale = minf(MOBILE_SCALE.get(name, 0.6) / s.output, 1.0)
	for key: String in MOBILE_CAPS:
		s[key] = mini(int(s[key]), int(MOBILE_CAPS[key]))
	for key: String in MOBILE_OFF:
		s[key] = false


## An environment variable, or on the web build the page's URL parameter of
## that name, so ?GFX_TIER=low works like GFX_TIER=low does on the desktop.
static func env(name: String) -> String:
	return WebPage.param(name) if WebPage.active() else OS.get_environment(name)


static func web() -> bool:
	return OS.has_feature("web")


## Whether the ground shaders filter their procedural patterns by pixel footprint:
## they get the GROUND_AA define (see env_common.gdshaderinc). Only the web build
## does, where they shimmered most; without the define the shaders are exactly what
## the native apps have always drawn. GFX_GROUND_AA=1 or 0 (?GFX_GROUND_AA= on the
## web) overrides it, for comparisons.
static func ground_aa() -> bool:
	var v := env("GFX_GROUND_AA")
	return web() if v == "" else v == "1"


## Whether the ground takes the web's calmer daylight colours (TrackSurfaces.WEB_DAY).
## Only the web build does; natively the materials keep their shaders' own values.
## GFX_WEB_PALETTE=1 or 0 (?GFX_WEB_PALETTE= on the web) overrides it, for comparisons.
static func web_palette() -> bool:
	var v := env("GFX_WEB_PALETTE")
	return web() if v == "" else v == "1"


## A ground shader (road, kerbs, terrain, tyre marks): shader() with the GROUND_AA
## define added when ground_aa().
static func ground_shader(path: String, no_flood := false, extra := "") -> Shader:
	if not ground_aa():
		return shader(path, no_flood, extra)
	return shader(path, no_flood, (extra + " GROUND_AA").strip_edges())


## The define that gives a ground shader the baked far shadow (FarShadow,
## far_shadow.gdshaderinc), or "" where there is none: only with the web's
## far_shadow setting, and only for a daylight variant (`day`, the one without the
## floodlights, whose textures leave no room for another at night).
static func far_shadow_define(day := true) -> String:
	return "FAR_SHADOW" if day and FarShadow.enabled() else ""


## The ground's sky light against the sun under the sky preset `sky`, for the far
## shadow (far_shadow.gdshaderinc): far_shadow_sky_<sky>. 0.3 for both day skies
## makes the far shade match the live shadow's, on the same ground, to 1-2%
## (measured on the shaded pixels of 12 views round the circuit).
static func far_shadow_sky(sky: String) -> float:
	return float(settings.get("far_shadow_sky_" + sky, 1.0))


static func software_gl() -> bool:
	return OS.has_feature("ios") and RenderingServer.get_current_rendering_method() == "gl_compatibility"


## The web's shadow settings for a tier (merged over WEB's).
static func web_shadows(name: String, touch: bool) -> Dictionary:
	var s := WEB_SHADOWS.duplicate()
	s.shadow_soft_quality = WEB_TOUCH_SHADOW_FILTER if touch else WEB_SHADOW_FILTER.get(name, 2)
	if touch:
		s.far_shadow_size = WEB_TOUCH_FAR_SHADOW
	return s


static func _load(name: String) -> Dictionary:
	if name in TRACED_TIERS:
		name = "max"
	var s := table(name).duplicate()
	if software_gl():
		s.merge(SOFTWARE_GL, true)
	elif web():
		s.merge(WEB, true)
		s.merge(web_shadows(name, WebPage.touch()), true)
		if WebPage.touch():
			# Phone GPUs pay for every sample; 2x keeps the edges clean at this size.
			s.aa = "msaa2"
		# The desktop's 3D size follows the window: see view_output().
	elif OS.has_feature("mobile") or env("GFX_MOBILE") == "1":
		_mobile(s, name)
	elif _native_detail(name):
		# Reserve detail for the car, nearby foliage and road.
		# Spend the shadow budget near the player and let the fog and
		# canopy shading take over in the distance.
		if name == "max":
			s.aa = "taa"
			s.shadow_atlas = 8192
			s.shadow_distance = 160.0
			s.shadow_soft_quality = 3
			s.shadow_split_1 = 0.064
			s.shadow_split_2 = 0.19
			s.shadow_split_3 = 0.46
			s.ssr_steps = 96
			s.ssr_half = true
			s.ssao_quality = 3
			s.ssil_quality = 3
			s.ssil_half = true
			s.ssao_half = true
			s.sky_radiance = 1024
		else:
			s.ssr = true
			s.aniso_detail = true
			s.shadow_distance = 150.0
	if env("GFX_AA") != "":
		s.aa = env("GFX_AA")
	# On the web a scale below 1 adds a second upscale; GFX_OUTPUT sizes View3D.
	if env("GFX_SCALE") != "":
		s.scale = float(env("GFX_SCALE"))
	if env("GFX_OUTPUT") != "":
		s.output = float(env("GFX_OUTPUT"))
	for pair in env("GFX_SET").split(",", false):
		var kv := pair.split("=")
		if kv.size() != 2 or not s.has(kv[0]):
			continue
		var v: Variant = s[kv[0]]
		if v is bool:
			s[kv[0]] = kv[1] == "1" or kv[1] == "true"
		elif v is int:
			s[kv[0]] = kv[1].to_int()
		elif v is float:
			s[kv[0]] = kv[1].to_float()
		else:
			s[kv[0]] = kv[1]
	if _desktop_aa != "":
		s.aa = _desktop_aa
		s.scale = 1.0 if _desktop_aa == "taa" else 2.0 / 3.0
	s.shadow_atlas = _atlas_size(s.shadow_atlas)
	return s


## The 3D picture's size as a fraction of the canvas. A forced output is
## already a fraction of that canvas. Scale in one step so the HUD stays sharp.
static func view_output(size: Vector2i) -> float:
	if not web():
		return settings.output
	if env("GFX_OUTPUT") != "":
		return settings.output * guard_scale
	return web_density(size, DisplayServer.screen_get_scale(), WebPage.touch(), guard_scale, guard_msaa)


static func web_density(size: Vector2i, ratio: float, touch: bool, scale: float, msaa_cut: bool) -> float:
	# Touch starts at canvas density up to a 1080p pixel budget, even on
	# Low. Apply the guard once to that size, never to a second tier scale.
	if touch:
		var cap := sqrt(WEB_TOUCH_DETAIL_PIXELS / maxf(float(size.x) * size.y, 1.0))
		return minf(1.0, cap) * scale
	var base := minf(1.0, minf(WEB_MAX_PIXEL_RATIO / maxf(ratio, 1.0), WEB_MAX_HEIGHT / maxi(size.y, 1)))
	if msaa_cut or scale < 1.0:
		return base * scale
	var limit := sqrt(WEB_DETAIL_PIXELS / maxf(float(size.x) * size.y, 1.0))
	return maxf(base, minf(1.0, minf(base * sqrt(2.0), limit)))


## How much of the sun a shadow keeps out under the sky preset `sky` (its key):
## the web's shadow_opacity_<sky>, or 1 for a sky without one, off the web, or
## without WEB.sun_gain's correction. Lighting._web_tone sets it.
static func shadow_opacity(sky: String) -> float:
	if shadowed_light_gain() >= 1.0:
		return 1.0
	return float(settings.get("shadow_opacity_" + sky, 1.0))


## The factor on a shadow-casting light's energy: WEB.sun_gain on the web (which
## says why), 1 elsewhere. Only for lights that cast a shadow; Compatibility draws
## the others in the base pass.
static func shadowed_light_gain() -> float:
	return float(settings.get("sun_gain", 1.0)) if web() else 1.0


## True when the web build keeps FXAA's pass ready on View3D (see WEB.post_aa),
## whether or not it is drawing now.
static func post_aa_built() -> bool:
	return web() and not str(settings.get("post_aa", "0")) in ["0", "false", "off"]


## True when the web build draws FXAA on View3D's picture now (see WEB.post_aa);
## day is false while the lighting has its floodlights on.
static func post_aa(day: bool) -> bool:
	if not post_aa_built():
		return false
	if str(settings.post_aa) in ["1", "true", "on"]:
		return true
	return day and msaa_mode() != Viewport.MSAA_4X


## The MSAA a viewport draws with for the current settings and web FrameGuard cut.
static func msaa_mode() -> Viewport.MSAA:
	match settings.aa:
		"msaa":
			return Viewport.MSAA_2X if guard_msaa else Viewport.MSAA_4X
		"msaa2":
			return Viewport.MSAA_2X
	return Viewport.MSAA_DISABLED


static func _atlas_size(want: int) -> int:
	var size := want
	var rd := _rendering_device()
	if rd != null:
		size = mini(size, int(rd.limit_get(_device_constant(&"LIMIT_MAX_TEXTURE_SIZE_2D"))))
	if size > 8192 and int(OS.get_memory_info().get("physical", 0)) < 12 * 1024 * 1024 * 1024:
		size = 8192
	return size


static func set_desktop_upscaling(viewport: Viewport, temporal_upscale: bool) -> void:
	var aa := "fsr2" if temporal_upscale else "taa"
	_desktop_aa = aa
	# DLSS and FSR 2 share a render size and motion inputs. Changing between
	# them shouldn't rebuild either the viewport or unrelated shadow settings.
	if settings.aa != aa:
		settings = _load(_preset)
		_apply_aa(viewport)


static func apply(viewport: Viewport) -> void:
	view = viewport
	quality()
	viewport.anisotropic_filtering_level = settings.aniso as Viewport.AnisotropicFiltering
	viewport.mesh_lod_threshold = settings.mesh_lod_threshold
	viewport.use_debanding = settings.debanding
	viewport.positional_shadow_atlas_size = settings.positional_atlas
	_apply_aa(viewport)
	RenderingServer.global_shader_parameter_set("gfx_detail", Vector4(settings.road_detail_near, settings.road_detail_far, settings.terrain_detail_near, settings.terrain_detail_far))


## The tier's settings for one player's pane of a split screen (SplitView). Every pane
## draws the scene's geometry again, so distant meshes use the Default tier's detail.
static func apply_pane(viewport: Viewport, native: bool) -> void:
	viewport.anisotropic_filtering_level = settings.aniso as Viewport.AnisotropicFiltering
	viewport.mesh_lod_threshold = maxf(settings.mesh_lod_threshold, 1.0)
	viewport.use_debanding = settings.debanding
	viewport.positional_shadow_atlas_size = mini(settings.positional_atlas, 4096)
	_apply_aa(viewport)
	# A temporal upscaler (FSR 2, or DLSS in its place) keeps a history and buffers for
	# each view. The panes add up to one screen, so plain TAA at full size costs little more.
	if viewport.scaling_3d_mode in [Viewport.SCALING_3D_MODE_FSR2, Viewport.SCALING_3D_MODE_METALFX_TEMPORAL]:
		viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		viewport.scaling_3d_scale = 1.0
		viewport.use_taa = true
	elif native and not web() and not mobile():
		viewport.scaling_3d_scale = 1.0


## The antialiasing blends frames together, following motion vectors.
static var temporal := false


static func _apply_aa(viewport: Viewport) -> void:
	# The web FrameGuard's resolution cut sizes View3D's picture (view_output).
	viewport.scaling_3d_scale = settings.scale
	viewport.fsr_sharpness = 0.2
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.use_taa = false
	viewport.msaa_3d = msaa_mode()
	match settings.scale_mode:
		"fsr":
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		"metalfx_spatial":
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_SPATIAL if OS.get_name() in ["macOS", "iOS"] else Viewport.SCALING_3D_MODE_FSR
		_:
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	temporal = false
	match settings.aa:
		"none":
			pass
		"taa":
			viewport.use_taa = true
			temporal = true
		"taa_fxaa":
			viewport.use_taa = true
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			temporal = true
		"taa_smaa":
			viewport.use_taa = true
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
			temporal = true
		"msaa", "msaa2":
			pass
		"fxaa":
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		"metalfx":
			var apple := OS.get_name() in ["macOS", "iOS"]
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_TEMPORAL if apple else Viewport.SCALING_3D_MODE_FSR2
			temporal = true
		"fsr2":
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
			temporal = true
		_:
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	viewport.texture_mipmap_bias = settings.mipmap_bias if temporal else 0.0
	RenderingServer.global_shader_parameter_set("gfx_dither", 1.0 if temporal else 0.0)


static func quality() -> void:
	RenderingServer.directional_shadow_atlas_set_size(settings.shadow_atlas, true)
	RenderingServer.directional_soft_shadow_filter_set_quality(settings.shadow_soft_quality as RenderingServer.ShadowQuality)
	RenderingServer.positional_soft_shadow_filter_set_quality(settings.positional_soft_quality as RenderingServer.ShadowQuality)
	RenderingServer.environment_set_ssao_quality(settings.ssao_quality as RenderingServer.EnvironmentSSAOQuality, settings.ssao_half, settings.ssao_adaptive, 2, 50.0, 300.0)
	RenderingServer.environment_set_ssil_quality(settings.ssil_quality as RenderingServer.EnvironmentSSILQuality, settings.ssil_half, 0.5, 4, 50.0, 300.0)
	RenderingServer.environment_set_ssr_half_size(settings.ssr_half)
	RenderingServer.environment_glow_set_use_bicubic_upscale(settings.glow_bicubic)


static func tweak(env: Environment, sun: DirectionalLight3D, sun_angle: float) -> void:
	env.ssao_enabled = settings.ssao
	env.ssil_enabled = settings.ssil
	env.ssr_enabled = settings.ssr
	env.ssr_max_steps = settings.ssr_steps
	env.ssr_depth_tolerance = 0.2
	env.glow_enabled = settings.glow
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.fog_enabled = settings.fog
	if env.sky != null and env.sky.radiance_size != _radiance(settings.sky_radiance):
		env.sky.radiance_size = _radiance(settings.sky_radiance)
	sun.shadow_enabled = settings.shadows
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if settings.shadow_splits >= 4 else (DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if settings.shadow_splits >= 2 else DirectionalLight3D.SHADOW_ORTHOGONAL)
	sun.directional_shadow_split_1 = settings.shadow_split_1
	sun.directional_shadow_split_2 = settings.shadow_split_2
	sun.directional_shadow_split_3 = settings.shadow_split_3
	sun.directional_shadow_blend_splits = settings.shadow_blend_splits
	sun.directional_shadow_max_distance = settings.shadow_distance
	sun.shadow_bias = settings.shadow_bias
	sun.shadow_normal_bias = settings.shadow_normal_bias
	sun.light_angular_distance = sun_angle if settings.shadow_sun_size else 0.0
	if settings.has("shadow_pancake"):
		var pancake: float = settings.shadow_pancake
		sun.directional_shadow_pancake_size = pancake
		sun.shadow_bias = settings.shadow_bias * (SHADOW_BIAS_DEPTH + DEFAULT_PANCAKE) / (SHADOW_BIAS_DEPTH + pancake)
	if guard_shadows == 1:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_max_distance = minf(settings.shadow_distance, FrameGuard.WEB_SHADOW_NEAR)
	elif guard_shadows >= 2:
		sun.shadow_enabled = false
	_fit_ends.clear()
	_fit_lens = Vector3.ZERO
	if settings.get("shadow_fit", false):
		var d := sun.directional_shadow_max_distance
		match sun.directional_shadow_mode:
			DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS:
				_fit_ends = PackedFloat64Array([sun.directional_shadow_split_1 * d, d])
			DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS:
				_fit_ends = PackedFloat64Array([sun.directional_shadow_split_1 * d, sun.directional_shadow_split_2 * d, sun.directional_shadow_split_3 * d, d])
			_:
				_fit_ends = PackedFloat64Array([d])
		_fit_now.resize(_fit_ends.size() + 1)
		_fit_blend = sun.directional_shadow_blend_splits


## Sizes the sun's cascades for the camera's lens. The renderer bounds each
## cascade's slice of the view with a sphere and draws its shadow map across
## that sphere, snapped to whole texels so it doesn't crawl as the camera moves.
## The sphere grows with the field of view, and the chase camera widens its lens
## with speed, so every frame drew the map at a slightly different scale and
## thin shadows crawled. This moves the cascades' ends instead, so each sphere
## keeps the size it has at the SHADOW_FIT_FOV lens: shadows reach a little less
## far while the lens is wide, and the texels stay put. A narrower lens leaves
## them at the tier's reach. Called every frame after the camera has moved; it
## does nothing until the lens changes.
static func fit_shadows(sun: DirectionalLight3D, cam: Camera3D) -> void:
	if _fit_ends.is_empty() or cam == null or not sun.shadow_enabled or cam.projection != Camera3D.PROJECTION_PERSPECTIVE:
		return
	var p := cam.get_camera_projection()
	# Half the view's width and height over its depth, and its near plane.
	var lens := Vector3(1.0 / p.x.x, 1.0 / p.y.y, p.get_z_near())
	if lens.is_equal_approx(_fit_lens):
		return
	_fit_lens = lens
	var near := lens.z
	# Half a slice's diagonal over its depth, at the lens now and at the
	# reference lens with the same aspect.
	var spread := Vector2(lens.x, lens.y).length()
	var ref_spread := tan(deg_to_rad(SHADOW_FIT_FOV) * 0.5) * Vector2(lens.x / lens.y, 1.0).length()
	_fit_now[0] = near
	for i in _fit_ends.size():
		# Blended cascades start where the one before them starts.
		var s := i - 1 if _fit_blend and i > 0 else i
		var r := _slice_radius(near if s == 0 else _fit_ends[s - 1], _fit_ends[i], ref_spread)
		# Never past the tier's own reach, which a narrow lens would push out.
		_fit_now[i + 1] = minf(_slice_end(_fit_now[s], r, spread), _fit_ends[i])
	var far := _fit_now[_fit_ends.size()]
	sun.directional_shadow_max_distance = far
	if _fit_ends.size() >= 2:
		sun.directional_shadow_split_1 = (_fit_now[1] - near) / (far - near)
	if _fit_ends.size() >= 4:
		sun.directional_shadow_split_2 = (_fit_now[2] - near) / (far - near)
		sun.directional_shadow_split_3 = (_fit_now[3] - near) / (far - near)


## Where the sun's live shadow fades out, as depths in metres along the view:
## whole up to x, gone from y; zero when the sun casts none. On the web it moves
## with the lens each frame (fit_shadows), so a far shadow drawn some other way
## can read it every frame and take over across it.
static func shadow_fade(sun: DirectionalLight3D) -> Vector2:
	if sun == null or not sun.shadow_enabled:
		return Vector2.ZERO
	var d := sun.directional_shadow_max_distance
	return Vector2(d * sun.directional_shadow_fade_start, d)


# The radius of the sphere around the corners of a view slice from depth a to b
# (its far corners are the farthest from its middle).
static func _slice_radius(a: float, b: float, spread: float) -> float:
	return sqrt(0.25 * (b - a) * (b - a) + b * b * spread * spread)


# The depth where a slice starting at a reaches radius r.
static func _slice_end(a: float, r: float, spread: float) -> float:
	var qa := 0.25 + spread * spread
	var qb := -0.5 * a
	var qc := 0.25 * a * a - r * r
	var disc := qb * qb - 4.0 * qa * qc
	if disc <= 0.0:
		return a + 0.01
	return maxf((-qb + sqrt(disc)) / (2.0 * qa), a + 0.01)


static func shader(path: String, no_flood := false, extra := "") -> Shader:
	var defines := ""
	if settings.aniso_detail:
		defines += "#define DETAIL_FILTER filter_linear_mipmap_anisotropic\n"
	if no_flood:
		defines += "#define NO_FLOOD\n"
	for e in extra.split(" ", false):
		defines += "#define %s\n" % e
	var key := path + "|" + defines
	if not _variants.has(key):
		var base: Shader = load(path)
		if defines == "":
			_variants[key] = base
			return base
		var code := base.code
		var at := code.find("\n") + 1
		var variant := Shader.new()
		variant.code = code.substr(0, at) + defines + code.substr(at)
		variant.resource_name = path.get_file().get_basename()
		_variants[key] = variant
	return _variants[key]


static func use_flood(on: bool) -> bool:
	on = on or not web()
	if on == flood:
		return false
	flood = on
	return true


static func scaled_range(v: float, cap: float) -> float:
	if v <= 0.0 or v >= cap:
		return v
	return minf(v * settings.lod_scale, cap)


static func apply_car(car: Node, watched: bool) -> void:
	if car is Car:
		(car as Car).apply_finish(watched)
	var layer := WATCHED_LAYER if watched else CAR_LAYER
	var forward := RenderingServer.get_current_rendering_method() == "forward_plus"
	for n in car.find_children("*", "GeometryInstance3D", true, false):
		var g := n as GeometryInstance3D
		# The reflected car must not include the spray behind it.
		if g.layers == WEATHER_LAYER:
			continue
		if g.layers != layer:
			# Godot 4.7 Forward+ can retain links to lights that exclude
			# the destination layer. Unpair with the old mask still live,
			# then reindex before drawing, without changing scene visibility.
			var reindex := forward and g.is_visible_in_tree()
			if reindex:
				RenderingServer.instance_set_visible(g.get_instance(), false)
			g.layers = layer
			if reindex:
				RenderingServer.instance_set_visible(g.get_instance(), true)
		var mi := g as MeshInstance3D
		if mi != null and mi.mesh != null:
			if mi.name == "FittedWheel":
				Car.Rims.sync_overrides(mi)
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i) as BaseMaterial3D
				if m == null:
					continue
				if not m.has_meta("gfx_filter"):
					m.set_meta("gfx_filter", m.texture_filter)
				m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC if settings.aniso_detail else m.get_meta("gfx_filter")
	for n in car.find_children("*", "CarModel", true, false):
		(n as CarModel).apply_graphics(watched)


static func _radiance(px: int) -> Sky.RadianceSize:
	var sizes := [32, 64, 128, 256, 512, 1024, 2048]
	var i := sizes.find(px)
	return (i if i >= 0 else 5) as Sky.RadianceSize
