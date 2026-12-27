class_name TuningSchema
extends RefCounted

const SHAPER_PATH := "res://tuning/steering.tres"

const ROWS := [
	["Phone tilt", "shaper", "max_tilt_deg", 1.0, 15.0, 120.0],
	["Phone tilt", "shaper", "deadzone", 0.005, 0.0, 0.3],
	["Phone tilt", "shaper", "exponent", 0.05, 0.5, 3.0],
	["Steering", "car", "max_steer_deg", 1.0, 10.0, 60.0],
	["Steering", "car", "high_speed_steer_deg", 0.5, 2.0, 30.0],
	["Steering", "car", "steer_speed_ref", 1.0, 10.0, 90.0],
	["Steering", "car", "steer_smoothing", 0.005, 0.0, 0.2],
	["Steering", "car", "countersteer_assist", 0.05, 0.0, 1.5],
	["Steering", "car", "rear_steer_low", 0.01, -0.3, 0.0],
	["Steering", "car", "rear_steer_high", 0.01, 0.0, 0.4],
	["Assists", "car", "tc_enabled", 1.0, 0.0, 1.0],
	["Assists", "car", "tc_min_speed", 5.0, 0.0, 200.0],
	["Assists", "car", "tc_slip_limit", 0.1, 1.0, 4.0],
	["Assists", "car", "abs_enabled", 1.0, 0.0, 1.0],
	["Tyres", "car", "tire_grip", 0.02, 0.5, 1.7],
	["Tyres", "car", "rear_grip_scale", 0.01, 0.6, 1.4],
	["Tyres", "car", "peak_slip_ratio", 0.005, 0.03, 0.3],
	["Tyres", "car", "peak_slip_angle_deg", 0.25, 2.0, 20.0],
	["Tyres", "car", "tire_falloff", 0.05, 1.05, 1.95],
	["Tyres", "car", "load_sensitivity", 0.01, 0.6, 1.0],
	["Brakes", "car", "brake_torque", 250.0, 1000.0, 30000.0],
	["Brakes", "car", "brake_bias_front", 0.01, 0.3, 0.9],
	["Suspension", "car", "spring_front", 1000.0, 10000.0, 250000.0],
	["Suspension", "car", "spring_rear", 1000.0, 10000.0, 250000.0],
	["Suspension", "car", "damper_bump", 100.0, 500.0, 20000.0],
	["Suspension", "car", "damper_rebound", 100.0, 500.0, 20000.0],
	["Suspension", "car", "anti_roll_front", 1000.0, 0.0, 150000.0],
	["Suspension", "car", "anti_roll_rear", 1000.0, 0.0, 150000.0],
	["Body", "car", "mass", 25.0, 600.0, 3000.0],
	["Body", "car", "com_height", 0.01, -0.3, 0.6],
	["Body", "car", "com_forward", 0.02, -0.6, 0.6],
	["Engine", "car", "peak_torque", 10.0, 100.0, 1500.0],
	["Engine", "car", "final_drive", 0.05, 2.0, 10.0],
	["Engine", "car", "shift_up_rpm", 100.0, 4000.0, 9500.0],
	["Engine", "car", "shift_down_rpm", 100.0, 1500.0, 8000.0],
	["Engine", "car", "lsd_stiffness", 5.0, 0.0, 200.0],
	["Engine", "car", "lsd_preload", 10.0, 0.0, 1000.0],
	["Engine", "car", "torque_vectoring", 0.5, 0.0, 20.0],
	["Engine", "car", "reverse_engage_kmh", 0.5, 0.5, 20.0],
	["Downforce", "car", "downforce_front", 5.0, 0.0, 500.0],
	["Downforce", "car", "downforce_rear", 5.0, 0.0, 700.0],
	["Aero", "car", "fan_downforce", 50.0, 0.0, 5000.0],
	["Aero", "car", "aero_ride_sensitivity", 0.05, 0.0, 2.0],
	["Aero", "car", "drag_area", 0.02, 0.1, 2.0],
]

