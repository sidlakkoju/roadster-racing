extends SceneTree
## Compare the phone's replies with the uncached protocol, including packet boundaries.
## Run with tools/gd.sh phone_tracks_test.

class Phone extends PhoneReceiver:
	var replies := []
	var drop := -1

	func send_message(ip: String, to_port: int, type: int, payload: PackedByteArray) -> void:
		if replies.size() == drop:
			drop = -1
			return
		replies.append([ip, to_port, type, payload])


class Menu extends FrontEnd:
	var hashes := 0
	var entries := 0

	func _hash_tracks() -> int:
		hashes += 1
		return super()

	func track_entry(id: String) -> Dictionary:
		entries += 1
		return super(id)


var menu := Menu.new()
var phone := Phone.new()
var folder := "user://phone_tracks_%d" % OS.get_process_id()
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_TRACKS_DIR", folder)
	menu.drive = DriveScene.new()
	menu.drive.receiver = phone
	menu.drive.race = RaceDirector.new()
	menu.drive.race.settings = RaceSettings.new()
	menu.drive.track = RaceTrack.new()
	menu.drive.track.length = 2300.0
	menu.active = true
	_compare("built-ins only")
	_fill(0, 10)
	_retry(10)
	_edits()
	_fill(10, 1000)
	_retry(1000)
	_fill(1000, 2000)
	_retry(2000)
	menu.drive.track.free()
	menu.drive.race.free()
	menu.drive.free()
	phone.free()
	menu.free()
	var path := ProjectSettings.globalize_path(folder)
	for file in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)
	print("phone_tracks_test: %d failures" % failures)
	quit(1 if failures else 0)


func _fill(start: int, end: int) -> void:
	var outline := []
	for i in 64:
		outline.append([100 + i, -200 - i])
	# Two short entries fit together at 885 characters but exceed 900 UTF-8 bytes.
	for i in range(start, end):
		var rec := {"id": "%04d" % i, "name": "道 🏁 | \"Été\" %d" % i, "stroke": [], "lap_length": 2400.0,
			"outline": outline.slice(0, 32) if i < 3 else outline, "crossings": [[100, 200, 1]]}
		if not UserTracks._write(rec):
			_check(false, "save fixture %d" % i)
			return


func _edits() -> void:
	var id := "user:0000"
	var original := menu.tracks_rev()
	_check(UserTracks.rename(id, "Straße 🐒"), "rename a track")
	_compare("rename")
	_check(menu.tracks_rev() != original, "the name is part of the hash")
	var renamed := menu.tracks_rev()
	UserTracks.mark_raced(id)
	UserTracks.record_lap(id, "gt3rs", 80.0)
	UserTracks.mark_tuned(id, "gt3rs")
	_compare("race, best lap and tune")
	_check(menu.tracks_rev() == renamed, "race data stays out of the hash")

	# Force FileAccess.open to fail even when the test has write permission.
	var saved := _request()
	var before := UserTracks.revision()
	var file := ProjectSettings.globalize_path(folder.path_join("0000.json"))
	DirAccess.rename_absolute(file, file + ".saved")
	DirAccess.make_dir_absolute(file)
	phone.replies = []
	menu.handle_command({"op": "menu_track_rename", "id": id, "name": "Lost"}, "127.0.0.1", 1234)
	_check(phone.replies == [saved.back()], "a failed rename returns the unchanged menu state")
	_check(UserTracks.revision() == before and TrackCatalog.display_name(id) == "Straße 🐒", "the failed save leaves the published name alone")
	_check(_request() == saved, "asking again returns the saved name and revision")
	DirAccess.remove_absolute(file)
	DirAccess.rename_absolute(file + ".saved", file)

	# An outline changes the packet but not its hash. A second reload changes both.
	var rec := UserTracks.find(id).duplicate()
	rec.outline = [[5, 6]]
	_replace_on_disk(file, rec)
	_compare("reloaded outline")
	_check(menu.tracks_rev() == renamed, "the outline stays out of the hash")
	rec.lap_length = 3400.0
	_replace_on_disk(file, rec)
	_check(menu.tracks_rev() != renamed, "a second reload picks up the new saved detail")
	_compare("new saved detail")
	menu.drive.track.built_id = id
	_compare("drawn track built")
	menu.drive.track.built_id = "circuit"
	_compare("circuit built")
	menu.drive.track.length += 200
	_compare("new circuit detail")
	OS.set_environment("PHONE_RACER_TRACKS_DIR", folder + "_empty")
	_compare("switch folder")
	OS.set_environment("PHONE_RACER_TRACKS_DIR", folder)
	_compare("switch back")
	_check(UserTracks.remove(id), "remove a track")
	_compare("delete")
	_fill(0, 1)
	_check(menu.tracks_rev() == original, "restoring the list restores its hash")


func _replace_on_disk(file: String, rec: Dictionary) -> void:
	var out := FileAccess.open(file, FileAccess.WRITE)
	out.store_string(JSON.stringify(rec))
	out.close()
	UserTracks.reload_from_disk()


func _request(port := 1234, drop := -1) -> Array:
	phone.replies = []
	phone.drop = drop
	menu.handle_command({"op": "menu_tracks"}, "127.0.0.1", port)
	return phone.replies


func _retry(count: int) -> void:
	_check(TrackCatalog.count() == count + 2, "%d saved tracks" % count)
	var before := menu.hashes
	var partial := _request(1234, 1)
	_check(menu.hashes == before + 1, "the list and menu share one new hash after edits")
	var want := _reference(1234)
	want.remove_at(1)
	_check(partial == want, "the first reply loses one chunk")
	var entries := menu.entries
	var hashes := menu.hashes
	var retry := _request(1235)
	# Replaying pre-encoded packets in a burst can overflow the receiving UDP buffer.
	_check(menu.entries - entries == TrackCatalog.count(), "a retry still builds the list through the original sender")
	_check(retry == _reference(1235), "a retry sends every byte in order to the current peer")
	menu.handle_command({"op": "menu_set", "key": "paint", "value": 1}, "127.0.0.1", 1235)
	_check(menu.hashes == hashes, "a retry and a paint change reuse the list hash")


func _compare(label: String) -> void:
	var got := _request()
	_check(got == _reference(1234), "exact reply after " + label)


## Original hash, character counts for each chunk, and final menu state.
func _reference(port: int) -> Array:
	var ids := TrackCatalog.ids()
	var parts := PackedStringArray()
	for id in ids:
		parts.append("%s|%s|%s" % [id, TrackCatalog.display_name(id), TrackCatalog.entry(id).get("detail", "")])
	var rev := "\n".join(parts).hash()
	var packets := []
	var start := 0
	while start < ids.size():
		var chunk := []
		var size := 0
		while start + chunk.size() < ids.size():
			var entry := menu.track_entry(ids[start + chunk.size()])
			var length := JSON.stringify(entry).length()
			if not chunk.is_empty() and size + length >= 900:
				break
			chunk.append(entry)
			size += length + 1
		var body := {"t": "tracks", "rev": rev, "n": ids.size(), "o": start, "tracks": chunk}
		packets.append(["127.0.0.1", port, 8, JSON.stringify(body).to_utf8_buffer()])
		start += chunk.size()
	var state := menu.state()
	state.tracks_rev = rev
	packets.append(["127.0.0.1", port, 7, JSON.stringify(state).to_utf8_buffer()])
	return packets


func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		failures += 1
