"""The rock of the Kettle: beds, joints and weathering as functions of place, so that faces made
apart still belong to one mountain. Shared by rock.py and water.py. Units are studs.
"""
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates, minimum_filter


def hashed(*ks, seed=0):
    """0 to 1 for whole numbers, the same every time."""
    x = np.uint64(seed * 7919 + 17)
    for k in ks:
        k = np.asarray(k, np.int64).astype(np.uint64)
        x = (x ^ k) * np.uint64(0x9E3779B97F4A7C15)
        x = x ^ (x >> np.uint64(29))
    x = x * np.uint64(0xBF58476D1CE4E5B9)
    return ((x ^ (x >> np.uint64(32))) & np.uint64(0xFFFFFF)).astype(float) / 0xFFFFFF


def noise(x, y, seed=0):
    """Smooth, -1 to 1."""
    x, y = np.broadcast_arrays(np.asarray(x, float), np.asarray(y, float))
    i, j = np.floor(x), np.floor(y)
    u, v = x - i, y - j
    u, v = u * u * u * (u * (u * 6 - 15) + 10), v * v * v * (v * (v * 6 - 15) + 10)
    i, j = i.astype(np.int64), j.astype(np.int64)

    def corner(a, b):
        t = hashed(i + a, j + b, seed=seed) * 2 * np.pi
        return np.cos(t) * (x - i - a) + np.sin(t) * (y - j - b)
    return 1.5 * ((corner(0, 0) * (1 - u) + corner(1, 0) * u) * (1 - v) + (corner(0, 1) * (1 - u) + corner(1, 1) * u) * v)


def fbm(x, y, octaves=4, seed=0, fade=.5):
    out, gain, k = 0, 1, 1
    for o in range(octaves):
        out = out + noise(np.asarray(x) * k + o * 17.3, np.asarray(y) * k - o * 9.1, seed + o) * gain
        gain *= fade
        k *= 2.03
    return out


def smooth(x, a, b):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def fracture(X, Y, cell, seed, small=14.0, step=1.0, hinge=.22, dive=-34, flags=.12):
    """Breaks a face along its joints the way rock does: cut after cut, each running along the beds, across them or
    aslant, until the pieces are `small` (studs squared, one number or one for each spot) or happen to stay whole. X runs along the beds, Y up through them. Every cut
    either steps one side back or folds the face along the cut.
    Returns how far each spot stands back, the piece it is in, how near the closest cut is, and what kind the piece is."""
    rng = np.random.default_rng(seed)
    back, piece, near = np.zeros(X.size), np.zeros(X.size, int), np.full(X.size, 9.0)
    x, y, small = X.ravel(), Y.ravel(), np.broadcast_to(small, X.shape).ravel()
    wild = noise(x / 55, y / 40, seed + 5) + .5 * noise(x / 21, y / 17, seed + 6)
    kinds, count = [], 0
    todo = []
    across = x + y * .10 + 9 * noise(y / 30, y * 0, seed + 7)  # first into buttresses, a road's width or two each
    line = across.min() + rng.uniform(20, 50)
    left = across < line
    while True:
        todo.append((np.flatnonzero(left), 2))
        if line > across.max():
            break
        nxt = line + rng.uniform(34, 78)
        deep, push = rng.uniform(1.5, 4.5), rng.uniform(-3.2, 3.2) * step
        back += deep * np.exp(-((across - line) / rng.uniform(1.0, 2.6)) ** 2) + push * smooth(across - line, -.5, .5) * smooth(nxt - across, -.5, .5)
        left = (across >= line) & (across < nxt)
        line = nxt
    todo = [t for t in todo if len(t[0])]
    while todo:
        ids, depth = todo.pop()
        a, b = x[ids], y[ids]
        area = len(ids) * cell
        wide, tall = np.ptp(a), np.ptp(b)
        at = ids[len(ids) // 2]
        least = small[at] * np.exp(1.4 * wild[at])
        if area < least or min(wide, tall) < 1.2 or (area < 520 and rng.random() < .12 * min(small[at] / 12, 1)):
            piece[ids] = count
            count += 1
            kinds.append(rng.random())
            continue
        r = rng.random()
        if wide > 1.35 * tall:
            kind = "joint" if r < (.74 if wide < 45 else .97) else "slant"
        elif tall > 1.1 * wide:
            kind = "bed" if r < (.8 if tall < 45 else .97) else "slant"
        else:
            kind = "bed" if r < .5 else "joint" if r < .84 else "slant"
        turn = {"bed": rng.normal(0, 3), "joint": 90 + rng.normal(7, 6), "slant": dive + rng.normal(0, 8) if rng.random() < .75 else 58 + rng.normal(0, 7)}[kind]
        nx, ny = -np.sin(np.radians(turn)), np.cos(np.radians(turn))
        if ny < 0:
            nx, ny = -nx, -ny
        d = a * nx + b * ny
        d = d - np.quantile(d, rng.uniform(.24, .76))
        up = d > 0
        over_ = np.clip(d / .9 + .5, 0, 1)  # a cut this wide keeps slanting edges from turning into stairs
        size = np.sqrt(area)
        reach = min(size, 60) ** .62
        if rng.random() < (.62 if kind == "bed" else .5):  # a step
            much = rng.exponential(.42) * reach * step * .55
            if kind == "bed":
                over = rng.random() < .26  # the upper side stands out over the lower
                back[ids] += (-.55 * much if over else much) * over_
            else:
                back[ids] += much * (over_ if rng.random() < .5 else 1 - over_)
        else:  # a fold
            t = np.clip(rng.normal(.02, hinge), -.42, .5) * min(1, 26 / size)
            back[ids] += t * np.abs(d) * (up if rng.random() < .5 else ~up)
        if depth < 7 or rng.random() < .3:
            near[ids] = np.minimum(near[ids], np.abs(d))
        if depth in (3, 4, 5) and kind != "bed" and rng.random() < .35:  # an open cleft
            deep = rng.uniform(1.2, 3.4)
            back[ids] += deep * np.exp(-(d / rng.uniform(.8, 1.7)) ** 2)
        todo.append((ids[up], depth + 1))
        todo.append((ids[~up], depth + 1))
    shape = X.shape
    return back.reshape(shape), piece.reshape(shape), near.reshape(shape), np.array(kinds)[piece].reshape(shape)