const CATEGORIES := ["Controls", "Tyres & brakes", "Suspension & body", "Engine & drivetrain", "Aero", "Feedback", "Race", "Difficulty"]
const TOGGLES := ["flat"]
const META := {
	"max_tilt_deg": ["Controls", "Max tilt", "°", "Phone tilt that gives full steering lock.", 1.0],
	"deadzone": ["Controls", "Centre deadzone", "%", "Tilt around centre that is ignored, as a share of max tilt.", 100.0],
	"exponent": ["Controls", "Response curve", "", "1 is linear. Higher is calmer near centre and quicker near full tilt.", 1.0],
	"max_steer_deg": ["Controls", "Steering lock", "°", "Front wheel angle at full lock when slow.", 1.0],
	"high_speed_steer_deg": ["Controls", "High-speed lock", "°", "Front wheel angle at full lock once at speed.", 1.0],
	"steer_speed_ref": ["Controls", "Lock fade speed", "km/h", "Speed at which the lock has narrowed to the high-speed angle.", 3.6],
	"steer_smoothing": ["Controls", "Steering smoothing", "ms", "How long the wheels take to follow your tilt. Lower is sharper.", 1000.0],
	"countersteer_assist": ["Controls", "Countersteer assist", "", "How much the car steers into a slide by itself. 0 is off.", 1.0],
	"rear_steer_low": ["Controls", "Rear steer, slow", "%", "Rear wheel angle as a share of the front at low speed. Negative tightens turns.", 100.0],
	"rear_steer_high": ["Controls", "Rear steer, fast", "%", "Rear wheel angle as a share of the front at speed. Positive steadies the car.", 100.0],
	"tc_enabled": ["Controls", "Traction control", "", "Cuts power when the driven wheels spin.", 1.0],
	"tc_min_speed": ["Controls", "Traction control from", "km/h", "Traction control stays off below this speed.", 1.0],
	"tc_slip_limit": ["Controls", "Traction control slip", "×", "Wheelspin allowed before it cuts in, as a multiple of the tyre's peak slip.", 1.0],
	"abs_enabled": ["Controls", "ABS", "", "Eases the brakes when a wheel starts to lock.", 1.0],
	"tire_grip": ["Tyres & brakes", "Tyre grip", "μ", "Peak friction of all four tyres.", 1.0],
	"rear_grip_scale": ["Tyres & brakes", "Rear grip balance", "×", "Rear grip relative to the front. Below 1 loosens the rear.", 1.0],
	"peak_slip_ratio": ["Tyres & brakes", "Peak slip ratio", "%", "Wheelspin or lock-up at which traction peaks.", 100.0],
	"peak_slip_angle_deg": ["Tyres & brakes", "Peak slip angle", "°", "Slip angle at which cornering grip peaks.", 1.0],
	"tire_falloff": ["Tyres & brakes", "Grip falloff", "", "How sharply grip drops past the peak. Higher is less forgiving.", 1.0],
	"load_sensitivity": ["Tyres & brakes", "Load sensitivity", "", "Below 1, a heavily loaded tyre gains proportionally less grip.", 1.0],
	"brake_torque": ["Tyres & brakes", "Brake torque", "N·m", "Total braking torque at full pedal.", 1.0],
	"brake_bias_front": ["Tyres & brakes", "Brake bias", "% front", "Share of braking done by the front wheels.", 100.0],
	"spring_front": ["Suspension & body", "Front springs", "kN/m", "Stiffer holds the body flatter but rides bumps worse.", 0.001, 1],
	"spring_rear": ["Suspension & body", "Rear springs", "kN/m", "Stiffer holds the body flatter but rides bumps worse.", 0.001, 1],
	"damper_bump": ["Suspension & body", "Bump damping", "kN·s/m", "Resistance as the suspension compresses.", 0.001],
	"damper_rebound": ["Suspension & body", "Rebound damping", "kN·s/m", "Resistance as the suspension extends again.", 0.001],
	"anti_roll_front": ["Suspension & body", "Front anti-roll bar", "kN/m", "Stiffer reduces roll and adds understeer.", 0.001, 1],
	"anti_roll_rear": ["Suspension & body", "Rear anti-roll bar", "kN/m", "Stiffer reduces roll and adds oversteer.", 0.001, 1],
	"mass": ["Suspension & body", "Mass", "kg", "Weight of the car.", 1.0],
	"com_height": ["Suspension & body", "Centre of mass height", "cm", "Raises or lowers the weight. Higher transfers more load.", 100.0],
	"com_forward": ["Suspension & body", "Centre of mass forward", "cm", "Moves the weight toward the front axle, or the rear if negative.", 100.0],
	"peak_torque": ["Engine & drivetrain", "Peak torque", "N·m", "Engine torque at its peak. Scales the whole torque curve.", 1.0],
	"final_drive": ["Engine & drivetrain", "Final drive", ":1", "Higher accelerates harder but tops out sooner.", 1.0],
	"shift_up_rpm": ["Engine & drivetrain", "Upshift at", "rpm", "Engine speed for an automatic upshift.", 1.0],
	"shift_down_rpm": ["Engine & drivetrain", "Downshift at", "rpm", "Engine speed for an automatic downshift.", 1.0],
	"lsd_stiffness": ["Engine & drivetrain", "Diff locking", "", "How hard the limited-slip diff ties the driven wheels together.", 1.0],
	"lsd_preload": ["Engine & drivetrain", "Diff preload", "N·m", "Locking torque the diff holds even off throttle.", 1.0],
	"torque_vectoring": ["Engine & drivetrain", "Torque vectoring", "", "Strength of the active torque split between the wheels. 0 is off.", 1.0],
	"reverse_engage_kmh": ["Engine & drivetrain", "Reverse below", "km/h", "Holding the brake below this speed selects reverse.", 1.0],
	"downforce_front": ["Aero", "Front downforce", "kg", "Downforce on the front axle at 200 km/h.", 1.0],
	"downforce_rear": ["Aero", "Rear downforce", "kg", "Downforce on the rear axle at 200 km/h.", 1.0],
	"fan_downforce": ["Aero", "Fan downforce", "kg", "Suction from ground-effect fans, at any speed.", 1.0],
	"aero_ride_sensitivity": ["Aero", "Ride-height sensitivity", "×", "How much downforce changes with ride height. 0 ignores it.", 1.0],
	"drag_area": ["Aero", "Drag area", "m²", "Body drag (CdA), before the wings add their own.", 1.0],
	"master": ["Feedback", "Overall strength", "%", "Scales every vibration the phone plays.", 100.0],
	"load_feel": ["Feedback", "Cornering load", "%", "Weight that builds up as you corner and brake.", 100.0],
	"slip_feel": ["Feedback", "Tyre slip", "%", "Buzz as the tyres slide past their grip.", 100.0],
	"bump_feel": ["Feedback", "Bumps", "%", "Knocks from bumps in the road.", 100.0],
	"curb_feel": ["Feedback", "Kerbs", "%", "Rumble when the wheels run over a kerb.", 100.0],
	"engine_feel": ["Feedback", "Engine vibration", "%", "Constant hum that follows the revs.", 100.0],
	"volume": ["Feedback", "Master volume", "%", "Overall volume of the car sounds.", 100.0],
	"engine_volume": ["Feedback", "Engine volume", "%", "Engine and exhaust volume.", 100.0],
	"tire_volume": ["Feedback", "Tyre volume", "%", "Tyre squeal and surface noise.", 100.0],
	"wind_road_volume": ["Feedback", "Wind and road volume", "%", "Wind rush and road roar.", 100.0],
	"impact_volume": ["Feedback", "Impact volume", "%", "Crashes, scrapes and kerb hits.", 100.0],
	"slide_ducking": ["Feedback", "Duck engine in slides", "%", "Turns the engine down while the tyres squeal.", 100.0],
	"reverb": ["Feedback", "Reverb", "%", "Echo off walls, stands and tunnels.", 100.0],
	"opponent_volume": ["Feedback", "Opponent volume", "%", "Volume of the other cars.", 100.0],
	"cylinders": ["Feedback", "Cylinders", "", "Number of cylinders the engine sound fires.", 1.0],
	"flat": ["Feedback", "Flat engine", "", "Boxer firing order instead of a V or inline engine.", 1.0],
	"engine_burble": ["Feedback", "Idle burble", "%", "Lumpy beat at low revs.", 100.0],
	"exhaust_tone": ["Feedback", "Exhaust pitch", "×", "Raises or lowers the exhaust note.", 1.0],
	"engine_rasp": ["Feedback", "Rasp", "%", "Harsh edge on the exhaust note.", 100.0],
	"intake_roar": ["Feedback", "Intake roar", "%", "Induction noise under throttle.", 100.0],
	"overrun_crackle": ["Feedback", "Overrun crackle", "%", "Pops and crackles when you lift off.", 100.0],
	"scream": ["Feedback", "High-rev scream", "%", "Metallic wail near the redline.", 100.0],
	"motor_whine": ["Feedback", "Motor whine", "%", "Tones of the electric motor and its gears.", 100.0],
	"gear_rush": ["Feedback", "Gear rush", "%", "Mechanical noise under the motor whine.", 100.0],
	"inverter_sing": ["Feedback", "Inverter sing", "%", "High note as the car pulls away.", 100.0],
	"fan_hum": ["Feedback", "Fan hum", "%", "Ground-effect fans, which run from a standstill.", 100.0],
	"ai_level": ["Race", "AI level", "", "Opponent pace, from 1 (Rookie) to 5 (Alien).", 1.0],
	"opponents": ["Race", "Opponents", "cars", "Number of AI cars on the grid.", 1.0],
	"laps": ["Race", "Laps", "", "Race length.", 1.0],
	"steering_help": ["Difficulty", "Steering help", "%", "How much the car steers itself. You then choose where on the road it goes.", 100.0],
	"stay_on_track": ["Difficulty", "Stay on track", "%", "How firmly the car turns back when it is about to leave the road.", 100.0],
	"braking_help": ["Difficulty", "Braking help", "%", "How much the car slows down by itself for corners and cars ahead.", 100.0],
	"corner_grip": ["Difficulty", "Corner pace", "%", "Grip that braking help plans to use. Lower takes corners more slowly.", 100.0],
	"top_speed": ["Difficulty", "Speed limit", "km/h", "Your car stops accelerating here. 0 is no limit.", 1.0],
	"auto_throttle_enabled": ["Difficulty", "Automatic throttle", "", "The car drives by itself and you only steer. The brake still works.", 1.0],
	"rescue_after": ["Difficulty", "Put back on track after", "s", "Time stuck, off the road or backwards before the car is put back. 0 is never.", 1.0],
	"extra_grip": ["Difficulty", "Extra grip", "%", "Grip your car has over the others.", 100.0],
	"copv_refill": ["Difficulty", "COPV refill time", "s", "The Roadster's gas refills itself this fast. 1 is almost endless. 0 is only at the pad.", 1.0],
	"fly_height": ["Difficulty", "Easy flying height", "m", "Fly holds the Roadster level at this height and steering turns it. 0 is full flight controls.", 1.0],
	"force_aids_enabled": ["Difficulty", "Always ABS and traction control", "", "Keeps both on, whatever the car's setup says.", 1.0],
	"show_line_enabled": ["Difficulty", "Racing line", "", "Shows the racing line when a drive starts.", 1.0],
	"opponent_speed": ["Difficulty", "Opponent speed", "%", "Slows the opponents below their AI level.", 100.0],
}

