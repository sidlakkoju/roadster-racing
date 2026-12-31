extends SceneTree

# Where Boost and Fly start on each screen, in points: name, size, side inset.
const SCREENS := [
	["iPhone 18 Pro Max", Vector2i(956, 440), 62],
	["iPhone 16", Vector2i(852, 393), 59],
	["iPhone 13 mini", Vector2i(812, 375), 50],
	["iPhone SE", Vector2i(667, 375), 0],
	["iPad 13-inch", Vector2i(1376, 1032), 0],
	["iPad 11-inch", Vector2i(1210, 834), 0],
	["iPad mini", Vector2i(1133, 744), 0],
	["iPad 9", Vector2i(1080, 810), 0],
]
# The owner's own layout on an iPhone 18 Pro Max, which the defaults copy.
const WANTED := {"boost": Rect2(200.3, 12, 132, 67), "fly": Rect2(623.5, 25.5, 84.5, 57.7)}

var d: DriveScene
var failures := 0


func _initialize() -> void:
	preload("touch_display.gd").prepare(root)
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	OS.set_environment("PHONE_RACER_TOUCH", "1")
	d = load("res://scenes/drive.tscn").instantiate()
	d.open_menu = 0
	root.add_child(d)
	_go.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS " if ok else "FAIL ") + message)


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _show(screen: Array) -> void:
	OS.set_environment("PHONE_RACER_SAFE_INSET", str(screen[2]))
	# Headless, the window's own size does not follow the display server's.
	DisplayServer.window_set_size(screen[1])
	root.size = screen[1]
	await _wait(6)


func _go() -> void:
	await _wait(25)
	d.race.settings.car = float(CarCatalog.index_of("roadster"))
	d._apply_car_choice()
	await _wait(10)
	var touch := d.touch
	for screen: Array in SCREENS:
		await _show(screen)
		var u: float = touch._l["u"]
		_check(absf(touch.size.x / u - screen[1].x) < 1.5, "%s is laid out %.0f points wide" % [screen[0], touch.size.x / u])
		var map := Rect2(d.hud.size.x - DriveHud.M - DriveHud.COMPACT_MAP, DriveHud.TOP - 6.0, DriveHud.COMPACT_MAP, DriveHud.COMPACT_MAP)
		var others := {
			"timer": touch._hud_rect(d.hud.compact_timer_rect()), "COPV": touch._hud_rect(d.hud.compact_copv_rect()),
			"map": touch._hud_rect(map), "speedometer": touch._r("speedo"), "pause": touch._r("pause"),
			"brake": touch._r("brake_track"), "throttle": touch._r("throttle_track"),
		}
		for key: String in ["boost", "fly"]:
			var r := touch._r(key)
			var hit := others.keys().filter(func(name: String) -> bool: return r.grow(4.0 * u).intersects(others[name]))
			_check(r.has_area() and hit.is_empty(), "%s: %s is clear of the rest of the HUD%s" % [screen[0], key, "" if hit.is_empty() else ", hits %s" % [hit]])
			_check((touch._l["safe"] as Rect2).encloses(r) and minf(r.size.x, r.size.y) >= 44.0 * u, "%s: %s is in the safe area and big enough to press" % [screen[0], key])
	await _show(SCREENS[0])
	for key: String in WANTED:
		var r := touch._r(key)
		var u: float = touch._l["u"]
		var want: Rect2 = WANTED[key]
		var corners := [r.position / u - want.position, r.end / u - want.end]
		var off: float = corners.map(func(v: Vector2) -> float: return v.abs()[v.abs().max_axis_index()]).max()
		_check(off < 2.0, "%s is where the owner put it, %.1f points off" % [key, off])
	# Someone who moved the buttons before the defaults changed keeps their place and size.
	var u: float = touch._l["u"]
	d.hud_layout._saved = {"boost": Vector3(0.3, 0.7, 1.0), "fly": Vector3(0.7, 0.6, 1.0)}
	await _wait(3)
	var boost := touch._r("boost")
	var fly := touch._r("fly")
	_check(boost.get_center().is_equal_approx(touch.size * Vector2(0.3, 0.7)) and fly.get_center().is_equal_approx(touch.size * Vector2(0.7, 0.6)), "saved places stay")
	# At 100% on this phone both were 132 points wide, and 67 and 90 high.
	_check((boost.size / u).distance_to(Vector2(132, 67)) < 0.2 and (fly.size / u).distance_to(Vector2(132, 90.1)) < 0.2, "saved sizes stay")
	d.hud_layout._saved = {"fly": Vector3(0.7, 0.6, 1.0)}
	await _wait(3)
	_check(touch._r("fly") == fly and absf(touch._r("boost").position.y - float(touch._l["top"])) < 0.1, "a button nobody moved gets the new place")
	print("touch_layout_test: %d failures" % failures)
	quit(0 if failures == 0 else 1)
