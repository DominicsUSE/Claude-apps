"""The trees: grown bough by bough, then thinned for each level of detail.

A conifer is a trunk and a list of boughs with painted twigs hanging from them. Each lighter
level keeps fewer boughs of the same tree round a picture of its whole crown on crossed cards, and
the last is that picture alone, cut to the tree's own outline. One map holds the twigs and the
pictures (src/client/PaintLeaves.luau), so a tree keeps its green, its gaps and its lean at every
distance.
"""
import sys
import numpy as np
from pack import pack, piece

UP = np.array([0.0, 1.0, 0.0])
ROW = .3  # how the maps are laid out, see src/client/PaintLeaves.luau
SPRAY = .3  # four of them, two by two
TWIG = (.6, .2, .006, .59)  # two hanging twigs side by side: left edge, width, top, foot
CROWNS = (.62, .966)
BARK_UV, SNOW_UV = (.25, .99), (.75, .99)


def unit(v):
    v = np.asarray(v, float)
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


def hexed(c):
    return np.array([int(c[k:k + 2], 16) for k in (0, 2, 4)]) / 255


def ratio(c, base):
    """The tone that turns the colour `base` into `c`."""
    return hexed(c) / np.maximum(hexed(base), 1e-3)


class Build:
    """Points and triangles of one piece as they are added."""

    def __init__(self):
        self.v, self.f, self.n, self.t, self.uv, self.count = [], [], [], [], [], 0

    def join(self, other, uv):
        """Takes over all of another piece, painted with the one spot `uv` of this one's map."""
        for v, f, n, t in zip(other.v, other.f, other.n, other.t):
            self.v.append(v)
            self.f.append(f + self.count)
            self.n.append(n)
            self.t.append(t)
            self.uv.append(np.repeat([uv], len(v), 0))
        self.count += other.count

    def add(self, v, f, n, tone, uv=None):
        v = np.asarray(v, float).reshape(-1, 3)
        self.v.append(v)
        self.f.append(np.asarray(f, int).reshape(-1, 3) + self.count)
        self.n.append(np.broadcast_to(np.asarray(n, float), v.shape))
        t = np.asarray(tone, float)
        self.t.append(np.broadcast_to(t[:, None] if t.ndim == 1 and len(t) == len(v) and len(v) != 3 else t, v.shape))
        if uv is not None:
            self.uv.append(np.asarray(uv, float))
        self.count += len(v)

    def done(self, **look):
        return piece(np.concatenate(self.v), np.concatenate(self.f), unit(np.concatenate(self.n)), np.concatenate(self.t), uv=np.concatenate(self.uv) if self.uv else None, **look)


def grid(rows, cols, flip=False):
    """Triangles of a sheet of rows x cols points."""
    f = []
    for i in range(rows - 1):
        for j in range(cols - 1):
            a, b, c, d = i * cols + j, i * cols + j + 1, (i + 1) * cols + j + 1, (i + 1) * cols + j
            f += [(a, c, b), (a, d, c)] if flip else [(a, b, c), (a, c, d)]
    return f


def tube(b, path, radii, sides, tone, lobes=0.0, seed=0, cap=False):
    """A round stem along `path`. tone: per ring an rgb, or a function of (ring, angle)."""
    path, radii = np.asarray(path, float), np.asarray(radii, float)
    way = unit(np.gradient(path, axis=0))
    side = unit(np.cross(way, np.where(np.abs(way[:, 1:2]) > .9, [[0.0, 0, 1]], [[0.0, 1, 0]])))
    other = np.cross(way, side)
    a = np.linspace(0, 2 * np.pi, sides + 1)
    v, n, t = [], [], []
    for k in range(len(path)):
        flare = 1 + lobes * max(0, 1 - k / 3) * np.maximum(np.cos(a * 2.5 + seed), 0) * (.6 + .4 * np.cos(a + seed))
        d = np.cos(a)[:, None] * side[k] + np.sin(a)[:, None] * other[k]
        v.append(path[k] + d * (radii[k] * flare)[:, None])
        n.append(d)
        t.append([tone(k, x) for x in a] if callable(tone) else np.repeat([tone[k]], sides + 1, 0))
    b.add(np.concatenate(v), grid(len(path), sides + 1, flip=True), np.concatenate(n), np.concatenate(t))


class Bough:
    def __init__(self, root, azimuth, long, low, high, wide, light=1.0, bend=0.0):
        """low, high: how steeply it leaves the trunk and how steeply it ends, in radians up.
        wide: how far its twigs hang."""
        self.root, self.azimuth, self.long, self.low, self.high, self.wide, self.light, self.bend = np.asarray(root, float), azimuth, long, low, high, wide, light, bend

    def line(self, steps):
        p, out, ways = self.root.copy(), [self.root.copy()], []
        fine = 12
        for k in range(steps * fine):
            u = (k + .5) / (steps * fine)
            e, a = self.low + (self.high - self.low) * u ** 1.6, self.azimuth + self.bend * u
            d = np.array([np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)])
            p = p + d * self.long / (steps * fine)
            if (k + 1) % fine == 0:
                out.append(p.copy())
            if k % fine == 0:
                ways.append(d)
        ways.append(d)
        return np.array(out), np.array(ways)


def fringe(b, bough, steps, rng, hang=(1.15, 0.55), row=None):
    """The bough's twigs: two painted sheets falling from its spine like a roof, steep near the trunk.
    row: which of the map's two rows both wear; in the snowy maps the second is thick with snow."""
    p, way = bough.line(steps)
    side = unit(np.cross(way, UP))
    over = np.cross(side, way)
    u = np.linspace(0, 1, steps + 1)
    fall = hang[0] + (hang[1] - hang[0]) * u
    out = unit(np.array([np.sin(bough.azimuth), 0.25, np.cos(bough.azimuth)]))
    first = rng.integers(2)
    for s in (-1, 1):
        wide = bough.wide * rng.uniform(.85, 1.12)
        edge = side * s * np.cos(fall)[:, None] - over * np.sin(fall)[:, None]
        v = np.stack([p, p + edge * wide], 1).reshape(-1, 3)
        face = side * s * np.sin(fall)[:, None] + over * np.cos(fall)[:, None]
        n = unit(face * .8 + out * .45 + UP * .25)
        shade = bough.light * (.7 + .35 * np.minimum(u * 1.6, 1))
        tone = np.stack([shade, shade * .84], 1).reshape(-1, 1)
        r = row if row is not None else (first + (s > 0)) % 2
        uv = np.stack([np.repeat(u, 2), np.tile([r * ROW + .008, r * ROW + .285], steps + 1)], 1)
        b.add(v, grid(steps + 1, 2, flip=s < 0), np.repeat(n, 2, 0), np.repeat(tone, 3, 1), uv)