var car: Car
var rows: Array = ROWS.duplicate()
var _targets := {}
var _paths := {}
var _defaults := {}
var unsaved := false


func _init(target_car: Car, target_shaper: SteeringShaper) -> void:
	car = target_car
	register("car", car.tuning, car.definition.tuning_path())
	register("shaper", target_shaper, SHAPER_PATH)


func register(key: String, resource: Resource, path: String, extra_rows: Array = []) -> void:
	_targets[key] = resource
	_paths[key] = path
	_defaults[key] = resource.get_script().new()
	if resource is CarTuning:
		var def := CarCatalog.find((resource as CarTuning).car_id)
		if def != null:
			_defaults[key] = def.factory_tuning
	if resource is EngineSound:
		var def := CarCatalog.find((resource as EngineSound).car_id)
		if def != null and def.engine_sound != null:
			_defaults[key] = def.engine_sound
	if resource is DifficultyPreset:
		_defaults[key] = DifficultyPreset.factory((resource as DifficultyPreset).id())
	rows.append_array(extra_rows)


func is_toggle(i: int) -> bool:
	var field := String(rows[i][2])
	return field.ends_with("_enabled") or field in TOGGLES


func field(i: int) -> String:
	return String(rows[i][2])


func group(i: int) -> String:
	return String(rows[i][0])


