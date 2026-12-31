extends SceneTree

const FULL := {"roadster": "Tesla Roadster", "gt3rs": "Porsche 911 GT3 RS", "classic": "Classic"}
const SHORT := {"roadster": "Roadster", "gt3rs": "911 GT3 RS", "classic": "Classic"}
const MAKER := {"roadster": "Tesla", "gt3rs": "Porsche", "classic": ""}

var _failed := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var given := OS.get_environment("PHONE_RACER_PLAIN_CARS")
	for hidden: bool in [false, true]:
		OS.set_environment("PHONE_RACER_PLAIN_CARS", "1" if hidden else "0")
		var ui := MenuUi.new()
		for id: String in FULL:
			var def := CarCatalog.find(id)
			var mode := "makers hidden" if hidden else "makers shown"
			_check(def.name_shown() == (SHORT if hidden else FULL)[id], "%s, %s: shows %s" % [id, mode, def.name_shown()])
			_check(def.maker_shown() == ("" if hidden else MAKER[id]), "%s, %s: the garage heading" % [id, mode])
			_check(ui._model(def) == String(SHORT[id]).to_upper(), "%s, %s: the garage button says %s" % [id, mode, ui._model(def)])
			_check(def.full_name() == FULL[id], "%s, %s: phones get the full name" % [id, mode])
			_check(def.show_branding, "%s, %s: the model keeps its badges" % [id, mode])
		ui.free()
	OS.set_environment("PHONE_RACER_PLAIN_CARS", given)
	quit(1 if _failed > 0 else 0)


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_failed += 1
