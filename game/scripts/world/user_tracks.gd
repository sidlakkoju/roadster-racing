class_name UserTracks
extends RefCounted

## The player's drawn tracks, one JSON file each in `user://tracks/<id>.json`.
##
## A file keeps the raw stroke and the length it was cleaned to. Cleaning is
## deterministic, so the circuit is rebuilt from those two whenever it is needed;
## `layout_hash` (RaceTrack.layout_hash() of the cleaned control points) is stored
## to check that, and the outline and crossings are kept only to draw thumbnails
## without cleaning every track each time the list is shown.
##
## PHONE_RACER_TRACKS_DIR moves the folder (tests use a temporary one).

const FORMAT := 1
const PREFIX := "user:"
const LENGTHS := [1600.0, 2400.0, 3400.0]
const LENGTH_NAMES := ["Short", "Medium", "Long"]
const OUTLINE_POINTS := 96
const MIN_STROKE := 8

static var _cache := {}
static var _cache_dir := ""
static var _revision := 0
## The records in list order, sorted again once the revision has moved on.
static var _sorted: Array = []
static var _sorted_at := -1
## Counts the sorts, for tests/track_list_test.gd.
static var sorts := 0

## Only the drawing screen keeps an instance, for its current preview.
var _preview_stroke: PackedVector2Array
var _preview_length: float
var _draft_id := ""
var _preview := {}
## The drawing on the drawing screen that a track is being built for before it is saved
## (see draft()). find() returns it, but it isn't in the list or on disk.
static var _draft := {}


static func dir() -> String:
	var d := OS.get_environment("PHONE_RACER_TRACKS_DIR")
	return d if d != "" else "user://tracks"


static func is_user_id(id: String) -> bool:
	return id.begins_with(PREFIX)


static func catalog_id(rec: Dictionary) -> String:
	return PREFIX + String(rec.get("id", ""))


static func file_id(catalog: String) -> String:
	return catalog.substr(PREFIX.length()) if is_user_id(catalog) else catalog


## Moves on whenever a track is saved or deleted or the folder is read again, so
## callers can keep what they derive from the list until then.
static func revision() -> int:
	_refresh()
	return _revision


## Every saved track, oldest first. The array is the caller's own.
static func list() -> Array:
	if _sorted_at != revision():
		_sorted = _cache.values()
		_sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return [String(a.get("created", "")), String(a.get("id", ""))] < [String(b.get("created", "")), String(b.get("id", ""))])
		_sorted_at = _revision
		sorts += 1
	return _sorted.duplicate()


static func find(id: String) -> Dictionary:
	_refresh()
	var file := file_id(id)
	return _cache.get(file, _draft if _draft.get("id", "") == file else {})


## True for a saved track.
static func exists(id: String) -> bool:
	_refresh()
	return _cache.has(file_id(id))


## Cleans a drawing and measures the result. Returns {ok, error, control_points,
## layout_hash, outline (metres, x/z), crossings ([x, z, kind] with kind 0 bridge,
## 1 tunnel), length}.
static func analyse(stroke: PackedVector2Array, length: float) -> Dictionary:
	var out := {"ok": false, "error": ""}
	if stroke.size() < MIN_STROKE:
		out["error"] = "Draw a longer loop."
		return out
	var shape := _shape_problem(stroke)
	if shape != "":
		out["error"] = shape
		return out
	var native := NativeTrack.new()
	var cps: PackedVector2Array = native.clean_sketch(stroke, length)
	if cps.size() < 8:
		out["error"] = "Couldn't make a circuit. Try a simpler loop."
		return out
	# A flat build is enough to find the crossings and sample the outline.
	native.build(cps, Vector3.ZERO)
	var probe := RaceTrack.new()
	probe.control_points = cps
	probe.origin_offset = Vector3.ZERO
	probe._sample()
	var world := PackedVector2Array()
	for p in probe.points:
		world.append(Vector2(p.x, p.z))
	var measured := probe.length
	probe.free()
	var marks: Array = []
	var c: PackedFloat64Array = native.crossings()
	for i in range(0, c.size(), 5):
		var w := world[clampi(int(c[i]), 0, world.size() - 1)]
		marks.append([w.x, w.y, int(c[i + 2])])
	out["ok"] = true
	out["control_points"] = cps
	out["layout_hash"] = RaceTrack.hash_of(cps)
	out["outline"] = world
	out["crossings"] = marks
	out["length"] = measured
	return out


