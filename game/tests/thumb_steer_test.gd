extends SceneTree
## Steering with the pedal thumbs, for browsers without tilt, and what a web visitor starts with.

var failures := 0


func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		failures += 1


func _initialize() -> void:
	var t := TouchControls.new()
	t._l = {"u": 2.0}
	_check(t.thumb_steer() == 0.0, "no thumb, no steering")
	t._touches[1] = {"owner": "throttle", "start": Vector2(500, 200), "pos": Vector2(500, 90)}
	_check(t.thumb_steer() == 0.0, "the pedal alone goes straight")
	t._touches[1]["pos"] = Vector2(500 + TouchControls.THUMB_TRAVEL, 90)
	_check(is_equal_approx(t.thumb_steer(), TouchControls.MAX_CAMERA_ROLL * 0.5), "half the travel right is half lock right")
	t._touches[2] = {"owner": "brake", "start": Vector2(100, 200), "pos": Vector2(-900, 200)}
	_check(is_equal_approx(t.thumb_steer(), -TouchControls.MAX_CAMERA_ROLL), "the thumb that slid further wins, up to full lock")
	t._touches = {1: {"owner": "look", "start": Vector2.ZERO, "pos": Vector2(400, 0)}}
	_check(t.thumb_steer() == 0.0, "looking around doesn't steer")
	t.free()

	var shipped := RaceSettings.new()
	shipped.mode = "free"
	shipped.ai_level = 5.0
	shipped.laps = 7.0
	var first := RaceDirector.first_visit(shipped)
	_check(first.mode == "race" and first.ai_level == 1.0, "a first web visit gets a race against the easiest AI")
	_check(first.laps == 7.0 and shipped.mode == "free" and shipped.ai_level == 5.0, "and the shipped settings stay as they are")
	print("thumb_steer_test: %d failures" % failures)
	quit(1 if failures else 0)
