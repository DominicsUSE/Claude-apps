"""The land beside the alpine road, for models that are fitted to it. Reads what land.luau wrote to the folder in LAND."""
import os
import numpy as np

HOME = os.environ.get("LAND") or os.path.join(os.environ.get("S", "/tmp"), "w/rock")
TILE = 32


def _load():
    raw = np.fromfile(HOME + "/land.bin", np.uint8).reshape(-1, 8 + TILE * TILE * 8)
    at = raw[:, :8].copy().view(np.int32)
    data = raw[:, 8:].copy().view(np.float32).reshape(-1, TILE, TILE, 2)
    low = at.min(0)
    n = (np.ptp(at, 0) + 1) * TILE
    high, edge = np.full(n, np.nan, np.float32), np.full(n, 1e9, np.float32)
    for (a, b), d in zip((at - low) * TILE, data):
        high[a:a + TILE, b:b + TILE], edge[a:a + TILE, b:b + TILE] = d[..., 0], d[..., 1]
    high[~np.isfinite(high)] = np.nan
    return low * 64.0, high, edge


LOW, HIGH, EDGE = _load()
_road = np.loadtxt(HOME + "/road.txt")
MAIN = _road[_road[:, 0] == 0]


def _read(grid, x, z):
    u, v = (np.asarray(x, float) - LOW[0]) / 2, (np.asarray(z, float) - LOW[1]) / 2
    i, j = np.clip(np.floor(u).astype(int), 0, grid.shape[0] - 2), np.clip(np.floor(v).astype(int), 0, grid.shape[1] - 2)
    f, g = u - i, v - j
    return grid[i, j] * (1 - f) * (1 - g) + grid[i + 1, j] * f * (1 - g) + grid[i, j + 1] * (1 - f) * g + grid[i + 1, j + 1] * f * g


def ground(x, z):
    return _read(HIGH, x, z)


def edge(x, z):
    """Distance from the edge of any road."""
    return _read(EDGE, x, z)


def _row(s):
    k = np.clip(np.interp(s, (MAIN[:, 1] - 1) * 4, np.arange(len(MAIN))), 0, len(MAIN) - 1.001)
    i = np.floor(k).astype(int)
    t = np.asarray(k - i)[..., None]
    return MAIN[i] * (1 - t) + MAIN[i + 1] * t


def point(s, lateral=0.0, up=0.0):
    """A point on the road, as Track.point gives it."""
    m = _row(s)
    return m[..., 2:5] + m[..., 5:8] * np.asarray(lateral, float)[..., None] + np.array([0, 1.0, 0]) * np.asarray(up, float)[..., None]


def half(s):
    return _row(s)[..., 8]


def flatR(s):
    """To the right of the road, level."""
    r = _row(s)[..., 5:8] * [1, 0, 1]
    return r / np.linalg.norm(r, axis=-1, keepdims=True)
