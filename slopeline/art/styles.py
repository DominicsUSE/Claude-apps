"""The hairstyles. Each is a volume and the locks combed over it: see tress.py.

Angles: phi 0 is the face, 90 the rider's right, 180 the back; el is the height, 90 the crown.
"""
import human as h
import numpy as np
from hair import G, LINE, around_head, guide, hairline, scalp, spline
from tress import Fit, Style, TAPER, Volume, combed, lock, wisps


def towards(T, front=0.0):
    """Trims tied hair at the hairline, but not where it leaves the head for its tie. front: how far
    above the skin it may cross the line over the forehead."""
    return lambda phi, q: front * np.clip((50 - np.abs(phi)) / 8, 0, 1) + .3 * np.clip(2.2 - np.linalg.norm(q - T, axis=1) / .08, 0, 1)

def ring(el0, el1, up, count, wide, thick, seed, turn=0.0, line=LINE, phis=None, mid=.5, start=.02, end=.01, **kw):
    """Locks all round the head, combed from elevation el0 down to el1 above the hairline."""
    f = lambda x, p: x(p) if callable(x) else x
    rows = []
    for p in phis if phis is not None else np.arange(-180, 181, 20):
        q = (p + 180) % 360 - 180
        a, b = f(el0, q), hairline(q, line) + f(el1, q)
        hgt = f(up, q)
        rows.append(guide((p, a, f(start, q)), (p + turn * mid * .6, a + (b - a) * mid * .55, hgt), (p + turn * .8, a + (b - a) * (mid + .3), hgt * .85), (p + turn, b, f(end, q))))
    return combed(rows, count, wide, thick, seed, **kw)


def crop():
    """A textured crop: tight tapered sides, choppy pieces pushed forward over the top, a broken fringe. Behind, the hair gets
    shorter from the crown down and lies out in clipped hair, which ends in skin."""
    from styles_short import FADED, Nap, behind, nap, neck
    # No lock reaches this line at the neck: they end well above it
    line = np.array([(q, e) for q, e in LINE if q < 100] + [(105, -7), (112, -15), (125, -24), (150, -29), (180, -31)], float)
    vol = Volume([(0, 90, .105), (0, 62, .125), (0, 38, .10), (180, 70, .09), (180, 40, .055), (180, 18, .036), (180, 2, .012), (180, -10, -.04), (180, -28, -.09),
                  (138, 14, .026), (-138, 14, .026), (134, -2, -.02), (-134, -2, -.02), (128, -20, -.09), (-128, -20, -.09), (152, -24, -.09), (-152, -24, -.09),
                  (55, 58, .10), (-55, 58, .105), (62, 30, .045), (-62, 30, .048), (110, 40, .045), (-110, 40, .045), (114, 12, .024), (-114, 12, .024), (90, 8, .016), (-90, 8, .016)], line=line, soft=lambda a: np.interp(a, [30, 60, 110, 180], [.12, .06, .06, .14]), seed=4, brink=(.11, .22))
    short = dict(jitter=.012, m=6, bed=.55)
    p = ring(lambda q: hairline(q, line) + np.interp(abs(q), [0, 60, 110, 180], [16, 32, 44, 60]), lambda q: np.interp(abs(q), [98, 112, 122, 140, 180], [1, 6, 12, 19, 21]), lambda q: np.interp(abs(q), [0, 60, 110, 180], [.05, .022, .022, .026]), 46, .085, .018, 11, turn=8, line=line, length=(.80, 1.06), end=lambda q: np.interp(abs(q), [100, 116], [.006, .018]), taper=(.7, 1, 1.05, .95, .5), tone=.98, root=1, tip=1, **short)
    p += ring(lambda q: np.interp(abs(q), [0, 60, 110, 180], [64, 60, 56, 52]), lambda q: np.interp(abs(q), [0, 60, 98, 112, 125, 150, 180], [12, 13, 13, 9, 14, 18, 18]), lambda q: np.interp(abs(q), [0, 60, 110, 180], [.10, .055, .036, .042]), 40, .11, .028 * np.array([1, 1, 1, .9, .7, .45]), 12, tip=1.02, turn=14, line=line, length=(.60, 1.05), end=.010, phis=np.arange(40, 321, 20), taper=(.7, 1, 1.05, 1, .85, .6, .3, .1), **short)
    # Over the top everything leans forward and a little to the left
    rows = lambda els, highs, bend: [guide(*[(c * (1.5 - .5 * k / (len(els) - 1)) + bend * k, e, u * (1 - abs(c) / 260)) for k, (e, u) in enumerate(zip(els, highs))]) for c in (-62, -40, -20, 0, 20, 40, 62)]
    choppy = dict(roll=10, vary=.22, taper=(.5, .9, 1.05, 1, .8, .25), m=7, bed=.45)
    p += combed(rows((84, 76, 66, 57), (.085, .115, .125, .10), 2), 15, .125, .042, 13, length=(.8, 1.08), jitter=.016, **choppy)
    p += combed(rows((74, 64, 53, 43), (.10, .125, .125, .085), 2), 16, .12, .040, 17, length=(.8, 1.08), jitter=.016, tone=1.02, **choppy)
    p += combed(rows((62, 51, 40, 31), (.11, .125, .092, .030), 2), 17, .115, .036 * np.array([1, 1, 1, .8, .5]), 19, length=(.84, 1.08), jitter=.014, tone=1.03, **choppy)
    made = dict(hair=Style(vol, p, trim=lambda phi, q: .035 * np.clip((40 - np.abs(phi)) / 10, 0, 1)), wisps=True)
    fade = lambda top: Nap(neck, lambda phi: np.interp(np.abs(phi), *np.array([(92, 16), (98, 3)] + FADED[1:], float).T),  # over the ears it ends under the longer hair
                           lambda phi, el, into: np.clip(into / np.interp(np.abs(phi), [95, 114, 180], [.022, .20, .24]), 0, 1) ** .8 * (.92 + .05 * behind(phi) * np.clip((el + 20) / 20, 0, 1)),
                           seed=9, ragged=.010, clear=True, upto=lambda phi, el: np.where(np.abs(phi) < 88, -1, top - el))
    return {"open": dict(made, budget=(4010, 790), more=[nap(fade(16), 760, 150)]), "cap": dict(made, budget=(1620, 320), more=[nap(fade(90), 560, 120)]), "hat": dict(made, budget=(1620, 320), more=[nap(fade(90), 560, 120)])}


