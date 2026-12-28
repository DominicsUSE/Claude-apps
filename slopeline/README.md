# Slopeline

A downhill skateboarding game for Roblox: three mountain-length courses, races for up to
12 riders, time trials and free ride. The whole game is one file, [`SLOPELINE.rbxl`](SLOPELINE.rbxl).

## Play it

1. Open `SLOPELINE.rbxl` in Roblox Studio.
2. Press Play. The summit and the three courses are built when the server starts.
3. To race with friends, publish it (File, Publish to Roblox). To test saves in Studio, turn on
   Game Settings, Security, Enable Studio Access to API Services.

| | Keyboard | Gamepad | Touch |
| --- | --- | --- | --- |
| Steer | A and D | Left stick | Slide left thumb |
| Push off | W | Right trigger | Automatic |
| Brake | S | Left trigger | Brake |
| Tuck | Shift | Left bumper | Tuck |
| Jump | Space | A | Jump |
| Pause | P | Select | Pause |

## Change it

The scripts are in `src/`; courses are lists of road pieces in `src/shared/Courses.luau`, and
prices and speeds are in `Catalog.luau` and `Config.luau`. Rebuild with
[Lune](https://github.com/lune-org/lune) 0.10: `lune run build.luau`.

## Tests

These run in a stand-in for the Roblox engine, not in Studio.

- `lune run tests/ride.luau`: a bot rides every course and shortcut.
- `lune run tests/world.luau`: builds the world and checks nothing blocks the road.
- `lune run tests/edges.luau`: quitting, dying, watching and switching at awkward moments.
- `lune run tests/races.luau`: saves, starts and exits that overlap.
- `lune run tests/scatter.luau Coastal`: roadside plants stay on the ground, off the road and get reused.
- `lune run tests/game.luau Alpine`: two clients and the server play a full race, buy things,
  try to cheat and lose the save service.
