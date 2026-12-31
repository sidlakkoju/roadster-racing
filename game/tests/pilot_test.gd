extends SceneTree

var drive: DriveScene
var failures := 0


func _initialize() -> void:
	preload("touch_display.gd").prepare(root)
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	OS.set_environment("PHONE_RACER_TOUCH", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 0
	root.add_child(drive)
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func _wait(count: int) -> void:
	for i in count:
		await physics_frame


func _land(when: String) -> void:
	var car := drive.car
	var vy := 0.0
	for i in 1200:
		if car.pilot_mode() == 0:
			break
		vy = car.linear_velocity.y
		await physics_frame
	var tilt := car.global_basis.y.angle_to(Vector3.UP)
	_check(car.pilot_mode() == 0 and absf(vy) < 1.0 and tilt < 0.02, "soft, level touchdown %s, %.2f m/s, %.3f rad" % [when, vy, tilt])


func _key(code: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = down
	Input.parse_input_event(e)


func _run() -> void:
	var link := PhoneReceiver.new()
	var packet := PackedByteArray()
	packet.resize(52)
	packet.encode_float(44, 0.25)
	packet.encode_float(48, -0.5)
	link._ingest(packet, 1, 0, 1, "phone")
	_check(link._flight_angles == Vector2(0.25, -0.5), "extended motion packet")
	packet.resize(60)
	packet.encode_u32(28, PhoneReceiver.STICK)
	packet.encode_float(52, 0.6)
	packet.encode_float(56, -0.8)
	link._ingest(packet, 2, 0, 2, "phone")
	_check(link._flight_stick.is_equal_approx(Vector2(0.6, -0.8)) and link._flight_angles == Vector2(0.25, -0.5), "stick packet preserves IMU")
	packet.resize(52)
	packet.encode_u32(28, 0)
	link._ingest(packet, 3, 0, 3, "phone")
	_check(link._flight_stick == Vector2.ZERO and link._flight_angles == Vector2(0.25, -0.5), "IMU packet clears stick")
	for length in [44, 40, 32]:
		packet.resize(length)
		_check(link._ingest(packet, 54 - length, 0, 2, "phone") and link._flight_angles == Vector2.ZERO, "legacy %d-byte packet clears angles" % length)
	link.free()
	await _wait(40)
	drive.race.settings.car = float(CarCatalog.index_of("roadster"))
	drive.start_mode("free", "playground")
	drive.goto("runway")
	await _wait(140)
	var touch := drive.touch
	var car := drive.car
	var gas := touch._r("throttle_track").position
	var boost := touch._r("boost").get_center()
	var fly := touch._r("fly").get_center()
	var panel := drive.settings_panel
	var sticks := PhoneReceiver.STICK | PhoneReceiver.ABSOLUTE_ROLL
	_check(touch.flight_mode == TouchControls.FlightMode.ABSOLUTE and touch.buttons & sticks == sticks, "stick with steering center roll is the default")
	touch._down(3, fly)
	_check(touch._owned("fly") and not touch._owned("throttle"), "Fly does not press the throttle around it")
	touch._up(3, fly, false)
	touch._down(3, boost)
	_check(touch._owned("boost") and not touch._owned("brake"), "Boost does not press the brake around it")
	touch._up(3, boost, false)
	_check(panel.rows().has("flight"), "touch settings offer flight controls")
	panel._act("flight", 1)
	_check(touch.flight_mode == TouchControls.FlightMode.RELATIVE, "relative roll selectable")
	panel._act("flight", 1)
	_check(touch.flight_mode == TouchControls.FlightMode.IMU, "full motion selectable")
	touch._down(1, gas)
	touch._down(2, boost)
	await _wait(16)
	var jets := car._core.jet_forces()
	_check(car.input_throttle > 0.99 and jets.size() == 10 and jets[4] == 20000 and jets[7] == 20000, "throttle plus full boost")
	touch._up(2, boost, false)
	await _wait(6)
	_check(not car._core.jet_active() and car.input_throttle > 0.99, "release only boost")
	Input.set_gravity(Vector3(0.12, -0.97, 0.18) * 9.8)
	Input.set_gyroscope(Vector3(0, 0.8, 0))
	await _wait(12)
	Input.set_gyroscope(Vector3.ZERO)
	await _wait(3)
	touch._down(2, fly)
	await _wait(90)
	_check(car._core.flight_telemetry(-1, -1).requested_rates == Vector3.ZERO, "takeoff captures all three neutral axes")
	var phone := drive.receiver
	var grip := phone.steer_rad
	var held := phone.buttons
	phone.buttons |= PhoneReceiver.STICK | PhoneReceiver.ABSOLUTE_ROLL
	_check(drive._pilot_target().z < -0.1, "absolute roll uses the centered steering angle at takeoff")
	phone.steer_rad = 0
	_check(drive._pilot_target().z == 0, "returning to steering center stops absolute roll")
	phone.buttons &= ~PhoneReceiver.ABSOLUTE_ROLL
	_check(drive._pilot_target().z > 0.1, "switching to relative restores the original takeoff reference")
	phone.steer_rad = grip
	phone.buttons = held
	_check(car.pilot_mode() == 1 and car.linear_velocity.y > 5 and car.input_throttle > 0.99, "hold Fly to climb while accelerating")
	touch._up(1, gas, false)
	touch._down(1, boost)
	await _wait(12)
	jets = car._core.jet_forces()
	_check(jets.size() == 10 and jets[4] > 10000, "airborne boost")
	touch._up(1, boost, false)
	Input.set_gyroscope(Vector3(0, 0.4, 0))
	await _wait(60)
	_check((car.global_basis.inverse() * car.angular_velocity).y > 0.3, "turning the phone commands yaw rate")
	Input.set_gyroscope(Vector3.ZERO)
	drive.receiver.set_physics_process(false)
	drive.receiver.connected = false
	await _wait(5)
	_check(car._core.jet_forces().count(0.0) == 10, "loss of phone cuts thrust")
	touch._up(2, fly, false)
	drive.receiver.set_physics_process(true)
	Input.set_gravity(Vector3.DOWN * 9.8)

	drive.goto("runway")
	await _wait(130)
	touch._down(2, fly)
	await _wait(106)
	_check(car._core.flight_telemetry(-1, -1).requested_rates == Vector3.ZERO, "a new flight captures the changed grip")
	touch._up(2, fly, false)
	await _wait(6)
	var remaining := car._core.nitrogen_kg()
	_check(car._core.flight_telemetry(-1, -1).lift_request == 0, "release cuts collective lift")
	Input.set_gravity(Vector3(-0.3, -0.95, 0) * 9.8)
	await _wait(34)
	var coast := car._core.flight_telemetry(-1, -1)
	_check(coast.phase == "Coasting" and coast.rates.z > 1.0 and coast.kg < remaining, "coasting uses jets to roll without Fly")
	Input.set_gravity(Vector3.DOWN * 9.8)
	for i in 300:
		if car.pilot_mode() == 2:
			break
		await physics_frame
	_check(car.pilot_mode() == 2 and car.linear_velocity.y < 0, "landing assist catches a fall hands-free")
	_key(KEY_Q, true)
	await _wait(3)
	_check(car.pilot_mode() == 1 and car._core.flight_telemetry(-1, -1).requested_rates.y > 1, "pilot yaw overrides landing assist")
	_key(KEY_Q, false)
	await _wait(3)
	_check(car.pilot_mode() == 2, "releasing yaw restores landing assist")
	touch._down(2, fly)
	await _wait(3)
	_check(car.pilot_mode() == 1 and car._core.flight_telemetry(-1, -1).lift_request == 34000, "Fly overrides the flare")
	touch._up(2, fly, false)
	await _wait(3)
	_check(car.pilot_mode() == 2, "release Fly to resume landing")
	touch._down(1, boost)
	await _wait(3)
	_check(car.pilot_mode() == 1 and car._core.jet_forces()[4] > 0, "Boost overrides the flare")
	touch._up(1, boost, false)
	await _wait(3)
	_check(car.pilot_mode() == 2, "release Boost to resume landing")
	await _land("after overriding the flare")
	await _wait(60)
	_check(car.pilot_mode() == 0 and not car._core.jet_active(), "assist stops on contact")

	# Use a quick flip tune so there is pressure left to stop the rotation.
	drive.flight_tune.values.pitch = 360.0
	drive.flight_tune.values.roll = 420.0
	for axis in [Vector3.AXIS_X, Vector3.AXIS_Z]:
		drive.goto("runway")
		await _wait(120)
		touch._down(2, fly)
		await _wait(129)
		var tilt := Vector3(0, -0.8, 0.6) if axis == Vector3.AXIS_X else Vector3(-0.6, -0.8, 0)
		Input.set_gravity(tilt * 9.8)
		var spin := 0.0
		var inverted := false
		for i in 185:
			if i == 126:
				Input.set_gravity(Vector3.DOWN * 9.8)
			spin += (car.global_basis.inverse() * car.angular_velocity)[axis] / Engine.physics_ticks_per_second
			inverted = inverted or car.global_basis.y.y < -0.9
			await physics_frame
		_check(inverted and spin > TAU and car.pilot_mode() == 1, "sustained tilt rotates through a full turn on axis %d" % axis)
		_check(car.angular_velocity.length() < 0.1, "neutral arrests spin on axis %d" % axis)
		touch._up(2, fly, false)

	drive.goto("runway")
	await _wait(130)
	_key(KEY_SPACE, true)
	await _wait(86)
	jets = car._core.jet_forces()
	_check(car.linear_velocity.length() > 26.83 and jets.size() == 10 and jets[4] > 0.0, "Space continues past 60 mph")
	_key(KEY_S, true)
	await _wait(5)
	_check(not car._core.jet_active(), "brake cuts ground boost")
	_key(KEY_SPACE, false)
	_key(KEY_S, false)
	drive.goto("runway")
	await _wait(130)
	_key(KEY_J, true)
	await _wait(65)
	drive.flight_tune.set_value(0, 42.0)
	await _wait(5)
	_check(car._core.flight_telemetry(-1, -1).lift_request == 42000, "lift tuning applies in flight")
	_key(KEY_D, true)
	_key(KEY_W, true)
	_key(KEY_Q, true)
	await _wait(20)
	var rates: Vector3 = car._core.flight_telemetry(-1, -1).requested_rates
	_check(rates.z < -7 and rates.x < -6 and rates.y > 2 and not drive.camera.looking_back, "keyboard commands body rates and overrides rear view")
	_key(KEY_D, false)
	_key(KEY_W, false)
	_key(KEY_Q, false)
	_key(KEY_J, false)
	await _wait(4)
	_check(car._core.flight_telemetry(-1, -1).lift_request == 0.0, "releasing J cuts collective lift")
	drive.flight_tune.reset()

	# Shove the car while it climbs, rewind, fly on and land.
	drive.goto("runway")
	await _wait(130)
	_check(car.model().actuators.fan_level() > 0.99, "fans run on the ground")
	_key(KEY_J, true)
	await _wait(60)
	_check(car.wheels.all(func(w): return not w.grounded), "all tyres clear")
	car.apply_torque_impulse(Vector3(220, 370, 110))
	car.apply_central_impulse(Vector3(500, 0, -200))
	await _wait(2)
	_check(car.angular_velocity.length() > 0.05, "shove spins the car")
	await _wait(34)
	_check(car.angular_velocity.length() < 0.01 and car.global_basis.y.angle_to(Vector3.UP) > 0.002, "Fly stops the spin and holds the new angle")
	drive.time.hold_rewind = true
	await _wait(30)
	var saved: float = car._core.flight_telemetry(drive.time.displayed_frame(), -1).kg
	drive.time.hold_rewind = false
	await _wait(3)
	_check(car.hover_active() and car._core.nitrogen_kg() == saved, "rewind restores the flight and its gas")
	var climb := car.linear_velocity.y
	drive.time.resume()
	await _wait(30)
	_check(car.pilot_mode() == 1 and car.linear_velocity.y > climb + 1.0 and car._core.nitrogen_kg() < saved, "the restored flight keeps climbing")
	_key(KEY_J, false)
	await _land("after a shove and a rewind")
	_check(car.model().actuators.fan_level() < 0.05, "fans spin down in flight")
	await _wait(180)
	_check(car.model().actuators.fan_level() > 0.99, "fans restart after landing")

	var mass := car.tuning.mass
	car.tuning.mass = 2350.0
	car.apply_tuning()
	drive.goto("runway")
	await _wait(130)
	_key(KEY_J, true)
	await _wait(100)
	_check(car.linear_velocity.y > 1.0, "lifts the 2350 kg tune")
	_key(KEY_J, false)
	await _land("at 2350 kg")
	car.tuning.mass = mass
	car.apply_tuning()

	drive.goto("runway")
	await _wait(130)
	panel._act("flight", 1)
	await _wait(4)
	_check(not touch._r("stick").has_area(), "stick stays out of the throttle zone while driving")
	touch._down(2, fly)
	touch._down(1, gas)
	await _wait(90)
	var pad := touch._r("stick")
	_check(pad.has_area() and pad.end.x < gas.x, "stick appears left of the throttle on takeoff")
	# A custom Boost on the right must remain reachable when the stick appears.
	var center := pad.get_center() / touch.size
	drive.hud_layout._saved["boost"] = Vector3(center.x, center.y, 1.0)
	await _wait(4)
	var shifted := touch._r("stick")
	_check(shifted.has_area() and not shifted.intersects(touch._r("boost")), "stick clears a repositioned Boost")
	touch._down(3, pad.get_center())
	_check(touch._owned("boost"), "airborne Boost responds at its new position")
	touch._up(3, pad.get_center(), false)
	drive.hud_layout._saved.erase("boost")
	await _wait(4)
	touch._down(3, pad.get_center())
	touch._move(3, pad.get_center() + pad.size * Vector2(1, -1))
	await _wait(6)
	rates = car._core.flight_telemetry(-1, -1).requested_rates
	_check(rates.x < -1.5 and rates.y < -1.5 and car.input_throttle > 0.99, "push up and right to pitch down and yaw right without stealing throttle")
	touch._up(3, pad.end, true)
	touch._up(2, fly, false)
	touch._up(1, gas, false)
	Input.set_gravity(Vector3(-0.25, -0.90, 0.35) * 9.8)
	Input.set_gyroscope(Vector3(0, 2, 0))
	await _wait(12)
	rates = car._core.flight_telemetry(-1, -1).requested_rates
	_check(touch._r("stick").has_area() and rates.x == 0 and rates.y == 0 and rates.z > 1, "cancel centers stick while motion affects only roll in coast")
	panel._act("flight", -1)
	await _wait(4)
	rates = car._core.flight_telemetry(-1, -1).requested_rates
	_check(not touch._r("stick").has_area() and rates.x > 1 and rates.y > 0.5 and rates.z > 1, "midair IMU switch preserves all three takeoff references")
	Input.set_gravity(Vector3.DOWN * 9.8)
	Input.set_gyroscope(Vector3.ZERO)

	drive.goto("solo")
	await _wait(100)
	_key(KEY_SPACE, true)
	await _wait(10)
	_check(drive.solo_hot_lap and car._core.jet_active(), "hot lap supports boost")
	_key(KEY_SPACE, false)
	_key(KEY_J, true)
	await _wait(50)
	_check(car.pilot_mode() == 1 and car.linear_velocity.y > 1.0, "hot lap supports flight")
	_key(KEY_J, false)

	drive.race.settings.opponents = 2.0
	drive.goto("race")
	await _wait(70)
	touch._down(2, fly)
	await _wait(20)
	_check(car.hold and drive.rocket_available() and not car._core.jet_active(), "staged Roadster shows buttons and waits for green")
	await _wait(390)
	_check(drive.race.racing and car.pilot_mode() == 1 and car.linear_velocity.y > 1.0, "holding Fly across countdown takes off at green")
	touch._down(1, boost)
	await _wait(10)
	jets = car._core.jet_forces()
	_check(jets.size() == 10 and jets[4] > 10000, "race supports airborne boost")
	touch._up(1, boost, false)
	touch._up(2, fly, false)
	drive.watch(1)
	_check(not drive.rocket_available(), "spectating another car does not control its jets")
	drive.watch_own()
	_check(drive.rocket_available(), "returning to the player restores the controls")

	drive.race.settings.car = float(CarCatalog.index_of("gt3rs"))
	drive.start_mode("free", "playground")
	drive.goto("runway")
	await _wait(130)
	drive.car.start_flight("pilot")
	_check(drive.car.definition.id == "gt3rs" and not drive.car.hold and not drive.car._core.jet_active(), "other cars stay grounded")
	quit(1 if failures else 0)
