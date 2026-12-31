"""Hair that is wound up and pinned."""
import numpy as np
import make as mk
from hair import LINE, guide, hairline, scalp, spline
from heads import step
from tress import GRAIN, Style, Volume, combed, lock
from styles import CAP_GAP, NAPE, pulled, tie, towards, tucked
from styles_curly import fronted


class Coil:
    """A knot of hair: the length, lightly twisted, wound up from the band to the middle of the top, where its end
    goes in. Swept along its way and not fused, for only then every turn and every twist has a clean groove.
    wide, high: half its width and half its height, from its middle to the middle of the twisted length, rope
    thick; first: which way its lowest turn begins; lean: how far its top sits to one side; ply: strands that are
    twisted together; pitch: how long one twist is, in widths of the length."""

    def __init__(self, at, way, wide, high, seed, first=(1, 0, 0), rope=.09, lean=(.0, .0), ply=3, pitch=6.0, tone=1.0):
        self.at, self.wide, self.high, self.seed, self.rope, self.lean, self.ply, self.pitch, self.tone = np.array(at, float), wide, high, seed, rope, lean, ply, pitch, tone
        unit = lambda q: q / np.linalg.norm(q)
        self.way = unit(np.array(way, float))
        self.a = unit(np.array(first, float) - np.dot(first, self.way) * self.way)
        self.b = np.cross(self.way, self.a)

    def on(self, turn, down, out=0.0):
        """Places on the knot and which way is out there."""
        r = (self.wide + out) * (1 + .05 * np.sin(turn + 1.1 + self.seed)) * np.sin(down)
        d = np.outer(np.cos(turn), self.a) + np.outer(np.sin(turn), self.b)
        p = self.at + d * r[:, None] + np.outer((self.high + out) * np.cos(down) + .12 * self.high * np.sin(turn + .6 + self.seed), self.way) + np.outer((1 - np.cos(down)) / 2, self.a * self.lean[0] + self.b * self.lean[1])
        o = d * (np.sin(down) * self.high)[:, None] + np.outer(np.cos(down) * self.wide, self.way)
        return p, o / np.linalg.norm(o, axis=1, keepdims=True)

    def tube(self, p, o, fat, ply, each, pitch, deep, tone, rng, flat=1.0):
        """Strands twisted together along p, closed at both ends: (v, f, n, tone, uv). each: points across a strand."""
        m, around = len(p), ply * each
        t = np.gradient(p, axis=0)
        t /= np.linalg.norm(t, axis=1, keepdims=True)
        side = np.cross(t, o)
        side /= np.linalg.norm(side, axis=1, keepdims=True)
        o = np.cross(side, t)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))]
        turn = 2 * np.pi * run / pitch if pitch else run * 0
        x = np.arange(around + 1) / each  # whole numbers are the grooves between strands
        bulge = 1 - deep + deep * np.sin(np.pi * (x % 1)) ** .7
        ang = 2 * np.pi * x / ply + turn[:, None]
        v = p[:, None] + (o[:, None] * np.cos(ang)[..., None] * flat + side[:, None] * np.sin(ang)[..., None]) * (fat[:, None] * bulge)[..., None]
        v = v.reshape(-1, 3)
        i, j = [q.ravel() for q in np.meshgrid(np.arange(m - 1), np.arange(around), indexing="ij")]
        w = around + 1
        f = np.r_[np.c_[i * w + j, i * w + j + 1, i * w + w + j], np.c_[i * w + j + 1, i * w + w + j + 1, i * w + w + j]]
        ends = [[c * w, c * w + k + 1, c * w + k] if c == 0 else [c * w, c * w + k, c * w + k + 1] for c in (0, m - 1) for k in range(1, around - 1)]
        f = np.r_[f, ends]
        if np.einsum("ij,ij->i", np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), v[f].mean(1) - p[np.minimum(f[:, 0] // w, m - 1)]).sum() < 0:
            f = f[:, ::-1]
        _, ids, inv = np.unique(np.round(v * 1e5).astype(int), axis=0, return_index=True, return_inverse=True)
        n = mk.normals(v[ids], inv.ravel()[f])[inv.ravel()]
        own = rng.uniform(.94, 1.06, ply)
        shade = tone * own[np.minimum(x.astype(int), ply - 1)] * (np.interp(bulge, [1 - deep, 1], [.68, 1.0]) if deep else 1)
        uv = np.stack(np.broadcast_arrays((x / ply * 2 * np.pi * fat.mean()) / GRAIN[0] + rng.uniform(0, 1), run[:, None] / GRAIN[1] + rng.uniform(0, 1)), -1)
        return v, f, n, np.tile(shade, m), uv.reshape(-1, 2)

    def made(self, count):
        rng = np.random.default_rng(self.seed)
        first, last = np.radians(114), np.radians(4)
        x = np.linspace(last, first, 40)  # as many turns as lie side by side between the band and the top
        turns = np.hypot(self.wide * np.cos(x), self.high * np.sin(x)).mean() * (first - last) / (self.rope * .86)
        far = count < 400
        each, ply = (4, 1) if far else (3 if count < 1000 else 4, self.ply)
        loose = [(k * 2.4 + rng.uniform(0, 1.5), 46 + 16 * k) for k in range(2)] if count > 1000 else []  # on a small one they would be wires
        m = max(int((count - 60 - len(loose) * 14 * 8) / (2 * each * ply)), 10)
        u = np.linspace(0, 1, m)
        fat = self.rope / 2 * np.interp(u, [0, .08, .5, .9, 1], [.6, .98, 1.08, .92, .62])
        p, o = self.on(.5 + 2 * np.pi * turns * u, first + (last - first) * u ** .94, -self.rope * .55 * np.clip((u - .93) / .07, 0, 1) ** 1.5)
        out = [self.tube(p, o, fat, ply, each, self.rope * self.pitch, 0 if far else .30, self.tone, rng)]
        # What the turns lie on
        c = np.linspace(-.95, .80, 4)
        out.append(self.tube(self.at + np.outer(c * self.high, self.way), np.tile(self.a, (4, 1)), self.wide * np.array([.62, .95, .95, .55]), 1, 8, 0, 0, .55 * self.tone, rng))
        for x, top in loose:  # strands that escaped, laid across it
            v = np.linspace(0, 1, 15)
            q, up = self.on(x + 2.4 * v, np.radians(112 - 8 * v - (108 - top) * np.sin(np.pi * v)), self.rope * (.36 + .12 * np.sin(np.pi * v)))
            out.append(self.tube(q, up, self.rope * .15 * np.interp(v, [0, .2, .7, 1], [.3, 1, .9, .25]), 1, 4, 0, 0, 1.08 * self.tone, rng, flat=.5))
        o, all_ = 0, [[], [], [], [], []]
        for v, f, n, t, uv in out:
            for a, b in zip(all_, (v, f + o, n, t, uv)):
                a.append(b)
            o += len(v)
        v, f, n, t, uv = [np.concatenate(q) for q in all_]
        return v, f, n, t * mk.shade(v, n, [(v, f)], rays=26, reach=.10, deep=.62, lift=.004) * 1.12, uv

    def mesh(self, near, far, under=None):
        return self.made(near), self.made(far)

class Fine:
    """Single strands that lie on the skin along the hairline, too thin for a solid: each a flat
    blade, pointed at both ends. rows: (path, width)."""

    def __init__(self, rows, seed=1, tone=.9):
        self.rows, self.seed, self.tone = rows, seed, tone

    def mesh(self, near=None, far=None, under=None):
        rng = np.random.default_rng(self.seed)
        V, F, N, T, U, o = [], [], [], [], [], 0
        for path, wide in self.rows:
            m = 6
            p = spline(path, m)
            n = scalp().near_gap(p)[1]
            t = np.gradient(p, axis=0)
            t /= np.linalg.norm(t, axis=1, keepdims=True)
            s = np.cross(t, n)
            w = wide / 2 * np.array([.08, .7, 1, 1, .8, .1])[:, None]
            V.append(np.stack([p - s * w, p + n * w * .45, p + s * w], 1).reshape(-1, 3))
            N.append(np.stack([n - s * .5, n, n + s * .5], 1).reshape(-1, 3))
            for i in range(m - 1):
                a = i * 3 + o
                F += [(a, a + 1, a + 4), (a, a + 4, a + 3), (a + 1, a + 2, a + 5), (a + 1, a + 5, a + 4), (a + 2, a, a + 3), (a + 2, a + 3, a + 5)]
            F += [(o, o + 2, o + 1), (o + 3 * m - 3, o + 3 * m - 2, o + 3 * m - 1)]
            T.append(np.full(3 * m, self.tone * rng.uniform(.9, 1.1)))
            run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))] / GRAIN[1]
            U.append(np.c_[np.tile(rng.uniform(0, 1) + np.array([-.5, 0, .5]) * wide / GRAIN[0], m), np.repeat(run, 3)])
            o += 3 * m
        v, f, n = np.concatenate(V), np.array(F), np.concatenate(N)
        if np.einsum("ij,ij->i", np.cross(v[f[0::32, 1]] - v[f[0::32, 0]], v[f[0::32, 2]] - v[f[0::32, 0]]), n[f[0::32, 0]]).sum() < 0:
            f = f[:, ::-1]
        return (v, f, n / np.linalg.norm(n, axis=1, keepdims=True), np.concatenate(T), np.concatenate(U)), None


