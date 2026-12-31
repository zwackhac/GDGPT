@tool
extends EditorPlugin

const API_URL := "https://api.openai.com/v1/responses"
const SETTINGS_PATH := "user://gdgpt/settings.cfg"
const CHAT_SCENE := preload("res://addons/GPTIntegration/Chat.tscn")
const BUBBLE_SCENE := preload("res://addons/GPTIntegration/ChatBubble.tscn")

enum Task { CHAT, EXPLAIN, FIX, COMMENT }

var api_key := ""
var model := "gpt-4.1-mini"
var max_output_tokens := 1200
var dock: VBoxContainer
var http: HTTPRequest
var task := Task.CHAT
var busy := false
var history: Array[Dictionary] = []
var selected_code := ""
var target_editor: CodeEdit
var target_line := -1

func _enter_tree() -> void:
	_load_settings()
	dock = CHAT_SCENE.instantiate()
	add_control_to_dock(DOCK_SLOT_LEFT_UL, dock)
	dock.get_node("Send").pressed.connect(_on_send)
	dock.get_node("Actions/Explain").pressed.connect(_on_explain)
	dock.get_node("Actions/Fix").pressed.connect(_on_fix)
	dock.get_node("Actions/Comment").pressed.connect(_on_comment)

	http = HTTPRequest.new()
	http.timeout = 90.0
	http.request_completed.connect(_on_request_completed)
	add_child(http)

	add_tool_menu_item("GDGPT Settings", _open_settings)
	_add_message("GDGPT", "Ready. Configure your API key in Project > Tools > GDGPT Settings.")

func _exit_tree() -> void:
	remove_tool_menu_item("GDGPT Settings")
	if dock:
		remove_control_from_docks(dock)
		dock.queue_free()
	if http:
		http.queue_free()

func _open_settings() -> void:
	var window := AcceptDialog.new()
	window.title = "GDGPT Settings"
	window.dialog_text = "API key and model are stored locally in user://gdgpt/settings.cfg."
	var form := VBoxContainer.new()
	var key_edit := LineEdit.new()
	key_edit.placeholder_text = "OpenAI API key"
	key_edit.secret = true
	key_edit.text = api_key
	form.add_child(key_edit)
	var model_edit := LineEdit.new()
	model_edit.placeholder_text = "Model ID, e.g. gpt-4.1-mini"
	model_edit.text = model
	form.add_child(model_edit)
	var token_spin := SpinBox.new()
	token_spin.min_value = 128
	token_spin.max_value = 8192
	token_spin.step = 128
	token_spin.value = max_output_tokens
	form.add_child(token_spin)
	window.add_child(form)
	window.confirmed.connect(func():
		api_key = key_edit.text.strip_edges()
		model = model_edit.text.strip_edges()
		if model.is_empty():
			model = "gpt-4.1-mini"
		max_output_tokens = int(token_spin.value)
		_save_settings()
	)
	add_child(window)
	window.popup_centered(Vector2i(520, 230))

func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://gdgpt"))
	var cfg := ConfigFile.new()
	cfg.set_value("openai", "api_key", api_key)
	cfg.set_value("openai", "model", model)
	cfg.set_value("openai", "max_output_tokens", max_output_tokens)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		push_error("GDGPT: Could not save settings: " + error_string(err))

func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		api_key = str(cfg.get_value("openai", "api_key", ""))
		model = str(cfg.get_value("openai", "model", model))
		max_output_tokens = int(cfg.get_value("openai", "max_output_tokens", max_output_tokens))

func _on_send() -> void:
	var prompt := str(dock.get_node("Prompt").text).strip_edges()
	if prompt.is_empty():
		return
	dock.get_node("Prompt").text = ""
	task = Task.CHAT
	_add_message("You", prompt)
	history.append({"role": "user", "content": prompt})
	_send_request()

func _on_explain() -> void:
	if not _capture_selection():
		return
	task = Task.EXPLAIN
	_add_message("You", "Explain the selected code.")
	_send_one_shot("Explain this Godot 4 GDScript clearly.\n\n" + selected_code)

func _on_fix() -> void:
	if not _capture_selection():
		return
	task = Task.FIX
	_add_message("You", "Suggest a corrected version of the selected code.")
	_send_one_shot("Find problems in this Godot 4 GDScript and return a corrected version. Return code only, without Markdown fences.\n\n" + selected_code)

