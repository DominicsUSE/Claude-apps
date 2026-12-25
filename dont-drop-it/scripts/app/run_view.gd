class_name RunView
extends Node
## Greybox looks for a Simulation. Only reads the simulation, never changes it.

const PLAYER_COLORS: Array[Color] = [Color(0.95, 0.35, 0.35), Color(0.3, 0.6, 1.0), Color(0.98, 0.8, 0.25), Color(0.55, 0.85, 0.4)]
const FREE := Color(0.95, 0.95, 0.95)
const IN_REACH := Color(1.0, 0.95, 0.2)
const STRAINED := Color(1.0, 0.1, 0.1)

var _sim: Simulation
var _handles: Array[StandardMaterial3D] = []
var _hands: Array[Node3D] = []
var _bodies: Array[Node3D] = []


func setup(sim: Simulation) -> void:
	_sim = sim
	var def := sim.object.definition
	var box := BoxMesh.new()
	box.size = def.size
	_add(sim.object, box, Color(0.95, 0.5, 0.65), Vector3.UP * def.size.y / 2.0)
	# A tall topper makes a small tilt easy to see from any side.
	var topper := CylinderMesh.new()
	topper.height = 0.35
	topper.top_radius = 0.03
	topper.bottom_radius = 0.03
	_add(sim.object, topper, Color(0.85, 0.2, 0.3), Vector3.UP * (def.size.y + 0.17))
	for grip in sim.object.grips:
		var handle := SphereMesh.new()
		handle.radius = 0.09
		handle.height = 0.18
		_handles.append(_add(sim.object, handle, FREE, grip.local).mesh.material)
	for player in sim.players:
		var color := PLAYER_COLORS[player.index]
		var body := Node3D.new()
		player.add_child(body)
		_bodies.append(body)
		var capsule := CapsuleMesh.new()
		capsule.radius = player.tuning.radius
		capsule.height = player.tuning.height
		_add(body, capsule, color, Vector3.UP * player.tuning.height / 2.0)
		var visor := BoxMesh.new()
		visor.size = Vector3(0.36, 0.14, 0.14)
		_add(body, visor, Color(0.12, 0.13, 0.18), Vector3(0, player.tuning.height * 0.78, -player.tuning.radius + 0.04))
		var number := Label3D.new()
		number.text = "P%d" % (player.index + 1)
		number.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		number.position.y = player.tuning.height + 0.25
		number.pixel_size = 0.006
		player.add_child(number)
		var hands := Node3D.new()
		player.add_child(hands)
		_hands.append(hands)
		for side: float in [-0.13, 0.13]:
			var fist := SphereMesh.new()
			fist.radius = 0.08
			fist.height = 0.16
			_add(hands, fist, color.lightened(0.35), Vector3(side, 0, 0))


## Call after every simulation tick.
func refresh() -> void:
	for player in _sim.players:
		var look := Basis.looking_at(player.facing())
		_bodies[player.index].basis = look
		_hands[player.index].transform = Transform3D(look, player.hand_position - player.global_position)
	var def := _sim.object.definition
	for grip in _sim.object.grips:
		var color := FREE
		if grip.holder:
			var strain := clampf(inverse_lerp(def.comfort_distance, def.warning_distance, grip.stretch), 0.0, 1.0)
			color = PLAYER_COLORS[grip.holder.index].lerp(STRAINED, strain)
		else:
			for player in _sim.players:
				if player.grip == null and _sim.object.find_grip(player) == grip:
					color = IN_REACH
		_handles[grip.index].albedo_color = color
		_handles[grip.index].emission = color


func _add(parent: Node3D, mesh: PrimitiveMesh, color: Color, at: Vector3) -> MeshInstance3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.8
	if mesh is SphereMesh:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 0.4
	mesh.material = material
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = at
	parent.add_child(instance)
	return instance
