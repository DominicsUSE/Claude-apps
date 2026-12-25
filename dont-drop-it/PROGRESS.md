# Progress

**Current gate: 1 (two local players, one box, greybox room). Built. Waiting for the playtest.**
Do not start Gate 2 before the playtest answer.

## What works, with proof

Proof is a headless test in `tests/run_tests.gd` unless it says otherwise. Last full run: every check passed except G10.

| What | Proof |
| --- | --- |
| Two hold it level for 30 s, worst tilt 0.009 degrees (limit 5), no growing oscillation | T1 |
| One lets go: no failure within 0.6 s, top speed 1.25 m/s (limit 3) | T2 |
| Released over a pad: resting after 0.48 s, still there after 60 s | T3 |
| Dropped on the floor from three heights: exactly one failure and one reset | T4 |
| 100 resets: same node count, one shared object, memory within 16 KB | T5, see below |
| Two players, one grip, same tick: one accepted, one refused (one machine only) | T6 |
| Hard stops, tug-of-war, uneven lift, lone lift, catch, low beam | G1 to G5, G8, G9, G11 |
| Full route: two scripted players in 21.5 s, one leader plus the solo helper in 21.0 s, no drops | G6, G16 |
| Pad sides and edges, lone dragging, fallen player, late helper | G12 to G15 |
| Lone player cannot pass the lift-over block | G13, plus 160 random attempts of up to 30 s, none got past |
| Real scene with keyboard events: start, carry, uneven lift, failure message, solo helper | Launched on Linux with software rendering, screenshots checked |
| Windows export builds without errors | Exported. **Never started on Windows** |

## What is broken or unproven

- **G10 fails.** It compares how far the players walk round the box with how far the box turns, and reads 69 against 82 degrees. Seen from above both turn by 82, so the measurement looks wrong (it includes height), not the game. Left failing until someone agrees to change the test.
- **T5 fails now and then.** It has read 18,432 bytes against its 16,384 limit twice, and 0 in other runs. A separate run of 3000 rounds stayed flat after warm-up, so no leak is known. An earlier 10-round warm-up read 314,472 bytes; the warm-up is now 200 rounds. The limit was not changed.
- "TIPPING!" can show on the ramp when the players walk one behind the other: the ramp uses up part of the 70% warning share. Kept, because the design sets 70%.
- After a drop from normal carrying height, a catch has to come within about 0.3 s. The hard floor hit ends the run before the 0.6 s drop clock does.
- Not tested: a physical gamepad, a real person's hands, Windows, frame rate on a real graphics card.
- Jolt sometimes warns "exceeded the maximum number of jobs" in headless runs. Cause unknown.
- T7 (disconnect) and T8 (course files) belong to later gates and do not exist yet. There is no networking.

## Next three tasks

1. Get the Gate 1 playtest answer. Up to three tuning rounds if the box does not feel good.
2. Gate 2: host plus one client with the same box, at 100 ms round trip and 2% loss.
3. T7 and the network half of T6.

## Tuning values changed or added

| Value | From | To | Reason |
| --- | --- | --- | --- |
| Wrist torque | none | 0.5 share limit | Two opposite grips are a hinge: the box tipped over at the first corner |
| Wrist frequency | 2.0 Hz | 1.2 Hz | 2.0 was so stiff that the box never wobbled |
| Wrist damping | 0.8, then 0.5 | 0.6 | 0.5 did not settle within a second (G1) |
| Slowdown when stretched | 100% | 90% | A tug-of-war stopped exactly at the release distance |
| Lift-over block width | 0.9 m | 1.4 m, plus side blocks | The box could be walked or dragged round it |

All other values are the starting values from the design brief.
