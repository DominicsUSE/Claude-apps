"""Finds where crags and outcrops belong on the alpine land: where a slope is steep enough, bent the right way and seen
from the road. Prints the lines for AlpineRock.luau: { s, x, z, turn, tilt, size, variant }."""
import numpy as np
import geology as g
import land


def lay(step=12.0, near=230):
    """Spots all over the land beside the roads, and how the land lies there."""
    x = np.arange(land.LOW[0], land.LOW[0] + land.HIGH.shape[0] * 2, step)
    z = np.arange(land.LOW[1], land.LOW[1] + land.HIGH.shape[1] * 2, step)
    X, Z = [a.ravel() for a in np.meshgrid(x, z, indexing="ij")]
    rng = np.random.default_rng(5)
    X, Z = X + rng.uniform(-.4, .4, len(X)) * step, Z + rng.uniform(-.4, .4, len(X)) * step
    on = (land.edge(X, Z) < near) & np.isfinite(land.ground(X, Z))
    return X[on], Z[on]


def lean(X, Z, r):
    """The slope over a circle: which way is up, how steep, and how far the land is from being even there."""
    a = np.arange(8) / 8 * 2 * np.pi
    px = np.concatenate([[0], np.cos(a) * .5, np.cos(a)]) * r
    pz = np.concatenate([[0], np.sin(a) * .5, np.sin(a)]) * r
    h = land.ground(X[:, None] + px, Z[:, None] + pz)
    A = np.stack([px, pz, np.ones_like(px)], 1)
    k = h @ np.linalg.pinv(A).T
    off = np.abs(h - k @ A.T).max(1)
    steep = np.hypot(k[:, 0], k[:, 1])
    return np.arctan2(k[:, 0], k[:, 1]), np.degrees(np.arctan(steep)), off, k[:, 2]


def seen(X, Y, Z, turn, reach=420):
    """How large a spot looks from the road at best, riding downhill, and from where. Rock is worth nothing from behind,
    where it is only a slab of snow or turf: a slope that falls away from the road beside it does not count."""
    s = np.arange(20, land.MAIN[-1, 1] * 4 - 20, 24.0)
    eye, ahead = land.point(s, 0, 8), land.point(s + 40) - land.point(s)
    ahead[:, 1] = 0
    ahead /= np.linalg.norm(ahead, axis=1, keepdims=True)
    best, where, nearest, back = np.zeros(len(X)), np.zeros(len(X)), np.full(len(X), 1e9), np.zeros(len(X), bool)
    up = np.stack([np.sin(turn), np.cos(turn)], 1)
    P = np.stack([X, Y, Z], 1)
    t = np.linspace(.04, .97, 40)
    for k in range(len(s)):
        d = P - eye[k]
        far = np.linalg.norm(d, axis=1)
        on = np.flatnonzero(far < reach)
        flat = np.linalg.norm(d[on][:, [0, 2]], axis=1)
        faces = (d[on][:, [0, 2]] * up[on]).sum(1) / flat
        at = flat < nearest[on]
        nearest[on[at]], where[on[at]], back[on[at]] = flat[at], s[k], faces[at] < .1
        front = (d[on][:, [0, 2]] @ ahead[k][[0, 2]]) / far[on]
        on = on[(front > .35) & (faces > .1) & (1 / far[on] > best[on])]
        if len(on) == 0:
            continue
        ray = eye[k] + d[on][:, None] * t[:, None]
        clear = (np.nan_to_num(land.ground(ray[..., 0], ray[..., 2]), nan=-1e4) < ray[..., 1]).all(1)
        best[on[clear]] = 1 / far[on[clear]]
    return best * ~(back & (nearest < 260)), where


def choose(rows, apart, limit, tall=None):
    """The best ones first, none too near another. In the woods they stand wider: trees want the slope too."""
    kept = []
    for r in rows:
        r["wide"] = 1.7 if 420 < r["s"] < 1640 or 2230 < r["s"] < 3180 else 1.0
    for r in sorted(rows, key=lambda r: -r["score"]):
        if all((r["x"] - q["x"]) ** 2 + (r["z"] - q["z"]) ** 2 + (r["y"] - q["y"]) ** 2 > (apart * max(r["wide"], q["wide"]) * (r["size"] + q["size"]) / 2) ** 2 for q in kept):
            near = [q["variant"] for q in kept if np.hypot(r["x"] - q["x"], r["z"] - q["z"]) < apart * 2.6]
            free = [v for v in r["may"] if v not in near] or r["may"]
            r["variant"] = v = free[int(g.hashed(np.array(int(r["x"])), np.array(int(r["z"])), seed=9) * len(free)) % len(free)]
            if tall:  # a low rib may be long, a high one would be a table
                r["size"] = min(r["size"], 19 / tall[v - 1])
            kept.append(r)
            if len(kept) == limit:
                break
    return kept


def clear(x, z, turn, wide, front, back):
    """How far the ground a piece takes up stays from any road."""
    a, b = np.meshgrid([-1, -.5, 0, .5, 1], [-front, -front / 2, 0, back / 2, back])
    a = a * wide
    return land.edge(x + a * np.cos(turn) + b * np.sin(turn), z - a * np.sin(turn) + b * np.cos(turn)).min()


