"""Hair that is wound up and pinned."""
import numpy as np
from hair import LINE, guide, hairline, scalp, spline
from heads import step
from tress import GRAIN, Style, Volume, combed, lock
from styles import CAP_GAP, NAPE, links, neck, pulled, tie, towards
from styles_curly import fronted


def wound(at, way, wide, high, seed, first=(1, 0, 0), turns=.88, rope=.104, lean=(.0, .0), over=True):
    """A knot of two ropes of hair that wind round one another, from the band out over the widest
    part and in again to the middle of the top, and a thinner one thrown across them. wide, high:
    half its width and half its height at the middle of a rope; lean: how far its top sits to one side."""
    rng = np.random.default_rng(seed)
    way = np.array(way, float) / np.linalg.norm(way)
    a = np.array(first, float) - np.dot(first, way) * way
    a /= np.linalg.norm(a)
    b = np.cross(way, a)
    C = np.array(at, float)
    out = [lock([C - way * high * 1.1, C, C + way * high * .85], wide * 1.25, wide * 1.25, taper=(.8, 1, .8), up=a, tone=.62, rib=0, bed=.5)]

    def coil(turn, down, fat, tone, flat=1.08, swell=0.0, sink=0.0):
        down = np.radians(down)
        r = (wide + swell) * (1 + .06 * np.sin(turn + 1.1)) * np.sin(down)
        d = np.outer(np.cos(turn), a) + np.outer(np.sin(turn), b)
        p = C + d * r[:, None] + np.outer((high + swell) * np.cos(down) + .16 * high * np.sin(turn + .6) - sink, way) + np.outer((1 - np.cos(down)) / 2, a * lean[0] + b * lean[1])
        o = d * (np.sin(down) * high)[:, None] + np.outer(np.cos(down) * wide, way)
        o /= np.linalg.norm(o, axis=1, keepdims=True)
        return lock(p, fat, fat * flat, taper=(1, 1), up=o, tone=tone, root=.86, tip=.98, rib=.09, bed=.5)
    m = 40
    u = np.linspace(0, 1, m)
    # one round close to the band, which the others rest on
    out.append(coil(np.linspace(.5, .5 + 2.3 * np.pi, m), np.interp(u, [0, .15, .85, 1], [126, 120, 116, 104]), rope * np.interp(u, [0, .12, .5, .88, 1], [.5, .9, .95, .9, .4]), .92))
    for k in range(2):
        out.append(coil(np.pi * k + 2 * np.pi * (turns + .1 * k) * u, np.interp(u, [0, .2, .82, 1], [104, 88, 34, 4 + 12 * k]), rope * np.interp(u, [0, .15, .5, .85, 1], [.55, 1, 1.08, 1.02, .72]) * (1 - .08 * k), .97 + .09 * k, sink=.16 * high * np.clip((u - .8) / .2, 0, 1) ** 2))
    if over:  # goes under at both ends
        out.append(coil(np.linspace(2.4, 5.6, m), np.interp(u, [0, .3, .7, 1], [100, 58, 54, 92]), rope * np.interp(u, [0, .2, .5, .8, 1], [.35, .72, .8, .7, .3]), 1.1, .8, swell=rope * .34 * np.sin(np.pi * u) ** .6))
    return out


def wisps(rows, seed, wide=.038, thick=.026):
    """Short strands that got away at the hairline: rows of guide points, thin and a little bent."""
    rng = np.random.default_rng(seed)
    out = []
    for r in rows:
        g = guide(*r)
        out.append(lock(g[:, :3], wide * rng.uniform(.85, 1.15), thick, taper=(.8, 1, .95, .85, .7, .4), tone=rng.uniform(.98, 1.08), rib=.1, root=.9, bed=.3, free=True))
    return out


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


