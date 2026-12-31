@tool
extends EditorPlugin

const API_URL := "https://api.openai.com/v1/responses"
const SETTINGS_PATH := "user://gdgpt_settings.cfg"
const DEFAULT_MODEL := "gpt-6.3-astra"
const MAX_HISTORY_ITEMS := 40

enum RequestMode { CHAT, HELP, ACTION, SUMMARY }

var api_key := ""
var model_id := DEFAULT_MODEL
var max_output_tokens := 1200

var chat_dock: Control
var http_request: HTTPRequest
var settings_window: Window

var chat_history: Array[Dictionary] = []
var active_input: Array[Dictionary] = []
var request_mode := RequestMode.CHAT
var request_in_flight := false

var target_code_editor: CodeEdit
var selection_start_line := -1
var selection_start_column := 0
var selection_end_line := -1
var selection_end_column := 0


func _enter_tree() -> void:
	_load_settings()

	chat_dock = preload("res://addons/GPTIntegration/Chat.tscn").instantiate()
	add_control_to_dock(EditorPlugin.DOCK_SLOT_LEFT_UL, chat_dock)

	chat_dock.get_node("Layout/Buttons/Chat").pressed.connect(_on_chat_pressed)
	chat_dock.get_node("Layout/Buttons/Action").pressed.connect(_on_action_pressed)
	chat_dock.get_node("Layout/Buttons/Help").pressed.connect(_on_help_pressed)
	chat_dock.get_node("Layout/Buttons/Summary").pressed.connect(_on_summary_pressed)

	add_tool_menu_item("GPT Chat Settings", _show_settings)

	http_request = HTTPRequest.new()
	http_request.timeout = 90.0
	http_request.request_completed.connect(_on_request_completed)
	add_child(http_request)

	_set_status("Ready")


func _exit_tree() -> void:
	remove_tool_menu_item("GPT Chat Settings")

	if is_instance_valid(chat_dock):
		remove_control_from_docks(chat_dock)
		chat_dock.queue_free()

	if is_instance_valid(http_request):
		http_request.queue_free()

	if is_instance_valid(settings_window):
		settings_window.queue_free()


# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

func _show_settings() -> void:
	if is_instance_valid(settings_window):
		settings_window.queue_free()

	settings_window = Window.new()
	settings_window.title = "GDGPT Settings"
	settings_window.size = Vector2i(560, 270)
	settings_window.transient = true
	settings_window.exclusive = true

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	settings_window.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)

	var key_label := Label.new()
	key_label.text = "OpenAI API key"
	column.add_child(key_label)

	var key_input := LineEdit.new()
	key_input.name = "ApiKey"
	key_input.secret = true
	key_input.placeholder_text = "Paste your API key"
	key_input.text = api_key
	column.add_child(key_input)

	var model_label := Label.new()
	model_label.text = "Model ID"
	column.add_child(model_label)

	var model_input := LineEdit.new()
	model_input.name = "Model"
	model_input.placeholder_text = DEFAULT_MODEL
	model_input.text = model_id
	column.add_child(model_input)

	var token_label := Label.new()
	token_label.text = "Maximum output tokens"
	column.add_child(token_label)

	var token_input := SpinBox.new()
	token_input.name = "MaxOutputTokens"
	token_input.min_value = 128
	token_input.max_value = 16384
	token_input.step = 128
	token_input.value = max_output_tokens
	column.add_child(token_input)

	var note := Label.new()
	note.text = "The API key is stored locally in user://gdgpt_settings.cfg (not encrypted)."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(note)

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	column.add_child(buttons)

	var cancel_button := Button.new()
	cancel_button.text = "Cancel"
	cancel_button.pressed.connect(func() -> void:
		settings_window.queue_free()
	)
	buttons.add_child(cancel_button)

	var save_button := Button.new()
	save_button.text = "Save"
	save_button.pressed.connect(func() -> void:
		api_key = key_input.text.strip_edges()
		model_id = model_input.text.strip_edges()
		if model_id.is_empty():
			model_id = DEFAULT_MODEL
		max_output_tokens = int(token_input.value)
		_save_settings()
		settings_window.queue_free()
		_set_status("Settings saved")
	)
	buttons.add_child(save_button)

	add_child(settings_window)
	settings_window.close_requested.connect(func() -> void:
		settings_window.queue_free()
	)
	settings_window.popup_centered()


func _load_settings() -> void:
	var config := ConfigFile.new()
	var err := config.load(SETTINGS_PATH)
	if err != OK:
		return

	api_key = str(config.get_value("openai", "api_key", ""))
	model_id = str(config.get_value("openai", "model", DEFAULT_MODEL))
	max_output_tokens = int(config.get_value("openai", "max_output_tokens", 1200))


func _save_settings() -> void:
	var config := ConfigFile.new()
	config.set_value("openai", "api_key", api_key)
	config.set_value("openai", "model", model_id)
	config.set_value("openai", "max_output_tokens", max_output_tokens)

	var err := config.save(SETTINGS_PATH)
	if err != OK:
		_set_status("Could not save settings: " + error_string(err))


