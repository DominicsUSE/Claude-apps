class_name Carrier
extends CharacterBody3D
## A player: walks, and holds one grip of the shared object. Never touches the object itself;
## CarryObject reads hand_position and hand_velocity and works out the forces.

const LAYER_WORLD := 1
const LAYER_PLAYERS := 2
const LAYER_OBJECT := 4

var tuning: PlayerTuning
var index := 0
var grip: CarryObject.Grip
var hand_position := Vector3.ZERO
var hand_velocity := Vector3.ZERO

var _facing := Vector3.FORWARD
var _hand_height := 0.9
var _arm := 0.6


func setup(player_index: int, player_tuning: PlayerTuning) -> void:
	index = player_index
	tuning = player_tuning
	name = "Player%d" % (index + 1)
	collision_layer = LAYER_PLAYERS
	collision_mask = LAYER_WORLD | LAYER_PLAYERS
	floor_snap_length = 0.2
	var shape := CapsuleShape3D.new()
	shape.radius = tuning.radius
	shape.height = tuning.height
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.position.y = tuning.height / 2.0
	add_child(collider)
	_set_holding(null)


func place(at: Vector3, look_at_point: Vector3) -> void:
	_set_holding(null)
	global_position = at
	velocity = Vector3.ZERO
	_facing = _flat(look_at_point - at, Vector3.FORWARD)
	_hand_height = 0.9
	_arm = tuning.arm_length
	_update_hand()
	reset_physics_interpolation()


func hold(new_grip: CarryObject.Grip, grip_position: Vector3) -> void:
	_set_holding(new_grip)
	# Start with the hands exactly where the grip is, then ease to the normal pose,
	# so grabbing never yanks the object.
	var to_grip := grip_position - global_position
	_facing = _flat(to_grip, _facing)
	_arm = Vector2(to_grip.x, to_grip.z).length()
	_hand_height = to_grip.y
	_update_hand()


func let_go() -> void:
	_set_holding(null)


func tick(input: PlayerInput, object: CarryObject, dt: float) -> void:
	# Only a load standing on a pad is an obstacle. Were a carried or falling one solid too, it
	# would push people through the floor, or throw someone who lets go of it over a wall.
	set_collision_mask_value(3, grip == null and object.touched_pad != null)
	var speed := tuning.walk_speed * (tuning.carry_speed_multiplier if grip else 1.0)
	var wish := Vector3(input.move.x, 0.0, input.move.y).limit_length() * speed
	if grip:
		wish = _resist_stretch(wish, object)
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	var ramp := tuning.acceleration_time if wish.length() >= flat.length() else tuning.deceleration_time
	flat = flat.move_toward(wish, tuning.walk_speed / ramp * dt)
	velocity = Vector3(flat.x, velocity.y + get_gravity().y * dt, flat.z)
	move_and_slide()

	var look := wish
	if grip:
		# Face the middle of the object, so walking round it turns it by the same angle.
		look = object.global_position - global_position
		var lift := float(input.lift) - float(input.lower)
		_hand_height += lift * tuning.lift_speed * dt
		var allowed := clampf(_hand_height, tuning.min_lift, tuning.max_lift)
		_hand_height = move_toward(_hand_height, allowed, 2.0 * tuning.lift_speed * dt)
		_arm = move_toward(_arm, tuning.arm_length, dt)
	else:
		# Empty hands drop to the sides.
		_hand_height = move_toward(_hand_height, 0.55, 3.0 * dt)
		_arm = move_toward(_arm, tuning.radius, 3.0 * dt)
	var target := _flat(look, _facing)
	if target.dot(_facing) < -0.99:
		target = target.rotated(Vector3.UP, 0.2)
	_facing = _facing.slerp(target, 1.0 - exp(-tuning.turn_rate * dt)).normalized()
	var old_hand := hand_position
	_update_hand()
	hand_velocity = (hand_position - old_hand) / dt


## A tired arm slows the walker, instead of pulling harder on the object.
func _resist_stretch(wish: Vector3, object: CarryObject) -> Vector3:
	var def := object.definition
	var strain := clampf(inverse_lerp(def.comfort_distance, def.release_distance, grip.stretch), 0.0, 1.0)
	var away := -_flat(object.grip_position(grip) - hand_position, Vector3.ZERO)
	return wish - away * maxf(wish.dot(away), 0.0) * strain * tuning.max_strain_slowdown


func _update_hand() -> void:
	hand_position = global_position + _facing * _arm + Vector3.UP * _hand_height


func _set_holding(new_grip: CarryObject.Grip) -> void:
	grip = new_grip


func facing() -> Vector3:
	return _facing


static func _flat(v: Vector3, fallback: Vector3) -> Vector3:
	v.y = 0.0
	return v.normalized() if v.length() > 0.05 else fallback
