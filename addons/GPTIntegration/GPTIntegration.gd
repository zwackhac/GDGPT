@tool
extends EditorPlugin

const API_URL := "https://api.openai.com/v1/responses"
const SETTINGS_PATH := "user://gdgpt/settings.cfg"
const CHAT_SCENE := preload("res://addons/GPTIntegration/Chat.tscn")
const BUBBLE_SCENE := preload("res://addons/GPTIntegration/ChatBubble.tscn")
const SCENE_BUILDER_SCRIPT := preload("res://addons/GPTIntegration/SceneBuilder.gd")

enum Task { CHAT, EXPLAIN, FIX, COMMENT, BUILD_SCENE, ORGANIZE }

var api_key := ""
var model := "gpt-4.1-mini"
var max_output_tokens := 1800
var dock: VBoxContainer
var http: HTTPRequest
var task := Task.CHAT
var busy := false
var history: Array[Dictionary] = []
var selected_code := ""
var target_editor: CodeEdit
var target_line := -1
var scene_builder: RefCounted
var pending_plan: Dictionary = {}

func _enter_tree() -> void:
	_load_settings()
	scene_builder = SCENE_BUILDER_SCRIPT.new()
	dock = CHAT_SCENE.instantiate()
	add_control_to_dock(DOCK_SLOT_LEFT_UL, dock)
	dock.get_node("Send").pressed.connect(_on_send)
	dock.get_node("Actions/Explain").pressed.connect(_on_explain)
	dock.get_node("Actions/Fix").pressed.connect(_on_fix)
	dock.get_node("Actions/Comment").pressed.connect(_on_comment)
	dock.get_node("Actions/BuildScene").pressed.connect(_on_build_scene)
	dock.get_node("Actions/Organize").pressed.connect(_on_organize_scene)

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
	if busy:
		_add_message("System", "A request is already running.")
		return
	var prompt := str(dock.get_node("Prompt").text).strip_edges()
	if prompt.is_empty():
		return
	dock.get_node("Prompt").text = ""
	task = Task.CHAT
	_add_message("You", prompt)
	history.append({"role": "user", "content": prompt})
	_send_request()

func _on_explain() -> void:
	if busy:
		_add_message("System", "A request is already running.")
		return
	if not _capture_selection():
		return
	task = Task.EXPLAIN
	_add_message("You", "Explain the selected code.")
	_send_one_shot("Explain this Godot 4 GDScript clearly.\n\n" + selected_code)

func _on_fix() -> void:
	if busy:
		_add_message("System", "A request is already running.")
		return
	if not _capture_selection():
		return
	task = Task.FIX
	_add_message("You", "Suggest a corrected version of the selected code.")
	_send_one_shot("Find problems in this Godot 4 GDScript and return a corrected version. Return code only, without Markdown fences.\n\n" + selected_code)

func _on_comment() -> void:
	if busy:
		_add_message("System", "A request is already running.")
		return
	if not _capture_selection():
		return
	task = Task.COMMENT
	_send_one_shot("Write concise comments explaining this GDScript. Return comment lines only, each starting with #.\n\n" + selected_code)

