# DON'T DROP IT

Physics co-op carrying game. **Read PROGRESS.md first**, and update it before ending a session.

- Engine: Godot 4.8-stable (standard build, not .NET), typed GDScript, Jolt physics, 60 physics ticks per second.
- Check https://docs.godotengine.org/en/4.8/ (or a clone of `godotengine/godot-docs`, branch `stable`) before using a physics or networking API. Do not rely on memory for method names.
- After cloning, or after adding a `class_name`: `godot --headless --path . --import`
- Run: `godot --path .`
- Test: `godot --headless --fixed-fps 60 --path . -s tests/run_tests.gd` (add `-- T1 G6` for only some)

## Layout

- `data/` tuning values, one file per object, plus `player.tres`
- `scenes/` courses and the main scene
- `scripts/core/simulation.gd` one run of the game, driven only by `tick(inputs)`; knows nothing about devices, cameras or HUD
- `scripts/carry/` the shared object: forces (`carry_object.gd`) and outcomes (`object_rules.gd`)
- `scripts/player/` walking and hands
- `scripts/course/` reusable course parts
- `scripts/app/` devices, camera, HUD, looks
- `tests/` headless tests
- `docs/` audit and decisions

## Rules

- Work in gates: 1 local greybox, 2 host plus one client at 100 ms and 2% loss, 3 one full networked course with the cake, 4 four players and more content. At the end of each gate stop, give launch steps and five things to try, and wait for the human playtest.
- Never weaken a test threshold to get a pass. Report it.
- Only `ObjectRules` changes the object's state. Only `CarryObject` applies forces to it.
- The other folders in this repository are unrelated apps. Leave them alone.