func step(i: int) -> float:
	return float(rows[i][3])


func min_value(i: int) -> float:
	return float(rows[i][4])


func max_value(i: int) -> float:
	return float(rows[i][5])


func _meta(i: int) -> Array:
	return META[field(i)]


func category(i: int) -> String:
	return String(_meta(i)[0])


func label(i: int) -> String:
	return String(_meta(i)[1])


func unit(i: int) -> String:
	return String(_meta(i)[2])


func help(i: int) -> String:
	return String(_meta(i)[3])


func display_scale(i: int) -> float:
	return float(_meta(i)[4])


func precision(i: int) -> int:
	var m := _meta(i)
	return int(m[5]) if m.size() > 5 else decimals(step(i) * display_scale(i))


static func decimals(display_step: float) -> int:
	var x := absf(display_step)
	for d in 4:
		var scaled := x * pow(10.0, d)
		if absf(scaled - roundf(scaled)) < 1e-6 * maxf(1.0, scaled):
			return d
	return 3


func format_value(i: int, v: float) -> String:
	if is_toggle(i):
		return "On" if v > 0.5 else "Off"
	var s := display_scale(i)
	var text := ("%." + str(precision(i)) + "f") % (v * s)
	if text.begins_with("-") and text.trim_prefix("-").to_float() == 0.0:
		text = text.trim_prefix("-")
	return text.replace("-", "−")