func _on_build_scene() -> void:
	if busy:
		_add_message("System", "A request is already running.")
		return
	var scene_root := get_editor_interface().get_edited_scene_root()
	if scene_root == null:
		_add_message("System", "Open or create a scene before using Build Scene.")
		return
	var user_prompt := str(dock.get_node("Prompt").text).strip_edges()
	if user_prompt.is_empty():
		_add_message("System", "Describe the scene you want in the prompt box first.")
		return
	dock.get_node("Prompt").text = ""
	task = Task.BUILD_SCENE
	_add_message("You", "Build scene: " + user_prompt)
	var build_prompt := """
You are a Godot 4 scene builder. Convert the user's request into one valid JSON object only.
Do not use Markdown fences or explanatory text.
Schema:
{
  "root_type": "Node3D",
  "root_name": "GeneratedContent",
  "nodes": [
    {
      "id": "unique_id",
      "name": "ReadableNodeName",
      "type": "MeshInstance3D",
      "parent": "root",
      "position": [0, 0, 0],
      "rotation_deg": [0, 0, 0],
      "scale": [1, 1, 1],
      "mesh": "BoxMesh",
      "mesh_size": [1, 1, 1],
      "material_color": "#ffffff"
    }
  ]
}
Rules:
- root_type must be Node3D or Node.
- Every node must have unique id, name, type, and parent.
- parent must be "root" or another node id. Do not create parent cycles.
- Use at most 40 nodes.
- Allowed type values: Node, Node3D, CharacterBody3D, StaticBody3D, Area3D, Camera3D, DirectionalLight3D, OmniLight3D, SpotLight3D, MeshInstance3D, CollisionShape3D, Marker3D, SpringArm3D.
- For MeshInstance3D, optional mesh values: BoxMesh, SphereMesh, CapsuleMesh, CylinderMesh, PlaneMesh.
- Mesh properties: mesh_size [x,y,z] for BoxMesh; mesh_size [x,z] for PlaneMesh; radius and height for SphereMesh/CapsuleMesh; top_radius, bottom_radius and height for CylinderMesh.
- For CollisionShape3D, optional shape values: BoxShape3D, SphereShape3D, CapsuleShape3D, CylinderShape3D. Use shape_size [x,y,z] for BoxShape3D, and radius/height for the others.
- Optional material_color and light_color must be HTML hex colors such as #88aaff. Optional energy is a number from 0 to 16.
- Position, rotation_deg and scale must be arrays of three numbers.
- Arrange nodes in a useful hierarchy. Create meaningful grouping nodes such as Environment, Geometry, Actors, Lighting or Player when useful; avoid unnecessary empty groups.
- Use sensible transforms and sizes. Create a floor when a 3D environment needs one. Add collision shapes for physics bodies when appropriate.
- Do not add scripts, external resources, file paths, or arbitrary properties. Only use the schema above.
User request:
""" + user_prompt
	_send_one_shot(build_prompt)

func _on_organize_scene() -> void:
	if busy:
		_add_message("System", "A request is already running.")
		return
	var scene_root := get_editor_interface().get_edited_scene_root()
	if scene_root == null:
		_add_message("System", "Open a scene before using Organize.")
		return
	task = Task.ORGANIZE
	var budget := [120]
	var snapshot := _snapshot_scene_tree(scene_root, 0, budget)
	var organize_prompt := """
Review this Godot 4 scene tree and propose a clear, practical organization.
Do not claim you changed anything. Do not output code. Mention exact node names and suggested parent groups.
Be careful: moving existing nodes can break NodePaths, signal connections, animation tracks, owner relationships, and scripts.
Prefer minimal changes, preserve behavior, and explain which moves should be checked before applying.
Return a concise proposal with a suggested hierarchy.
Current scene tree JSON:
""" + JSON.stringify(snapshot, "\t")
	_add_message("You", "Review the current scene hierarchy.")
	_send_one_shot(organize_prompt)

func _snapshot_scene_tree(node: Node, depth: int, budget: Array) -> Dictionary:
	budget[0] = int(budget[0]) - 1
	var snapshot := {
		"name": str(node.name),
		"type": node.get_class(),
		"children": []
	}
	var attached_script := node.get_script()
	if attached_script is Script and not attached_script.resource_path.is_empty():
		snapshot["script"] = attached_script.resource_path
	if depth >= 7 or int(budget[0]) <= 0:
		return snapshot
	for child in node.get_children():
		if int(budget[0]) <= 0:
			break
		(snapshot["children"] as Array).append(_snapshot_scene_tree(child, depth + 1, budget))
	return snapshot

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
		Task.BUILD_SCENE:
			_handle_build_scene_answer(answer)
		Task.ORGANIZE:
			_add_message("GDGPT Organizer", answer)

func _handle_build_scene_answer(answer: String) -> void:
	var first_brace := answer.find("{")
	var last_brace := answer.rfind("}")
	if first_brace < 0 or last_brace <= first_brace:
		_add_message("System", "The AI did not return a JSON scene plan. Try describing the scene more simply.")
		return
	var parsed: Variant = JSON.parse_string(answer.substr(first_brace, last_brace - first_brace + 1))
	if not parsed is Dictionary:
		_add_message("System", "The generated scene plan is not valid JSON.")
		return
	var errors: PackedStringArray = scene_builder.validate_plan(parsed)
	if not errors.is_empty():
		_add_message("System", "Scene plan rejected:\n" + "\n".join(errors))
		return
	pending_plan = parsed
	_show_scene_preview(pending_plan)