def spruce(seed, tall, crown, wide, girth, whorl=1.65, each=5, lean=0.0, light_side=0.0, gaps=0.12, top=1.0, droop=.0, dead=24, cells=(0, 1), foot=.62, tip=1.1):
    """crown: height at which green boughs begin. wide: reach of the longest bough, foot: the share of it that the lowest keep. tip: the least reach of any at the very top.
    light_side: 0 even, 1 almost bare away from the front. top: share of the height that is left."""
    rng = np.random.default_rng(seed)
    sway = rng.normal(0, .011, 2) * tall

    def stem(y):
        u = np.clip(y / tall, 0, 1)
        return np.stack([lean * y + sway[0] * (np.sin(u * 3.1) - u * 3.1 * (1 - u)), y, sway[1] * (np.sin(u * 5) - u * 5 * (1 - u))], -1)

    boughs, sticks = [], []
    y, turn = crown, rng.uniform(0, 6)
    end = tall * top
    while y < end - .4:
        u = (y - crown) / (tall - crown)
        n = each if u < .9 else 4
        turn += rng.uniform(.5, .9)
        for k in range(n):
            a = turn + k * 2 * np.pi / n + rng.normal(0, .16)
            if rng.random() < gaps * (1.5 if u < .3 else .7):
                continue
            # Widest a third of the way up its crown, drawn in where the lowest boughs starve
            long = wide * min((1 - u) ** .82 * 1.12, foot + u * 2.2) * rng.uniform(.72, 1.12)
            side = np.cos(a - np.pi)
            long *= 1 - light_side * .62 * (.5 - .5 * side) * (1 - u) ** .5
            low = -.12 - .42 * (1 - u) + .95 * max(u - .55, 0) - droop + rng.normal(0, .06)
            high = low + .55 + .25 * (1 - u) - droop * .5
            at = stem(y + rng.uniform(-.35, .35) * whorl)
            boughs.append(Bough(at, a, max(long, 1.1 + (tip - 1.1) * max(u - .8, 0) * 5), low, high, max(long * .46, .95 * (1 + (tip / 1.1 - 1) * max(u - .8, 0) * 5)) * (1.12 - .15 * u), light=rng.uniform(.82, 1.05) * (.78 + .22 * u), bend=rng.normal(0, .14)))
        y += whorl * (1 - .45 * u) * rng.uniform(.85, 1.15)
    for _ in range(dead):
        h = rng.uniform(.1, 1.05) * crown
        sticks.append((stem(h), rng.uniform(0, 6.28), rng.uniform(.25, .5) * wide * (.5 + .5 * h / crown), rng.uniform(-.45, .1)))
    return dict(rng=rng, seed=seed, cells=cells, reach=max(q.long for q in boughs), stem=stem, tall=tall, end=end, crown=crown, girth=girth, boughs=boughs, sticks=sticks)


BARK = "8A7B6E"


def trunk(t, sides, rings, snow, flare=.55, **sway):
    b, girth, tall, stem = Build(), t["girth"], t["tall"], t["stem"]
    small = min(tall / 25, 1)
    up = np.linspace(10 * small, t["end"], rings)
    y = np.r_[-6, np.array([.2, 1.5, 4]) * small, up]
    r = girth * np.r_[1.7, 1.28, 1.1, 1.0, (1 - up / tall) ** .8 * .95 + .02]
    windward = 2.2
    old, moss, white = ratio("75675B", BARK), ratio("59603F", BARK), ratio("EEF2F6", BARK)

    def tone(k, a):
        c = old * (.95 + .16 * np.sin(a * 5 + y[k] * 1.3) * np.sin(y[k] * 2.1 + a))
        c = c * (1 - .55 * np.clip((y[k] - t["crown"]) / 12, 0, 1))
        c = c * (.72 + .28 * np.clip(y[k] / 5, 0, 1))
        if snow:
            c = c + (white - c) * np.clip(np.cos(a - windward) * 1.8 - .9 + .5 * np.sin(y[k] * 1.7), 0, 1) * .8
        else:
            c = c + (moss - c) * np.clip(1 - y[k] / 7, 0, 1) * .55 * (.5 + .5 * np.cos(a - windward))
        return c
    tube(b, stem(y), r, sides, tone, lobes=flare, seed=girth * 9)
    grey = ratio("6E665E", BARK)
    for at, a, long, e in t["sticks"]:
        d = np.array([np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)])
        s = unit(np.cross(d, UP))
        o = np.cross(s, d)
        w = .13
        v = [at + s * w, at - s * w * .5 + o * w, at - s * w * .5 - o * w, at + d * long + UP * long * .06 * np.sin(long * 7)]
        b.add(v, [(0, 3, 1), (1, 3, 2), (2, 3, 0)], unit(np.array([s, o, -o, d])), grey)
    return b.done(color=BARK, mat="Wood", **sway)


def thinned(boughs, share, grow=1.3, top=4):
    """Fewer boughs that cover the same crown: out of every ten neighbours in height the longest
    stay, and with them the last few at the very top."""
    order = sorted(boughs, key=lambda q: q.root[1])
    cut, keep = len(order) - top, []
    for k in range(0, cut, 10):
        ten = order[k:min(k + 10, cut)]
        keep += sorted(ten, key=lambda q: -q.long)[:max(round(len(ten) * share), 1)]
    return [Bough(q.root, q.azimuth, q.long * 1.02, q.low, q.high, q.wide * grow, q.light, q.bend) for q in keep] + order[cut:]


PAINTED = {"pine": "655D55", "leaves": "B5A898"}  # the colour of the bark in a map


def stick(b, t, sides, rings, tone, put, upto=1.0):
    """A plain trunk for the far levels, in the same piece as the crown."""
    up = np.linspace(t["end"] * upto, 1.5, rings)[::-1]
    y, r = np.r_[-7, up], t["girth"] * np.r_[1.3, (1 - up / t["tall"]) ** .8 + .02]
    q = Build()
    tube(q, t["stem"](y), r, sides, np.repeat([np.repeat(tone, 3)], rings + 1, 0))
    b.add(put(q.v[0]), q.f[0], put(q.n[0], True), q.t[0], np.repeat([BARK_UV], len(q.v[0]), 0))


def placing(at=(0, 0, 0), scale=1.0, turn=0.0):
    c, s = np.cos(turn), np.sin(turn)

    def put(v, normal=False):
        v = np.asarray(v, float)
        v = np.stack([v[..., 0] * c + v[..., 2] * s, v[..., 1], -v[..., 0] * s + v[..., 2] * c], -1)
        return v if normal else v * scale + at
    return put