# ---------------------------------------------------------------------------
# User actions
# ---------------------------------------------------------------------------

func _on_chat_pressed() -> void:
	var prompt := str(chat_dock.get_node("Layout/TextEdit").text).strip_edges()
	if prompt.is_empty():
		return

	chat_dock.get_node("Layout/TextEdit").text = ""
	request_mode = RequestMode.CHAT
	chat_history.append({"role": "user", "content": prompt})
	_trim_chat_history()
	_add_to_chat("You", prompt)
	active_input = chat_history.duplicate(true)
	_send_request()


func _on_help_pressed() -> void:
	var selected_code := _capture_selected_code()
	if selected_code.is_empty():
		_add_to_chat("GDGPT", "Select some GDScript in the script editor first.")
		return

	request_mode = RequestMode.HELP
	_add_to_chat("You", "Please review the selected GDScript.")
	_send_one_shot(
		"Review this Godot 4 GDScript. Explain likely errors, edge cases, and how to fix them. Do not claim you ran the code.\n\n" + selected_code
	)


func _on_summary_pressed() -> void:
	var selected_code := _capture_selected_code()
	if selected_code.is_empty():
		_add_to_chat("GDGPT", "Select some GDScript in the script editor first.")
		return

	request_mode = RequestMode.SUMMARY
	_send_one_shot(
		"Write concise comments that explain the selected Godot 4 GDScript. Return comments only, one comment per line, each line starting with #. Do not repeat or rewrite the source code.\n\n" + selected_code
	)


func _on_action_pressed() -> void:
	var selected_code := _capture_selected_code()
	if selected_code.is_empty():
		_add_to_chat("GDGPT", "Select the GDScript you want to use as context first.")
		return

	var instruction := str(chat_dock.get_node("Layout/TextEdit").text).strip_edges()
	if instruction.begins_with("#"):
		instruction = instruction.substr(1).strip_edges()
	if instruction.is_empty():
		instruction = "Improve or extend the selected code while preserving its existing behavior."

	chat_dock.get_node("Layout/TextEdit").text = ""
	request_mode = RequestMode.ACTION
	_send_one_shot(
		"You are editing a Godot 4 GDScript file. Task: " + instruction +
		"\n\nSelected source code for context:\n" + selected_code +
		"\n\nReturn only the code to insert immediately after the selected block. Do not use Markdown fences. Do not claim you tested it."
	)


func _capture_selected_code() -> String:
	target_code_editor = null
	selection_start_line = -1
	selection_start_column = 0
	selection_end_line = -1
	selection_end_column = 0

	var script_editor := get_editor_interface().get_script_editor().get_current_editor()
	if script_editor == null:
		return ""

	var base_editor: Control = script_editor.get_base_editor()
	if not base_editor is CodeEdit:
		return ""

	var editor := base_editor as CodeEdit
	if not editor.has_selection():
		return ""

	var selected := editor.get_selected_text().strip_edges()
	if selected.is_empty():
		return ""

	target_code_editor = editor
	selection_start_line = editor.get_selection_from_line()
	selection_start_column = editor.get_selection_from_column()
	selection_end_line = editor.get_selection_to_line()
	selection_end_column = editor.get_selection_to_column()
	return selected


func _send_one_shot(prompt: String) -> void:
	active_input = [{"role": "user", "content": prompt}]
	_send_request()


# ---------------------------------------------------------------------------
# OpenAI Responses API
# ---------------------------------------------------------------------------

func _send_request() -> void:
	if request_in_flight:
		_add_to_chat("GDGPT", "A request is already running. Please wait for it to finish.")
		return

	if api_key.is_empty():
		_add_to_chat("GDGPT", "Set your API key first: Project > Tools > GPT Chat Settings.")
		_set_status("API key required")
		return

	if model_id.is_empty():
		model_id = DEFAULT_MODEL

	var payload := {
		"model": model_id,
		"instructions": "You are GDGPT, a careful assistant for Godot 4 and GDScript. Be accurate, explain uncertainty, and never claim code was executed or tested unless that actually happened.",
		"input": active_input,
		"max_output_tokens": max_output_tokens,
		"store": false
	}

	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Authorization: Bearer " + api_key
	])

	var err := http_request.request(
		API_URL,
		headers,
		HTTPClient.METHOD_POST,
		JSON.stringify(payload)
	)

	if err != OK:
		_add_to_chat("GDGPT", "Could not start the API request: " + error_string(err))
		_set_status("Request failed to start")
		return

	request_in_flight = true
	_set_busy(true)
	_set_status("Waiting for OpenAI...")


