class_name CarDefinition
extends Resource

const MAKERS := ["Tesla", "Porsche"]

@export var id := ""
@export var display_name := ""
@export var plain_name := ""
@export var factory_tuning: CarTuning
@export var engine_sound: EngineSound
@export var model: PackedScene
@export var detailed_model_path := ""
## The model by path instead, loaded when the car is built (the web copy's cars, whose
## models can come in a later pack: tools/web/web_cars.py).
@export var model_file := ""
@export var show_branding := true
@export var driver_eye := Vector3.ZERO
## Vertical field of view in degrees and resting pitch in radians.
@export var cockpit_fov := 56.0
@export var cockpit_pitch := -0.05
@export var model_offset := Vector3.ZERO
@export var trim := ""
# How steeply the underside of the collision hull sweeps up past the front and
# rear axles (degrees). 0 keeps a flat floor out to the bumpers.
@export var approach_angle_deg := 0.0
@export var departure_angle_deg := 0.0
## The first selection in the garage. Keep paint indices stable for saved
## choices and the controller's catalog.
@export var default_paint := 0
@export var paints: Array[Color] = []
@export var paint_names: PackedStringArray = []
# Low-beam headlights: the colour of their light, how far ahead the cut-off
# meets the road (m), how far either side of the car the pool spreads (m),
# how bright they are against a typical beam, and whether they are halogen
# (a softer, shorter pool with a hot centre) rather than LED or laser.
@export var beam_color := Color(1.0, 0.84, 0.64)
@export var beam_reach := 32.0
@export var beam_width := 5.0
@export var beam_power := 0.8
@export var beam_halogen := true

## Like the base model, the detailed car is reused across track changes.
var _detailed_scene: PackedScene
var _geometry: Resource


func model_scene() -> PackedScene:
	if detailed_model_path != "" and ResourceLoader.exists(detailed_model_path):
		if _detailed_scene == null or _detailed_scene.resource_path != detailed_model_path:
			_detailed_scene = load(detailed_model_path) as PackedScene
		if _detailed_scene != null:
			return _detailed_scene
	# The web copy stores a path. Keep the scene alive between instancing,
	# shadow setup and collision setup, just as the native definition does.
	if model_file != "" and model == null and ResourceLoader.exists(model_file):
		model = load(model_file) as PackedScene
	return model


## Web ships the base model's geometry, native exports the detailed model's when available.
func geometry_path() -> String:
	var path := model_path()
	return "res://baked_start/%s_%s.res" % [id, path.get_file().get_basename()] if path != "" else ""


func baked_geometry() -> Resource:
	var path := geometry_path()
	if path == "":
		return null
	if _geometry == null or _geometry.resource_path != path:
		_geometry = load(path) if ResourceLoader.exists(path) else null
	return _geometry


## The path of the scene model_scene() loads.
func model_path() -> String:
	if detailed_model_path != "" and ResourceLoader.exists(detailed_model_path):
		return detailed_model_path
	if model_file != "":
		return model_file
	return model.resource_path if model != null else ""


## Every model the car may load, for asking the web for their packs (WebContent).
func model_paths() -> PackedStringArray:
	var out := PackedStringArray()
	for path in [detailed_model_path, model_file]:
		if path != "":
			out.append(path)
	return out


static func hides_makers() -> bool:
	return OS.has_feature("ios") or OS.get_environment("PHONE_RACER_PLAIN_CARS") == "1"


func full_name() -> String:
	return display_name if show_branding or plain_name == "" else plain_name


func name_shown() -> String:
	var shown := full_name()
	if hides_makers():
		for maker: String in MAKERS:
			shown = shown.trim_prefix(maker + " ")
	return shown


func maker_shown() -> String:
	var shown := full_name()
	return shown.get_slice(" ", 0) if show_branding and not hides_makers() and " " in shown else ""


func tuning_path() -> String:
	return "res://tuning/%s.tres" % id


func engine_sound_path() -> String:
	return "res://tuning/engine_%s.tres" % id


func load_engine_sound() -> EngineSound:
	var path := SavePath.read(engine_sound_path())
	if ResourceLoader.exists(path):
		var saved := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as EngineSound
		if saved != null and saved.car_id == id:
			return saved
	return engine_sound.duplicate()


func load_tuning() -> CarTuning:
	var path := SavePath.read(tuning_path())
	if ResourceLoader.exists(path):
		var saved := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as CarTuning
		if saved != null and saved.car_id == id:
			return saved
	return factory_tuning.duplicate()


func paint(i: int) -> Color:
	return paints[posmod(i, paints.size())] if not paints.is_empty() else Color(0.75, 0.76, 0.78)


func paint_name(i: int) -> String:
	return paint_names[posmod(i, paint_names.size())] if not paint_names.is_empty() else ""