# ------------------------------------------------------------------ tied back

CAP_GAP = np.array([0, 5.61, .47])  # the middle of the opening at the back of a cap
NAPE = np.array([0, 5.29, .335])  # where hair is tied to stay clear of the edge of a hat


def pulled(T, seed=51, lift=1.0):
    """Every lock of the head drawn back to one point, tight at the hairline and fuller behind."""
    T = np.asarray(T, float)
    away = T - scalp().at(180, np.degrees(np.arcsin(np.clip((T[1] - 5.68) / np.linalg.norm(T - [0, 5.68, -.19]), -1, 1))))
    pre = T - away / np.linalg.norm(away) * .035
    k = lift
    aim = (T - [0, 5.68, -.19]) / np.linalg.norm(T - [0, 5.68, -.19])
    sky = lambda phi, el: np.array([np.sin(np.radians(phi)) * np.cos(np.radians(el)), np.sin(np.radians(el)), -np.cos(np.radians(phi)) * np.cos(np.radians(el))])
    low = aim[1] < -.3
    ts = (.2, .4, .6, .8) if low else (.3, .66)
    rows = []
    for phi, el in [(3, 28), (14, 28.5), (28, 28), (40, 24), (50, 15), (57, 2), (64, -10), (84, 1), (97, 1), (108, -14), (118, -30), (135, -39), (155, -44), (177, -46)]:
        # the shortest way over the skull from the hairline to the tie, with a little slack in it.
        # To a tie at the nape that would lead across the cheek: hair from the front goes over the ear
        way = [sky(phi, el), aim]
        if low and phi < 100:
            way.insert(1, sky(np.interp(phi, [3, 64, 97], [98, 106, 114]), np.interp(phi, [3, 28, 50, 64, 97], [58, 36, 20, 12, 2])))
        turn = [np.arccos(np.clip(a @ b, -1, 1)) for a, b in zip(way, way[1:])]
        row = [(phi, el)]
        for t in ts:
            at, k_ = t * sum(turn), 0
            while k_ < len(turn) - 1 and at > turn[k_]:
                at, k_ = at - turn[k_], k_ + 1
            w = turn[k_]
            q = (np.sin(w - at) * way[k_] + np.sin(at) * way[k_ + 1]) / np.sin(w)
            row.append((np.degrees(np.arctan2(q[0], -q[2])), np.degrees(np.arcsin(np.clip(q[1], -1, 1))) - 5 * np.sin(np.pi * t) * (phi > 40) * (not low)))
        rows.append(row)
    out = []
    for s in (-1, 1):
        high = np.interp([0, *ts], [0, .3, .66, 1], [.004, .028 * k, .045 * k, .045 * k])
        g = [guide(*((s * a, b, h_) for (a, b), h_ in zip(row, high)), ("at", *(pre + [s * .015, 0, 0])), ("at", *T)) for row in rows]
        thin = np.interp(np.linspace(0, 1, 11), [0, .1, .35, 1], [.25, .6, 1, 1])  # drawn flat at the hairline
        out += combed(g, 26, .105, .030 * thin, seed + s, jitter=.006, length=(1, 1), vary=.12, m=11, taper=(.6, 1, 1.05, 1, .8, .55, .4), bed=.5, root=.88, tip=.85)
    return out


