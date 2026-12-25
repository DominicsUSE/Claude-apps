class_name PlayerInput
extends RefCounted
## Everything a player can ask for in one tick. The simulation reads only this, so from
## Gate 2 a remote player is the same object filled from a packet instead of a keyboard.

## World-space walking direction on the ground (x, z), length 0 to 1.
var move := Vector2.ZERO
## True only on the tick the button goes down.
var grab := false
var lift := false
var lower := false