## The cleaner makes a loop out of anything, so turn down what isn't one first.
static func _shape_problem(stroke: PackedVector2Array) -> String:
	var path := 0.0
	var box := Rect2(stroke[0], Vector2.ZERO)
	for i in range(1, stroke.size()):
		path += stroke[i].distance_to(stroke[i - 1])
		box = box.expand(stroke[i])
	var span := maxf(box.size.x, box.size.y)
	if span < 1e-3 or minf(box.size.x, box.size.y) < span * 0.12:
		return "That's a line. Draw a closed loop."
	if stroke[0].distance_to(stroke[stroke.size() - 1]) > path * 0.25:
		return "End the loop near where it started."
	return ""


## Rounds a stroke the way it is stored, so what is cleaned now is what is rebuilt later.
static func quantise(stroke: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in stroke:
		out.append(Vector2(snappedf(p.x, 0.1), snappedf(p.y, 0.1)))
	return out


static func next_name() -> String:
	var used := {}
	for r: Dictionary in list():
		used[String(r.get("name", ""))] = true
	var k := list().size() + 1
	while used.has("Track %d" % k):
		k += 1
	return "Track %d" % k


## Saves a new drawing. Returns the record, or {} with "error" set.
static func create(stroke: PackedVector2Array, length: float, track_name := "") -> Dictionary:
	return UserTracks.new().save_drawing(stroke, length, track_name)


func preview(stroke: PackedVector2Array, length: float) -> Dictionary:
	_preview_stroke = quantise(stroke)
	_preview_length = length
	_preview = analyse(_preview_stroke, length)
	_draft_id = ""
	# The editor can change its result, including the outline and crossing arrays.
	return _preview.duplicate(true)


func save_drawing(stroke: PackedVector2Array, length: float, track_name: String) -> Dictionary:
	var s := quantise(stroke)
	var same: bool = _preview.get("ok", false) and length == _preview_length and s == _preview_stroke
	var a := _preview if same else analyse(s, length)
	if not a["ok"]:
		return {"error": a["error"]}
	var rec := _record(s, length, track_name, a)
	# A track may already be building under the draft's id. Saving uses it up, so saving the
	# same drawing again makes another track.
	if same and _draft_id != "":
		rec["id"] = _draft_id
	if not _write(rec):
		return {"error": "Couldn't save the track."}
	if same:
		_draft_id = ""
		_draft = {}
	return rec


## The catalogue id the drawing last previewed will be saved under, so its track can be
## built before then. "" when that drawing isn't a track.
func draft() -> String:
	if not _preview.get("ok", false):
		return ""
	if _draft_id == "":
		_draft = _record(_preview_stroke, _preview_length, "", _preview)
		_draft_id = _draft["id"]
	return PREFIX + _draft_id


static func _record(s: PackedVector2Array, length: float, track_name: String, a: Dictionary) -> Dictionary:
	var now := Time.get_datetime_string_from_system(true)
	var id := "%x%04x" % [int(Time.get_unix_time_from_system() * 1000.0), randi() % 0x10000]
	var pts: Array = []
	for p in s:
		pts.append([p.x, p.y])
	return {
		"format": FORMAT,
		"id": id,
		"name": _clean_name(track_name) if _clean_name(track_name) != "" else next_name(),
		"stroke": pts,
		"length": length,
		"created": now,
		"last_raced": "",
		"best_laps": {},
		"ai_tuned": [],
		"layout_hash": a["layout_hash"],
		"lap_length": snappedf(a["length"], 0.1),
		"crossings": a["crossings"].map(func(m: Array) -> Array: return [snappedf(m[0], 0.1), snappedf(m[1], 0.1), m[2]]),
		"outline": _thin(a["outline"]),
	}


static func rename(id: String, new_name: String) -> bool:
	# find() shares the cached record. Publish its new name only if the write succeeds.
	var rec := find(id).duplicate()
	var n := _clean_name(new_name)
	if rec.is_empty() or n == "":
		return false
	rec["name"] = n
	return _write(rec)


static func remove(id: String) -> bool:
	var rec := find(id)
	if rec.is_empty():
		return false
	var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(_path(String(rec["id"]))))
	_cache.erase(String(rec["id"]))
	_revision += 1
	return err == OK


