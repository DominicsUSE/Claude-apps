@tool
class_name Block
extends StaticBody3D
## A greybox building block: a solid box whose size and colour are set in the editor.

const GRID := preload("res://scripts/course/grid.gdshader")

@export var size := Vector3.ONE:
	set(value):
		size = value
		_rebuild()
@export var color := Color(0.62, 0.64, 0.68):
	set(value):
		color = value
		_rebuild()
## Floors count as "the ground" for the drop rule.
@export var is_floor := false


func _ready() -> void:
	_rebuild()


func _rebuild() -> void:
	if not is_inside_tree():
		return
	for child in get_children(true):
		if child.has_meta("built"):
			child.free()
	var box := BoxMesh.new()
	box.size = size
	var material := ShaderMaterial.new()
	material.shader = GRID
	material.set_shader_parameter("color", color)
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	var shape := BoxShape3D.new()
	shape.size = size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	for part: Node in [mesh, collider]:
		part.set_meta("built", true)
		add_child(part, false, Node.INTERNAL_MODE_BACK)
