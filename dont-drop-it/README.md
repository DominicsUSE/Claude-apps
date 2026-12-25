# DON'T DROP IT

Two people carry one box through a room without dropping it. This is Gate 1: a greybox prototype for two players on **one** computer. There is no online play yet.

## Run

Needs [Godot 4.8](https://godotengine.org/download), the standard build, not .NET. From this folder:

```bash
godot --headless --path . --import
```

```bash
godot --path .
```

Or open `project.godot` in Godot and press F5.

## Controls

| | Player 1 | Player 2 | Gamepad |
| --- | --- | --- | --- |
| Walk | W A S D | I J K L | left stick |
| Grab, let go | E | O | A |
| Lift | Space | P | RT |
| Lower | Ctrl | ; | LT |

One gamepad is player 2, a second one is player 1. Mouse or right stick turns the camera.

- **F1** play alone: grab a handle and a helper takes the other side. Hold **Q** (or LB) to turn with it. The first gamepad is then you.
- **Hold R** restart. **1 / 2 / 3** steady, normal, wobbly. **F3** numbers. **Esc** frees the mouse.

## Test

```bash
godot --headless --fixed-fps 60 --path . -s tests/run_tests.gd
```

Add `-- T1 G6` to run only some. Known failures are listed in [PROGRESS.md](PROGRESS.md).

## Export for Windows

Install the 4.8 export templates in Godot first. The program ends up in `build/`.

```bash
mkdir -p build && godot --headless --path . --export-release Windows
```

## Good to know

- Nothing is saved between runs. Logs are in Godot's user folder: on Windows `%APPDATA%\Godot\app_userdata\` followed by the project name and `logs`.
- Online play comes in Gate 2, by direct IP first. Playing over the internet will need a relay or port forwarding on the host's router.
- All shapes are made in code. There are no third-party assets, see [ASSET_CREDITS.md](ASSET_CREDITS.md).