def falls(x, y, z, turn, steep, wide, back, most):
    """Whether the land falls away behind a piece or past its ends, or is no longer built there: its hidden side would show."""
    a, b = np.meshgrid(np.array([-.95, -.5, 0, .5, .95]) * wide, np.array([.25, .6, 1]) * back)
    at = x + a * np.cos(turn) + b * np.sin(turn), z - a * np.sin(turn) + b * np.cos(turn)
    return (land.ground(*at) < y + b * np.tan(np.radians(steep)) - most).any() or land.edge(*at).max() > 226


def spots(shape, slope, base, sizes, off, variants, avoid=(), step=12.0):
    """shape: half as wide, how far it comes out downhill and goes in uphill, and how high it stands above its middle."""
    wide, front, back, tall = shape
    X, Z = lay(step)
    turn, steep, bent, y = lean(X, Z, wide * .7)
    ok = (steep > slope[0]) & (steep < slope[1]) & (bent < off * wide * .7) & (land.edge(X, Z) > 10)
    X, Z, turn, steep, bent, y = [a[ok] for a in (X, Z, turn, steep, bent, y)]
    big, where = seen(X, y + wide * .2, Z, turn)
    rows = []
    for k in np.flatnonzero((big > 0) & (where > 420)):
        rough = [float(g.hashed(np.array([int(X[k])]), np.array([int(Z[k])]), seed=n)[0]) for n in (4, 6)]
        size = np.interp(1 / big[k], [40, 260], sizes) * (.86 + .3 * rough[0])
        while size > sizes[0] * .8 and (clear(X[k], Z[k], turn[k], wide * size, front * size, back * size) < 9 or
                                        falls(X[k], y[k], Z[k], turn[k], np.clip(steep[k], base - 11, base + 11), wide * size, back * size, max(.2 * tall, 4.5) * size)):
            size *= .85
        if size < sizes[0] * .8 or any((X[k] - a) ** 2 + (Z[k] - b) ** 2 < r * r for a, b, r in avoid):
            continue
        # Its top has to run into the hill: on the brow of one it would stand there like a table.
        a = np.array([-.55, 0, .55]) * wide * size
        up = 1.15 * back * size
        if (land.ground(X[k] + a * np.cos(turn[k]) + up * np.sin(turn[k]), Z[k] - a * np.sin(turn[k]) + up * np.cos(turn[k])) < y[k] + .85 * tall * size).any():
            continue
        # And its foot must stand on something, not over the edge of a cut.
        down = 1.1 * front * size
        if (land.ground(X[k] + a * np.cos(turn[k]) - down * np.sin(turn[k]), Z[k] - a * np.sin(turn[k]) - down * np.cos(turn[k])) < y[k] - down * np.tan(np.radians(np.clip(steep[k], base - 11, base + 11))) - 5 * size).any():
            continue
        # Below the road it must not stand up into the view over the valley.
        if y[k] < land.point(where[k])[1] - 2 and y[k] + tall * size > land.point(where[k])[1] + 1 and land.edge(X[k], Z[k]) < 90:
            continue
        rows.append(dict(x=X[k], y=y[k], z=Z[k], s=where[k], turn=turn[k], tilt=np.clip(steep[k] - base, -11, 11), size=size, may=list(variants),
                         score=big[k] * (.6 + .8 * rough[1]) * (1.4 - bent[k] / (off * wide * .7))))
    return rows


def show(name, rows):
    print(f"-- {name}: {len(rows)}")
    line = "\t"
    for r in sorted(rows, key=lambda r: r["s"]):
        one = f"{{ {r['s']:.0f}, {r['x']:.0f}, {r['z']:.0f}, {np.degrees(r['turn']):.0f}, {r['tilt']:.0f}, {r['size']:.2f}, {r['variant']} }}, "
        if len(line) + len(one) > 150:
            print(line.rstrip())
            line = "\t"
        line += one
    print(line.rstrip())


# Where faces made for one place stand: along the road, side, and how far out.
FITTED = [(3292, 3600, 1, (20, 50, 80)), (3632, 4056, -1, (20, 50, 80)), (3576, 3880, -1, (110, 150, 190)), (3296, 3596, -1, (110, 145, 180)), (4316, 4496, 1, (30, 60, 90)),
          (4496, 5072, 1, (85, 115)), (7604, 7944, 1, (20, 50, 80)), (7600, 7960, -1, (130, 160, 190)), (7988, 8404, -1, (20, 50, 80)), (5776, 6100, 1, (90, 130, 170, 210)),
          (6050, 6214, 1, (60, 100, 140, 180, 220)), (6200, 6356, 1, (115, 150, 185, 220))]


def taken():
    out = []
    for a, b, side, far in FITTED:
        for s in np.arange(a, b + 1, 24.0):
            for d in far:
                p = land.point(s, side * (land.half(s) + d))
                out.append((p[0], p[2], 34))
    return out


def crags():
    return choose(spots((52, 26, 34, 48), (48, 72), 58, (.62, 1.5), .55, range(1, 7), taken()), 74, 90)


def outcrops(big):
    held = taken() + [(r["x"], r["z"], 40 * r["size"]) for r in big]
    return choose(spots((22, 13, 26, 13), (24, 45), 33, (.7, 1.9), .30, range(1, 6), held, 9.0), 46, 150, (15, 21, 12, 14, 18))


if __name__ == "__main__":
    a = crags()
    show("CRAGS", a)
    show("OUTCROPS", outcrops(a))