func _on_request_completed(
	result: int,
	response_code: int,
	_response_headers: PackedStringArray,
	body: PackedByteArray
) -> void:
	request_in_flight = false
	_set_busy(false)

	var response_text := body.get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(response_text)

	if result != HTTPRequest.RESULT_SUCCESS:
		_add_to_chat("GDGPT", "Network error. Check the editor's internet connection and try again.")
		_set_status("Network error")
		return

	if response_code < 200 or response_code >= 300:
		var error_message := "OpenAI returned HTTP " + str(response_code) + "."
		if parsed is Dictionary and parsed.has("error"):
			var api_error: Variant = parsed.get("error")
			if api_error is Dictionary:
				error_message += "\n" + str(api_error.get("message", "Unknown API error."))
		_add_to_chat("GDGPT", error_message)
		_set_status("API error")
		return

	if not parsed is Dictionary:
		_add_to_chat("GDGPT", "The API response was not valid JSON.")
		_set_status("Invalid response")
		return

	var answer := _extract_output_text(parsed)
	if answer.is_empty():
		_add_to_chat("GDGPT", "The API response did not contain any output text.")
		_set_status("Empty response")
		return

	match request_mode:
		RequestMode.CHAT:
			_add_to_chat("GPT", answer)
			chat_history.append({"role": "assistant", "content": answer})
			_trim_chat_history()
		RequestMode.HELP:
			_add_to_chat("GPT", answer)
		RequestMode.ACTION:
			_insert_action_result(answer)
		RequestMode.SUMMARY:
			_insert_summary_result(answer)

	_set_status("Ready")


func _extract_output_text(response: Dictionary) -> String:
	var output: Variant = response.get("output", [])
	var chunks := PackedStringArray()

	if output is Array:
		for item in output:
			if not item is Dictionary:
				continue
			if str(item.get("type", "")) != "message":
				continue

			var content: Variant = item.get("content", [])
			if not content is Array:
				continue

			for part in content:
				if part is Dictionary and str(part.get("type", "")) == "output_text":
					chunks.append(str(part.get("text", "")))

	return "\n".join(chunks).strip_edges()


func _trim_chat_history() -> void:
	while chat_history.size() > MAX_HISTORY_ITEMS:
		chat_history.pop_front()


# ---------------------------------------------------------------------------
# Insert generated code/comments into the open script
# ---------------------------------------------------------------------------

func _strip_markdown_fence(text: String) -> String:
	var cleaned := text.strip_edges()
	cleaned = cleaned.replace("```gdscript", "")
	cleaned = cleaned.replace("```GDScript", "")
	cleaned = cleaned.replace("```", "")
	return cleaned.strip_edges()


func _insert_action_result(answer: String) -> void:
	if not is_instance_valid(target_code_editor) or selection_end_line < 0:
		_add_to_chat("GDGPT", "The target script is no longer available. Select the code again and retry.")
		return

	var code := _strip_markdown_fence(answer)
	if code.is_empty():
		_add_to_chat("GDGPT", "No code was generated.")
		return

	target_code_editor.insert_text(
		"\n" + code + "\n",
		selection_end_line,
		selection_end_column,
		false,
		false
	)
	_add_to_chat("GDGPT", "Generated code was inserted after the selection. Review it before running the project.")


func _insert_summary_result(answer: String) -> void:
	if not is_instance_valid(target_code_editor) or selection_start_line < 0:
		_add_to_chat("GDGPT", "The target script is no longer available. Select the code again and retry.")
		return

	var comment_lines := _strip_markdown_fence(answer).split("\n")
	var source_line := target_code_editor.get_line(selection_start_line)
	var indent_match := RegEx.new()
	indent_match.compile("^[ \\t]*")
	var indent := ""
	var match_result := indent_match.search(source_line)
	if match_result:
		indent = match_result.get_string()

	for index in range(comment_lines.size()):
		var line := comment_lines[index].strip_edges()
		if line.is_empty():
			comment_lines[index] = indent + "#"
		elif line.begins_with("#"):
			comment_lines[index] = indent + line
		else:
			comment_lines[index] = indent + "# " + line

	var comments := "\n".join(comment_lines)
	target_code_editor.insert_text(comments + "\n", selection_start_line, 0)
	_add_to_chat("GDGPT", "Summary comments were inserted before the selection.")


# ---------------------------------------------------------------------------
# Dock UI helpers
# ---------------------------------------------------------------------------

func _add_to_chat(speaker: String, message: String) -> void:
	if not is_instance_valid(chat_dock):
		return

	var bubble := preload("res://addons/GPTIntegration/ChatBubble.tscn").instantiate()
	bubble.get_node("RichTextLabel").text = speaker + ":\n" + message
	chat_dock.get_node("Layout/ScrollContainer/VBoxContainer").add_child(bubble)
	call_deferred("_scroll_chat_to_bottom")


func _scroll_chat_to_bottom() -> void:
	if not is_instance_valid(chat_dock):
		return
	var scroll := chat_dock.get_node_or_null("Layout/ScrollContainer")
	if scroll:
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)


func _set_status(message: String) -> void:
	if is_instance_valid(chat_dock):
		var status := chat_dock.get_node_or_null("Layout/Status")
		if status:
			status.text = message


func _set_busy(busy: bool) -> void:
	if not is_instance_valid(chat_dock):
		return
	chat_dock.get_node("Layout/Buttons/Chat").disabled = busy
	chat_dock.get_node("Layout/Buttons/Action").disabled = busy
	chat_dock.get_node("Layout/Buttons/Help").disabled = busy
	chat_dock.get_node("Layout/Buttons/Summary").disabled = busy