def neck(T, way, wide=.040, count=7, seed=9):
    """Hair on its way from the head through the opening of a cap to a tie at T: a cone that no cap
    presses, since it stands in the opening."""
    rng = np.random.default_rng(seed)
    T, way = np.array(T, float), np.array(way, float) / np.linalg.norm(way)
    side = np.cross([0, 1.0, 0], way)
    up, foot, out = np.cross(way, side), scalp().at(180, -6), []
    for a in np.arange(count) * 2 * np.pi / count + rng.uniform(-.15, .15, count):
        c, s = np.cos(a), np.sin(a)
        off = side * c + up * s
        low = scalp().at(180 - 13 * c, -5 + 8.5 * s, .004)
        path = [low, low * .55 + (foot * .6 + T * .4 + off * wide) * .45, T - way * .05 + off * wide * 1.15, T + off * wide, T + way * .03 + off * wide]
        out.append(lock(path, np.interp(np.linspace(0, 1, 5), [0, .5, 1], [.13, .075, .058]), .044, taper=(.7, 1, 1, 1, 1), up=np.tile(off, (5, 1)), tone=rng.uniform(.95, 1.05), root=.8, tip=.9, bed=.5))
    out.append(lock([foot, foot * .5 + T * .5, T + way * .03], .085, .085, taper=(1.2, 1, .9), up=np.tile(up, (3, 1)), tone=.8, rib=0, bed=.5))
    return out