func display(i: int) -> String:
	return format_value(i, value(i))


func changed(i: int) -> bool:
	return absf(value(i) - default_value(i)) > step(i) * 0.05


func categories() -> Array:
	var out: Array = []
	for c: String in CATEGORIES:
		for i in rows.size():
			if category(i) == c:
				out.append(c)
				break
	return out


func rows_in(cat: String) -> Array:
	var out: Array = []
	for i in rows.size():
		if category(i) == cat:
			out.append(i)
	return out


func changed_count(cat: String) -> int:
	var n := 0
	for i in rows_in(cat):
		if changed(i):
			n += 1
	return n


func find_row(name: String) -> int:
	for i in rows.size():
		if field(i) == name:
			return i
	return -1


func _target(i: int) -> Resource:
	return _targets.get(rows[i][1])


func value(i: int) -> float:
	return float(_target(i).get(rows[i][2]))


func default_value(i: int) -> float:
	return float(_defaults[rows[i][1]].get(rows[i][2]))


func set_value(i: int, v: float) -> void:
	var row: Array = rows[i]
	if is_toggle(i):
		v = 1.0 if v > 0.5 else 0.0
	else:
		v = clampf(snappedf(v, float(row[3]) * 0.1), float(row[4]), float(row[5]))
	_write(i, v)


func _write(i: int, v: float) -> void:
	var row: Array = rows[i]
	var target := _target(i)
	if not is_equal_approx(float(target.get(row[2])), v):
		unsaved = true
	target.set(row[2], v)
	if row[1] in ["car", "difficulty"]:
		car.apply_tuning()


func nudge(i: int, direction: float, scale := 1.0) -> void:
	if is_toggle(i):
		set_value(i, 0.0 if value(i) > 0.5 else 1.0)
	else:
		set_value(i, value(i) + direction * float(rows[i][3]) * scale)


func reset(i: int) -> void:
	# A factory value can lie outside the slider: the one-speed Roadster never shifts.
	_write(i, default_value(i))


func reset_all() -> void:
	for i in rows.size():
		reset(i)


func save() -> String:
	var failed: PackedStringArray = []
	for key in _targets:
		var path := SavePath.of(_paths[key])
		# An unchanged difficulty keeps following the game's own file.
		if key == "difficulty" and not FileAccess.file_exists(path) and changed_count("Difficulty") == 0:
			continue
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
		if ResourceSaver.save(_targets[key], path) != OK:
			failed.append(key)
	if failed.is_empty():
		unsaved = false
		return "Saved"
	return "Save failed: %s" % ", ".join(failed)


func car_name() -> String:
	return car.definition.name_shown()


func row_dict(i: int) -> Dictionary:
	var row: Array = rows[i]
	var out := {"g": row[0], "n": row[2], "s": row[3], "min": row[4], "max": row[5], "d": default_value(i), "b": is_toggle(i), "c": category(i), "l": label(i)}
	if unit(i) != "":
		out["u"] = unit(i)
	if help(i) != "":
		out["h"] = help(i)
	if display_scale(i) != 1.0:
		out["k"] = display_scale(i)
	if _meta(i).size() > 5:
		out["p"] = precision(i)
	out["co"] = CATEGORIES.find(category(i))
	return out


func schema_dict() -> Dictionary:
	var out := []
	for i in rows.size():
		out.append(row_dict(i))
	return {"t": "schema", "rows": out, "v": values()}


func values() -> Array:
	var result := []
	for i in rows.size():
		result.append(value(i))
	return result
