# Slopeline

A downhill skateboarding game for Roblox: three mountain-length courses, races for up to
12 riders, time trials and free ride. The whole game is one file, [`SLOPELINE.rbxl`](SLOPELINE.rbxl).

## Play it

1. Open `SLOPELINE.rbxl` in Roblox Studio.
2. Press Play. The summit and the three courses are built when the server starts.
3. To race with friends, publish it (File, Publish to Roblox). To test saves in Studio, turn on
   Game Settings, Security, Enable Studio Access to API Services.
4. For full graphics in the published game, turn on Experience Settings, Security, **Allow Mesh /
   Image APIs**. Roblox asks the owner to be 13 or older and ID verified. Without it the game
   runs the same but riders, road, trees and rocks stay simple.

| | Keyboard | Gamepad | Touch |
| --- | --- | --- | --- |
| Steer | A and D | Left stick | Slide left thumb |
| Push off | W | Right trigger | Automatic |
| Brake | S | Left trigger | Brake |
| Tuck | Shift | Left bumper | Tuck |
| Jump | Space | A | Jump |
| Pause | P | Select | Pause |

## Graphics

Settings, Graphics, Quality: Auto, Low, Medium, High, Ultra, Cinematic. Auto starts from the
device and follows the frame rate. Every number a preset sets is in `src/client/Gfx.luau`.

| Part | What it does |
| --- | --- |
| `Paint` | Draws the colour, normal and roughness maps when the game starts: asphalt, cracks, puddles, run-off, grime, rust, worn paint, needles, fronds, leaves |
| `Surfaces` | Smooth road meshes near the camera, puddles that follow the rain, water running downhill, dirt and rust on walls |
| `Shapes`, `Foliage` | Tree and rock meshes at two levels of detail over the simple originals |
| `Wind` | One gusting wind for trees, bushes, grass and flowers |
| `Weather`, `Mood` | Time of day, storms, low warm sun, mist, clouds, exposure that adapts under a roof |
| `Lamps` | Moves a few real lights to the lamps nearest the camera |
| `Alps` | The models of the mountain world: houses, cliffs, trees, walls, cable car, train. One packed file each, unpacked when first seen |
| `Crags` | What frost makes of the far mountains, in their shape and in their skins: ribs and gullies, ledges, where snow lies and where it slides off |
| `Country`, `Hamlets` | The land, lakes, woods and villages from 1,000 studs beyond the road to the horizon, and the same country again round the summit village, which stands on a shoulder of it (`Places.Land` says which) |
| `Life` | Cable cars, trains and the people at the finish |

What real Roblox Studio taught, and what the code keeps to:

- A surface map only takes `EditableImage`s that stay open. The 44 maps take about 4 MB at Medium,
  17 MB at High and 70 MB at Ultra and Cinematic.
- Roblox sets aside a lot of memory for every open `EditableMesh`, so `Shapes.bake` makes three at a
  time. Road and riders go first.
- A device can run out of room for images and meshes. What does not fit is left out, the plain part stays
  in its place, and the game asks again later.
- Meshes are filled in one call each. If the output warns that they are filled point by point, Roblox
  refused that call and the world takes longer to appear.
- A running game may not set `LightingStyle`, `PrioritizeLightingQuality` or `Terrain.Decoration`.
  `build.luau` writes the first two into the place file.
- A surface map hides the colours of its mesh, so `Foliage` tints the map instead. Clipped hair
  wears a map of specks with the scalp between them, in the colour of the dye.
- Players download about 16 MB of models when they join, and the server about 1 MB of land.

Roblox has no way for a game to do these, so they are not here: custom shaders, planar or
ray-traced reflections, custom global illumination or tone mapping, displacement, motion blur,
and images over 1024 x 1024 made while playing. Reflections, bounced light, ambient occlusion,
anti-aliasing and tone mapping are Roblox's own. There is no motion capture data; riders are
posed by code with their feet kept on the board.

## Alpine Switchback

One descent through one place, the Kettel Pass: a winter village at the top, spruce wood, a road
tunnel, a cutting between cliffs, an avalanche gallery, a gorge with a bridge and a waterfall,
switchbacks, a larch wood, summer pastures, the lower village and a finish above the lake. A cable
car runs the whole way and a railway crosses the gorge.

| Part | What it does |
| --- | --- |
| `server/World/Alpine*` | Places the villages, roadside, rock, water, woods and landmarks |
| `shared/Land` | The ground within 230 studs of the road, and what it is made of |
| `shared/Realm` | The country round it: ranges, valleys, rivers and lakes worn into shape by simulated water, packed as heights |
| `server/Highlands` | Lays that country as terrain up to 1,000 studs from the road |
| `client/UI/Chart` | The drawn map on the course page |

The summit village stands on a shoulder of the same country, drawn once more round it, so the pass itself
must not be in its view. Its cable car, viaduct and quarry are therefore loaded only for those riding there
(`CourseWorld.visit`), and the ground of a finished run streams out (`StreamOutBehavior` in `build.luau`).