def strays(T, seed, count=22):
    """The first hairs in front: fine ones that start a little before the rest, and at the temples a
    few too short to reach the tie."""
    rng = np.random.default_rng(seed)
    unit = lambda q: q / np.linalg.norm(q)
    aim, out = unit(T - [0, 5.68, -.19]), []
    for phi in np.linspace(-56, 56, count) + rng.uniform(-1.5, 1.5, count):
        a, e = np.radians(phi), np.radians(hairline(phi, ROUND) - rng.uniform(-3, .9))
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
    hats it lies flat on the nape, and under a helmet it is folded away."""
    flat = lambda k: Volume([(0, 90, .05 * k), (0, 35, .024), (180, 60, .05 * k), (180, 20, .036 * k), (180, -35, .014), (90, 40, .036 * k), (-90, 40, .034 * k), (110, 0, .02), (-110, 0, .02)], soft=.10, seed=21)
    loose = lambda: wisps([[(47, 19, .01), (50, 10, .020), (56, -5, .026), (61, -20, .024), (63, -33, .016), (61, -42, .008)],
                           [(-49, 17, .01), (-52, 8, .020), (-58, -6, .025), (-62, -19, .020), (-62, -30, .008)]], 5)
    band = "8C5A6B"
    T, way = np.array([.005, 6.165, .055]), np.array([.03, .95, .29])
    way = way / np.linalg.norm(way)
    close = Drawn([(0, 90, .05), (0, 62, .036), (0, 38, .026), (180, 60, .05), (180, 20, .036), (180, -35, .014), (90, 40, .036), (-90, 40, .034), (110, 0, .02), (-110, 0, .02)], soft=.13, wave=1.5, seed=21)
    top = dict(hair=Style(close, raised(T + way * .02, way, 71, uneven=.05) + loose(), fill=.016, trim=towards(T, .03), apart=wound(T + way * .122, way, .156, .100, 7, first=(1, 0, .3), lean=(.016, .01), rope=.110)),
               tails=[dict(name="Tie", role="tie", hair=tie(T + way * .012, way, .078, .046), budget=(200, 50), pivot=T, opts=dict(color=band)),
                     dict(name="TailFine", hair=Fine(strays(T, 6)), pivot=T)])
    # Through the opening of a cap: the neck of the knot is as narrow as the opening asks
    T2, way2 = CAP_GAP + [0, 0, -.02], np.array([0, .06, 1.0])
    C2 = CAP_GAP + [.004, .0, .064]
    chain = links([T2, C2, C2 + [0, 0, .09]], 3)
    cap = dict(hair=Style(flat(.8), pulled(scalp().at(180, -6, .02), 62, .5), trim=True, apart=neck(T2, way2)), tails=[
        dict(name="TailBun", hair=Style(None, wound(C2, way2, .118, .066, 8, first=(0, 1, 0), rope=.092), size=.011, fill=.014), budget=(1200, 260), pivot=T2, opts=dict(map="over_strands", chain=chain, loose=.12)),
        dict(name="Tie", role="tie", hair=tie(T2, way2, .055, .036), budget=(200, 50), pivot=T2, opts=dict(color=band, chain=chain, link=1))])
    way3 = np.array([0, -.50, 1.0])
    # Its own part: in the head's, a knot so small would come out with corners
    knot = lambda at, way, wide, high, seed, rope: [dict(name="TailBun", hair=Style(None, wound(NAPE + at, way, wide, high, seed, first=(0, 1, 0), rope=rope), size=.010, fill=.014), budget=(560, 120), pivot=NAPE)]
    low = dict(hair=Fronted(flat(.7), swept(NAPE + [0, 0, -.035], 73, .7), fill=.016, trim=towards(NAPE)), budget=(1340, 300), tails=knot([.006, -.070, -.020], way3, .092, .064, 9, .086))
    lid = dict(hair=Style(flat(.7), swept(NAPE + [0, 0, -.03], 73, .7), fill=.016, trim=towards(NAPE)), budget=(1340, 300), tails=knot([.004, -.056, -.026], (0, -.5, 1.0), .084, .046, 10, .074))
    return {"open": top, "cap": cap, "hat": low, "lid": lid}
