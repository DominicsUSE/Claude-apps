# Technical decisions

**Godot 4.8, typed GDScript, Jolt, 60 ticks.** Free, text-based scenes, runs headless for tests. The trade-off against Unity is a smaller choice of ready-made networking packages.

**Compatibility renderer (OpenGL).** Runs on the widest range of PCs and is enough for greybox. Revisit when the art direction is made.

**The simulation is separate from the game around it.** `Simulation.tick(inputs)` is the only way in. A keyboard, a gamepad, the solo helper and the test scripts all fill in the same `PlayerInput`. In Gate 2 a network packet will too, and the host will run this class unchanged.

**Two additions to the A5 grip spring.** Both were compared with plain A5 using the same tests.

| Version | Result |
| --- | --- |
| Plain A5 spring, applied directly | Never settles: still turning at 1.3 rad/s one second after stopping |
| No wrist strength | 13 degree lurch while being picked up and carried (limit 5), and tips over at the first corner |
| Both additions | Under 0.1 degrees when held, settles within a second, completes the route |

1. *The spring is solved implicitly.* A5 takes the effective mass as mass / grips. A grip on the edge of a light box mostly spins the box, so the point feels about 4 kg, not 12, and at 60 ticks per second the damper overshoots every tick. The frequency and damping ratio keep their A5 meaning.
2. *Wrists.* Hands on two opposite grips act as a hinge, and forces at points cannot stop the box swinging round it. Each player therefore adds a levelling torque with a hard limit: enough for two to carry level, not enough for one.

**The force limit gives up the pull before the weight.** The total force of one grip still never exceeds 1.6 times the weight. When it would, only the pulling part is reduced. Otherwise two players pulling apart dropped the box before any warning.

**A strained player slows by at most 90%.** With 100%, a tug-of-war stopped exactly at the release distance, and whether the grip was lost came down to rounding.

**Players face the middle of the object, not the grip,** so walking round it turns it by the same angle.

**The drop clock only runs away from a rest pad.** Safe rest needs 0.4 s of stillness and a drop is declared after 0.6 s, so an object settling on a pad could otherwise fail before it counted as safe.

**A pad only counts when it carries the object.** Touching the side of a pad, or leaning on its edge, is neither resting nor delivered: the centre of mass has to be above the pad's top.

**The object is solid to players only while it stands on a pad.** A carried or falling object that pushed people sent them through the floor or over a wall. A player who still ends up outside the room is put back at the last checkpoint.

**The course, not the grip, is what needs two players.** One player may drag the object, as the design asks. The lift-over block spans the hall with gaps narrower than the box, so one player cannot get it past.
