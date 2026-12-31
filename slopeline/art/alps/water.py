"""Water of the alpine course: the fall across the gorge, cascades down the cliffs, the brook and the tarn on the alm.
Everything is fitted to the land it runs over. Colours are tones of one pale base: what is under the water, how deep it
is, and how much air is in it."""
import copy
import sys
import numpy as np
from scipy.ndimage import binary_fill_holes, gaussian_filter, gaussian_filter1d, label, map_coordinates, minimum_filter
from scipy.spatial import cKDTree
import geology as g
import make as mk
import rock
from rock import BRIGHT, ROCK

WATER = "F2F7F7"
GRASS = np.array([.60, .66, .40])
FOAM, MILKY, CLEAR, DEEP = np.array([1.0, 1.0, 1.0]), np.array([.60, .78, .77]), np.array([.50, .47, .34]), np.array([.17, .25, .22])


def fine(F, a, b, du=.22, dh=.3):
    """The same face between two places, measured more finely: threads of water are thinner than anything in the rock."""
    P = copy.copy(F)
    P.s, P.h, P.du, P.dh = np.arange(a, b, du), np.arange(F.h[0], F.h[-1], dh), du, dh
    P.S, P.H = np.meshgrid(P.s, P.h, indexing="ij")
    P.D = map_coordinates(F.D, [(P.S - F.s[0]) / F.du, (P.H - F.h[0]) / F.dh], order=1, mode="nearest")
    P.c, P.r = (np.stack([np.interp(P.s, F.s, v[:, k]) for k in range(3)], 1) for v in (F.c, F.r))
    P.half = np.interp(P.s, F.s, F.half)
    return P


