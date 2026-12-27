class_name DifficultyPreset
extends Resource
## One difficulty: how fast the opponents are and how much the car helps its driver.
## The presets are game/difficulty/<id>.tres. Edit them there, or live in the tuning panel
## under Difficulty, which saves to game/tuning/ like a car's setup. See docs/DIFFICULTY.md.

## Easiest first. A new preset needs a file and its id here.
const IDS := ["kids", "easy", "standard", "hard", "expert"]
const DEFAULT := "standard"
## Group, target, field, step, min, max, as in TuningSchema.ROWS.
const ROWS := [
	["Difficulty", "difficulty", "steering_help", 0.05, 0.0, 1.0],
	["Difficulty", "difficulty", "stay_on_track", 0.05, 0.0, 1.0],
	["Difficulty", "difficulty", "braking_help", 0.05, 0.0, 1.0],
	["Difficulty", "difficulty", "corner_grip", 0.05, 0.3, 1.0],
	["Difficulty", "difficulty", "top_speed", 10.0, 0.0, 400.0],
	["Difficulty", "difficulty", "auto_throttle_enabled", 1.0, 0.0, 1.0],
	["Difficulty", "difficulty", "rescue_after", 0.5, 0.0, 10.0],
	["Difficulty", "difficulty", "extra_grip", 0.05, 0.0, 0.5],
	["Difficulty", "difficulty", "copv_refill", 1.0, 0.0, 60.0],
	["Difficulty", "difficulty", "fly_height", 0.5, 0.0, 15.0],
	["Difficulty", "difficulty", "force_aids_enabled", 1.0, 0.0, 1.0],
	["Difficulty", "difficulty", "show_line_enabled", 1.0, 0.0, 1.0],
	["Difficulty", "difficulty", "opponent_speed", 0.05, 0.3, 1.0],
]

@export var title := "Standard"
@export var blurb := ""

@export_group("Opponents")
## AI level picked along with this difficulty, 1 (Rookie) to 5 (Alien). Players can still change it.
@export_range(1.0, 5.0, 0.25) var opponent_level := 3.0
## Slows opponents below what their level does: the share of racing speed they may reach.
@export_range(0.3, 1.0, 0.05) var opponent_speed := 1.0

@export_group("Driving help")
## How much the car steers itself. The driver's steering then picks a place across the road.
@export_range(0.0, 1.0, 0.05) var steering_help := 0.0
## How firmly the car is turned back when it is about to leave the road.
@export_range(0.0, 1.0, 0.05) var stay_on_track := 0.0
## How much the car brakes and lifts for corners and for cars ahead.
@export_range(0.0, 1.0, 0.05) var braking_help := 0.0
## Cornering grip braking help plans to use. Lower takes corners more slowly.
@export_range(0.3, 1.0, 0.05) var corner_grip := 0.8
## The car stops accelerating here, in km/h. 0 is no limit.
@export_range(0.0, 400.0, 10.0) var top_speed := 0.0
## 1 holds the throttle, so the driver only steers. The brake still stops the car.
@export_range(0.0, 1.0, 1.0) var auto_throttle_enabled := 0.0
## Seconds stuck, off the road or facing backwards before the car is put back. 0 is never.
@export_range(0.0, 10.0, 0.5) var rescue_after := 0.0

@export_group("Car")
## Extra tyre grip for the player: 0.1 is 10%.
@export_range(0.0, 0.5, 0.05) var extra_grip := 0.0
## Seconds in which the Roadster's COPVs refill themselves from empty, even while driving or
## flying. 1 is practically endless gas. 0 refills only at the pad.
@export_range(0.0, 60.0, 1.0) var copv_refill := 0.0
## Easy flying for the Roadster: Fly holds it level this many metres up, steering turns it and
## letting go lands it. 0 leaves the full flight controls.
@export_range(0.0, 15.0, 0.5) var fly_height := 0.0
## 1 keeps ABS and traction control on, whatever the car's setup says.
@export_range(0.0, 1.0, 1.0) var force_aids_enabled := 0.0
## 1 turns the racing line on when a drive starts.
@export_range(0.0, 1.0, 1.0) var show_line_enabled := 0.0

static var _live := {}


static func factory(id: String) -> DifficultyPreset:
	return load("res://difficulty/%s.tres" % (id if id in IDS else DEFAULT))


static func tuning_path(id: String) -> String:
	return "res://tuning/difficulty_%s.tres" % id


## The preset in use, with any changes saved from the tuning panel.
static func named(id: String) -> DifficultyPreset:
	if not id in IDS:
		id = DEFAULT
	if not _live.has(id):
		var saved := SavePath.read(tuning_path(id))
		var own := load(saved) as DifficultyPreset if ResourceLoader.exists(saved) else null
		_live[id] = own if own != null else factory(id).duplicate()
	return _live[id]


func id() -> String:
	for key: String in _live:
		if _live[key] == self:
			return key
	return DEFAULT


func helps() -> bool:
	return steering_help > 0.0 or stay_on_track > 0.0 or braking_help > 0.0 or top_speed > 0.0 \
		or auto_throttle_enabled > 0.5 or rescue_after > 0.0


## The setup the player's car runs. The opponents keep the plain one.
func fit(setup: CarTuning) -> CarTuning:
	if extra_grip <= 0.0 and force_aids_enabled < 0.5:
		return setup
	var out := setup.duplicate() as CarTuning
	out.tire_grip *= 1.0 + extra_grip
	if force_aids_enabled > 0.5:
		out.abs_enabled = 1.0
		out.tc_enabled = 1.0
		out.tc_min_speed = 0.0
	return out
