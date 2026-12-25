class_name ObjectDefinition
extends Resource
## Every tuning value for one carryable object. Units: kg, metres, seconds, degrees.

@export var display_name := "Box"

@export_group("Body")
@export var size := Vector3(0.8, 0.5, 0.8)
@export var mass := 12.0
## Above the base of the object.
@export var center_of_mass_height := 0.25
@export var linear_damp := 0.1
@export var angular_damp := 1.0

@export_group("Grips")
## Four grips sit at the compass points, this far from the centre.
@export var grip_radius := 0.5
@export var grip_height := 0.35
## Furthest a player can stand from a grip and still grab it.
@export var grab_reach := 1.2
@export var spring_frequency := 4.0
@export var spring_damping := 0.9
## Largest force from one grip, as a multiple of the object's weight.
@export var max_force_ratio := 1.6
## Wrist strength: how hard each player resists the object tipping. The ratio is the share
## of the object's weight, hanging at grip_radius, that one player's wrists can hold up.
@export var wrist_frequency := 1.2
@export var wrist_damping := 0.6
@export var wrist_torque_ratio := 0.5

@export_group("Stretch (hand to grip)")
@export var comfort_distance := 0.35
@export var warning_distance := 0.7
@export var release_distance := 1.0
@export var release_time := 0.3

@export_group("Failure")
@export var max_tilt := 35.0
@export var tilt_time := 0.35
## Warnings start at this share of max_tilt.
@export var warning_share := 0.7
## Hitting anything faster than this fails at once.
@export var max_impact := 3.5
## Hitting the bare floor faster than this counts as a drop.
@export var max_floor_impact := 2.5
## How long nobody may hold it, off a pad, before it counts as dropped. Allows
## a catch, but a hard landing (max_floor_impact) can end the run sooner.
@export var loose_time := 0.6

@export_group("Safe rest")
@export var rest_speed := 0.15
@export var rest_spin := 0.3
@export var rest_tilt := 15.0
@export var rest_time := 0.4
