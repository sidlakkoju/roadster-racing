class_name WebPage
extends RefCounted
## The page around the web build (web/shell.html): URL parameters, whether the
## visitor has a touchscreen, and tilt for steering. Godot's web build reads no
## motion sensors, so the page turns deviceorientation events into a gravity
## vector in window.phoneRacer.tilt. Everything here is inert off the web.

static var _page: JavaScriptObject
static var _tilt: JavaScriptObject
static var _touch := -1
static var _ready_sent := false
static var _busy := false
static var _on_hidden: JavaScriptObject
static var _on_race: JavaScriptObject
static var _busy_stage := ""
static var _busy_fraction := -1.0
static var _counted := {}


static func active() -> bool:
	return OS.has_feature("web")


## A URL parameter, "" when absent: ?GFX_TIER=low, ?touch=1.
static func param(name: String) -> String:
	if not active():
		return ""
	var value: Variant = JavaScriptBridge.eval("new URLSearchParams(location.search).get(%s) || ''" % JSON.stringify(name), true)
	return str(value) if value != null else ""


## A value from the page's config.js (written by tools/build_web.sh), "" when unset.
static func config(key: String) -> String:
	if not active():
		return ""
	var value: Variant = JavaScriptBridge.eval("String(((window.phoneRacerConfig || {})[%s]) || '')" % JSON.stringify(key), true)
	return str(value) if value != null else ""


## Shows a value on window.phoneRacer for tests and debugging.
static func publish(key: String, value: String) -> void:
	if active():
		JavaScriptBridge.eval("window.phoneRacer && (window.phoneRacer[%s] = %s)" % [JSON.stringify(key), JSON.stringify(value)], true)


## Counts something the player did, once per page load (shell.html's count()). Web only: the
## apps collect nothing, and their privacy policy says so.
static func count(event: String) -> void:
	if not active() or _counted.has(event):
		return
	_counted[event] = true
	JavaScriptBridge.eval("window.phoneRacer && window.phoneRacer.count && window.phoneRacer.count(%s)" % JSON.stringify(event), true)


## Tells the page a mode began: it takes down its loading screen if it was waiting for a
## race, and counts "<mode>-start".
static func mode_started(mode: String) -> void:
	if active():
		JavaScriptBridge.eval("window.phoneRacer && window.phoneRacer.modeStarted && window.phoneRacer.modeStarted(%s)" % JSON.stringify(mode), true)


## Lets the page start a race itself (phoneRacer.startRace), so a first visit on a phone
## goes from loading to the grid without the menu. Call before ready().
static func on_race(start: Callable) -> void:
	if not active():
		return
	var page := JavaScriptBridge.get_interface("phoneRacer")
	if page == null:
		return
	_on_race = JavaScriptBridge.create_callback(func(_args: Array) -> void: start.call_deferred())
	page.startRace = _on_race


## True while the page draws the game turned a quarter, because the phone is upright and its
## browser may never rotate (Instagram's doesn't). The top of the picture is at the
## phone's right edge.
static func sideways() -> bool:
	return active() and _bind() and bool(_page.sideways)


## Whether the player is at this page rather than another window. True when the page can't say.
static func focused() -> bool:
	if not active():
		return true
	var value: Variant = JavaScriptBridge.eval("document.hasFocus()", true)
	return value == null or bool(value)


## True on phones and tablets, where the game drives by touch and tilt
## instead of a keyboard or a paired phone. ?touch=1 or ?touch=0 overrides it.
static func touch() -> bool:
	if not active():
		return false
	if _touch < 0:
		_touch = 1 if _bind() and bool(_page.touch) else 0
	return _touch == 1


## The display's refresh rate as the page measured it while loading, 0 until known.
static func display_hz() -> int:
	if not active() or not _bind():
		return 0
	return int(_page.displayHz)