def braid(F, line, wide, seed, count=5, thick=(.5, 1.5)):
    """How far each spot is from the nearest of a few strands that part and meet again, in strand widths: 1 is an edge."""
    H, out = F.H, np.full(F.D.shape, 9.0)
    meet = .35 + .65 * np.abs(g.noise(H / 21, 0 * H, seed + 40))  # they come together where a ledge gathers them
    for k in range(count):
        swing = (k / max(count - 1, 1) - .5) * 1.7 + .55 * g.noise(H / 17, 0 * H + k * 5.1, seed + 41)
        own = np.interp(g.noise(H / 34, 0 * H + k * 3.3, seed + 42), [-.5, .5], thick)
        d = np.abs(F.S + .4 * g.noise(H / 11, F.S / 3, seed + 43) - line(H) - swing * wide * meet) / np.maximum(own * np.where(k == count // 2, 1.5, 1), .1)
        out = np.minimum(out, np.where(g.noise(H / 26, 0 * H + k * 9.7, seed + 44) > -.28 - (k == count // 2), d, 9))
    return out


def spill(F, line, wide, top, foot, seed, split=1.0, lift=.4):
    """Water over a face, as a sheet of depths and where there is any: it keeps to the rock on ledges, falls free from
    their lips, and comes apart into strands on the way down. line(height): where along the face; wide(height): how far
    to each side. Returns the sheet, where it is, and how broken it is (0 smooth, 1 foam)."""
    D, dh = F.D, F.dh
    W, fall, struck = D - lift, np.zeros_like(D), np.zeros_like(D)
    drift = np.zeros(len(D))
    j1 = min(np.searchsorted(F.h, top), D.shape[1] - 1)
    for j in range(j1 - 1, -1, -1):
        free = W[:, j + 1] - drift
        lies = D[:, j] - lift <= free + .05  # the rock comes out to meet it
        W[:, j] = np.where(lies, D[:, j] - lift, free)
        fall[:, j] = np.where(lies, 0, fall[:, j + 1] + dh)
        struck[:, j] = np.where(lies & (fall[:, j + 1] > 3), 1, struck[:, j + 1] * np.exp(-dh / 6))
        drift = np.where(lies, .055 * dh, drift * np.exp(-dh / 24))
    H, S = F.H, F.S
    u = (S - line(H)) / wide(H)
    # Strands: long threads that bend a little, more of them open the further it has fallen.
    bend = S + 1.6 * g.noise(H / 19, S / 30, seed) + .5 * g.noise(H / 6, S / 12, seed + 1)
    thread = g.noise(bend / 4.2, H / 150, seed + 2) * .75 + g.noise(bend / 1.5, H / 70, seed + 3) * .25
    open_ = g.smooth(fall, 4, 60) * split
    # Out at the sides it hangs in separate threads that end at different heights.
    on = (np.abs(u) < 1) & (thread > -.95 + .62 * open_ + 1.25 * np.maximum(np.abs(u) - .5, 0) * g.smooth(fall, 0, 5)) & (H < top) & (H > foot)
    air = np.clip(g.smooth(fall, .3, 5) * .8 + struck * .9 + .5 * thread + .12, 0, 1)
    thick = 1.1 * g.smooth(thread, -.5, .6) * g.smooth(fall, 1, 14)
    return W - thick, on, air, thread


def depths(F, W, line, heights):
    """How far out from the road's edge the water is at some heights, for the server's tables."""
    return [round(float(map_coordinates(W, [[(line(np.array(float(h))) - F.s[0]) / F.du], [(h - F.h[0]) / F.dh]], order=1)[0]), 1) for h in heights]


def shine(F, v):
    """Falling water takes the light from everywhere: no fold of it has a dark side, or it would look like cloth."""
    n = np.array([0, 1.0, 0]) - F.r[len(F.r) // 2]
    return np.tile(n / np.linalg.norm(n), (len(v), 1))


def sheet_of(F, W, on, tone, u0, u1, count, origin, alpha=None, mat="SmoothPlastic", limit=60):
    q = F.cut(W, tone, u0, u1, count, keep=on, near=1e5, soft=3)
    v, f, n, c = rock.creased(q[0] - origin, q[1], q[2], limit)
    return rock.light(pack.piece(v, f, shine(F, v), c, WATER, mat, alpha=alpha))


def bands(F, W, rows, across=(-1, .2, 1)):
    """Narrow bands of water down a face, as one piece's points, triangles and tones. rows: for each band its heights from
    the top, where it lies along the face there, how far it reaches to each side, how far it stands out, and its tone.
    across: where its points lie from side to side; one in the middle makes it round."""
    V, T, C, base, n = [], [], [], 0, len(across)
    for h, s, own, out, tone in rows:
        x = np.stack([s + a * own for a in across], 1)
        d = map_coordinates(W, [(x - F.s[0]) / F.du, (h[:, None] + 0 * x - F.h[0]) / F.dh], order=1, mode="nearest")
        d = d - np.asarray(out).reshape(-1, 1) - np.minimum(.45 * own, .5)[:, None] * (np.abs(across) < 1)
        c, r = (np.stack([np.interp(x, F.s, v[:, q]) for q in range(3)], -1) for v in (F.c, F.r))
        q = c + r * (np.interp(x, F.s, F.half) + d)[..., None]
        q[..., 1] = c[..., 1] + h[:, None]
        i, j = np.meshgrid(np.arange(len(h) - 1), np.arange(n - 1), indexing="ij")
        o = (base + i * n + j).ravel()
        V.append(q.reshape(-1, 3)), C.append(np.repeat(tone, n))
        T += [np.stack([o, o + n, o + 1], 1), np.stack([o + 1, o + n, o + n + 1], 1)]
        base += n * len(h)
    v, f = np.concatenate(V), np.concatenate(T)
    face = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    return v, f if (face @ -F.r[len(F.r) // 2]).sum() > 0 else f[:, ::-1], np.concatenate(C)


def threads(F, W, line, wide, spans, count, seed, origin, step=3.0):
    """Slender strings of drops that hang beside a fall and before it, each pointed at both ends.
    spans: the heights (foot, lip) between which water falls free."""
    rng, rows = np.random.default_rng(seed), []
    tall = np.array([b - a for a, b in spans], float)
    for k in range(count):
        a, b = spans[rng.choice(len(spans), p=tall / tall.sum())]
        long = min(rng.uniform(12, 42), b - a)
        top = b + 1 - rng.uniform(0, b - a - long + .1) * rng.uniform(.3, 1)
        h = np.arange(top, top - long, -step)
        side = rng.choice([-1, 1]) * rng.uniform(.62, 1.22) if rng.random() < .75 else rng.uniform(-.7, .7)
        t = np.linspace(0, 1, len(h))
        rows.append((h, line(h) + side * wide(h) + .5 * g.noise(h / 14, 0 * h + k, seed), rng.uniform(.35, 1.1) * np.sin(np.pi * t ** .6) ** .7 + .03, rng.uniform(.2, .7), (1 - .1 * t) * rng.uniform(.88, 1)))
    v, f, c = bands(F, np.minimum.accumulate(W[:, ::-1], 1)[:, ::-1], rows)
    return pack.piece(v - origin, f, shine(F, v), FOAM * .96 * c[:, None], WATER, "SmoothPlastic", alpha=.15)


FALLS = ((94, 172), (12, 84), (-56, 1))  # the heights between which the fall across the gorge drops free


def gorge():
    """The fall on the mountain across the gorge: three steps, two of them sheer. Stands at 6130, on the right."""
    c0, side = 6130.0, 1

    def line(H):
        return c0 + 5 * g.noise(H / 60, 0 * H, 91) + 4 * g.smooth(H, 70, 90) - 5 * g.smooth(H, 0, 12)

    def wall(S, H, B):
        u = S - line(H)
        # Riders see it from far down the bridge, from where S is low. So the rock is turned that way, and on that side a
        # shoulder stands before every ledge: what is seen is the water that falls, not how it runs from one lip to the next.
        h = H - 23 * g.smooth(-u, 5, 16) * g.smooth(u, -62, -34) - 6 * g.smooth(u, 7, 22) + 4 * g.noise(S / 38, S * 0, 92) * g.smooth(np.abs(u), 8, 24)
        d = np.interp(h, [-92, -60, -57, 0, 11, 13, 83, 93, 95, 171, 180, 196], [34, 38, 42, 53, 88, 91, 103, 143, 147, 163, 204, 230])
        d = d - .7 * np.clip(u, -20, 24)
        d = d + 60 * g.smooth(np.abs(u) + 12 * g.noise(H / 26, S / 60, 93) + 9 * g.noise(H / 8, S / 30, 90), 30, 86) ** 1.2
        # The notch the water has cut: shallow at each lip, and hollowed out below it, so that it falls clear of the rock.
        clear = sum(g.smooth(H, foot - 1, foot + 7) - g.smooth(H, lip - 9, lip - 3) for foot, lip in FALLS)
        return d + (3 + 5 * clear) * np.exp(-((u + 2) / 13) ** 4)
    F = rock.Face(land, 5992, 6262, side, 252, wall, step=.75, low=-90, dip=.05, seed=52, close=26, far=rock.RIM, above=rock.ABOVE, jag=24, ragged=34, deep=240, **rock.TALL)
    F.paint(.55, warm=.1)
    near = np.exp(-((F.S - line(F.H)) / 15) ** 2)  # rock is black where the spray keeps it wet
    F.look *= 1 - .42 * near[..., None] * np.array([1, .97, .92])
    bare = rock.thawed(F, 1.4 * np.exp(-((F.S - line(F.H)) / 24) ** 2))  # and none is left near the water

    def wide(H):  # drawn together at each lip, and wider the further it has fallen
        h, w = zip(*sorted(p for foot, lip in FALLS for p in ((foot, 12.5), ((foot + lip) / 2, 9.5), (lip - 10, 6), (lip, 4.5))))
        return np.interp(H, h, w) * (1 + .22 * g.noise(H / 17, 0 * H, 96))
    P = copy.copy(F)  # one lip for the whole width of it, whatever blocks there are in it
    P.D = gaussian_filter(minimum_filter(F.D, (int(9 / F.du), 1)), (5 / F.du, .7 / F.dh))
    W, on, air, thread = spill(P, line, wide, 178, -86, 97, .3)
    on = binary_fill_holes(on)  # it frays at its sides, not in the middle
    for foot, lip in FALLS:
        print("\t{ %d, %.1f, %d, %d }," % (line(np.array(float(foot))), min(depths(F, W, line, (foot + 3, (foot + lip) / 2))), foot, lip))
    pale = np.array([.92, .96, .97])
    color = pale + (FOAM - pale) * air[..., None]
    color = color * (1 - .16 * g.smooth(-thread, -.1, .5))[..., None]
    mid = 6132
    origin = land.point(float(mid), side * (land.half(float(mid)) + 110), 20)
    levels = []
    for (n, k, w, clear), lying, how in zip(((5400, 500, 1500, .5), (1600, 220, 560, 1.5), (560, 100, 260, 4)), F.laid(bare=bare, slope=2.8), rock.LEVELS):
        out = rock.level(F, lying, None, 5992, 6262, n, k, origin, "Snow", how)
        # Rock of fewer faces stands out further here and there, and must not cut the water into pieces.
        out.append(sheet_of(F, W - clear, on, color, 6090, 6170, w, origin, alpha=.06))
        if w > 300:
            out.append(threads(F, W, line, wide, FALLS, 90 if k > 300 else 40, 98, origin, 4.5 if k > 300 else 8.0))
        levels.append(out)
    return F, W, on, [levels], [(mid, side)]


def pebble(size, seed, count=26):
    """One stone of a wall or a brook, about `size` half lengths, standing on y = 0."""
    field, reach = rock.block(seed, size, notch=0, cuts=8, wild=.5, tilt=10)
    v, f = rock.carve(field, np.full(3, -reach), np.full(3, reach), reach / 9)
    v, f = mk.fewer(v, f, count)
    return v + [0, size[1] * .72, 0], f


_shapes = {}


def stones(spots, seed, count=26):
    """Many stones as one piece: (place, half lengths, turn, shade). Shapes come from a dozen, each stretched its own way."""
    V, T, N, C, base = [], [], [], [], 0
    for k, (at, size, turn, shade) in enumerate(spots):
        key = (int(g.hashed(np.array([k]), seed=seed)[0] * 12), count)
        if key not in _shapes:
            _shapes[key] = pebble((1, .8, .9), 400 + key[0], count)
        v, f = _shapes[key]
        c, s = np.cos(turn), np.sin(turn)
        v = (v * size) @ np.array([[c, 0, -s], [0, 1, 0], [s, 0, c]]) + at
        v, f, n, _ = rock.creased(v, f, 1.0, 30)
        dark = .62 + .38 * g.smooth(v[:, 1] - at[1], 0, size[1])
        V.append(v), T.append(f + base), N.append(n), C.append(np.asarray(shade)[None] * dark[:, None])
        base += len(v)
    return np.concatenate(V), np.concatenate(T), np.concatenate(N), np.concatenate(C)


def channel(c, r, half, wide, seed, count):
    """The stone channel at the edge of the road that takes a cascade: it goes under the road from there.
    c, r: the road and the way out from it. Returns stones and the water between them."""
    rng = np.random.default_rng(seed)
    along = np.array([-r[2], 0, r[0]])
    spots = []

    def put(u, d, y, size):
        p = c + along * u + r * (half + d)
        spots.append((p + [0, y, 0], size, np.arctan2(-along[2], along[0]) + rng.uniform(-.12, .12), np.array([1, .985, .95]) * rng.uniform(.62, .92)))
    u = -wide
    while u < wide:
        w = rng.uniform(.7, 1.25)
        put(u + w, 3.5, -.5, (w, rng.uniform(.75, 1.0), .62))
        u += 1.9 * w
    for u in (-wide - .3, wide + .3):
        for d in (4.4, 5.8, 7.2):
            put(u, d, -.4, (.75, rng.uniform(.8, 1.15), .85))
    x, z = np.meshgrid(np.linspace(-wide, wide, 26), np.linspace(3.6, 8.4, 10), indexing="ij")
    y = .12 + .10 * g.noise(x / 1.1, z / 1.1, seed)
    v = c + along * x[..., None] + r * (half + z)[..., None] + np.array([0, 1.0, 0]) * y[..., None]
    v, f = rock.sheet(v)
    a = v[f[0]]
    if np.cross(a[1] - a[0], a[2] - a[0])[1] < 0:
        f = f[:, ::-1]
    air = g.smooth(z.ravel() / 8 + .35 * g.noise(x.ravel() / 1.5, z.ravel() / 1.5, seed + 1) - .5 * np.abs(x.ravel() / wide), .3, .75)
    return stones(spots, seed, count), (v, f, DEEP * 1.6 + (FOAM - DEEP * 1.6) * air[:, None])


def trickle(F, W, line, top, seed, origin, step, strands, thick):
    """A little water on a steep face: wet streaks that darken the rock, and among them a few pale strands that run dry
    and begin again below. strands: how many of these side by side. thick: half as wide as one is."""
    h = np.arange(top, -.4, -step)
    way = lambda n, wide: g.noise(h / wide, 0 * h + n * 5.3, seed + n)
    grown = g.smooth(top - h, -.5, 12)  # there is more of it the further down

    def side_by_side(count, apart, thick, dry, out, tone):
        rows = []
        for k in range(count):
            at = line(h) + .8 * way(3, 15) + (k - (count - 1) / 2) * apart * (.35 + 1.1 * np.abs(way(5, 19))) * (.4 + .6 * grown) + .4 * way(10 + k, 8) + .22 * way(60 + k, 3.2)
            run = way(20 + k, 14) + .5 * way(30 + k, 5) + (.12 if k == count // 2 else dry)
            own = thick * (1.1 + 1.1 * way(40 + k, 3.6)) * g.smooth(run, -.15, .25) * (.35 + .65 * grown)
            on = np.flatnonzero(own > .12 * thick)
            for one in np.split(on, np.flatnonzero(np.diff(on) > 1) + 1):
                if len(one) > 2:
                    one = np.r_[max(one[0] - 1, 0), one, min(one[-1] + 1, len(h) - 1)]
                    own[one[[0, -1]]] = .02
                    rows.append((h[one], at[one], own[one], out + .02 * k, 1 + tone * way(50 + k, 5)[one]))
        return bands(F, W, rows, (-1, 1))
    made = []
    for q, color, alpha in ((side_by_side(strands + 2, 1.1, .6, .04, 0, .25), (.17, .20, .205), .62), (side_by_side(strands, .5, thick, -.06, .3, .3), (.55, .625, .65), .35)):
        v, f, c = q
        made.append(rock.light(pack.piece(v - origin, f, shine(F, v), np.array(color) * c[:, None], WATER, "SmoothPlastic", alpha=alpha)))
    return made


def cascade(F, at, top, wide, seed, frozen=False):
    """A thin fall down a face beside the road, or the ice it has left. Levels like those in `rock`, and its origin."""
    side = F.side
    F = fine(F, at - wide * 2 - 7, at + wide * 2 + 7)

    def line(H):
        return at + 3.2 * g.noise(H / 24, 0 * H, seed)
    mid = int(round(at / 4)) * 4
    origin = land.point(float(mid), side * (land.half(float(mid)) + 14), 24)
    i = int(np.argmin(np.abs(F.s - at)))
    (vs, fs, ns, cs), (vw, fw, cw) = channel(F.c[i], F.r[i], F.half[i], wide + 2.2, seed, 24)
    if frozen:
        W, on, air, _ = spill(F, line, lambda H: 0 * H + wide * 2, top, .1, seed, split=.8)
        strands = braid(F, line, wide, seed)
        W, on, air = W - .22 * np.sqrt(np.clip(1 - strands ** 2, 0, 1)), on & (strands < 1), np.clip(air + .35 * (1 - strands), 0, 1)
        S, H = F.S, F.H
        # Columns that grew from different ledges, thick at the foot where the water runs out over the ice.
        u = braid(F, line, wide, seed + 60, 6, (1.3, 3.2)) / (1 + .9 * g.smooth(-H, -14, 0))
        pipe = 1 - np.abs(g.noise(S / 1.25 + .5 * g.noise(H / 9, S / 9, seed + 7), H / 45, seed + 8)) * 2.6
        body = np.sqrt(np.clip(1 - u * u, 0, 1))
        ice = W - body * (.5 + 1.7 * np.maximum(pipe, 0) + 2.6 * g.smooth(-H, -9, -1)) + .5 * (body == 0)
        ice = 3.2 + np.logaddexp(0, (ice - 3.2) / .5) * .5  # and never as far as the road
        ion = (u < 1 - .55 * np.maximum(-pipe, 0) * g.smooth(H, 4, 16)) & (H < top) & (H > -1)
        tone = .72 + .28 * g.smooth(pipe, -.3, .8) - .12 * g.smooth(g.noise(S / 5, H / 13, seed + 9), 0, .6)
        pale = np.array([.66, .74, .75])
        pieces = [(ice, ion, tone[..., None] * (1 + g.smooth(g.noise(S / 6, H / 20, seed + 10), 0, .5)[..., None] * np.array([-.10, -.01, .0])), "Ice", "D2DFE6"),
            (np.minimum(W, ice - .15), on & (np.abs(S - line(H)) < 1.5), pale + (FOAM * .9 - pale) * np.clip(air + .15, 0, 1)[..., None], "SmoothPlastic", WATER)]
    else:
        F.D = gaussian_filter(minimum_filter(F.D, (int(1.2 / F.du), 1)), (.8 / F.du, .4 / F.dh))  # it does not follow every crack
        W = spill(F, line, lambda H: 0 * H + wide, top, .1, seed)[0]
    print("\t{ %d, %d, %d, %s }," % (at, side, top, ", ".join(map(str, depths(F, W, line, (2, top / 2, top - 3))))))
    levels = []
    for n, step, strands, thick, before in ((1900, .8, 5, .11, 0), (600, 1.8, 4, .15, .5), (160, 6.5, 2, .24, 1.6)):
        out = []
        if frozen:
            for D, keep, tone, mat, color in pieces:
                v, f, c = F.cut(D, tone, F.s[0], F.s[-1], int(n * 1.4), keep=keep, near=60, soft=1)
                v, f, nn, c = rock.creased(v - origin, f, c, 40)
                out.append(rock.light(pack.piece(v, f, nn, np.clip(c, 0, 1), color, mat)))
        else:  # the coarser the rock, the further out it has to run, or it would be lost in it
            out += trickle(F, W - before, line, top, seed, origin, step, strands, thick)
        if n > 160:
            out.append(rock.light(pack.piece(vs - origin, fs, ns, cs * BRIGHT, ROCK, "Rock")))
            out.append(rock.light(pack.piece(vw - origin, fw, np.tile([0, 1.0, 0], (len(vw), 1)), np.clip(cw, 0, 1), WATER, "SmoothPlastic")))
        levels.append(out)
    return levels, (mid, side)


def cascades():
    """Where a cliff beside the road is wet: ice at the cornice, running water at the bends, always in a gully."""
    winter, summer, spots = [], [], []
    for one, at, top, wide, seed, frozen in ((rock.CORNICE[0], 3500, 46, 6.0, 201, True), (rock.CORNICE[1], 3864, 60, 5.0, 211, True), (rock.BENDS[1], 8092, 112, 4.2, 221, False), (rock.BENDS[1], 8236, 92, 4.8, 231, False)):
        levels, spot = cascade(rock.face_of(one, (at - 32, at + 32)), at, top, wide, seed, frozen)
        (winter if frozen else summer).append(levels)
        spots.append(spot)
    return winter, summer, None, winter + summer, spots


def sedge(spots, seed, blades):
    """Tufts of long grass, a blade a triangle, seen from both sides."""
    rng = np.random.default_rng(seed)
    V, C = [], []
    for at, tall in spots:
        dry = rng.random()
        hue = np.array([.66, .70, .42]) * (1 - dry) + np.array([.74, .69, .46]) * dry
        for k in range(blades):
            a, lean = rng.uniform(0, 6.28), rng.uniform(.12, .75)
            out, across = np.array([np.cos(a), 0, np.sin(a)]), np.array([-np.sin(a), 0, np.cos(a)])
            root, h = at + out * rng.uniform(0, .28) * tall, tall * rng.uniform(.65, 1.15)
            w = .062 * tall * (9 / blades)
            V += [root - across * w, root + across * w, root + out * lean * h + [0, h, 0]]
            C += [hue * .52, hue * .52, hue * rng.uniform(.80, 1.0)]
    v, c = np.array(V), np.array(C)
    f = np.arange(len(v)).reshape(-1, 3)
    n = np.tile([0, 1.0, 0], (len(v), 1))
    return np.concatenate([v, v]), np.concatenate([f, f[:, ::-1] + len(v)]), np.concatenate([n, n]), np.concatenate([c, c])


def even(P, step):
    """The same line in even steps."""
    far = np.r_[0, np.cumsum(np.linalg.norm(np.diff(P, axis=0), axis=1))]
    t = np.linspace(0, far[-1], max(int(far[-1] / step), 2) + 1)
    return np.stack([np.interp(t, far, P[:, k]) for k in range(P.shape[1])], 1)


def settle(places):
    """A brook's way past places { along the road, out from its edge }: between them it finds the lowest ground beside it.
    Negative is out to the left."""
    P = even(np.array([land.point(float(s), np.sign(d) * land.half(float(s)) + d)[[0, 2]] for s, d in places]), 2.0)
    for _ in range(60):
        a = np.gradient(P, axis=0)
        a /= np.linalg.norm(a, axis=1, keepdims=True)
        over = np.stack([-a[:, 1], a[:, 0]], 1)
        rise = (land.ground(*(P + 3 * over).T) - land.ground(*(P - 3 * over).T)) / 6
        P[1:-1] -= (np.clip(rise * 1.2, -.5, .5)[:, None] * over)[1:-1]
        P[1:-1] = np.stack([gaussian_filter1d(P[:, k], 2.5, mode="nearest") for k in range(2)], 1)[1:-1]
    return P


def told(name, P, side):
    """The same line for the server, which lays plain water along it: { along the road, side, out }."""
    road = land.MAIN
    row = []
    for p in even(P, 34.0):
        far = np.hypot(road[:, 2] - p[0], road[:, 4] - p[1])
        row.append("{ %d, %d, %d }" % ((road[far.argmin(), 1] - 1) * 4, side, round(far.min() - land.half(float((road[far.argmin(), 1] - 1) * 4)))))
    print("local %s = { %s }" % (name, ", ".join(row)))


def brook(P, wide, seed, origin, counts, thick=.5, pooled=False):
    """A brook along P (x, z): bed, water, foam, banks of gravel and turned-up stones. wide: half its width."""
    P = even(P, 1.0)
    P = np.stack([gaussian_filter1d(P[:, k], 5, mode="nearest") for k in range(2)], 1)
    along = np.gradient(P, axis=0)
    along = np.stack([gaussian_filter1d(along[:, k], 3, mode="nearest") for k in range(2)], 1)
    along /= np.linalg.norm(along, axis=1, keepdims=True)
    over = np.stack([-along[:, 1], along[:, 0]], 1)
    t = np.arange(len(P)) * 1.0
    # It winds a little more than the land asks for, and is wide where it is slow.
    P = P + over * (1.5 * wide * g.noise(t / 19, t * 0, seed) * np.clip(np.minimum(t, t[-1] - t) / 12, 0, 1))[:, None]
    bed = land.ground(P[:, 0], P[:, 1])
    level = np.maximum.accumulate((gaussian_filter1d(bed, 2.5, mode="nearest") + thick * (g.smooth(t, 2, 16) if pooled else 1))[::-1])[::-1]
    drop = np.clip(-np.gradient(gaussian_filter1d(level, 1.2, mode="nearest")), 0, 1.2)
    half = wide * (1.12 + .55 * g.noise(t / 14, t * 0, seed + 1) - .5 * g.smooth(drop, .1, .7))
    v = np.linspace(-1, 1, 41)
    reach = half[:, None] + 3.8
    d = np.sign(v) * (np.abs(v) ** 1.0) * reach
    X, Z = P[:, 0:1] + over[:, 0:1] * d, P[:, 1:2] + over[:, 1:2] * d
    T = t[:, None] + 0 * d
    G = land.ground(X, Z)
    out = np.abs(d) - half[:, None] - .5 * g.noise(T / 2.3, d / 6, seed + 2)
    # The bank stands a little above the water and goes down into the meadow behind.
    bar = g.smooth(g.noise(T / 11 + 9 * (d > 0), t[:, None] * 0 + 4 * (d > 0), seed + 13), -.05, .35)  # gravel lies in bars, not all along
    bank = np.maximum(G, level[:, None] - .15) + .26 * np.exp(-((out - .8) / .6) ** 2) * (1 + .9 * g.noise(T / 3, d, seed + 3)) * (1 - .6 * bar)
    Y = np.where(out < 0, level[:, None] - .30 + .22 * g.noise(T / 1.2, d / 1.0, seed + 4), bank)
    w = g.smooth(out + .7 * g.noise(T / 2.6, d / 5, seed + 14), .9 + .9 * bar, 2.0 + .9 * bar)
    Y = Y * (1 - w) + (G - .7) * w
    gravel = np.array([1.0, .97, .90]) * (.56 + .34 * g.noise(T / .9, d / .9, seed + 5) + .12 * g.noise(T / 5, d / 3, seed + 6))[..., None]
    wet = gravel * np.array([.58, .58, .50])
    grass = GRASS * (.86 + .35 * g.noise(T / 2, d / 2, seed + 7))[..., None]
    w1, w2 = g.smooth(out, -.1, .5)[..., None], g.smooth(out + .5 * g.noise(T / 4, d / 4, seed + 8), .1 + .9 * bar, .6 + 1.1 * bar)[..., None]
    ground_ = (wet * (1 - w1) + gravel * w1) * (1 - w2) + grass * w2
    # Water: glassy where it is slow, white below every step and behind the stones that stand in it.
    stones_, rng = [], np.random.default_rng(seed)
    wake = np.zeros_like(d)
    for _ in range(int(len(P) * .55)):
        k = int(rng.integers(3, len(P) - 3))
        inside = rng.random() < .42
        off = (rng.uniform(-.8, .8) * half[k]) if inside else np.sign(rng.uniform(-1, 1)) * (half[k] + rng.uniform(-.1, 1.5))
        size = rng.uniform(.28, .66) * (1.8 if rng.random() < .14 else 1) * (1 if inside else 1.25)
        x, z = P[k] + over[k] * off
        y = level[k] - size * (.9 if inside else .55)
        shade = np.array([1, .985, .95]) * rng.uniform(.8, 1.2)
        stones_.append((np.array([x, y, z]), np.array([size * rng.uniform(1, 1.5), size, size * rng.uniform(.9, 1.3)]), rng.uniform(0, 6.28), shade))
        if inside:
            below = T - t[k]
            wake += np.exp(-((d - off) / (size * 1.3 + .10 * np.maximum(below, 0))) ** 2) * g.smooth(below, -size * 1.6, 0) * np.exp(-np.maximum(below, 0) / (2.2 + 3 * size)) * (.35 + 1.6 * g.smooth(drop[k], .02, .3))
    tufts = []
    for _ in range(int(len(P) * .8)):
        k, e = int(rng.integers(2, len(P) - 2)), rng.choice((-1, 1))
        j = int(np.argmin(np.abs(v - e * (half[k] + rng.uniform(.5, 1.5) + 1.2 * bar[k, 0 if e < 0 else -1]) / reach[k, 0])))
        tufts.append((np.array([X[k, j], max(Y[k, j], G[k, j]) - .1, Z[k, j]]), rng.uniform(.7, 1.35)))
    fast = gaussian_filter1d(g.smooth(drop, .06, .42), 1.0)[:, None]
    streak = g.noise(d / .55 + .8 * g.noise(T / 5, d, seed + 9), T / 7, seed + 10)
    air = np.clip(1.15 * fast * (.62 + .7 * streak) + wake * (.75 + .5 * streak) + .30 * g.smooth(-out, .35, 0) * (fast + .15), 0, 1)
    ripple = .05 * g.noise(d / .9, T / 1.6, seed + 11) + .13 * air * g.noise(d / .6, T / .9, seed + 12)
    W = level[:, None] + ripple - .1 * g.smooth(-out, .5, -.2)
    depth = g.smooth(-out, 0, 1.6)[..., None] * (1 - .6 * fast[..., None])
    body = CLEAR * (1 - depth) + DEEP * 1.25 * depth
    tone = body + (FOAM - body) * (air[..., None] ** .8)
    pos = lambda y: np.stack([X, y, Z], -1)
    levels = []
    for nb, nw, ns in counts:
        row = []
        for y, tn, keep, count, color, mat in ((Y, ground_, None, nb, "F0EFEA", "Ground"), (W, tone, out < .25, nw, WATER, "SmoothPlastic")):
            vv, f = rock.sheet(pos(y), keep)
            ids, inv = np.unique(f.ravel(), return_inverse=True)
            c = tn.reshape(-1, 3)[ids]
            vv, f = vv[ids], inv.reshape(-1, 3)
            full = vv
            vv, f = mk.fewer(vv, f, count)
            c = c[cKDTree(full).query(vv)[1]]
            a = vv[f]
            if np.cross(a[:, 1] - a[:, 0], a[:, 2] - a[:, 0])[:, 1].sum() < 0:
                f = f[:, ::-1]
            vv, f, n, c = rock.creased(vv - origin, f, c, 75)
            row.append(rock.light(pack.piece(vv, f, n, np.clip(c, 0, 1), color, mat)))
        if ns:
            big = sorted(stones_, key=lambda q: -q[1][1])[:int(len(stones_) * min(ns / 14, 1))]
            sv, sf, sn, sc = stones(big, seed, ns)
            row.append(rock.light(pack.piece(sv - origin, sf, sn, sc * BRIGHT, ROCK, "Rock")))
            sv, sf, sn, sc = sedge(tufts if ns > 12 else tufts[::2], seed, 7 if ns > 12 else 4)
            row.append(rock.light(pack.piece(sv - origin, sf, sn, sc, WATER, "Grass")))
        levels.append(row)
    return levels


def pond(x, z, level, seed, origin, counts, reach=60, stony=.5):
    """Still water in a hollow of the land, up to `level`: its floor shows at the rim and darkens to the middle."""
    a = np.arange(-reach, reach + .1, 1.0)
    X, Z = np.meshgrid(x + a, z + a, indexing="ij")
    G = gaussian_filter(land.ground(X, Z), 1.0) + .25 * g.noise(X / 3, Z / 3, seed)
    lake, n = label(G < level)
    mine = lake == lake[len(a) // 2, len(a) // 2]
    from scipy.ndimage import binary_dilation, distance_transform_edt
    deep = distance_transform_edt(mine) - distance_transform_edt(~mine)
    low = np.maximum(level - G, 0)
    d1 = g.smooth(low + .5 * g.noise(X / 7, Z / 7, seed + 1), .2, 2.6)[..., None]
    tone = CLEAR * (1 - d1) + DEEP * d1
    # Wind on part of it, and light bottom shining through where it is shallow.
    tone = tone * (1 + .22 * g.smooth(g.noise(X / 19 + 3, Z / 9, seed + 2), .05, .4) + .10 * g.noise(X / 2.2, Z / 5, seed + 3))[..., None]
    W = level + 0 * X
    away = -deep + 1.4 * g.noise(X / 5, Z / 5, seed + 4)
    shore = G + .28 - 1.3 * g.smooth(away, 1.2, 4.2)
    grit = np.array([1.0, .97, .90]) * (.56 + .30 * g.noise(X / 1.3, Z / 1.3, seed + 5))[..., None]
    grit = grit * (1 - .42 * g.smooth(deep, -1.2, .2))[..., None]
    turf = g.smooth(away, .4, 1.6)[..., None]
    grit = grit * (1 - turf) + GRASS * (.86 + .35 * g.noise(X / 2, Z / 2, seed + 6))[..., None] * turf
    rng, spots, tufts = np.random.default_rng(seed), [], []
    rim = np.argwhere(np.abs(deep) < 1.6)
    for _ in range(int(len(rim) * .16 * stony)):
        i, j = rim[rng.integers(len(rim))]
        size = rng.uniform(.35, .85) * (1.9 if rng.random() < .1 else 1)
        spots.append((np.array([X[i, j], max(G[i, j], level - .5) - size * .5, Z[i, j]]), np.array([size * rng.uniform(1, 1.6), size, size * rng.uniform(.9, 1.3)]), rng.uniform(0, 6.28), np.array([1, .985, .95]) * rng.uniform(.8, 1.2)))
    wall = np.argwhere((deep > -1.6) & (deep < .8) & (g.noise(X / 9, Z / 9, seed + 7) > -.05))  # sedge grows on parts of the shore
    for _ in range(int(len(rim) * .3)):
        i, j = wall[rng.integers(len(wall))]
        tufts.append((np.array([X[i, j] + rng.uniform(-.5, .5), G[i, j], Z[i, j] + rng.uniform(-.5, .5)]), rng.uniform(.9, 1.8)))
    levels = []
    for nw, ng, ns in counts:
        row = []
        for y, tn, keep, count, color, mat in ((shore, grit, (deep > -6) & (deep < 4), ng, "F0EFEA", "Ground"), (W, tone, binary_dilation(mine, np.ones((3, 3))), nw, WATER, "Glass")):
            vv, f = rock.sheet(np.stack([X, y, Z], -1), keep)
            ids, inv = np.unique(f.ravel(), return_inverse=True)
            c, vv, f = tn.reshape(-1, 3)[ids], vv[ids], inv.reshape(-1, 3)
            full = vv
            # A flat sheet would lose its colours when thinned: they count as height while it is done.
            bump = vv + np.array([0, 1.0, 0]) * (c.sum(1, keepdims=True) * 3.0)
            bv, f = mk.fewer(bump, f, count)
            k = cKDTree(bump).query(bv)[1]
            c, vv = c[k], full[k]
            q = vv[f]
            if np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0])[:, 1].sum() < 0:
                f = f[:, ::-1]
            vv, f, n, c = rock.creased(vv - origin, f, c, 75)
            row.append(rock.light(pack.piece(vv, f, n, np.clip(c, 0, 1), color, mat)))
        if ns:
            sv, sf, sn, sc = stones(sorted(spots, key=lambda q: -q[1][1])[:int(len(spots) * min(ns / 14, 1))], seed, ns)
            row.append(rock.light(pack.piece(sv - origin, sf, sn, sc * BRIGHT, ROCK, "Rock")))
            sv, sf, sn, sc = sedge(tufts if ns > 12 else tufts[::2], seed, 7 if ns > 12 else 4)
            row.append(rock.light(pack.piece(sv - origin, sf, sn, sc, WATER, "Grass")))
        levels.append(row)
    return levels


def stand(s, side, out=14, up=0):
    """Where a model stands that is placed from the road."""
    return land.point(float(s), side * (land.half(float(s)) + out), up)


# The brook of the alm, from the tarn to where it goes under the road, and on from there.
UPPER = ((6848, -114), (6872, -104), (6896, -92), (6920, -88), (6944, -84), (6968, -72), (6990, -58), (7006, -40), (7022, -26), (7040, -18), (7060, -16), (7080, -16), (7096, -12), (7102, -3.5))
LOWER = ((7103, 4), (7106, 9), (7114, 17), (7132, 21), (7156, 24), (7176, 28), (7192, 36), (7204, 58), (7220, 72), (7236, 86), (7248, 104), (7252, 118), (7256, 130))


def alm():
    """The tarn in the hollow of the alm, the brook out of it that comes down to the road and runs beside it, and
    where it goes on below the road."""
    tarn, mid, below = stand(6844, -1, 108), stand(6990, -1, 40), stand(7180, 1, 40)
    at = stand(6848, -1, 114)
    first, second = settle(UPPER), settle(LOWER)
    beds = gaussian_filter1d(land.ground(first[:, 0], first[:, 1]), 2.5)
    level = beds[:30].max() + .12  # as high as its lip
    print("tarn", level - land.point(6844.0)[1])
    told("BROOK", first, -1)
    told("BELOW", second, 1)
    first = first[max(int(np.argmin(beds < level - .15)) - 1, 0):]  # from where it leaves the tarn
    return None, None, None, [pond(at[0], at[2], level, 311, tarn, ((900, 1300, 18), (400, 400, 10), (160, 100, 0))),
        brook(first, 2.2, 321, mid, ((2600, 2400, 14), (700, 650, 10), (170, 220, 0)), pooled=True),
        brook(second, 2.2, 331, below, ((1900, 1800, 14), (520, 480, 10), (130, 170, 0)))], [tarn, mid, below]


def gorge_pool():
    """Where the fall across the gorge comes down."""
    at = land.point(6130.0, land.half(6130.0) + 34)
    level = land.point(6130.0)[1] - 84
    where = stand(6130, 1, 34, -84)
    return None, None, None, [pond(at[0], at[2], level, 341, where, ((700, 600, 0), (300, 260, 0), (120, 80, 0)), reach=130)], [where]


def pack_gorge():
    pack.pack("GorgeFall", gorge()[3], (380, 800, 2200))


def pack_cascades():
    winter, summer, _, _, spots = cascades()
    pack.pack("IceFall", winter, (170, 430, 1200))
    pack.pack("Cascade", summer, (170, 430, 1200))
    print(spots)


def pack_pools():
    tarn, upper, lower = alm()[3]
    pack.pack("Tarn", [tarn], (170, 420, 1000))
    pack.pack("Brook", [upper], (130, 340, 900))
    pack.pack("BrookBelow", [lower], (130, 340, 900))
    pack.pack("GorgePool", gorge_pool()[3], (260, 600, 1200))


if __name__ == "__main__":
    import land, pack
    rock.land, rock.pack = land, pack
    for name in sys.argv[1:]:
        globals()[name]()