static func mark_raced(id: String) -> void:
	var rec := find(id)
	if not rec.is_empty():
		rec["last_raced"] = Time.get_datetime_string_from_system(true)
		_write(rec)


## Keeps the best lap per car. Returns true when it is a new best.
static func record_lap(id: String, car_id: String, seconds: float) -> bool:
	var rec := find(id)
	if rec.is_empty() or seconds <= 0.0:
		return false
	var laps: Dictionary = rec.get("best_laps", {})
	var old := float(laps.get(car_id, 0.0))
	if old > 0.0 and old <= seconds:
		return false
	laps[car_id] = snappedf(seconds, 0.001)
	rec["best_laps"] = laps
	return _write(rec)


static func mark_tuned(id: String, car_id: String) -> void:
	var rec := find(id)
	if rec.is_empty():
		return
	var tuned: Array = rec.get("ai_tuned", [])
	if not car_id in tuned:
		tuned.append(car_id)
		rec["ai_tuned"] = tuned
		_write(rec)


static func stroke_of(rec: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in rec.get("stroke", []):
		out.append(Vector2(float(p[0]), float(p[1])))
	return out


## Cleans the saved stroke again: the control points the track is built from.
static func control_points(rec: Dictionary) -> PackedVector2Array:
	var stroke := stroke_of(rec)
	if stroke.size() < MIN_STROKE:
		return PackedVector2Array()
	return NativeTrack.new().clean_sketch(stroke, float(rec.get("length", 2400.0)))


static func outline(rec: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in rec.get("outline", []):
		out.append(Vector2(float(p[0]), float(p[1])))
	return out


static func detail(rec: Dictionary) -> String:
	var n := (rec.get("crossings", []) as Array).size()
	var km := float(rec.get("lap_length", rec.get("length", 0.0))) / 1000.0
	if n == 0:
		return "%.1f km · no crossings" % km
	return "%.1f km · %d crossing%s" % [km, n, "" if n == 1 else "s"]


static func _clean_name(s: String) -> String:
	return s.strip_edges().replace("\n", " ").left(32)


static func _thin(world: PackedVector2Array) -> Array:
	var out: Array = []
	var step := maxf(world.size() / float(OUTLINE_POINTS), 1.0)
	var i := 0.0
	while int(i) < world.size():
		var p := world[int(i)]
		out.append([snappedf(p.x, 0.1), snappedf(p.y, 0.1)])
		i += step
	return out


static func _path(file: String) -> String:
	return "%s/%s.json" % [dir(), file]


static func _write(rec: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir()))
	var f := FileAccess.open(_path(String(rec["id"])), FileAccess.WRITE)
	if f == null:
		push_warning("could not save %s (%s)" % [_path(String(rec["id"])), error_string(FileAccess.get_open_error())])
		return false
	f.store_string(JSON.stringify(rec, "\t", false, true))
	f.close()
	_cache[String(rec["id"])] = rec
	_revision += 1
	return true


## Reads the folder when it changes (another launch, or a test switching folders).
static func _refresh() -> void:
	var d := dir()
	if d == _cache_dir:
		return
	_cache_dir = d
	reload_from_disk()


## A call to UserTracks.reload() resolves to Script.reload(), which resets the
## revision counter and can leave the catalogue and phone using an old list.
static func reload_from_disk() -> void:
	_cache.clear()
	_revision += 1
	_cache_dir = dir()
	if not DirAccess.dir_exists_absolute(_cache_dir):
		return
	for f in DirAccess.get_files_at(_cache_dir):
		if not f.ends_with(".json"):
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string("%s/%s" % [_cache_dir, f]))
		if data is Dictionary and data.has("id") and data.has("stroke"):
			_cache[String(data["id"])] = data
