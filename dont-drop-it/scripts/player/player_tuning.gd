class_name PlayerTuning
extends Resource
## Every tuning value for a player. Units: metres, seconds.

@export var walk_speed := 3.2
@export var acceleration_time := 0.25
@export var deceleration_time := 0.18
@export var carry_speed_multiplier := 0.8
## At full stretch a player still creeps on this much slower, so a tug-of-war always ends
## with a lost grip rather than a standstill exactly at the release distance.
@export var max_strain_slowdown := 0.9
@export var min_lift := 0.5
@export var max_lift := 1.9
@export var lift_speed := 0.7
## Distance from the middle of the body to the hands while carrying.
@export var arm_length := 0.6
## How quickly the body turns to face the grip or the walking direction (per second).
@export var turn_rate := 5.0
## Kept under 1.5 m so players fit below the 1.5 m beams that the load has to duck under.
@export var height := 1.4
@export var radius := 0.3