# A forehead is round on top when nothing hangs over it
ROUND = np.r_[[(0, 33.2), (7, 34.6), (17, 34.4), (27, 31.6), (36, 27), (46, 20.5)], LINE[4:]]


class Drawn(Volume):
    """Hair drawn tight: it rises from the skin without a lip, a little behind where the first hairs grow."""

    def __init__(self, points, soft=.10, back=1.4, line=ROUND, **kw):
        line = line.copy()
        line[line[:, 0] < 60, 1] += back
        super().__init__(points, line=line, soft=soft, **kw)
        x = np.clip(self.into / soft, 0, 1)
        front = step(np.cos(np.radians(np.arange(-180, 181)))[:, None], .25, .6)
        slow = .004 + (self.high - .004) * (x * x * (3 - 2 * x))
        self.grid = np.where(self.into > 0, self.grid * (1 - front) + slow * front, self.grid)


def fan(rows, T, before, seed, k, uneven=0.0):
    """Hair combed from the hairline to one point, in a single fan from ear to ear, so that no seam
    shows over the forehead. rows: three points each for the right half, the left mirrors them.
    uneven: how far apart in front the places are where one lock and the next begin, in studs."""
    g = [guide((s * a[0], a[1], .004), (s * b[0], b[1], .028 * k), (s * c[0], c[1], .045 * k), ("at", *(before + [s * .015, 0, 0])), ("at", *T)) for s, half in ((-1, rows[::-1]), (1, rows)) for a, b, c in half]
    thin = np.interp(np.linspace(0, 1, 11), [0, .1, .35, 1], [.25, .6, 1, 1])  # drawn flat at the hairline
    if uneven:  # combed from the tie to the hairline, where each ends at a place of its own
        long = np.linalg.norm(np.diff(g[len(g) // 2][:, :3], axis=0), axis=1).sum()
        return combed([q[::-1] for q in g], 62, .092, .028 * thin[::-1], seed, jitter=.006, length=(1 - uneven / long, 1), vary=.14, m=12, taper=(.4, .55, .8, 1, 1.05, 1, .85, .45), bed=.5, root=.85, tip=.9)
    return combed(g, 54, .105, .030 * thin, seed, jitter=.006, length=(1, 1), vary=.12, m=11, taper=(.6, 1, 1.05, 1, .8, .55, .4), bed=.5, root=.88, tip=.85)


def raised(T, way, seed, lift=1.0, uneven=0.0):
    """The hair of the whole head drawn up, each lock by the shortest way over the skull."""
    unit = lambda q: q / np.linalg.norm(q)
    aim, rows = unit(T - [0, 5.68, -.19]), []
    for phi, el in [(x, hairline(x, ROUND) - .6) for x in (3, 14, 24, 32, 41)] + [(50, 15), (57, 2), (64, -10), (84, 1), (97, 1), (108, -14), (118, -30), (135, -39), (155, -44), (177, -46)]:
        a, e = np.radians(phi), np.radians(el)
        d = np.array([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)])
        over = [unit((1 - t) * d + t * aim) for t in (.32, .66)]
        rows.append([(phi, el)] + [(np.degrees(np.arctan2(q[0], -q[2])), np.degrees(np.arcsin(q[1])) - 4.5 * (phi > 40)) for q in over])
    return fan(rows, T, T - np.asarray(way) * .035, seed, lift, uneven)


def strays(T, seed, count=18):
    """The first hairs in front: fine ones on the edge of the rest, none before it, where they would be
    spikes, and at the temples a few too short to reach the tie."""
    rng = np.random.default_rng(seed)
    unit = lambda q: q / np.linalg.norm(q)
    aim, out = unit(T - [0, 5.68, -.19]), []
    for phi in np.linspace(-56, 56, count) + rng.uniform(-1.5, 1.5, count):
        a, e = np.radians(phi), np.radians(hairline(phi, ROUND) + rng.uniform(.5, 3.5))
        d = np.array([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)])
        long, bend = rng.uniform(.13, .26), rng.normal() * 1.5
        way = [unit((1 - t * long) * d + t * long * aim) for t in (0, .35, .7, 1)]
        out.append((np.array([scalp().at(np.degrees(np.arctan2(q[0], -q[2])) + bend * t, np.degrees(np.arcsin(q[1])), h) for q, t, h in zip(way, (0, .4, .7, 0), (.0, .004, .010, .012))]), rng.uniform(.010, .018)))
    for s, q in ((1, [(51, 15), (54, 10), (56.5, 7), (56, 3.5)]), (1, [(44, 23.5), (49, 18.5), (52, 13), (52.5, 10)]), (-1, [(-49, 18), (-52.5, 12.5), (-54.5, 9), (-54, 6)]), (-1, [(-55, 7), (-58, 1.5), (-59.5, -3), (-58.5, -6)])):
        out.append((np.array([scalp().at(*x, h) for x, h in zip(q, (.004, .004, .002, .001))]), .015))
    return out


def swept(T, seed, lift=1.0):
    """The hair of the whole head drawn low to the nape: from the front it goes back over the ears,
    never under them, and down behind them."""
    rows = [((3, 28), (60, 45), (118, 22)), ((14, 28.5), (66, 38), (119, 15)), ((28, 28), (72, 30), (120, 9)), ((40, 24), (78, 24), (121, 4)), ((50, 15), (83, 18), (122, 0)),
            ((57, 2), (84, 12), (122, -4)), ((64, -10), (83, 7), (123, -8)), ((84, 1), (104, 1), (127, -13)), ((97, 1), (112, -4), (132, -17)), ((108, -14), (121, -17), (141, -23)),
            ((118, -30), (133, -30), (150, -31)), ((135, -39), (146, -37), (158, -35)), ((155, -44), (163, -41), (169, -37)), ((177, -46), (178, -43), (179, -38))]
    return fan(rows, T, T + [0, .01, -.04], seed, lift)


class Fronted(Style):
    """A Style of which one sees the front in the opening of a cap worn backwards."""

    def mesh(self, near, far, under=None, **kw):
        return super().mesh(near, far, fronted(under), **kw)


def bun():
    """A top knot. Under a cap the knot is worn low and sits in the opening at the back; under other
    hats it lies on the nape, and under a helmet that shuts at the neck it is folded away."""
    flat = lambda k: Volume([(0, 90, .05 * k), (0, 35, .024), (180, 60, .05 * k), (180, 20, .036 * k), (180, -35, .014), (90, 40, .036 * k), (-90, 40, .034 * k), (110, 0, .02), (-110, 0, .02)], soft=.10, seed=21)
    band = "8C5A6B"
    T, way = np.array([.005, 6.165, .055]), np.array([.03, .95, .29])
    way = way / np.linalg.norm(way)
    close = Drawn([(0, 90, .05), (0, 62, .036), (0, 38, .026), (180, 60, .05), (180, 20, .036), (180, -35, .014), (90, 40, .036), (-90, 40, .034), (110, 0, .02), (-110, 0, .02)], soft=.13, wave=1.5, seed=21)
    top = dict(hair=Style(close, raised(T + way * .02, way, 71, uneven=.05), fill=.016, trim=towards(T, .03)), budget=(2950, 620), wisps=True,
               tails=[dict(name="TailBun", hair=Coil(T + way * .130, way, .142, .108, 7, first=(1, 0, .3), lean=(.018, .012), rope=.120, ply=4), budget=(1450, 280), pivot=T, still=True),
                     dict(name="Tie", role="tie", hair=tie(T + way * .012, way, .078, .046), budget=(200, 50), pivot=T, opts=dict(color=band)),
                     dict(name="TailFine", hair=Fine(strays(T, 6)), pivot=T, still=True)])
    # In the opening of a cap: its lowest turn rests on the edge of the cloth all round, so that one sees no way in
    way2 = np.array([0, .16, 1.0])
    cap = dict(hair=Style(flat(.8), pulled(scalp().at(180, -6, .02), 62, .5), trim=True), budget=(1700, 420), wisps=True, tails=[
        dict(name="TailBun", hair=Coil(CAP_GAP + [.004, -.005, -.050], way2, .100, .088, 8, first=(0, 1, 0), rope=.090), budget=(1400, 260), pivot=CAP_GAP, still=True)])
    way3 = np.array([0, -.30, 1.0])
    low = dict(hair=Fronted(flat(.7), swept(NAPE + [0, -.030, -.035], 73, .7), fill=.016, trim=towards(NAPE)), budget=(1140, 220), wisps=True, tails=tucked(9, (.006, -.036, -.030), way3, .086, .076, .076, budget=(760, 190)))
    lid = dict(hair=Style(flat(.7), swept(NAPE + [0, -.030, -.03], 73, .7), fill=.016, trim=towards(NAPE)), budget=(1240, 240), wisps=True, tails=tucked(10, when="nape"))
    return {"open": top, "cap": cap, "hat": low, "lid": lid}
