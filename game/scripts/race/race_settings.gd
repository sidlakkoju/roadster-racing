class_name RaceSettings
extends Resource

## One of DifficultyPreset.IDS.
@export var difficulty := DifficultyPreset.DEFAULT
@export var ai_level := 3.0
@export var opponents := 7.0
@export var laps := 3.0
@export var car := 0.0
## A missing paint uses the model's default. Index zero remains selectable.
@export var paint := -1.0
@export var parked_paints: Dictionary[String, int] = {}
@export var gt3rs_rims := "white"
@export var roadster_rims := "stock"
@export var roadster_calipers := "red"
## What players 2 to 4 picked in the split-screen garage, by player index.
@export var specs: Dictionary[int, PlayerSpec] = {}
@export var lighting := 0.0
@export var graphics := 2.0
@export var native_resolution := false
# Unset display preferences respect launcher flags and older saved games.
@export var desktop_mode := -1
@export var window_size := Vector2i.ZERO
@export var fullscreen_height := 0
@export var auto_quality := false
@export var desktop_vsync := -1
@export var desktop_limit := -1
@export var desktop_upscaling := -1
@export var desktop_generation := false
## Local preference. DriveScene activates it only on a capable Metal device.
@export var metal_rays := true
@export var frame_rate := 0.0
@export var track := "circuit"
@export var mode := "race"
## The ghost in free drive, one of GhostRacer.MODES.
@export var ghost := "off"
@export var units := "mph"
## How the screen divides between players, one of LocalPlayers.DIRECTIONS.
@export var split_direction := "auto"
@export_range(-10, 10) var steering_sensitivity := 0
## The web's motion blur (MotionBlur): 1 on, 0 off, -1 not chosen yet, which defaults
## to off on touch screens and for browsers asking for reduced motion.
@export var motion_blur := -1.0


func paint_for(index: int) -> int:
	var def := CarCatalog.get_car(index)
	if index == roundi(car) and paint >= 0.0:
		return roundi(paint)
	return parked_paints.get(def.id, def.default_paint)


func select_car(index: int) -> void:
	var previous := roundi(car)
	parked_paints[CarCatalog.get_car(previous).id] = paint_for(previous)
	paint = float(paint_for(index))
	car = float(index)


func rims_for(id: String) -> String:
	match id:
		"gt3rs": return gt3rs_rims
		"roadster": return roadster_rims
		_: return "stock"


## What a player drives. Player 1's is a copy: change it through FrontEnd.set_value.
## The others start in player 1's car, each in another colour.
func spec(player: int) -> PlayerSpec:
	if specs.has(player) and player > 0:
		return specs[player]
	var out := PlayerSpec.new()
	out.car = clampi(roundi(car), 0, CarCatalog.count() - 1)
	var def := out.def()
	out.paints[def.id] = posmod(paint_for(out.car) + player, maxi(def.paints.size(), 1))
	out.rims = {"gt3rs": gt3rs_rims, "roadster": roadster_rims}
	out.calipers = roadster_calipers
	if player > 0:
		specs[player] = out
	return out
