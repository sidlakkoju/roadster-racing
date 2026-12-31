class_name TuningRemote
extends RefCounted

const MAX_CHUNK := 900

var receiver: PhoneReceiver
var schema: TuningSchema
var prepare_car: Callable
var on_goto: Callable
var on_racing_line: Callable
var on_watch: Callable
var on_overlay: Callable
var on_menu: Callable
var on_garage_close: Callable
var status := ""


func _init(target_receiver: PhoneReceiver, target_schema: TuningSchema, goto_handler: Callable) -> void:
	receiver = target_receiver
	schema = target_schema
	on_goto = goto_handler


func process() -> void:
	for command: Dictionary in receiver.take_commands():
		var msg = JSON.parse_string(command["body"])
		if typeof(msg) != TYPE_DICTIONARY:
			continue
		if String(msg.get("op", "")).begins_with("menu_"):
			on_menu.call(msg, command["ip"], command["port"])
			continue
		# Older controllers omit the target. A delayed slider event must
		# never edit the next car after the menu selection changes.
		var target := String(msg.get("target_car", ""))
		if target != "" and not prepare_car.call(target, msg.get("op") == "schema"):
			continue
		var index := int(msg.get("i", -1))
		var valid_index := index >= 0 and index < schema.rows.size()
		var reply_schema := false
		match String(msg.get("op", "")):
			"schema":
				reply_schema = true
			"values":
				pass
			"set":
				if valid_index:
					schema.set_value(index, float(msg.get("v", 0.0)))
					status = ""
			"default":
				if valid_index:
					schema.reset(index)
					status = ""
			"defaults":
				schema.reset_all()
				status = "All values back to default (not saved)"
			"save":
				status = schema.save()
			"goto":
				on_goto.call(String(msg.get("to", "track")))
			"racing_line":
				on_racing_line.call()
			"watch":
				on_watch.call(int(msg.get("dir", 1)))
			"overlay":
				on_overlay.call()
			"garage_close":
				on_garage_close.call()
			_:
				continue
		if reply_schema:
			_send_chunks(command, "schema", "rows", schema.schema_dict()["rows"])
		_send_chunks(command, "values", "v", schema.values())


func _send_chunks(command: Dictionary, kind: String, key: String, items: Array) -> void:
	var extra := {"car": schema.car.definition.full_name(), "dirty": schema.unsaved}
	for body: Dictionary in chunks(kind, key, items, status, extra):
		receiver.send_message(command["ip"], command["port"], PhoneReceiver.TYPE_TUNING, JSON.stringify(body).to_utf8_buffer())


static func chunks(kind: String, key: String, items: Array, status_text: String, extra := {}) -> Array:
	var out: Array = []
	var start := 0
	while start < items.size() or start == 0:
		var end := start
		var size := 0
		while end < items.size():
			var item_size := JSON.stringify(items[end]).to_utf8_buffer().size() + 1
			if end > start and size + item_size > MAX_CHUNK:
				break
			size += item_size
			end += 1
		var body := {"t": kind, "n": items.size(), "o": start, key: items.slice(start, end), "status": status_text}
		body.merge(extra)
		out.append(body)
		if end >= items.size():
			break
		start = end
	return out
