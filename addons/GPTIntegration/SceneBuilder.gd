@tool
extends RefCounted

const ALLOWED_NODE_TYPES := [
	"Node", "Node3D", "CharacterBody3D", "StaticBody3D", "Area3D",
	"Camera3D", "DirectionalLight3D", "OmniLight3D", "SpotLight3D",
	"MeshInstance3D", "CollisionShape3D", "Marker3D", "SpringArm3D"
]
const ALLOWED_ROOT_TYPES := ["Node", "Node3D"]
const ALLOWED_MESH_TYPES := ["BoxMesh", "SphereMesh", "CapsuleMesh", "CylinderMesh", "PlaneMesh"]
const ALLOWED_SHAPE_TYPES := ["BoxShape3D", "SphereShape3D", "CapsuleShape3D", "CylinderShape3D"]
const MAX_NODES := 40

func validate_plan(plan: Variant) -> PackedStringArray:
	var errors := PackedStringArray()
	if not plan is Dictionary:
		errors.append("The AI response must be a JSON object.")
		return errors

	var root_type := str(plan.get("root_type", "Node3D"))
	if not ALLOWED_ROOT_TYPES.has(root_type):
		errors.append("root_type must be Node3D or Node.")

	var entries: Variant = plan.get("nodes", [])
	if not entries is Array:
		errors.append("nodes must be an array.")
		return errors
	if entries.is_empty():
		errors.append("The scene plan contains no nodes.")
		return errors
	if entries.size() > MAX_NODES:
		errors.append("The scene plan exceeds the limit of %d nodes." % MAX_NODES)
		return errors

	var by_id: Dictionary = {}
	for index in range(entries.size()):
		var entry: Variant = entries[index]
		if not entry is Dictionary:
			errors.append("Node entry %d is not an object." % index)
			continue

		var node_id := str(entry.get("id", "")).strip_edges()
		var node_name := str(entry.get("name", "")).strip_edges()
		var node_type := str(entry.get("type", "")).strip_edges()
		if node_id.is_empty() or node_id == "root":
			errors.append("Node entry %d has an invalid id." % index)
		elif by_id.has(node_id):
			errors.append("Duplicate node id: %s." % node_id)
		else:
			by_id[node_id] = entry

		if node_name.is_empty():
			errors.append("Node %s has no name." % node_id)
		if not ALLOWED_NODE_TYPES.has(node_type):
			errors.append("Unsupported node type on %s: %s." % [node_id, node_type])

		if entry.has("mesh") and not ALLOWED_MESH_TYPES.has(str(entry.mesh)):
			errors.append("Unsupported mesh type on %s." % node_id)
		if entry.has("shape") and not ALLOWED_SHAPE_TYPES.has(str(entry.shape)):
			errors.append("Unsupported collision shape on %s." % node_id)
		if entry.has("mesh") and node_type != "MeshInstance3D":
			errors.append("Only MeshInstance3D can define a mesh (%s)." % node_id)
		if entry.has("shape") and node_type != "CollisionShape3D":
			errors.append("Only CollisionShape3D can define a shape (%s)." % node_id)

		for transform_key in ["position", "rotation_deg", "scale"]:
			if entry.has(transform_key) and not _is_number_array(entry[transform_key], 3):
				errors.append("%s on %s must be an array of three numbers." % [transform_key, node_id])

	for node_id in by_id:
		var entry: Dictionary = by_id[node_id]
		var parent_id := str(entry.get("parent", "root")).strip_edges()
		if parent_id != "root" and not by_id.has(parent_id):
			errors.append("Node %s references missing parent %s." % [node_id, parent_id])
			continue

		var visited: Dictionary = {}
		var current_id := node_id
		while current_id != "root" and by_id.has(current_id):
			if visited.has(current_id):
				errors.append("A parent cycle was found at node %s." % current_id)
				break
			visited[current_id] = true
			var current_entry: Dictionary = by_id[current_id]
			current_id = str(current_entry.get("parent", "root")).strip_edges()

	return errors

func build_group(plan: Dictionary) -> Node:
	var root_type := str(plan.get("root_type", "Node3D"))
	if not ALLOWED_ROOT_TYPES.has(root_type):
		return null

	var group_object: Object = ClassDB.instantiate(root_type)
	if not group_object is Node:
		return null
	var group := group_object as Node
	group.name = _safe_node_name(str(plan.get("root_name", "GeneratedContent")), "GeneratedContent")

	var instances: Dictionary = {}
	var entries: Array = plan.get("nodes", [])
	for entry in entries:
		if not entry is Dictionary:
			continue
		var node_type := str(entry.get("type", ""))
		if not ALLOWED_NODE_TYPES.has(node_type):
			continue
		var created_object: Object = ClassDB.instantiate(node_type)
		if not created_object is Node:
			continue
		var created := created_object as Node
		created.name = _safe_node_name(str(entry.get("name", node_type)), node_type)
		_configure_node(created, entry)
		instances[str(entry.get("id", ""))] = created

	for entry in entries:
		if not entry is Dictionary:
			continue
		var node_id := str(entry.get("id", ""))
		if not instances.has(node_id):
			continue
		var parent_id := str(entry.get("parent", "root"))
		var parent_node: Node = group
		if parent_id != "root":
			if not instances.has(parent_id):
				continue
			parent_node = instances[parent_id] as Node
		parent_node.add_child(instances[node_id] as Node, true)

	return group

