# How the Alpine country is made

1. `_dump.luau` (put it in `tests/`, run with Lune) writes `road.csv`, `near.csv` and `zones.csv` from the game's own road and roadside.
2. `sim.py` wears the land into shape with simulated water and writes `sim.npz`.
3. `look.py` works out which land riders can see and writes `seen.npy`.
4. `export.py` adds rivers, falls and places, and writes `src/shared/Realm/Land*.luau` and `Atlas.luau`.

The scripts use fixed paths from the machine they were written on. Change those at the top of each file before running them somewhere else.
If the Alpine road changes, run all four steps again.