def cards(b, t, put, planes=3, tone=1.0, shrink=1.0):
    """The whole crown on upright cards that cross in the trunk, painted with a crown seen from the
    side. Each has a front and a back a little apart, so both can take the light as a rounded body.
    t["body"]: points at the ends of the crown and how far leaves reach past them."""
    tips, past = t["body"]
    foot, high, stem, cells = t["base"], t["end"] + .6, t["stem"], t["cells"]
    foot, high = foot + (high - foot) * (1 - shrink) * .3, high - (high - foot) * (1 - shrink) * .12
    for k in range(planes):
        a = k * np.pi / planes + .3 + t["seed"]
        d = np.array([np.sin(a), 0, np.cos(a)])
        face = np.array([d[2], 0, -d[0]])
        reach = [(np.quantile((tips - stem(tips[:, 1]))[:, [0, 2]] @ d[[0, 2]] * s, .985) * 1.04 + past) * shrink for s in (-1, 1)]
        low, up = stem(foot), stem(high)
        u = cells[k % len(cells)] * .25
        left, right = (u + .003, u + .247) if (k // len(cells)) % 2 == 0 else (u + .247, u + .003)
        for s in (-1, 1):
            off = face * s * .12
            v = [low - d * reach[0] + off, low + d * reach[1] + off, up + d * reach[1] + off, up - d * reach[0] + off]
            n = [unit(face * s * .5 + d * e * .7 + UP * h) for e, h in ((-1, .1), (1, .1), (1, .6), (-1, .6))]
            uv = [(left, CROWNS[1]), (right, CROWNS[1]), (right, CROWNS[0]), (left, CROWNS[0])]
            b.add(put(v), [(0, 1, 2), (0, 2, 3)] if s > 0 else [(0, 2, 1), (0, 3, 2)], put(n, True), np.array([[.8] * 3, [.8] * 3, [1.0] * 3, [1.0] * 3]) * tone, uv)


def conifer(t, skin, snowy=None, load=0.0, core=.62, flex=.012, rate=.7, open=False):
    """All four levels. core: how dark it is inside the crown. open: one sees through it, as through a bare tree. load: the share of its boughs that are laden with snow. snowy: the map worn where it snows."""
    rng = t["rng"]
    sway = dict(flex=flex, rate=rate)
    tips = np.array([q.line(1)[0][-1] for q in t["boughs"]])
    hang = t.get("hang", (1.15, .55))
    t["body"] = tips, 0
    t["base"] = max(tips[:, 1].min() - (max(q.wide for q in t["boughs"]) * .7 if hang[0] > 0 else 0), .3)
    leaf = dict(color="FFFFFF", mat="Grass", skin=snowy if snowy and load else skin, snowy=snowy)
    levels, put = [], placing()
    upto = min(t["crown"] / t["tall"] + .12, .9)  # further up a plain trunk would show through the crown
    for near in (True, False):
        b = Build()
        for q in t["boughs"] if near else thinned(t["boughs"], .85 if open else .75, 1.1 if open else 1.2):
            k = (3 if near else 2) if q.long > t["reach"] * .5 else (2 if near else 1)
            laden = 1 if rng.random() < load else None
            fringe(b, q, k, rng, hang=hang, row=laden)
            if hang[0] < 0 and near:  # brushes that stand up need a second, flatter pair to fill the bough
                fringe(b, Bough(q.root, q.azimuth, q.long * .96, q.low, q.high, q.wide * 1.1, q.light * .86, q.bend), max(k - 1, 1), rng, hang=(-.15, -.35))
        if near:
            levels.append([trunk(t, 9, 8, load > 0, **sway), b.done(**leaf, **sway)])
            continue
        if not open:
            cards(b, t, put, tone=core, shrink=.68)
        stick(b, t, 5, 3, 1.05, put, .97 if open else upto)
        levels.append([b.done(**leaf, **sway)])
    b = Build()
    planes = 2 if open else 3
    cards(b, t, put, planes, .6 + core * .32, .8 if open else .94)
    for q in thinned(t["boughs"], .3, 1.3):
        fringe(b, q, 1, rng, hang=hang)
    stick(b, t, 4, 2, 1.05, put, upto)
    levels.append([b.done(**leaf, **sway)])
    b = Build()
    cards(b, t, put, planes, .88)
    for q in thinned(t["boughs"], .06, 1.4, top=0)[::2]:  # a few that stand out, so its outline stays rough
        fringe(b, Bough(q.root, q.azimuth, q.long * 1.1, q.low, q.high, q.wide, q.light, q.bend), 1, rng, hang=hang)
    stick(b, t, 3, 1, .9, put, upto)
    levels.append([b.done(**leaf)])
    return levels


def fir(seed, tall, crown, wide, girth, blunt=.2, **more):
    """Silver fir: level storeys with air between them. blunt: how wide its rounded top is, an old one's more than a young one's."""
    t = spruce(seed, tall, crown, wide, girth, whorl=2.6, each=7, gaps=.1, **more)
    rng = np.random.default_rng(seed + 50)
    for q in t["boughs"]:
        u = (q.root[1] - crown) / (tall - crown)
        q.low, q.high = .04 + .9 * max(u - .75, 0) + rng.normal(0, .05), .1 + .25 * u
        q.long = max(q.long * (1.06 - .12 * u), wide * blunt * np.sqrt(np.clip((1 - u) / .16, 0, 1)) * rng.uniform(.8, 1.15))
        q.wide = max(q.long * .5, 1.6)
        q.root[1] = min(q.root[1], tall - 1.2)
    t["hang"], t["cells"] = (.85, .45), (3,)
    return t


def larch(seed, tall, crown, wide, girth, bare=False, **more):
    """European larch: slender boughs, level and then turned up, twigs hanging loose from them, and
    the light coming through. bare: as it stands in winter, thinner still."""
    t = spruce(seed, tall, crown, wide, girth, whorl=1.95 if bare else 1.75, each=5, gaps=.34 if bare else .2, dead=18, **more)
    rng = np.random.default_rng(seed + 90)
    for q in t["boughs"]:
        u = (q.root[1] - crown) / (tall - crown)
        q.low, q.high = -.16 - .2 * (1 - u) + rng.normal(0, .12), .42 + .4 * u
        q.long *= rng.uniform(.66, 1.2)
        q.wide = max(q.long * (.3 if bare else .4), 1.2)
        q.bend *= 2.5
    t["hang"] = (1.3, .95)
    return t


def cembra(seed, tall, crown, wide, girth, blunt=.3, lobes=.14, **more):
    """Stone pine: a dense egg of a crown, down to the ground while it can, its boughs swinging up
    at their ends and thick with brushes. blunt: how wide it still is at the top."""
    t = spruce(seed, tall, crown, wide, girth, whorl=1.95, each=6, gaps=.1, dead=8, **more)
    rng = np.random.default_rng(seed + 130)
    phase = rng.uniform(0, 6.28, 2)
    for q in t["boughs"]:
        u = np.clip((q.root[1] - crown) / (tall - crown), 0, 1)
        shape = min(.6 + 1.5 * u, 1) * (blunt + (1 - blunt) * (1 - u ** 2.3))
        q.long = max(wide * shape * (1 + lobes * (np.sin(q.azimuth * 2 + u * 7 + phase[0]) + np.sin(u * 15 + q.azimuth + phase[1]))) * rng.uniform(.8, 1.08), 1.2)
        q.low = -.3 + .75 * u + rng.normal(0, .08)
        q.high = q.low + 1.0 - .3 * u
        q.wide = np.clip(q.long * .36, 1.5, 2.7) * rng.uniform(.9, 1.1)
        q.light = rng.uniform(.84, 1.06) * (.82 + .18 * u)
    t["reach"] = max(q.long for q in t["boughs"])
    t["hang"] = (-.8, -1.05)
    return t


def spray(b, at, way, r, rng, tone, heart, bend=.35):
    """One bent card of leaves facing `way`, wearing one of the four painted sprays any way round."""
    way = unit(way)
    side = unit(np.cross(way, unit(rng.normal(size=3))))
    other = np.cross(side, way)
    x, y = np.repeat([-1.0, 1], 3), np.tile([-1.0, 0, 1], 2)
    v = at + side * x[:, None] * r + other * y[:, None] * r + way * ((np.abs(y) * -bend + bend * .4) * r)[:, None]
    n = unit(unit(v - heart) * .75 + way * .6 + UP * .2)
    k = rng.integers(4)
    u, w = (x, y) if rng.random() < .5 else (y, x)
    uv = np.stack([(k % 2 + .5 + u * .497) * SPRAY, (k // 2 + .5 + w * .497) * SPRAY], 1)
    b.add(v, grid(2, 3), n, tone if np.ndim(tone) > 1 else np.repeat([tone], 6, 0), uv)


def hanging(b, line, wide, across, tone, heart, rng):
    """A birch twig along `line`, on a ribbon that is `wide` across."""
    line = np.asarray(line, float)
    way = unit(np.gradient(line, axis=0))
    side = unit(across - way * (way @ across)[:, None])
    k, u = rng.integers(2), np.linspace(0, 1, len(line))
    v = np.stack([line - side * wide / 2, line + side * wide / 2], 1).reshape(-1, 3)
    left, right = (.02, .98) if rng.random() < .5 else (.98, .02)
    uv = np.stack([TWIG[0] + TWIG[1] * (k + np.tile([left, right], len(u))), TWIG[2] + (TWIG[3] - TWIG[2]) * np.repeat(u, 2)], 1)
    n = unit(unit(v - heart) + UP * .35)
    b.add(v, grid(len(line), 2), n, np.repeat(tone * np.linspace(1.06, .9, len(line))[:, None], 2, 0), uv)


def brush(b, at, way, r, rng, light, twigs=3):
    """A tuft of a pine: short shoots that fan out from a point and turn up."""
    a0 = np.arctan2(way[0], way[2])
    for k in range(twigs):
        a = a0 + (k - (twigs - 1) / 2) * 1.5 + rng.normal(0, .3)
        fringe(b, Bough(at - np.array([np.sin(a), .25, np.cos(a)]) * r * .45, a, r * rng.uniform(1.3, 1.7), .05 + rng.normal(0, .12), .85, r * .8, light * rng.uniform(.9, 1.08)), 1, rng, hang=(-.55, -1.0))


def spread(points, count, rng):
    """`count` middles that share the points fairly, and how far each one's share reaches."""
    mid = points[rng.choice(len(points), count, replace=False)]
    for _ in range(12):
        near = np.argmin(((points[:, None] - mid[None]) ** 2).sum(-1), 1)
        mid = np.array([points[near == k].mean(0) if (near == k).any() else mid[k] for k in range(count)])
    reach = np.array([np.sqrt(((points[near == k] - mid[k]) ** 2).sum(1)).mean() if (near == k).sum() > 1 else 0 for k in range(count)])
    return mid, reach


def scots(seed, tall, clear, radius, girth, layers, puffs=85, size=2.4, limbs=8, lobes=.35, lean=0.0, leader=.5):
    """A Scots pine: a bare red trunk and an open head of tufts that lie in flat clouds, `layers` of
    them. clear: height of the lowest limb. leader: how far up its crown the trunk stays one."""
    rng = np.random.default_rng(seed)
    high = tall - clear
    mid = np.array([lean * tall * .8, clear + high * .5, 0])
    axes = np.array([radius, high * .5, radius])
    phase = rng.uniform(0, 6.28, 6)
    want, got = puffs, []
    gap = size * .72
    while len(got) < want and gap > .4:
        for _ in range(500):
            d = unit(rng.normal(size=3))
            a = np.arctan2(d[0], d[2])
            bulge = 1 + lobes * (np.sin(a * 3 + phase[0]) * .6 + np.sin(a * 2 + d[1] * 4 + phase[1]) * .7 + np.sin(d[1] * 5 + phase[2]) * .5)
            r = rng.uniform(.45, 1) ** .5 * bulge
            p = mid + d * axes * r * [1, 1, 1]
            step = high / layers
            p[1] = clear + (np.floor((p[1] - clear) / step) + .5 + rng.normal(0, .13)) * step
            if p[1] < clear * .82 or d[1] < -.75:
                continue
            if all(((p - q) * [1, 1.25, 1] @ (p - q)) > gap * gap for q in got):
                got.append(p)
                if len(got) == want:
                    break
        gap *= .92
    got = np.array(got)
    apart = np.linalg.norm(got[:, None] - got[None], axis=2) + np.eye(want) * 1e3
    near, two = np.sort(apart, 1)[:, 1], np.argsort(apart, 1)[:, :2]
    for k in np.flatnonzero(near > np.median(near) * 1.25):  # one that hangs alone in the air joins the others
        got[k] += (got[two[k]].mean(0) - got[k]) * .55
    ends, _ = spread(got, limbs, rng)
    top = got[np.argmax(got[:, 1])]
    ends[np.argmin(((ends - top) ** 2).sum(1))] = top  # a limb must carry the highest leaves
    forks = []
    for e in ends:
        h = clear * rng.uniform(.8, 1.0) + max(e[1] - clear, 0) * leader * rng.uniform(.6, 1.4)
        forks.append((h, e))

    def stem(y):
        y = np.asarray(y, float)
        return np.stack([lean * y, y, 0 * y], -1)
    return dict(rng=rng, seed=seed, cells=(2,), stem=stem, body=(got, size * .7), base=max(got[:, 1].min() - size * .6, .2), tall=tall, clear=clear, mid=mid, axes=axes, puffs=got, size=size, tint=np.array([1, 1.02, .92]),
                girth=girth, forks=forks, lean=lean, bark="6B5A4C", gold="8E6B52", stems=1, foot=0, end=tall)


def limbed(t, sides, fine, painted=None, **look):
    """Trunk and limbs of a tree with a round head. fine: 2 with twigs, 1 limbs, 0 the bare trunk.
    painted: the colour of the bark in the map it will share with its leaves."""
    rng = np.random.default_rng(t["seed"] + 7)
    b = Build()
    bark = hexed(t["bark"])
    base = painted or "B8A48E"
    plain = bark / hexed(base)
    gold = None if not t["gold"] else hexed(t["gold"]) / hexed(base)

    def tone_at(y, a, k):
        c = plain * (.92 + .16 * np.sin(a * 4 + y * 1.1 + k))
        if gold is not None:
            c = c + (gold - c) * np.clip((y / t["tall"] - .3) * 3.2, 0, 1)
        return c * (.75 + .25 * np.clip(y / 5, 0, 1))
    top = max(h for h, _ in t["forks"])
    if not fine:  # further up a plain trunk would show through the crown
        top = min(top, t["clear"] + (t["tall"] - t["clear"]) * .2)
    for s in range(t["stems"]):
        spin = s * 2.4 + t["seed"]
        off = np.array([np.sin(spin), 0, np.cos(spin)]) * (t["stems"] > 1)
        n = 7 if fine == 2 else (4 if fine else 2)
        y = np.r_[-5, np.linspace(0, top * (1 if s == 0 else .85), n)]
        u = np.clip(y / t["tall"], 0, 1)
        p = np.stack([t["lean"] * y + off[0] * (t["foot"] * .5 + y * .16) + .02 * t["tall"] * np.sin(u * 6 + s) * u, y, off[2] * (t["foot"] * .5 + y * .16)], 1)
        r = t["girth"] * (1 if s == 0 else .75) * np.r_[1.5, 1.32, (1 - .55 * np.linspace(0, 1, n)[1:])]
        tube(b, p, r, sides, lambda k, a, y=y, s=s: tone_at(y[k], a, s), lobes=.4 if fine == 2 else 0, seed=t["seed"])
    if fine:
        for k, (h, e) in enumerate(t["forks"]):
            s = k % t["stems"]
            spin = s * 2.4 + t["seed"]
            off = np.array([np.sin(spin), 0, np.cos(spin)]) * (t["stems"] > 1)
            h = min(h, top * (1 if s == 0 else .85))
            u = h / t["tall"]
            a0 = np.array([t["lean"] * h + off[0] * (t["foot"] * .5 + h * .16) + .02 * t["tall"] * np.sin(u * 6 + s) * u, h, off[2] * (t["foot"] * .5 + h * .16)])
            m = (a0 + e) / 2 + [0, -.12 * np.linalg.norm(e - a0), 0] + rng.normal(0, .04, 3) * np.linalg.norm(e - a0)
            q = np.linspace(0, 1, 4 if fine == 2 else 3)[:, None]
            line = a0 * (1 - q) ** 2 + 2 * m * q * (1 - q) + e * q ** 2
            w = t["girth"] * .5 * (1 - q[:, 0] * .72)
            tube(b, line, w, 5 if fine == 2 else 3, lambda k, a, line=line: tone_at(line[k][1], a, 3) * .85)
            if fine == 2:
                near = np.argsort(((t["puffs"] - e) ** 2).sum(1))[:5]
                for j in near[1:]:
                    f = line[1 + j % 2]
                    g = t["puffs"][j]
                    tube(b, [f, (f + g) / 2 + [0, -.08 * np.linalg.norm(g - f), 0], g], np.array([.36, .22, .08]) * t["girth"], 3, lambda k, a, f=f: tone_at(f[1], a, 5) * .8)
    return b if painted else b.done(color=base, mat="Wood", **look)


def tufts(b, t, near):
    """The needles of a Scots pine at level `near`: 0 whole tufts, 1 thinner ones, 2 a few large ones."""
    rng = np.random.default_rng(t["seed"] + near * 31)
    size, count = t["size"], len(t["puffs"])
    mids, reach = (t["puffs"], np.zeros(count)) if near < 2 else spread(t["puffs"], max(count // 7, 9), rng)
    heart = t["mid"] - [0, t["axes"][1] * .5, 0]
    for p, far in zip(mids, reach):
        way = unit(unit((p - heart) / t["axes"]) + UP * .35 + rng.normal(0, .25, 3))
        out = np.linalg.norm((p - t["mid"]) / t["axes"])
        up = (p[1] - t["clear"]) / max(t["tall"] - t["clear"], 1)
        shade = np.clip(.5 + .3 * up + .28 * min(out, 1), .45, 1.08) * rng.uniform(.9, 1.08)
        r = (size * rng.uniform(.85, 1.2) + far * .35) * (1, 1.12, 1.15)[near]
        brush(b, p, way, r * .8, rng, shade, twigs=(4, 2, 2)[near])


def leafy(seed, tall, clear, radius, girth, clumps=24, size=.36, limbs=8, tint=(1, 1, 1), bark="6E6256", low=.5, flat=.72, lean=0.0, stems=1, foot=1.2, leader=.35, lobes=.16, cells=(0,), cards=13):
    """A broadleaf: limbs that fork from the trunk and carry clouds of leaves at their ends, light on
    top and dark below, with the sky between them. size: how wide a cloud is, as a share of the
    crown. low: how far down its crown it is widest. flat: how much lower than wide a cloud is."""
    rng = np.random.default_rng(seed)
    high = tall - clear
    phase = rng.uniform(0, 6.28, 4)
    r0 = radius * size

    def reach(u, a):  # u: 0 at the foot of the crown, 1 at its top
        w = np.sin(np.pi * np.clip(u, 0, 1) ** (np.log(.5) / np.log(low))) ** .62
        return radius * w * (1 + lobes * (np.sin(a * 2 + phase[0] + u * 3) + .7 * np.sin(a * 3 + phase[1] - u * 4)))
    got, gap = [], r0 * 1.7
    while len(got) < clumps:
        for _ in range(400):
            u, a = rng.uniform(.06, .95), rng.uniform(0, 2 * np.pi)
            edge = max(reach(u, a) - r0 * .75, 0)
            r = edge * rng.uniform(.55, 1) ** .5 if rng.random() < .85 else edge * rng.uniform(0, .5)
            y = clear + r0 * flat * .6 + u * (high - r0 * flat * 1.5)
            p = np.array([np.sin(a) * r + lean * y, y, np.cos(a) * r])
            if all(((p - q) * [1, 1.35, 1]) @ ((p - q) * [1, 1.35, 1]) > gap * gap for q in got):
                got.append(p)
                if len(got) == clumps:
                    break
        gap *= .93
    got = np.array(got)
    ends, _ = spread(got, limbs, rng)
    ends = got[np.unique(np.argmin(((got[None] - ends[:, None]) ** 2).sum(-1), 1))]
    ends = np.unique(np.vstack([ends, got[np.argmax(got[:, 1])]]), axis=0)
    forks = [(clear * rng.uniform(.75, 1.0) + max(e[1] - clear, 0) * leader * rng.uniform(.6, 1.4), e) for e in ends]
    sizes = r0 * rng.uniform(.66, 1.28, clumps) * (1.08 - .3 * (got[:, 1] - clear) / high)

    def stem(y):
        y = np.asarray(y, float)
        return np.stack([lean * y, y, 0 * y], -1)
    mid = np.array([lean * tall * .7, clear + high * .5, 0])
    return dict(rng=rng, seed=seed, cells=cells, stem=stem, body=(got, r0 * .8), base=max(got[:, 1].min() - r0 * flat, .2), tall=tall, clear=clear, mid=mid, radius=radius,
                puffs=got, sizes=sizes, flat=flat, cards=cards, size=r0, tint=np.array(tint, float), girth=girth, forks=forks, lean=lean, bark=bark, stems=stems, foot=foot, gold=None, end=tall)


def clouds(b, t, near):
    """The leaves of a broadleaf at level `near`: every cloud a shell of sprays, fewer and larger further off."""
    rng = np.random.default_rng(t["seed"] + 31 * near)
    heart = t["mid"] - [0, (t["tall"] - t["clear"]) * .35, 0]
    count, grow = ((t["cards"], .54), (max(t["cards"] * 2 // 5, 3), .78), (1, 1.12))[near]
    for c, r in zip(t["puffs"], t["sizes"]):
        up = np.clip((c[1] - t["clear"]) / (t["tall"] - t["clear"]), 0, 1)
        out = min(np.hypot(*(c - t["mid"])[[0, 2]]) / t["radius"], 1)
        light = (.74 + .2 * up + .12 * out) * rng.uniform(.88, 1.12)
        turn = rng.uniform(0, 6.28)
        for k in range(count):
            y = 1 - (k + .5) / count * 1.5 if count > 1 else .55  # the under side is left mostly open
            a = turn + k * 2.39996
            d = np.array([np.sin(a) * np.sqrt(max(1 - y * y, 0)), y, np.cos(a) * np.sqrt(max(1 - y * y, 0))])
            at = c + d * r * [1, t["flat"], 1] * (rng.uniform(.5, 1.0) if near == 0 else .6 if near == 1 else 0)
            # Laid like shingles and leaning in a little at the top, so that few are seen on edge
            way = unit((d + UP * .25 if count > 1 else unit(c - heart) + UP * .5) + rng.normal(0, .3, 3))
            size = r * grow * rng.uniform(.75, 1.2)
            spray(b, at, way, size, rng, t["tint"], c - UP * r * .5)
            # Light on what looks up, dark in under the cloud and in the heart of the tree
            v = b.v[-1]
            h = np.clip((v[:, 1] - c[1]) / (r * t["flat"]), -1.2, 1.2)
            b.t[-1] = t["tint"] * (light * np.clip(.79 + .3 * h, .4, 1.14))[:, None]
            b.n[-1] = unit(unit(v - c + UP * r * .25) * .6 + unit(v - heart) * .5 + UP * .15)


def crowned(t, skin, leaves, inner, flex=.014, rate=.9, **more):
    """All four levels of a tree with a round head. leaves: puts those of a level on it. inner: the
    tones of the picture of its crown at the second, third and last level, nothing where it has none."""
    levels = []
    for k in range(4):
        sway = dict(flex=flex, rate=rate) if k < 3 else {}
        wood = limbed(t, (8, 5, 4, 3)[k], (2, 1, 0, 0)[k], None if k == 0 else PAINTED[skin], **sway)
        b = Build()
        if k < 3:
            leaves(b, t, k)
        if k and inner[k - 1]:
            cards(b, t, placing(), tone=t["tint"] * inner[k - 1], shrink=(.8, .95, 1)[k - 1])
        if k:
            b.join(wood, BARK_UV)
        levels.append(([] if k else [wood]) + [b.done(color="FFFFFF", mat="Grass", skin=skin, **more, **sway)])
    return levels


def broadleaf(t, **sway):
    return crowned(t, "leaves", clouds, (None, .86, 1), **sway)


def birch(seed, tall, clear, wide, girth, boughs=32, tint=(1, 1, 1), lean=.02, flex=.022, rate=1.2):
    """A silver birch: one slender white stem to the top, thin boughs that climb from it at a steep
    angle and arch over, and from their outer halves the fine twigs that hang."""
    rng = np.random.default_rng(seed)
    phase = rng.uniform(0, 6.28, 2)

    def stem(y):
        y = np.asarray(y, float)
        u = np.clip(y / tall, 0, 1)
        return np.stack([lean * y + tall * .014 * np.sin(u * 5 + phase[0]) * u, y, tall * .014 * np.sin(u * 4 + phase[1]) * u], -1)
    limbs = []
    for k in range(boughs):
        u = (k + rng.uniform(.1, .9)) / boughs
        h = clear + (tall * .93 - clear) * u ** 1.05
        a = k * 2.39996 + rng.normal(0, .35) + phase[0]
        long = wide * min(.66 + 1.3 * u, 1.36 - 1.02 * u) * rng.uniform(.72, 1.06)
        rise = np.radians(rng.uniform(52, 70) + 8 * u)
        p, line, steps = stem(h), [stem(h)], 4
        for q in range(steps):
            e = rise - np.radians(62) * ((q + .5) / steps) ** 2.2
            b2 = a + phase[1] * .02 * q
            p = p + np.array([np.sin(b2) * np.cos(e), np.sin(e), np.cos(b2) * np.cos(e)]) * long * 1.45 / steps
            line.append(p)
        limbs.append((u, a, long, np.array(line)))
    twigs = []
    for u, a, long, line in limbs:
        out = np.array([np.sin(a), 0, np.cos(a)])
        side = np.array([out[2], 0, -out[0]])
        n = int(np.clip(round(long * 2.3), 7, 18))
        for k in range(n):
            t0 = .16 + .84 * ((k + rng.uniform(0, .8)) / n) ** .85
            at = np.array([np.interp(t0, np.linspace(0, 1, len(line)), line[:, i]) for i in range(3)])
            s = 1 if k % 2 else -1
            way = unit(out * rng.uniform(.1, 1.0) + side * s * rng.uniform(.2, 1.3) * (1.1 - t0 * .5) + UP * rng.uniform(-.1, .9))
            size = rng.uniform(2.2, 4.2) * (1 - .25 * u) * (.75 + .4 * t0) * tall / 44
            twigs.append((at, way, size, u, t0))
        if u > .55:  # toward the top the ends of the boughs still point at the sky
            twigs.append((line[-2], unit(out * .5 + UP), rng.uniform(3, 4.5) * tall / 44 * .8, u, 1.0))
    twigs.append((stem(tall * .9), unit(UP + [.1, 0, .05]), tall * .1, 1.0, 1.0))
    ends = np.array([x[3][-1] for x in limbs])
    t = dict(seed=seed, stem=stem, cells=(2,), body=(ends, wide * .16), base=clear * .72, end=tall * .97, tall=tall, girth=girth)
    heart = np.array([lean * tall * .6, clear + (tall - clear) * .35, 0])
    base = "F4F1E8"
    white, black, tan = ratio("E6E1D5", base), ratio("38332F", base), ratio("8C7666", base)

    def wood(level):
        b = Build()
        hues = (white, black, tan) if level == 0 else [c * hexed(base) / hexed(PAINTED["leaves"]) for c in (white, black, tan)]
        rings = (np.r_[-5, 0, .5, 1.2, 2, 3, 4.2, 6, 9, np.linspace(13, tall * .96, 7)], np.r_[-5, 0, 2.6, 4.5, np.linspace(clear, tall * .95, 4)], np.r_[-5, 2.5, tall * .9], np.r_[-5, tall * .8])[level]
        # Old bark at the foot is cracked and black, and gives way to white in tongues.
        edge = rng.uniform(1.6, 3)

        def tone(k, a):
            y = rings[k]
            dark = np.clip((edge + 1.3 * np.sin(a * 3 + seed) - y) * 1.1, 0, 1) if level < 2 else 0
            c = hues[0] * (.94 + .07 * np.sin(a * 2 + y)) * (1 - .22 * np.clip(y / tall - .6, 0, 1))
            c = c + (hues[2] - c) * np.clip((y / tall - .72) * 2.6, 0, 1)
            return c + (hues[1] * 1.5 - c) * dark
        r = girth * np.r_[1.5, 1.2, (1 - np.clip(rings[2:] / tall, 0, 1)) ** .85 + .06]
        if level > 1:
            r = r * 1.1
        tube(b, stem(rings), r, (9, 6, 4, 3)[level], tone)
        if level == 0:
            for _ in range(64):  # the black marks: broad lens shapes where a bough was, and thin lines
                y = 2 + (tall * .72 - 2) * rng.uniform(0, 1) ** 1.25
                a, big = rng.uniform(0, 6.28), rng.random() < .35
                rr = girth * ((1 - y / tall) ** .85 + .06) * 1.035
                span, high = (rng.uniform(.5, .85), rng.uniform(.12, .3)) if big else (rng.uniform(.3, .8), rng.uniform(.035, .07))
                ring = lambda da, dy: stem(y + dy) + np.array([np.sin(a + da), 0, np.cos(a + da)]) * rr
                v = [ring(-span, -high * .6), ring(0, -high), ring(span, -high * .6), ring(0, high)]
                d = np.array([np.sin(a), 0, np.cos(a)])
                b.add(v, [(0, 1, 3), (1, 2, 3)], d, hues[1] * rng.uniform(.9, 1.5))
        if level < 2:
            for u, a, long, line in limbs if level == 0 else [x for x in limbs if x[0] < .85]:
                pick_ = line if level == 0 else line[[0, 2, 4]]
                w = np.linspace(1, .16, len(pick_)) * girth * (.27 - .13 * u)
                tube(b, pick_, w, 3, lambda k, x, w=w: hues[2] * (.75 + .1 * np.sin(x)) if k else hues[2] * .95)
        return b

    levels = []
    for level in range(4):
        b, sway = Build(), dict(flex=flex, rate=rate) if level < 3 else {}
        rg = np.random.default_rng(seed + 11 * level)
        keep = twigs if level == 0 else [x for k, x in enumerate(twigs) if k % (3 if level == 1 else 7) == 0] if level < 3 else []
        for at, way, size, u, t0 in keep:
            size = size * (1, 1.4, 1.75)[level] if way[1] < .8 else size * .85
            q = np.linspace(0, 1, (3, 3, 2)[level])[:, None]
            flat = way * [1, 0, 1]
            climb = way[1]
            if climb > .8:  # a leading shoot stands up
                line = at + way * size * q
            else:
                line = at + flat * size * (.8 * q - .3 * q ** 2) + UP * size * (climb * .7 * q - (.8 + climb * .4) * q ** 1.9)
            across = unit(np.cross(flat + [1e-3, 0, 0], UP) + rg.normal(0, .55, 3))
            light = (.72 + .22 * u + .16 * min(np.linalg.norm((line[-1] - stem(line[-1][1]))[[0, 2]]) / wide, 1)) * rg.uniform(.86, 1.12)
            if climb > .8:
                line = line[::-1]
            if climb < .8 and rg.random() < (.45, .2, 0)[level]:  # and in among them small loose clumps
                spray(b, line[1] + rg.normal(0, .3, 3), unit(line[1] - heart) + rg.normal(0, .5, 3), size * rg.uniform(.3, .42), rg, np.array(tint) * light * 1.03, heart)
            hanging(b, line, size * .5, across, np.array(tint) * light, heart, rg)
        if level > 1:
            cards(b, t, placing(), 3, np.array(tint) * (.92 if level == 2 else 1.04), .95 if level == 2 else 1.0)
        w = wood(level)
        if level:
            b.join(w, BARK_UV)
        levels.append(([] if level else [w.done(color=base, mat="Plaster", **sway)]) + [b.done(color="FFFFFF", mat="Grass", skin="leaves", **sway)])
    return levels


def flagged(seed, tall, wide, girth, lean=.07, hardy=.26, cells=(1,)):
    """A spruce at the last edge of the wood. The wind blows to +X: up there its boughs grow long only
    on the side away from it, and the lowest ones, which the snow covers in winter, spread out thick
    all round."""
    rng = np.random.default_rng(seed)
    phase = rng.uniform(0, 6.28)

    def stem(y):
        u = np.clip(np.asarray(y, float) / tall, 0, 1)
        return np.stack([lean * tall * u ** 1.7, y, tall * .03 * np.sin(u * 4 + phase) * u], -1)
    boughs, sticks = [], []
    for k in range(26):
        a, u = k * 2.39996 + phase, (k + .5) / 26
        lee = .5 + .5 * np.sin(a)
        long = wide * (.62 + .5 * lee) * (1 - .3 * u) * rng.uniform(.8, 1.15)
        low = -.2 + .45 * u + rng.normal(0, .07)
        boughs.append(Bough(stem(.5 + u * hardy * tall), a + rng.normal(0, .15), long, low, low + .5, long * .46, rng.uniform(.86, 1.08), rng.normal(0, .15)))
    y = hardy * tall
    while y < tall - .5:
        u = (y - hardy * tall) / (tall * (1 - hardy))
        for k in range(7 if u < .8 else 5):
            a = np.pi / 2 + (np.clip(rng.normal(0, .8), -1.5, 1.5) if k % 2 == 0 else np.pi + rng.uniform(-1.7, 1.7))
            lee = .5 + .5 * np.cos(a - np.pi / 2)
            long = max(wide * .92 * (1 - u) ** .8 * (.36 + .64 * lee ** 1.5) * rng.uniform(.6, 1.12), 1.0)
            low = -.05 + .5 * u + rng.normal(0, .08)
            boughs.append(Bough(stem(y + rng.uniform(-.4, .4)), a, long, low, low + .4, max(long * .44, .95), rng.uniform(.84, 1.06), rng.normal(0, .12)))
        if rng.random() < .4:  # what the wind left on the other side
            sticks.append((stem(y), -np.pi / 2 + rng.normal(0, .8), wide * rng.uniform(.14, .3), rng.uniform(-.2, .3)))
        y += 1.3 * (1 - .35 * u) * rng.uniform(.85, 1.15)
    return dict(rng=rng, seed=seed, cells=cells, reach=max(q.long for q in boughs), stem=stem, tall=tall, end=tall, crown=1.5, girth=girth, boughs=boughs, sticks=sticks)


def drifted(b, x, z, r, high, rng, sides):
    """A round heap of snow with an uneven foot below the ground."""
    a = np.arange(sides + 1) % sides * 2 * np.pi / sides
    wave = 1 + .16 * np.sin(a * 2 + rng.uniform(0, 6)) + .1 * np.sin(a * 3 + rng.uniform(0, 6))
    rows = [(.12, 1), (.5, .84), (.82, .42), (1.05, -.5)]
    v = np.concatenate([np.stack([x + np.sin(a) * r * out * wave, np.full(len(a), high * up), z + np.cos(a) * r * out * wave], 1) for out, up in rows])
    n = np.concatenate([np.stack([np.sin(a) * out, np.full(len(a), 1.1), np.cos(a) * out], 1) for out, _ in rows])
    b.add(v, grid(len(rows), sides + 1, flip=True), unit(n), np.repeat([1.0, .98, .95, .86], sides + 1))


def krummholz(seed, wide, tall, load=False):
    """Mountain pine: stems that creep outward, press along the ground and turn up at their ends,
    so close together that they make one thicket of several low domes, down into the grass all round."""
    rng = np.random.default_rng(seed)
    domes = [(0.0, 0.0, 1.0)] + [(np.sin(a) * wide * .62, np.cos(a) * wide * .62, rng.uniform(.5, .78)) for a in rng.uniform(0, 6.28) + np.array([0, 2.2, 4.1])]
    boughs = []
    for x, z, size in domes:
        n = int(26 * size + 6)
        for k in range(n):
            a, u = k * 2.39996 + rng.normal(0, .25), (k + .5) / n
            r0 = np.sqrt(u) * wide * .5 * size
            high = tall * (.55 + .45 * size) * (1 - .8 * u ** 1.6)
            root = [x + np.sin(a) * r0, high * .35 - .35 - u * .5, z + np.cos(a) * r0]
            boughs.append(Bough(root, a + rng.normal(0, .4), max(wide * .3 * size, high * .8) * rng.uniform(.85, 1.2), .15 + .55 * (1 - u), 1.25, rng.uniform(1.35, 1.9), rng.uniform(.95, 1.22) * (.82 + .22 * high / tall), rng.normal(0, .3)))
    sway, hang = dict(flex=.02, rate=1.2), (-.75, -1.0)
    leaf = dict(color="FFFFFF", mat="Grass", skin="pine_snow" if load else "pine", snowy="pine_snow")
    levels = []
    for k in range(4):
        b, w = Build(), Build()
        # No painted crown stands in for a bush, a flat one would show its storeys as planks.
        for q in boughs if k == 0 else thinned(boughs, (.8, .5, .1)[k - 1], (1.25, 1.5, 2.6)[k - 1]):
            fringe(b, q, 2 if k == 0 else 1, rng, hang=hang)
        if load and k < 2:  # the snow it caught, from which its shoots look out
            for x, z, size in domes:
                drifted(w, x, z, wide * .62 * size, tall * .62 * size, rng, 12 if k == 0 else 7)
        if k:
            b.join(w, SNOW_UV)
        look = sway if k < 2 else {}
        level = [b.done(**leaf, **look)] + ([w.done(color="EEF2F6", mat="Snow", **look)] if w.count and k == 0 else [])
        if k == 0:  # the bare feet of the stems, where one looks in under the cushion
            s = Build()
            for q in thinned(boughs, .16):
                line = np.array([[q.root[0] * .3, -1.2, q.root[2] * .3], q.root * [.7, 0, .7] + UP * .2, q.root, q.line(2)[0][1]])
                tube(s, line, [.34, .3, .24, .12], 4, np.repeat([ratio("6A5B50", "B8A48E")], 4, 0))
            level.insert(0, s.done(color="B8A48E", mat="Wood", **look))
        levels.append(level)
    return levels


REACH = (55, 150, 330, 900)


def spruces(load, free=False):
    """One from inside a stand, one from its edge, a high narrow one, a young one, and an old one that lost its top.
    free: as they grow in the open among the houses, wide and green almost to the ground."""
    f = .006 if load else .011
    look = dict(skin="spruce", snowy="spruce_snow", load=load)
    low, wide = (.35, 1.34) if free else (1, 1)
    grown = dict(foot=.95, droop=.1, tip=.35) if free else {}
    return [
        conifer(spruce(3, 72, 27 * low, 9.2 * wide, 1.15, whorl=1.9 * wide, **grown), flex=f, **look),
        conifer(spruce(5, 62, 7 * low, 10.8 * wide, 1.2, light_side=.3 if free else .75, whorl=2.1 * wide, **grown), flex=f, **look),
        conifer(spruce(8, 55, 4 * low, 7.6 * wide, .95, whorl=1.9 * wide, **grown), flex=f, **look),
        conifer(spruce(14, 27, 1.5, 6.2 * wide, .5, whorl=1.5 * wide, dead=6, **grown), flex=f * 1.4, **look),
        conifer(spruce(17, 84, 21 * low, 11.5 * wide, 1.75, whorl=2.4 * wide, gaps=.17, top=.82, dead=34, cells=(2,), **grown), flex=f * .8, **look),
    ]


def larches(skin, snowy, bare=False, **look):
    """Grown, one from the edge, young, and an old one with a broken top."""
    return [conifer(larch(s, h, c, w, g, bare, **m), skin, snowy, **look) for s, h, c, w, g, m in (
        (11, 64, 20, 10.5, 1.25, {}), (12, 52, 8, 10.5, 1.1, dict(light_side=.4)), (13, 28, 3, 6.5, .5, dict(cells=(3,))), (15, 58, 14, 13, 1.9, dict(top=.86, lean=.05, cells=(2,))))]


def pines(load):
    """Stone pines: a grown one, a young one full to the ground. Scots pines: tall and leaning, on
    cliffs lower down, where no snow stays on them."""
    look = dict(flex=.008 if load else .013, load=load, snowy="pine_snow")
    stone = [
        conifer(cembra(31, 41, 5, 8.6, 1.35, blunt=.24, lobes=.17, cells=(1,)), "pine", **look),
        conifer(cembra(33, 31, 1.5, 6.8, .95, blunt=.2, cells=(0,)), "pine", **look),
    ]
    return stone if load else stone + [crowned(t, "pine", tufts, (.66, .9, .96), flex=.013, snowy="pine_snow") for t in (
        scots(32, 48, 23, 9.5, 1.05, layers=4, lean=.06, leader=.55), scots(34, 36, 13, 9.5, 1.0, layers=3, puffs=75, limbs=7, lobes=.4, lean=.14, leader=.45))]


def bushes(load):
    return [krummholz(s, w, h, load) for s, w, h in ((51, 7, 3.6), (52, 9.5, 4.6), (53, 5, 2.6))]


def windswept():
    """The last spruces under the rock. They hold out in troops that grew from the layered boughs of
    one tree: a troop of three, one of two, and a low one that is mostly its skirt."""
    def one(*a, **m):
        return conifer(flagged(*a, **m), "spruce", "spruce_snow", flex=.01)

    def troop(*trees):
        return [[p for tree, x, z in trees for p in moved(tree[k], x, z)] for k in range(4)]

    def moved(level, x, z):
        return [dict(p, v=p["v"] + [x, 0, z]) for p in level]
    return [
        troop((one(61, 22, 6.2, .7), 0, 0), (one(64, 16, 5.4, .55), 3.4, 2.6), (one(65, 10.5, 5, .42), -2.6, 3.2)),
        troop((one(62, 16.5, 6.4, .62, lean=.12), 0, 0), (one(66, 9, 5, .4, hardy=.4), 3.6, -2.2)),
        one(63, 9, 6.2, .45, lean=.1, hardy=.45),
    ]


MODELS = {
    "Spruce": lambda: spruces(0),
    "SpruceLoaded": lambda: spruces(.8, free=True),
    "Fir": lambda: [conifer(q, "spruce", "spruce_snow") for q in (fir(21, 68, 22, 9.8, 1.35, blunt=.34), fir(22, 56, 8, 10.5, 1.2, light_side=.5), fir(23, 34, 2, 8, .7))],
    "Larch": lambda: larches("larch", "larch_bare", flex=.02, rate=1.0),
    "LarchDusted": lambda: larches("larch_bare", None, bare=True, load=.4, core=.85, flex=.012, rate=.9, open=True),
    "StonePine": lambda: pines(0),
    "StonePineLoaded": lambda: pines(1.0),
    "WindSpruce": windswept,
    "MountainPine": lambda: bushes(False),
    "MountainPineLoaded": lambda: bushes(True),
    "Maple": lambda: [
        broadleaf(leafy(41, 50, 11, 19, 1.75, clumps=42, size=.29, limbs=10, tint=MAPLE, bark="6F675D", low=.44, cells=(0,))),
        broadleaf(leafy(45, 38, 9, 13, 1.1, clumps=30, size=.33, limbs=8, tint=MAPLE, bark="6F675D", low=.46, cells=(0,)))],
    "Beech": lambda: [
        broadleaf(leafy(42, 60, 19, 13.5, 1.3, clumps=36, size=.34, limbs=9, tint=BEECH, bark="85837C", flat=.58, leader=.5, cells=(1, 0))),
        broadleaf(leafy(46, 50, 8, 12, 1.1, clumps=36, size=.34, limbs=9, tint=BEECH, bark="85837C", flat=.58, low=.42, leader=.55, cells=(1,))),
        broadleaf(leafy(47, 27, 4, 7, .55, clumps=26, size=.42, limbs=8, tint=BEECH, bark="85837C", flat=.6, low=.42, leader=.55, cells=(1,), cards=9))],
    "Birch": lambda: [birch(43, 44, 12, 8.5, .56, tint=BIRCH), birch(48, 34, 7, 7, .42, boughs=26, lean=-.05, tint=BIRCH)],
    "Rowan": lambda: [
        broadleaf(leafy(44, 23, 6, 6.8, .34, clumps=21, size=.4, limbs=7, tint=ROWAN, bark="7E776D", stems=3, foot=1.4, leader=.5, cells=(3,), cards=9), flex=.02, rate=1.2),
        broadleaf(leafy(49, 14, 1.5, 6, .22, clumps=18, size=.4, limbs=7, tint=ROWAN, bark="7E776D", stems=5, foot=2, leader=.4, lobes=.25, cells=(3,), cards=9), flex=.025, rate=1.4)],
}
# What turns the painted leaves into each tree's own green
MAPLE, BEECH, BIRCH, ROWAN = (.68, .75, .66), (.73, .81, .68), (.79, .84, .71), (.62, .7, .63)

SLOPES = (0, .35, .7, 1.05, 1.4)
STEP = 150


def moved(p, at, scale, turn):
    c, s = np.cos(turn), np.sin(turn)

    def spun(v):
        return np.stack([v[:, 0] * c + v[:, 2] * s, v[:, 1], -v[:, 0] * s + v[:, 2] * c], 1)
    meta = {k: x for k, x in p["meta"].items() if k not in ("flex", "rate")}
    return dict(p, v=spun(p["v"]) * scale + at, n=spun(p["n"]), meta=meta)


def layout(seed):
    """Seven places for the trees of a stand, some 14 studs apart: x, z, scale, turn."""
    rng = np.random.default_rng(seed)
    spots = [(0.0, 0.0)] + [(np.sin(k * np.pi / 3 + .4) * 15.5, np.cos(k * np.pi / 3 + .4) * 15.5) for k in range(6)]
    return [(x + rng.uniform(-3.2, 3.2), z + rng.uniform(-3.2, 3.2), rng.uniform(.72, 1.06), rng.uniform(0, 6.28)) for x, z in spots]


LAYOUTS = [layout(3), layout(9)]


def stands(mix):
    """Groups of far trees as one model, two arrangements for each steepness of ground, uphill to +Z.
    mix: for each arrangement, the trees to stand in its places."""
    out = []
    for slope in SLOPES:
        for spots, trees in zip(LAYOUTS, mix):
            levels = [[], []]
            for (x, z, scale, turn), tree in zip(spots, trees):
                for k in (0, 1):
                    levels[k] += [moved(p, (x, slope * z, z), scale, turn) for p in tree[k + 2]]
            out.append(levels)
    return out


def pick(models, order):
    return [models[k] for k in order]


def group(name):
    if name == "SpruceStand":
        s = spruces(0)
        return stands((pick(s, (0, 4, 0, 1, 2, 0, 3)), pick(s, (1, 0, 0, 3, 0, 2, 0))))
    if name == "SpruceStandLoaded":  # over the summit village, seen from nearer and against the sky
        s = spruces(1)
        return stands((pick(s, (0, 1, 2, 0, 2, 0, 3)), pick(s, (1, 0, 2, 3, 0, 2, 0))))
    if name == "LarchStand":
        a, b = MODELS["Larch"](), spruces(0)
        return stands(([a[0], a[1], b[0], a[0], a[2], a[1], b[2]], [a[1], b[0], a[0], a[3], a[1], b[3], a[0]]))
    a, b, c = MODELS["Beech"](), MODELS["Fir"](), spruces(0)
    return stands(([a[0], b[0], a[1], c[0], a[2], b[1], a[1]], [b[0], a[1], c[0], a[0], b[2], a[0], c[1]]))


STANDS = {"SpruceStand": STEP, "SpruceStandLoaded": 340, "LarchStand": STEP, "MixedStand": STEP}  # how far the finer level reaches

if __name__ == "__main__":
    for name in sys.argv[1:] or [*MODELS, *STANDS]:
        if name == "layouts":  # for the table in src/server/World/AlpineWoods.luau
            print(*("{ " + ", ".join(f"{{ {x:.1f}, {z:.1f}, {s:.2f} }}" for x, z, s, _ in spots) + " }" for spots in LAYOUTS), sep="\n")
        elif name in STANDS:
            pack(name, group(name), reach=(STANDS[name], 900))
        else:
            pack(name, MODELS[name](), reach=REACH)