func _configure_node(node: Node, data: Dictionary) -> void:
	if node is Node3D:
		var spatial := node as Node3D
		spatial.position = _vector3(data.get("position", [0.0, 0.0, 0.0]), Vector3.ZERO)
		spatial.rotation_degrees = _vector3(data.get("rotation_deg", [0.0, 0.0, 0.0]), Vector3.ZERO)
		spatial.scale = _vector3(data.get("scale", [1.0, 1.0, 1.0]), Vector3.ONE)

	if node is MeshInstance3D:
		var mesh_instance := node as MeshInstance3D
		var mesh_kind := str(data.get("mesh", ""))
		if not mesh_kind.is_empty():
			mesh_instance.mesh = _make_mesh(mesh_kind, data)
		var material_color := str(data.get("material_color", "")).strip_edges()
		if not material_color.is_empty():
			var material := StandardMaterial3D.new()
			material.albedo_color = Color.from_string(material_color, Color.WHITE)
			mesh_instance.material_override = material

	if node is CollisionShape3D:
		var collision := node as CollisionShape3D
		var shape_kind := str(data.get("shape", ""))
		if not shape_kind.is_empty():
			collision.shape = _make_shape(shape_kind, data)

	if node is Light3D:
		var light := node as Light3D
		light.light_energy = clampf(float(data.get("energy", 1.0)), 0.0, 16.0)
		var light_color := str(data.get("light_color", "")).strip_edges()
		if not light_color.is_empty():
			light.light_color = Color.from_string(light_color, Color.WHITE)

func _make_mesh(mesh_kind: String, data: Dictionary) -> PrimitiveMesh:
	match mesh_kind:
		"BoxMesh":
			var mesh := BoxMesh.new()
			mesh.size = _vector3(data.get("mesh_size", [1.0, 1.0, 1.0]), Vector3.ONE)
			return mesh
		"SphereMesh":
			var mesh := SphereMesh.new()
			mesh.radius = maxf(float(data.get("radius", 0.5)), 0.01)
			mesh.height = maxf(float(data.get("height", 1.0)), 0.01)
			return mesh
		"CapsuleMesh":
			var mesh := CapsuleMesh.new()
			mesh.radius = maxf(float(data.get("radius", 0.5)), 0.01)
			mesh.height = maxf(float(data.get("height", 2.0)), mesh.radius * 2.0)
			return mesh
		"CylinderMesh":
			var mesh := CylinderMesh.new()
			mesh.top_radius = maxf(float(data.get("top_radius", 0.5)), 0.0)
			mesh.bottom_radius = maxf(float(data.get("bottom_radius", 0.5)), 0.0)
			mesh.height = maxf(float(data.get("height", 1.0)), 0.01)
			return mesh
		"PlaneMesh":
			var mesh := PlaneMesh.new()
			mesh.size = _vector2(data.get("mesh_size", [10.0, 10.0]), Vector2(10.0, 10.0))
			return mesh
	return null

func _make_shape(shape_kind: String, data: Dictionary) -> Shape3D:
	match shape_kind:
		"BoxShape3D":
			var shape := BoxShape3D.new()
			shape.size = _vector3(data.get("shape_size", [1.0, 1.0, 1.0]), Vector3.ONE)
			return shape
		"SphereShape3D":
			var shape := SphereShape3D.new()
			shape.radius = maxf(float(data.get("radius", 0.5)), 0.01)
			return shape
		"CapsuleShape3D":
			var shape := CapsuleShape3D.new()
			shape.radius = maxf(float(data.get("radius", 0.5)), 0.01)
			shape.height = maxf(float(data.get("height", 2.0)), shape.radius * 2.0)
			return shape
		"CylinderShape3D":
			var shape := CylinderShape3D.new()
			shape.radius = maxf(float(data.get("radius", 0.5)), 0.01)
			shape.height = maxf(float(data.get("height", 1.0)), 0.01)
			return shape
	return null

func _vector3(value: Variant, fallback: Vector3) -> Vector3:
	if _is_number_array(value, 3):
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return fallback

func _vector2(value: Variant, fallback: Vector2) -> Vector2:
	if _is_number_array(value, 2):
		return Vector2(float(value[0]), float(value[1]))
	return fallback

func _is_number_array(value: Variant, expected_size: int) -> bool:
	if not value is Array or value.size() != expected_size:
		return false
	for item in value:
		if typeof(item) != TYPE_INT and typeof(item) != TYPE_FLOAT:
			return false
	return true

func _safe_node_name(value: String, fallback: String) -> String:
	var safe := value.strip_edges().replace(" ", "_")
	for forbidden in ["/", ":", ".", "@", "\"", "'", "[", "]"]:
		safe = safe.replace(forbidden, "_")
	if safe.is_empty():
		safe = fallback
	return safe