def tail(path, radius, count=9, seed=1, twist=.25, flat=.9, loose=.25):
    """A bound length of hair. path: its middle line, radius: how fat it is along that. Locks wind
    lazily round the middle and end at different lengths, so the tip is hair and not a cone."""
    rng = np.random.default_rng(seed)
    m = 14
    C = spline(path, m)
    u = np.linspace(0, 1, m)
    r = np.interp(u, np.linspace(0, 1, len(radius)), radius)
    t = np.gradient(C, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    x = np.array([1.0, 0, 0]) - t * t[:, :1]
    x /= np.linalg.norm(x, axis=1, keepdims=True)
    y = np.cross(t, x)
    out = [lock(C[:12], r[:12] * 1.7, r[:12] * 1.5 * flat, taper=(1, 1, 1, .9, .6), up=y[:12], tone=.9, rib=0, bed=.5)]
    for i in range(count):
        a = 2 * np.pi * (i + rng.uniform(-.2, .2)) / count + twist * 2 * np.pi * u * rng.uniform(.5, 1.3)
        wob = 1 + loose * np.sin(u * rng.uniform(4, 7) + rng.uniform(0, 6.28)) * u
        off = (x * np.cos(a)[:, None] + y * np.sin(a)[:, None] * flat)
        end = rng.integers(m - 3, m + 1)
        p = C + off * (r * .62 * wob)[:, None]
        k = 2 * np.sin(np.pi / count) * 1.75
        out.append(lock(p[:end], r[:end] * k, r[:end] * .62, taper=(.95, 1, 1.05, 1, .9, .62, .12), up=off[:end], tone=rng.uniform(.93, 1.08), root=.85, bed=.4, rib=.2))
    return out


class Knot(Style):
    """Long hair wound up low on the neck by hand: a few broad turns of unlike size that lie across each other, wider
    than high and flat to the neck, and a strand or two that got away. at: its middle, on the skin."""

    def __init__(self, at, seed, size=1.0, wide=.158, high=.084, deep=.086):
        rng = np.random.default_rng(seed)
        self.at, self.ax, self.seed = np.array(at, float), np.array([wide, high, deep]) * size, seed
        flip = 1 if seed % 2 else -1  # nobody winds it the same way twice

        def turn(way, w, thick, lift=1.0, **kw):
            p, up = self.on(np.array([(x * flip, y) for x, y in way]) * rng.uniform(.96, 1.04, 2), lift)
            return lock(p, w * size * rng.uniform(.94, 1.06), thick * size, up=up, rib=.24, seed=seed, **{**dict(bed=.5, root=.9, tip=.9, tone=rng.uniform(.93, 1.06), taper=(.55, .9, 1, 1.05, 1, .95, .8, .5)), **kw})
        ring = lambda mid, r, a0, a1, tilt=0.0, n=11: [(mid[0] + r0 * np.cos(np.radians(a)) + tilt * r0 * np.sin(np.radians(a)), mid[1] + r0 * np.sin(np.radians(a))) for a, r0 in zip(np.linspace(a0, a1, n), np.interp(np.linspace(0, 1, n), np.linspace(0, 1, len(r)), r))]
        c = [self.at + self.bent(np.array([[x, 0, -.030]]) * [1, 1, size])[0] for x in (-.62 * wide * size, 0, .62 * wide * size)]
        locks = [lock(c, 1.30 * high * size, 2.1 * deep * size, taper=(.7, 1, 1, .7), up=(0, 0, 1), rib=0, bed=.5, tone=.74, root=1, tip=1),
                 # The long way round: under the rest and up over the top, where it goes in
                 turn(ring((.02, -.02), (.80, .82, .76, .70), 148, 420, .10), .074, .058, .84),
                 # What was wound on before that shows above it, tilted the other way
                 turn(ring((-.10, .14), (.62, .70, .64), 200, 20, -.25), .066, .054, .86, tone=.95),
                 # A loop in the middle that goes under the last length
                 turn([(.62, .60), (.22, .74), (-.24, .62), (-.52, .26), (-.50, -.14), (-.22, -.36), (.12, -.30)], .082, .054, .97, tone=1.03),
                 turn([(.34, .42), (.02, .38), (-.20, .14), (-.12, -.16), (.14, -.24)], .056, .046, .96, tone=.96),
                 # and the last length, laid across all that and pushed in below
                 turn([(.92, .58), (.66, .40), (.36, .10), (.10, -.26), (-.22, -.62), (-.46, -.92)], .070, .050, 1.10, tone=1.07),
                 turn([(.86, -.10), (.58, -.34), (.26, -.62), (-.06, -.88)], .050, .044, 1.0, tone=.98)]
        super().__init__(None, locks, size=.0095, fill=.0095, knit=.006)

    def bent(self, q):
        """A neck is round: the further to the side, the further forward."""
        return q - [[0, 0, 1]] * (1.9 * q[:, :1] ** 2)

    def on(self, way, lift=1.0):
        """Places on the knot, given across and up it, and which way is out there."""
        p = spline(np.c_[way, np.zeros(len(way))], 24)[:, :2]
        r = np.linalg.norm(p, axis=1)
        p = p / np.maximum(r / .97, 1)[:, None]
        z = np.sqrt(np.clip(1 - (p ** 2).sum(1), .03, 1)) * lift
        up = np.c_[p[:, 0] / self.ax[0], p[:, 1] / self.ax[1], z / self.ax[2]]
        up /= np.linalg.norm(up, axis=1, keepdims=True)
        return self.at + self.bent(np.c_[p * self.ax[:2] * .80, z * self.ax[2] * .74]), up

    def mesh(self, near, far, under=None, **kw):
        from styles_tied import Coil
        rng, a, out = np.random.default_rng(self.seed + 5), self.ax, []
        side = 1 if self.seed % 2 else -1
        for x, y, drop, bow, w, z in ((.66 * side, -.30, .150, .034, .0085, .10), (-.12 * side, -.55, .060, -.020, .0065, .30)):  # too short to stay in
            u = np.linspace(0, 1, 9)
            p = np.c_[a[0] * x + side * bow * np.sin(np.pi * u * 1.25) - side * .022 * u, a[1] * y - drop * u, a[2] * z - .055 * u + .012 * np.sin(np.pi * u * 1.6)]
            out.append(Coil.tube(None, self.at + self.bent(p), np.tile([0, 0, 1.0], (9, 1)), w * np.interp(u, [0, .3, .7, 1], [1, 1, .7, .1]), 1, 3, 0, 0, .98, rng, flat=.6))
        a, b = super().mesh(near - sum(len(t[1]) for t in out), far, under, **kw)
        base, all_ = 0, [[], [], [], [], []]
        for lev in (a, *out):
            for k, x in enumerate(lev):
                all_[k].append(x + base if k == 1 else x)
            base += len(lev[0])
        return [tuple(np.concatenate(x) for x in all_), b]


KNOT = np.array([.004, 5.302, .218])  # the middle of a knot on the nape: its top is just under the shell of a helmet


def tucked(seed, at=(0, 0, 0), size=1.0, budget=(650, 175), when=None):
    """The length combed down to the nape and wound to a knot there, to go under a helmet. when="nape": only where one sees the nape, not
    in a helmet that shuts there and has the hair inside."""
    return [dict(name="TailBun", hair=Knot(KNOT + at, seed, size), budget=budget, pivot=NAPE, still=True, **({"when": when} if when else {}))]

def links(path, n):
    """The chain a tail swings on, for client/Strand."""
    return [[round(float(x), 3) for x in p] for p in spline(path, n)]


def tie(at, way, r, thick=.045):
    """A cloth band wound round the hair, a little uneven."""
    way = np.array(way, float) / np.linalg.norm(way)
    a = np.cross(way, [1.0, 0, 0])
    a /= np.linalg.norm(a)
    b = np.cross(way, a)
    th = np.linspace(0, 2 * np.pi, 25)
    ring_ = np.array(at) + np.outer(np.cos(th), a) * r + np.outer(np.sin(th), b) * r + np.outer(np.sin(th * 2) * .004, way)
    out = np.outer(np.cos(th), a) + np.outer(np.sin(th), b)
    L = lock(ring_, thick, thick * .75, taper=(1, 1), up=out, rib=.25, root=1, tip=1, bed=.3)
    L["u"] = L["u"] * 0 + 1
    return Style(None, [L], size=.009, fill=0)


def ponytail():
    """Drawn back and tied high, with a full tail that swings. Under a cap it is tied lower and comes
    out through the opening; under everything else it is tied at the nape, clear of the edge."""
    flat = lambda k: Volume([(0, 90, .03 * k), (0, 35, .022), (180, 60, .045 * k), (180, 20, .04 * k), (180, -35, .016), (90, 40, .03 * k), (-90, 40, .03 * k), (110, 0, .02), (-110, 0, .02)], soft=.11, seed=9)
    fall = dict(name="Tail", budget=(1200, 260))

    def made(T, way, path, radius, seed, lift=1.0):
        T, way = np.array(T, float), np.array(way, float) / np.linalg.norm(way)
        cap = lift == .8  # laid flat to the opening, and from there on clear of the cap
        locks = pulled(scalp().at(180, -6, .02), seed, .6) if cap else pulled(T + way * .02, seed, lift)
        return dict(hair=Style(flat(lift), locks, trim=towards(T), apart=neck(T, way) if cap else ()), wisps=True, tails=[
            dict(fall, hair=Style(None, tail([T, *path], radius, seed=seed), size=.013, fill=.02), pivot=T, opts=dict(map="over_strands", chain=links([T, *path], 6))),
            dict(name="Tie", role="tie", hair=tie(T, way, .058), budget=(200, 50), pivot=T, opts=dict(color="3A3F4A", chain=links([T, *path], 6), link=1))])
    up = made((.005, 5.88, .47), (0, .35, 1), [(.015, 5.92, .58), (.03, 5.78, .72), (.03, 5.45, .75), (.0, 5.08, .69), (-.025, 4.78, .66)], (.05, .085, .118, .122, .105, .075, .035), 61)
    cap = made(CAP_GAP + [0, .0, .015], (0, .1, 1), [(.012, 5.60, .60), (.025, 5.44, .70), (.025, 5.15, .70), (0, 4.85, .65), (-.02, 4.58, .64)], (.05, .085, .115, .118, .10, .072, .035), 62, .8)
    low = made(NAPE + [0, 0, .045], (0, -.35, 1), [(.008, 5.24, .46), (.02, 5.08, .535), (.02, 4.85, .56), (0, 4.6, .565), (-.02, 4.36, .575)], (.045, .075, .098, .10, .09, .065, .03), 63, .7)
    # Under a helmet the length is folded away: a small flat knot at the nape and nothing that swings
    return {"open": up, "cap": cap, "hat": low, "lid": dict(hair=Style(flat(.7), pulled(KNOT + [0, .01, .03], 63, .7), trim=towards(KNOT + [0, .01, .03])), budget=(1240, 240), wisps=True, tails=tucked(when="nape", seed=64))}


# ------------------------------------------------------------------ finished parts

# What kinds of headwear there are, as far as hair can tell. Tailor picks the parts by these names.
def _gap(p):
    """Under a cap there is room for hair to gather where the opening is."""
    d = np.linalg.norm((p - CAP_GAP) / [.13, .10, .16], axis=1)
    return .02 + .2 * np.clip(1.25 - d, 0, 1) * np.clip((p[:, 1] - 5.545) / .03, 0, 1)


def _arch(p):
    """How far round from the front, for the opening of a cap worn backwards."""
    return np.abs(np.arctan2(p[:, 0], -p[:, 2] - .12))

def _brow(p):
    """Hair stands a little higher where that opening is; not more, or it shows in the folds of a beanie."""
    return .02 + .003 * np.clip((.5 - _arch(p)) / .15, 0, 1) * np.clip((h.above_hat(p) - .10) / .05, 0, 1)

FITS = {"open": None, "cap": Fit(room=_gap, bare=lambda p: np.linalg.norm((p - CAP_GAP) / [.33, .19, .3], axis=1) < 1), "hat": Fit(room=_brow, bare=lambda p: (_arch(p) < .62) & (h.above_hat(p) < .34)), "lid": Fit()}

# Styles by name. Those with a file of their own are "file.function": it is read when it is needed.
ALL = {"Crop": crop, "Ponytail": ponytail}
FILES = {"Buzz": "short", "Undercut": "short", "SidePart": "short", "Messy": "long", "Waves": "long", "Curls": "curly", "Afro": "curly", "Bun": "tied", "BoxBraids": "braids", "TwinBraids": "braids"}


def find(name):
    """The function that draws a style, or None while it has not been made."""
    if name in ALL:
        return ALL[name]
    import importlib
    try:
        return getattr(importlib.import_module("styles_" + FILES[name]), name.lower(), None)
    except (KeyError, ModuleNotFoundError):
        return None


def build(name, only=None):
    """A style as parts for the pack: one set for a bare head and one for each kind of headwear."""
    import heads as H
    made = find(name)()
    if isinstance(made, Style):
        made = {"open": dict(hair=made)}
    parts = []
    for fit, under in FITS.items():
        if (only and fit not in only) or (fit == "lid" and fit not in made) or made.get(fit) is False:  # helmets take what goes under a hat, and so does what is False
            continue
        one = made.get(fit) or made["open"]
        for m in one.get("more", []):  # what lies on the head beside it, with options of its own
            near, far = m["hair"].mesh(*m["budget"], under=under)
            parts.append(H.lay(near, far, "hair", "SmoothPlastic", when=fit, **m["opts"]))
        if one["hair"] is None:
            continue
        near, far = one["hair"].mesh(*one.get("budget", (4400, 900) if fit == "open" else (1900, 420)), under=under)
        if under is not None:
            far = (under.sink(far[0]), *far[1:])
        parts.append(H.lay(near, far, "hair", "SmoothPlastic", when=fit, map=one.get("map", "over_strands"), **one.get("opts", {})))
        if getattr(one["hair"], "chains", None):  # one sheet from the crown to the tips, that swings further down
            parts[-1].opts.update(chains=[[[round(float(x), 3) for x in p] for p in c] for c in one["hair"].chains])
            parts[-1].grip = one["hair"].grip(near[0])
        if one.get("wisps"):  # single hairs along its edge, for the near level
            edge = wisps(one["hair"], near, getattr(one["hair"], "fit", under), **(one["wisps"] if isinstance(one["wisps"], dict) else {}))
            if edge:
                parts.append(H.lay(edge, None, "hair", "SmoothPlastic", when=fit, map="wisps"))
        for t in one.get("tails", []):
            near, far = t["hair"].mesh(*t.get("budget", (1300, 320)))
            # A second piece of the same head of hair hangs from nothing: it is fitted to a face as the first is
            hung = {} if t.get("still") else {"pivot": [round(float(x), 4) for x in t["pivot"]]}
            parts.append(H.lay(near, far, t.get("role", "hair"), "SmoothPlastic", when=t.get("when", fit), name=t["name"], **hung, **t.get("opts", {"map": "over_strands"})))
    return parts