The models are made by the scripts in `art/alps/`, and the country by those in `tools/realm/`. The
country is fitted to the ground of the road: **after changing the shape of the Alpine road or its land,
make it again** as `tools/realm/README.md` says, and run `tests/highland.luau`.

## Riders

Eight ready-made riders, or your own: skin, build, face, hair, beard, tops, trousers, shoes, hats,
eyewear, gloves, pads, bags, dyes and a riding style, all in `src/shared/Catalog.luau`.

| Part | What it does |
| --- | --- |
| `Stock/` | The models: one file per item, packed as text, unpacked when somebody wears it |
| `Tailor` | Which pieces a look needs. Clothes are pulled in under pads and bag straps, hair changes under a hat |
| `Strand` | Moves ponytails and braids: they lag, swing and settle, and never pass through the back |
| `Wardrobe` | Dresses a rider with skinned meshes at two levels of detail; blinks, mouths and loose hair |
| `Poser` | Poses every rider from what they are doing, feet kept on the board, in one of four styles |

Each of the twelve hairstyles is one closed shape, made four ways: open, under a cap, under a soft
hat and under a helmet. Under a hat the hair is modelled again to lie flat below it, not cut off or
hidden. A ponytail leaves a cap through its opening at the back.

Riders are drawn in one of three ways, the best the server allows: skinned meshes, the same meshes
cut up by limb, or a plain boxy avatar in the same colours when Mesh / Image APIs are off.

The models are made by the Python scripts in `art/` with Blender's `bpy` module: clothes are cut on
a body and settled with a cloth simulation, then sewn, shaded and thinned out. The naked body and
faces start from the MakeHuman base mesh and its shaping targets, which are CC0. Everything else is
made for this game. To rebuild: `pip install bpy numpy scipy scikit-image zstandard`, `pip install --no-deps anny`
(for the MakeHuman data), set `S` to a scratch folder, then in `art/` run `python stock.py all`,
or name the items you changed. After changing a bag run `python fits.py` too.

## Change it

The scripts are in `src/`; courses are lists of road pieces in `src/shared/Courses.luau`, and
prices and speeds are in `Catalog.luau` and `Config.luau`. Rebuild with
[Lune](https://github.com/lune-org/lune) 0.10: `lune run build.luau`.

## Tests

These run in a stand-in for the Roblox engine, not in Studio. Put `PLACE=SLOPELINE.rbxl` in front to
play the scripts inside the built place instead of those in `src/`; do that before handing a build out.

- `lune run tests/place.luau`: the built place holds the scripts that are in `src/` now.
- `lune run tests/ride.luau`: a bot rides every course and shortcut.
- `lune run tests/world.luau`: builds the world and checks nothing blocks the road.
- `lune run tests/edges.luau`: quitting, dying, watching and switching at awkward moments.
- `lune run tests/races.luau`: saves, starts and exits that overlap.
- `lune run tests/cloth.luau`: every item, build and clash between items makes sound geometry.
- `lune run tests/menus.luau`: every button on every page does something, and choices come back after rejoining.
- `lune run tests/scenery.luau`: sections of each course, weathers, moving trains and the finish crowd.
- `lune run tests/farland.luau`: the far country leaves out the ground the server lays.
- `lune run tests/stream.luau`: what lies far behind a rider leaves their device and comes back later. Checks that
  no road, plant or rider is missing, doubled or undressed then. Takes a course, `same` or `fresh`, and `watch`.
- `lune run tests/summit.luau`: the view from the summit: how soon it stands, what it costs to draw,
  that its trees stand on it and that the village's ground runs into it. Add `3` for High, `bare` for no meshes.
- `lune run tests/highland.luau`: that ground has no slits or steps, stays off the road and carries its posts.
- `lune run tests/pass.luau 2`: the far land round the pass road: how long it takes to build, and that no tree
  hangs over it where the terrain is not streamed. With `2 ride 15`: that there is land for who rides 15 seconds
  after joining. With `2 bare`: the plain mountains there are without meshes.
- `lune run tests/alps.luau`: every packed model opens, closes and keeps to its size. `1/3` runs a third.
- `lune run tests/hair.luau Bun`: hair that hangs, with every hat, thrown about by a ride: it keeps its
  length, stays out of head and back, bends in a curve and comes to rest. And that riders are dressed once, and
  again when there was no room for a mesh.
- `lune run tests/scatter.luau Coastal`: roadside plants stay on the ground, off the road and get reused.
- `lune run tests/gfx.luau Neon`: every graphics preset, rain, levels of detail and clean-up. Add
  `off` to run it with Roblox's mesh and image setting turned off.
- `lune run tests/look.luau out Neon 4 0.8 12`: writes what is on screen, for a viewer to draw. With
  `HUB=menu` in front it looks through the camera of the menu.
- `lune run tests/game.luau Alpine`: two clients and the server play a full race, buy things,
  try to cheat and lose the save service.
