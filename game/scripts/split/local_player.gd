class_name LocalPlayer
extends RefCounted
## One person at this computer. Player 1 is the drive scene's own car, camera, HUD
## and phone; the others get theirs from LocalPlayers.

const COLORS: Array[Color] = [Color("f2efe6"), Color("ffb000"), Color("37c6ff"), Color("ff5a4f")]

## 0 to 3. Player numbers on screen are index + 1.
var index := 0
var receiver: PhoneReceiver
var car: Car
var camera: ChaseCamera
var hud: DriveHud
var feedback: CarFeedback
var haptics: HapticsLink
var guard: BoundsGuard
var assist: DriverAssist
## Null outside a race, and for someone who joined after the start.
var competitor: Competitor
## Shares the screen now.
var playing := false

var lap_time := -1.0
var last_lap := -1.0
var best_lap := -1.0
var run_top := 0.0

var last_buttons := 0
## The phone's pose at takeoff, which flying is relative to.
var neutral := Vector3.ZERO
var flying := false
var lap_start := -1.0
var track_index := -1
## When the phone was last heard, in milliseconds.
var seen := -1


func title() -> String:
	return "Player %d" % (index + 1)


func color() -> Color:
	return COLORS[index]


func clear_laps() -> void:
	lap_time = -1.0
	last_lap = -1.0
	best_lap = -1.0
	run_top = 0.0
	restart_lap()


func restart_lap() -> void:
	lap_start = -1.0
	lap_time = -1.0
	track_index = -1
