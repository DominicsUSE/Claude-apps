@tool
class_name RestPad
extends Block
## A surface where the object may be put down safely. The origin is the middle of the box.

enum Kind { REST, START, CHECKPOINT, FINISH }

@export var kind := Kind.REST
## Carrying the object through this box, centred on the pad, saves a checkpoint.
@export var checkpoint_zone := Vector3.ZERO


## Where the object stands when it is placed on this pad.
func object_spawn() -> Transform3D:
	return Transform3D(global_basis, to_global(Vector3.UP * (size.y / 2.0 + 0.01)))


## True if something with this centre of mass would stay on the pad by itself. Touching the
## side of a pad, or leaning on its edge, is not resting on it.
func supports(center_of_mass: Vector3) -> bool:
	var at := to_local(center_of_mass)
	return absf(at.x) < size.x / 2.0 - 0.02 and absf(at.z) < size.z / 2.0 - 0.02 and at.y > size.y / 2.0


## Players start on either side of the pad, along its local X axis.
func player_spawn(index: int) -> Vector3:
	var side := -1.0 if index % 2 == 0 else 1.0
	return to_global(Vector3(side * (size.x / 2.0 + 0.45), 0.02 - size.y / 2.0, 0.9 * floorf(index / 2.0)))


func in_checkpoint_zone(point: Vector3) -> bool:
	return kind == Kind.CHECKPOINT and AABB(-checkpoint_zone / 2.0, checkpoint_zone).has_point(to_local(point))
