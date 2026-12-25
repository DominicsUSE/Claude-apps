class_name CarryObject
extends RigidBody3D
## The one shared object. Turns the players' hand positions into forces on one rigid body
## and records what it touched. ObjectRules decides what that means for the run.


class Grip:
	var index := 0
	var local := Vector3.ZERO
	var holder: Carrier
	## Distance between the holder's hands and the grip.
	var stretch := 0.0
	var overstretched_for := 0.0


var definition: ObjectDefinition
var grips: Array[Grip] = []

## The pad that carries it, and how hard it hit things, in the last physics step.
var touched_pad: RestPad
var impact_speed := 0.0
var floor_impact_speed := 0.0

var _speed_before_step := Vector3.ZERO
var _spin_before_step := Vector3.ZERO


func setup(object_definition: ObjectDefinition) -> void:
	definition = object_definition
	name = "CarryObject"
	collision_layer = Carrier.LAYER_OBJECT
	collision_mask = Carrier.LAYER_WORLD
	mass = definition.mass
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3.UP * definition.center_of_mass_height
	linear_damp = definition.linear_damp
	angular_damp = definition.angular_damp
	contact_monitor = true
	max_contacts_reported = 16
	# The body's origin is the middle of its base.
	var shape := BoxShape3D.new()
	shape.size = definition.size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.position.y = definition.size.y / 2.0
	add_child(collider)
	for i in 4:
		var grip := Grip.new()
		grip.index = i
		grip.local = Vector3.FORWARD.rotated(Vector3.UP, -i * PI / 2.0) * definition.grip_radius
		grip.local.y = definition.grip_height
		grips.append(grip)


func place(at: Transform3D) -> void:
	release_all()
	global_transform = at
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_speed_before_step = Vector3.ZERO
	_spin_before_step = Vector3.ZERO
	_clear_contacts()
	sleeping = false
	reset_physics_interpolation()


func grip_position(grip: Grip) -> Vector3:
	return to_global(grip.local)


func active_grips() -> int:
	return grips.reduce(func(count: int, g: Grip) -> int: return count + int(g.holder != null), 0)


func tilt_degrees() -> float:
	return rad_to_deg(global_basis.y.angle_to(Vector3.UP))


## The closest free grip within reach, or null.
func find_grip(player: Carrier) -> Grip:
	var best: Grip
	var best_distance := definition.grab_reach
	for grip in grips:
		var offset := grip_position(grip) - player.global_position
		var distance := Vector2(offset.x, offset.z).length()
		var reachable := offset.y > -0.1 and offset.y < player.tuning.max_lift
		if grip.holder == null and reachable and distance < best_distance:
			best = grip
			best_distance = distance
	return best


func take(grip: Grip, player: Carrier) -> void:
	grip.holder = player
	grip.stretch = 0.0
	grip.overstretched_for = 0.0
	player.hold(grip, grip_position(grip))


func release(grip: Grip) -> void:
	if grip.holder:
		grip.holder.let_go()
	grip.holder = null


func release_all() -> void:
	for grip in grips:
		release(grip)


## Call once per physics tick, after the players have moved.
func apply_grips(dt: float) -> void:
	for grip in grips:
		if grip.holder:
			grip.stretch = grip.holder.hand_position.distance_to(grip_position(grip))
			grip.overstretched_for = grip.overstretched_for + dt if grip.stretch >= definition.release_distance else 0.0
			if grip.overstretched_for >= definition.release_time:
				release(grip)
	_speed_before_step = linear_velocity
	_spin_before_step = angular_velocity
	var count := active_grips()
	if count == 0:
		return
	for grip in grips:
		if grip.holder:
			var point := grip_position(grip)
			apply_force(_spring_force(grip.holder, point, count, dt), point - global_position)
	apply_torque(_wrist_torque(count))


## F = k * (hand - grip) + c * (hand velocity - grip velocity) + the grip's share of the weight.
## The spring part is solved implicitly: it uses where the grip will be at the end of the tick.
## Applied explicitly at 60 Hz, a grip at the edge of a light object overshoots every tick and
## buzzes, because the edge spins away far more easily than mass / grips suggests.
func _spring_force(holder: Carrier, point: Vector3, count: int, dt: float) -> Vector3:
	var effective_mass := mass / count
	var omega := TAU * definition.spring_frequency
	var k := effective_mass * omega * omega
	var c := 2.0 * definition.spring_damping * sqrt(k * effective_mass)
	var arm := point - to_global(center_of_mass)
	var point_velocity := linear_velocity + angular_velocity.cross(arm)
	var offset := holder.hand_position - point
	var slip := holder.hand_velocity - point_velocity
	var pull := k * (offset + slip * dt) + c * slip
	# response * force = how much one tick of force moves the grip point back towards the hand.
	var inverse_inertia := get_inverse_inertia_tensor()
	var gain := dt * (c + k * dt)
	var respond := func(axis: Vector3) -> Vector3:
		return axis + gain * (axis / mass + (inverse_inertia * arm.cross(axis)).cross(arm))
	var response := Basis(respond.call(Vector3.RIGHT), respond.call(Vector3.UP), respond.call(Vector3.BACK))
	var weight := mass * get_gravity().length()
	return _limit_pull(Vector3.UP * weight / count, response.inverse() * pull, definition.max_force_ratio * weight)


## support + pull, never longer than limit. Only the pull gives way: if hauling sideways also
## cost the arms their share of the weight, a tug-of-war would drop the object without warning.
static func _limit_pull(support: Vector3, pull: Vector3, limit: float) -> Vector3:
	if (support + pull).length() <= limit:
		return support + pull
	# Largest share s of the pull with |support + s * pull| = limit.
	var a := pull.length_squared()
	var b := support.dot(pull)
	var c := support.length_squared() - limit * limit
	return support + pull * ((-b + sqrt(b * b - a * c)) / a)


## Hands on two opposite grips form a hinge that point forces cannot steady. Wrists can, up to
## a limit per player: enough for a pair to carry level, not enough for one player alone.
func _wrist_torque(count: int) -> Vector3:
	var omega := TAU * definition.wrist_frequency
	var inertia := 1.0 / get_inverse_inertia_tensor().x.x
	var lean := global_basis.y.cross(Vector3.UP)
	var tipping := Vector3(angular_velocity.x, 0.0, angular_velocity.z)
	var torque := inertia * (omega * omega * lean - 2.0 * definition.wrist_damping * omega * tipping)
	var strength := definition.wrist_torque_ratio * mass * get_gravity().length() * definition.grip_radius
	return torque.limit_length(strength * count)


## Runs after each physics step while the body is awake. Impact speed uses the velocity from
## before the step, because by now the solver has already stopped the object.
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	_clear_contacts()
	var center := state.transform * center_of_mass
	for i in state.get_contact_count():
		var other := state.get_contact_collider_object(i)
		var arm := state.get_contact_local_position(i) - center
		var closing := absf((_speed_before_step + _spin_before_step.cross(arm)).dot(state.get_contact_local_normal(i)))
		impact_speed = maxf(impact_speed, closing)
		if other is RestPad:
			if other.supports(center):
				touched_pad = other
		elif other is Block and other.is_floor:
			floor_impact_speed = maxf(floor_impact_speed, closing)


func _clear_contacts() -> void:
	touched_pad = null
	impact_speed = 0.0
	floor_impact_speed = 0.0