## Asks the page to run the game at about fps: on a display faster than that
## it hands the engine every second (third...) display frame.
static func set_frame_rate(fps: int) -> void:
	if active() and _bind():
		_page.setFrameRate(fps)


## Tells the page the game is drawing, so it can take its loading screen down.
static func ready() -> void:
	if _ready_sent or not active():
		return
	_ready_sent = true
	_watch_visibility()
	JavaScriptBridge.eval("window.phoneRacer && window.phoneRacer.onGameReady && window.phoneRacer.onGameReady()", true)


## A hidden page doesn't draw, so the game stands still where it was, and a phone's
## browser may drop the page meanwhile. The page calls phoneRacer.onHidden when it is
## hidden or shown again, and the game gets what an app going to the background and
## back gets on iOS: NOTIFICATION_APPLICATION_PAUSED (DriveScene pauses a race on
## touch and saves) and NOTIFICATION_APPLICATION_RESUMED.
static func _watch_visibility() -> void:
	var page := JavaScriptBridge.get_interface("phoneRacer")
	if page == null:
		return
	_on_hidden = JavaScriptBridge.create_callback(func(args: Array) -> void:
		var hidden := args.size() > 0 and bool(args[0])
		Engine.get_main_loop().notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED if hidden else MainLoop.NOTIFICATION_APPLICATION_RESUMED))
	page.onHidden = _on_hidden


## Shows the page's busy card over the game: for a block the game can't split up (a new
## scene entering the tree), during which it can't draw. The card animates on the
## page's compositor meanwhile; it shows from the next frame drawn.
## `card` is where the game's own card is drawn and `view` the interface's size, both in
## interface units; an empty card puts it low in the centre.
static func busy(stage: String, title := "", card := Rect2(), view := Vector2.ZERO) -> void:
	if not active():
		return
	_busy = true
	var data := {"stage": stage, "title": title, "x": card.position.x, "y": card.position.y, "w": card.size.x, "h": card.size.y, "vw": view.x, "vh": view.y}
	_busy_stage = stage
	_busy_fraction = -1.0
	JavaScriptBridge.eval("window.phoneRacer && window.phoneRacer.busy && window.phoneRacer.busy(%s)" % JSON.stringify(data), true)


## Update just the label and fill. A negative fraction means the duration is unknown.
static func busy_stage(stage: String, fraction := -1.0) -> void:
	if not _busy:
		return
	if stage == _busy_stage and fraction == _busy_fraction:
		return
	_busy_stage = stage
	_busy_fraction = fraction
	if _bind():
		_page.busyStage(stage, fraction)


## True once the page's loading screen has gone (see ready()).
static func is_ready() -> bool:
	return _ready_sent


## Takes the busy card down. Cheap to call every frame.
static func idle() -> void:
	if not _busy:
		return
	_busy = false
	JavaScriptBridge.eval("window.phoneRacer && window.phoneRacer.idle && window.phoneRacer.idle()", true)


## Progress of the first track build on the loading screen: `fraction` 0..1, or below 0
## for a part that can't report progress.
static func loading(stage: String, fraction: float) -> void:
	if not active():
		return
	JavaScriptBridge.eval("window.phoneRacer && window.phoneRacer.buildProgress && window.phoneRacer.buildProgress(%s, %s)" % [JSON.stringify(stage), JSON.stringify(snappedf(fraction, 0.001))], true)


## The direction of gravity in the device's frame (x right, y up the screen
## in portrait, z out of it), like Input.get_gravity() on iOS; zero until the
## page has a reading.
static func gravity() -> Vector3:
	if not active() or not _bind():
		return Vector3.ZERO
	if not _tilt.ok:
		return Vector3.ZERO
	return Vector3(float(_tilt.x), float(_tilt.y), float(_tilt.z))


static func _bind() -> bool:
	if _tilt != null:
		return true
	_page = JavaScriptBridge.get_interface("phoneRacer")
	if _page == null:
		return false
	_tilt = _page.tilt
	return _tilt != null