func _show_scene_preview(plan: Dictionary) -> void:
	var preview := ConfirmationDialog.new()
	preview.title = "Review Generated Scene"
	preview.dialog_text = "Review this hierarchy. Apply will add it as one undoable group to the open scene."
	preview.custom_minimum_size = Vector2(620, 500)
	var preview_text := TextEdit.new()
	preview_text.editable = false
	preview_text.custom_minimum_size = Vector2(560, 360)
	preview_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_text.text = _format_plan_tree(plan)
	preview.add_child(preview_text)
	preview.confirmed.connect(_apply_pending_scene_plan)
	preview.confirmed.connect(preview.queue_free)
	preview.close_requested.connect(preview.queue_free)
	add_child(preview)
	preview.popup_centered(Vector2i(620, 500))

func _format_plan_tree(plan: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append("Root group: " + str(plan.get("root_name", "GeneratedContent")))
	lines.append("")
	var by_id: Dictionary = {}
	for entry in plan.get("nodes", []):
		if entry is Dictionary:
			by_id[str(entry.get("id", ""))] = entry
	for entry in plan.get("nodes", []):
		if not entry is Dictionary:
			continue
		var depth := 0
		var parent_id := str(entry.get("parent", "root"))
		while parent_id != "root" and by_id.has(parent_id):
			depth += 1
			parent_id = str(by_id[parent_id].get("parent", "root"))
		var description := "%s%s  (%s)" % ["  ".repeat(depth), str(entry.get("name", "Node")), str(entry.get("type", "Node"))]
		if entry.has("mesh"):
			description += " — " + str(entry.mesh)
		if entry.has("shape"):
			description += " — " + str(entry.shape)
		lines.append(description)
	lines.append("")
	lines.append("The generated hierarchy is added under the current scene root.")
	lines.append("Use Godot Undo if the result is not what you expected.")
	return "\n".join(lines)

func _apply_pending_scene_plan() -> void:
	var scene_root := get_editor_interface().get_edited_scene_root()
	if scene_root == null:
		_add_message("System", "The edited scene is no longer available. Open it again and rebuild the plan.")
		return
	var generated_group: Node = scene_builder.build_group(pending_plan)
	if generated_group == null:
		_add_message("System", "Could not create nodes from the validated plan.")
		return
	var undo_redo := get_undo_redo()
	undo_redo.create_action("GDGPT: Build Scene")
	undo_redo.add_do_method(self, "_attach_generated_group", scene_root, generated_group)
	undo_redo.add_undo_method(self, "_detach_generated_group", scene_root, generated_group)
	undo_redo.add_do_reference(generated_group)
	undo_redo.add_undo_reference(generated_group)
	undo_redo.commit_action()
	_add_message("System", "Scene group added. Save the scene to keep the changes; Undo is available in the editor.")

func _attach_generated_group(scene_root: Node, generated_group: Node) -> void:
	if not is_instance_valid(scene_root) or not is_instance_valid(generated_group):
		return
	if generated_group.get_parent() != null:
		generated_group.get_parent().remove_child(generated_group)
	scene_root.add_child(generated_group, true)
	generated_group.owner = scene_root
	_set_owner_recursive(generated_group, scene_root)

func _detach_generated_group(scene_root: Node, generated_group: Node) -> void:
	if not is_instance_valid(scene_root) or not is_instance_valid(generated_group):
		return
	if generated_group.get_parent() == scene_root:
		scene_root.remove_child(generated_group)

func _set_owner_recursive(node: Node, scene_root: Node) -> void:
	for child in node.get_children():
		child.owner = scene_root
		_set_owner_recursive(child, scene_root)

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
	for path in ["Actions/Explain", "Actions/Fix", "Actions/Comment", "Actions/BuildScene", "Actions/Organize"]:
		dock.get_node(path).disabled = value

func _add_message(who: String, message: String) -> void:
	if not is_instance_valid(dock):
		return
	var bubble := BUBBLE_SCENE.instantiate()
	bubble.get_node("Text").text = who + ":\n" + message
	dock.get_node("ScrollContainer/Messages").add_child(bubble)