func _on_comment() -> void:
	if not _capture_selection():
		return
	task = Task.COMMENT
	_send_one_shot("Write concise comments explaining this GDScript. Return comment lines only, each starting with #.\n\n" + selected_code)

func _capture_selection() -> bool:
	var script_editor := get_editor_interface().get_script_editor().get_current_editor()
	if script_editor == null:
		_add_message("System", "Open a script and select some code first.")
		return false
	var base := script_editor.get_base_editor()
	if not base is CodeEdit:
		_add_message("System", "The current editor is not a GDScript CodeEdit.")
		return false
	target_editor = base as CodeEdit
	if not target_editor.has_selection():
		_add_message("System", "Select code in the script editor first.")
		return false
	selected_code = target_editor.get_selected_text()
	target_line = target_editor.get_selection_to_line()
	return not selected_code.is_empty()

func _send_one_shot(prompt: String) -> void:
	history.clear()
	history.append({"role": "user", "content": prompt})
	_send_request()

func _send_request() -> void:
	if busy:
		_add_message("System", "A request is already running.")
		return
	if api_key.is_empty():
		_add_message("System", "Set your API key first: Project > Tools > GDGPT Settings.")
		return
	var payload := {
		"model": model,
		"input": history,
		"max_output_tokens": max_output_tokens
	}
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Authorization: Bearer " + api_key
	])
	var err := http.request(API_URL, headers, HTTPClient.METHOD_POST, JSON.stringify(payload))
	if err != OK:
		_add_message("System", "Could not start request: " + error_string(err))
		return
	busy = true
	_set_controls_disabled(true)

func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	busy = false
	_set_controls_disabled(false)
	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if result != HTTPRequest.RESULT_SUCCESS:
		_add_message("System", "Network request failed. Check your connection.")
		return
	if response_code < 200 or response_code >= 300:
		var detail := "HTTP " + str(response_code)
		if parsed is Dictionary and parsed.get("error") is Dictionary:
			detail += ": " + str(parsed.error.get("message", "Unknown API error"))
		_add_message("System", detail)
		return
	if not parsed is Dictionary:
		_add_message("System", "The API response was not valid JSON.")
		return
	var answer := _read_response_text(parsed)
	if answer.is_empty():
		_add_message("System", "No text was returned by the API.")
		return
	match task:
		Task.CHAT:
			_add_message("GPT", answer)
			history.append({"role": "assistant", "content": answer})
		Task.EXPLAIN:
			_add_message("GPT", answer)
		Task.FIX, Task.COMMENT:
			_insert_result(answer)

func _read_response_text(data: Dictionary) -> String:
	var parts := PackedStringArray()
	var output = data.get("output", [])
	if output is Array:
		for item in output:
			if not item is Dictionary:
				continue
			if item.get("type", "") != "message":
				continue
			var content = item.get("content", [])
			if content is Array:
				for part in content:
					if part is Dictionary and part.get("type", "") == "output_text":
						parts.append(str(part.get("text", "")))
	return "\n".join(parts).strip_edges()

func _insert_result(text: String) -> void:
	if not is_instance_valid(target_editor):
		_add_message("System", "The original script editor is no longer available.")
		return
	var output := text.strip_edges()
	if task == Task.COMMENT:
		var lines := output.split("\n")
		for i in range(lines.size()):
			if not lines[i].begins_with("#"):
				lines[i] = "# " + lines[i]
		output = "\n".join(lines)
	if target_line < 0:
		_add_message("System", "Could not determine insertion line.")
		return
	target_editor.insert_text(output + "\n", target_line, 0)
	_add_message("System", "Inserted generated text. Review it before running your project.")

func _set_controls_disabled(value: bool) -> void:
	dock.get_node("Send").disabled = value
	for path in ["Actions/Explain", "Actions/Fix", "Actions/Comment"]:
		dock.get_node(path).disabled = value

func _add_message(who: String, message: String) -> void:
	if not is_instance_valid(dock):
		return
	var bubble := BUBBLE_SCENE.instantiate()
	bubble.get_node("Text").text = who + ":\n" + message
	dock.get_node("ScrollContainer/Messages").add_child(bubble)
