class_name Helper
extends RefCounted
## Lets one person try the game alone: a second carrier that takes the opposite grip and then
## copies the leader. It only fills in a PlayerInput, exactly like a person would.


static func think(leader: Carrier, me: Carrier, object: CarryObject, lead: PlayerInput, turning: bool) -> PlayerInput:
	var input := PlayerInput.new()
	if leader.grip == null:
		input.grab = me.grip != null
		return input
	if me.grip:
		# Walking opposite ways turns the object on the spot.
		input.move = -lead.move if turning else lead.move
		# Keep level with the leader's hands, also when the leader lifted before we had a grip.
		var gap := leader.hand_position.y - me.hand_position.y
		input.lift = gap > 0.02 or (lead.lift and gap > -0.02)
		input.lower = gap < -0.02 or (lead.lower and gap < 0.02)
		return input
	var center := _flat(object.global_position)
	var goal := _flat(object.grip_position(object.grips[(leader.grip.index + 2) % 4])) - center
	var here := _flat(me.global_position) - center
	var turn := here.angle_to(goal)
	var nearest := object.find_grip(me)
	if nearest and nearest.index == (leader.grip.index + 2) % 4:
		input.grab = true
		return input
	# Walk round the object, not through it.
	var next := here.normalized().rotated(clampf(turn, -0.6, 0.6)) * 1.15
	input.move = ((next - here) * 4.0).limit_length()
	return input


static func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)
