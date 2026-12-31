"""Hair that has grown: Messy to the collar, Waves past the shoulders."""
from copy import copy
import bpy
import numpy as np
import trimesh
from scipy.spatial import cKDTree
import cloth
import make as mk
import studio as st
from human import above_hat
from hair import LINE, CORE, G, guide, polar, press, scalp, spline
from styles import CAP_GAP, NAPE, links, tucked
from tress import DEEP, Fit, Style, Volume, combed, lock

SIZE = .013
WISP = (.6, .88, 1, 1.05, 1.05, 1.01, .95, .87, .77, .66, .55, .45, .36, .29, .24, .12)  # thins out over the last third, as hair does


def clump(points, wide, thick, seed, n=3, bend=0.0, tone=1.0, bed=.42, m=16, taper=WISP, tight=.14, roll=7):
    """Strands that leave the head side by side and draw together towards one end. Each stops a little
    sooner or later than the next, so the end is a wisp. bend: studs the end curves to its left or right."""
    rng = np.random.default_rng(seed)
    g = guide(*points)
    run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(g[:, :3], axis=0), axis=1))]
    w = np.linspace(0, 1, m)
    path = press(spline(g[:, :3], m), np.interp(w, run / run[-1], g[:, 3]))
    t = np.gradient(path, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    up = scalp().gap(path)[1]
    side = np.cross(t, up)
    side /= np.linalg.norm(side, axis=1, keepdims=True)
    path = path + side * (bend * np.maximum(w - .5, 0) ** 2 * 4)[:, None]
    tone = tone * rng.uniform(.95, 1.05)
    ends = np.r_[1, rng.uniform(.84, .97, n - 1)]
    body = np.array([.9, 1, 1, 1.05, 1.25, 1.6, 1.9])  # the end stays round while it gets narrow
    out = []
    for i, s in enumerate(np.r_[0, np.resize([-1, 1, -.55, .55], n - 1)]):
        reach = s * wide * .34 * np.interp(w, [0, .45, 1], [1, 1, tight]) * rng.uniform(.85, 1.15)
        q = path + side * reach[:, None] + up * (thick * (.10 * abs(s) + rng.uniform(-.1, .22) * w))[:, None]
        k = w * (m - 1) * ends[i]
        q = np.stack([np.interp(k, np.arange(m), q[:, c]) for c in range(3)], 1)
        out.append(lock(q, wide * rng.uniform(.60, .74) * (1 if i else 1.15), thick * rng.uniform(.8, 1.05) * body, tone=tone * rng.uniform(.96, 1.05), roll=roll * rng.uniform(-1, 1), bed=bed, taper=taper, seed=seed + i))
    return out


def clumps(rows, thick, seed, **kw):
    """rows: (points, width, bend) and, where one is given, how many strands."""
    return [l for i, (p, wide, bend, *n) in enumerate(rows) for l in clump(p, wide, thick, seed * 100 + i * 7, bend=bend, **{**kw, **({"n": n[0]} if n else {})})]


def sheet(rows, count, wide, thick, seed, reach=.8, tone=.96):
    """What lies under clumps drawn from `rows`: the same way, closed, cut in one line a little shorter."""
    m = max(len(r[0]) for r in rows)
    even = []
    for r in rows:
        g = guide(*r[0])
        even.append(np.c_[spline(g[:, :3], m), np.interp(np.linspace(0, 1, m), np.linspace(0, 1, len(g)), g[:, 3] * .9)])
    return combed(even, count, wide, thick, seed, length=(reach - .015, reach + .015), jitter=.004, vary=.06, m=10, taper=(.6, 1, 1, 1, 1, 1, 1, .95, .8, .4), bed=.5, tone=tone)


class Fine(Style):
    """A style that spends its triangles where locks end: a wisp against skin shows every corner, the crown does not."""

    def mesh(self, near, far, under=None, soften=2):
        if self.volume is not None:
            return self._cut(under, soften, (near, .03), (far, .01))
        # From afar a length is one body: slits would leave folds once it has so few triangles
        plain = copy(self)
        plain.size, plain.fill = self.size * 1.6, self.fill * 2
        return self._cut(under, soften, (near, .03)) + plain._cut(under, 6, (far, .003))

    def _cut(self, under, soften, *levels):
        v, f = self._solid(under)
        m = trimesh.Trimesh(v, f, process=False)
        trimesh.smoothing.filter_taubin(m, iterations=soften * 2)
        v = np.array(m.vertices)
        g = scalp().near_gap(v)[0] if self.volume is not None else np.ones(len(v))
        keep = (g[f] > DEEP * .75).any(1) | (v[f][:, :, 1] < 5.12).all(1)
        if under is not None:
            keep &= ~under.hides(v[f].mean(1))
        f = f[keep]
        if self.volume is not None:  # leaves inside the head behind
            part = trimesh.graph.connected_component_labels(trimesh.graph.face_adjacency(f), node_count=len(f))
            out = np.zeros(part.max() + 1)
            np.maximum.at(out, part, g[f].max(1))
            f = f[out[part] > .008]
        else:  # the tip of a lock that got too thin on its way and hangs in the air
            part = trimesh.graph.connected_component_labels(trimesh.graph.face_adjacency(f), node_count=len(f))
            f = f[part == np.bincount(part).argmax()]
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        v, f = v[ids], inv.reshape(-1, 3)
        n = mk.normals(v, f)
        tips = np.concatenate([l["p"][int(len(l["p"]) * .78):] for l in self.locks])
        care = np.exp(-(cKDTree(tips).query(v)[0] / .05) ** 2)
        # Ends that lie in the hair need no more than the rest of it: only those by the skin, or clear of the head
        care *= np.clip(1.6 - np.abs(g[ids] - .02) / .03, 0, 1) if self.volume is not None else 1
        if self.cut is not None:  # a fine line needs small triangles all along it
            care = np.maximum(care, np.exp(-(self.cut.off(v) / .035) ** 2))
        if under is not None and under.bare and getattr(self, "window", 0):  # a smooth piece that shows by itself in the opening of a cap must not be thinned to nothing
            care = np.maximum(care, self.window * under.bare(v))
        out = []
        for many, k in levels:
            a, b = thinned(v, f, many, care, k)
            nn, = mk.onto(v, f, a, n)
            nn /= np.maximum(np.linalg.norm(nn, axis=1, keepdims=True), 1e-9)
            out.append(self._dress(a, b, nn, under))
        return out


def thinned(v, f, count, care, k):
    """make.fewer, sparing the places where care is near 1. k: how much; with too much of it the rest cannot give enough."""
    if len(f) <= count:
        return v, f
    if k < 1e-4:
        return mk.fewer(v, f, count)
    o = st.mesh("d", v, f)
    group = o.vertex_groups.new(name="care")
    step_ = np.round(care * 8).astype(int)
    for s in range(1, 9):
        if (step_ == s).any():
            group.add(np.flatnonzero(step_ == s).tolist(), s / 8, "REPLACE")
    m = o.modifiers.new("d", "DECIMATE")
    m.ratio, m.use_collapse_triangulate = count / len(f), True
    m.vertex_group, m.vertex_group_factor, m.invert_vertex_group = group.name, k, True
    cloth.apply(o)
    out = mk.of(o)
    bpy.data.objects.remove(o)
    return out if len(out[1]) < count * 1.03 else thinned(v, f, count, care, k / 4)


class Under(Fine):
    """A style that says itself how a hat sits on it, where the common way presses it too much or too little."""

    def __init__(self, style, fit):
        self.__dict__.update(style.__dict__)
        self.fit = fit
        # Locks that stand well over their volume have to be pressed for their own height, where the hat is
        phi, el = np.radians(np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij"))
        tall = np.interp(np.degrees(np.abs(phi)), [30, 60, 90, 120], [.065, .11, .11, .10])
        rise = above_hat(CORE + .5 * np.stack([np.sin(phi) * np.cos(el), np.sin(el), -np.cos(phi) * np.cos(el)], -1).reshape(-1, 3)).reshape(phi.shape)
        self.volume = copy(style.volume)
        self.volume.high = np.maximum(style.volume.high, tall * np.clip(rise / .1 + 1.8, 0, 1))

    def mesh(self, near, far, under=None, soften=2):
        return super().mesh(near, far, self.fit, soften)


class Low(Fit):
    """A fit for headwear that comes a little below the line all hats sit on: a cuff, a brim. Hair may
    only spring back once it is clear of that too."""

    def limit(self, p):
        return self.room(p) + self.spring * np.maximum(-.045 - self.rim(p), 0) ** 1.15


def opening(at, size, visor, room=0.0, brow=.03, wide=7, ear=0.0, close=.62):
    """Hair shows in the opening of a cap: where it is left standing, and how far it may swell there.
    brow: a fringe keeps this much more of its body as soon as it is clear of the rim. visor: at what
    angle its ends are, where hair has to lie closer (close), over so many degrees (wide) to either side. ear: how much further
    than the rest hair stands off where it lies over the ears."""
    at, size = np.array(at), np.array(size)
    inside = lambda p, k: np.linalg.norm((p - at) / (size * k), axis=1)

    def left(p):
        under, front = np.maximum(-.015 - above_hat(p), 0), np.clip(-p[:, 2] / .15 - 2.3, 0, 1)
        ends = np.clip(2 - np.abs(np.abs(polar(p)[0]) - visor) / wide, 0, 1) * np.clip(4 - under / .06, 0, 1)
        return .02 + room * np.clip(2 - 2 * inside(p, .6), 0, 1) + brow * np.clip((under - .01) / .04, 0, 1) * front - close * under ** 1.15 * ends \
            + ear * np.clip(1.7 - np.abs(np.abs(polar(p)[0]) - 92) / 16, 0, 1) * np.clip(under / .09, 0, 1) ** 1.5
    return dict(bare=lambda p: inside(p, 1) < 1, room=left)

BEHIND = opening(CAP_GAP, (.33, .19, .3), 57, .03)
BEFORE = opening((0, 5.98, -.62), (.33, .15, .3), 124, wide=9)  # a cap worn backwards has it over the brow

# ------------------------------------------------------------------ Messy

# Grown over the neck: cut there in a loose line of its own, for ends that hang free of it are thorns
SHAG = np.r_[LINE[LINE[:, 0] < 108], [(112, -26), (124, -38), (138, -46), (155, -50), (180, -51)]]


def messy():
    """Grown out and cut in layers: from a loose part it falls across the brow in separate locks, goes over the ears,
    and stands away in short pieces down the back, every one with an end of its own."""
    vol = Volume([(0, 90, .085), (0, 70, .085), (0, 40, .055), (50, 50, .060), (-50, 50, .065), (180, 74, .085), (180, 50, .06), (180, 25, .040), (180, 0, .028), (180, -35, .018),
                  (75, 40, .055), (70, 20, .042), (-70, 30, .050), (95, 20, .042), (-95, 15, .042), (125, 20, .036), (-125, 20, .036), (125, -20, .022), (-125, -20, .022), (62, 5, .020), (-62, 5, .022), (-60, 18, .036), (60, 18, .032)], line=SHAG, wave=1.0, soft=.05, seed=6)
    # Every lock has its shade: that and the step at its end is what sets it off from the next
    def layer(rows, thick, seed, tones, **kw):
        return [l for k, r in enumerate(rows) for l in clumps([r], thick, seed * 10 + k, tone=tones[k % len(tones)], **kw)]
    # Down the back one flow from the whorl, drifting a little to its right and back, in short locks that end at every
    # height: each lies on the next and its point shows on it. The longest part on the neck
    down = [[(102, 78, .105), (112, 60, .112), (118, 38, .098), (122, 14, .078), (117, -8, .062), (114, -24, .042), (117, -37, .026)],
            [(118, 80, .105), (130, 60, .118), (138, 36, .106), (143, 10, .086), (138, -16, .066), (133, -36, .046), (136, -51, .028)],
            [(142, 80, .105), (150, 60, .120), (158, 36, .110), (164, 8, .090), (160, -20, .070), (155, -42, .048), (158, -58, .030)],
            [(168, 80, .105), (171, 60, .122), (178, 36, .112), (186, 8, .092), (184, -22, .072), (179, -46, .048), (181, -62, .030)],
            [(196, 80, .105), (193, 60, .120), (198, 36, .110), (208, 8, .090), (207, -20, .070), (201, -42, .048), (203, -58, .030)],
            [(222, 80, .105), (214, 60, .118), (217, 36, .106), (226, 10, .086), (226, -16, .066), (221, -36, .046), (223, -50, .028)],
            [(246, 80, .105), (238, 60, .112), (236, 38, .098), (243, 14, .078), (244, -8, .062), (240, -24, .042), (240, -37, .026)]]
    # What lies under the locks reaches nearly as high as they do, or a slit between two of them looks like a hole
    low = [([(q, e, y * np.interp(e, [-30, -5, 45, 75], [.70, 1.05, 1.08, .80])) for q, e, y in r], 0, 0) for r in down]
    turned = lambda up, aside: [guide(*[(q + a, e, y * .78 + u) for (q, e, y), u, a in zip(r, up, aside)]) for r in down]
    point = dict(taper=(.5, .85, 1.0, 1.06, 1.08, 1.04, .96, .82, .62, .38, .12), m=14, rib=.16, vary=.3, roll=14)
    p = sheet(low, 22, .16, .034, 29, .86, .80)
    p += combed(turned([.0] * 5 + [.004, .012], [0] * 7), 12, .170, .040, 61, jitter=.012, length=(.82, 1.02), tone=.86, bed=.40, **point)
    p += combed(turned([0, .010, .020, .028, .036, .044, .044], [0, 0, -2, -6, -14, -20, -20]), 12, .155, .046, 62, jitter=.012, length=(.58, .78), tone=1.0, bed=.20, **point)
    p += combed(turned([.01, .028, .046, .056, .058, .058, .058], [0, 2, 5, 12, 19, 22, 22]), 12, .150, .044, 63, jitter=.012, length=(.38, .56), tone=1.12, bed=.16, **point)
    # Over the ears: the front of each side lies on the temple and hides nothing behind it
    p += layer([([(34, 38, .040), (48, 28, .044), (60, 15, .036), (68, 1, .030), (72, -13, .020)], .15, .0),
                ([(30, 48, .050), (52, 38, .046), (72, 22, .050), (84, 8, .054), (94, -5, .056)], .18, -.04),
                ([(32, 62, .085), (62, 50, .085), (84, 31, .082), (97, 11, .080), (103, -9, .072), (103, -25, .060)], .19, .04),
                ([(44, 72, .10), (80, 56, .105), (100, 34, .095), (112, 12, .086), (122, -8, .078), (136, -21, .078)], .17, -.05)], .046, 22, (.90, 1.0, .92, .84))
    p += layer([([(-30, 40, .045), (-46, 30, .050), (-58, 18, .042), (-66, 3, .032), (-70, -14, .020)], .17, .0),
                ([(-26, 54, .085), (-50, 42, .090), (-68, 26, .074), (-80, 9, .064), (-88, -7, .058)], .19, .04),
                ([(-34, 68, .11), (-66, 52, .110), (-86, 32, .095), (-98, 11, .086), (-104, -12, .076), (-100, -27, .062)], .20, -.05),
                ([(-60, 78, .115), (-88, 58, .112), (-104, 35, .100), (-115, 11, .090), (-126, -8, .080), (-141, -18, .080)], .18, .05)], .046, 23, (.90, 1.0, .92, .84))
    # Tousled over the top: short pieces that cross each other and do not lie down
    p += layer([([(150, 80, .115), (76, 82, .155), (34, 70, .17), (24, 56, .155), (30, 44, .125)], .13, -.05, 2),
                ([(-160, 78, .115), (-62, 84, .16), (-18, 70, .175), (-20, 55, .16), (-36, 42, .125)], .15, .06, 2),
                ([(-140, 74, .115), (-82, 76, .16), (-54, 62, .165), (-60, 46, .150), (-76, 33, .138)], .13, -.06, 2),
                ([(80, 80, .115), (62, 68, .15), (74, 52, .150), (92, 38, .140), (106, 27, .142)], .14, .07, 2),
                ([(40, 80, .12), (112, 78, .155), (140, 68, .165), (152, 54, .160), (148, 41, .152)], .13, -.08, 2),
                ([(-30, 80, .12), (-122, 78, .155), (-160, 68, .168), (-174, 55, .165), (-166, 42, .155)], .14, .08, 2),
                ([(-70, 78, .12), (-118, 66, .165), (-134, 52, .152), (-140, 39, .150)], .12, -.06, 2)], .046, 27, (1.12, 1.0, 1.06))
    # The fringe falls from the part to either side in locks of unlike length and lies on the brow
    aside = [([(150, 82, .10), (34, 72, .115), (36, 53, .082), (42, 35, .038), (51, 18, .026), (57, 4, .018)], .17, .02),
             ([(150, 84, .10), (20, 70, .125), (21, 53, .100), (25, 38, .052), (33, 25, .032), (43, 13, .022)], .16, .03)]
    brow = [([(165, 84, .10), (12, 69, .14), (11, 52, .125), (8, 38, .082), (2, 27, .050), (-7, 19, .030)], .13, .03),
            ([(170, 84, .10), (5, 68, .145), (2, 50, .13), (-4, 35, .084), (-13, 20, .050), (-25, 8, .030)], .20, .02, 4),
            ([(-175, 84, .10), (-6, 68, .145), (-11, 50, .13), (-18, 34, .084), (-27, 21, .052), (-34, 13, .034)], .15, -.02),
            ([(-165, 84, .10), (-16, 68, .145), (-24, 50, .125), (-32, 33, .082), (-41, 16, .050), (-50, 1, .030)], .21, .02, 4),
            ([(-150, 84, .10), (-26, 68, .135), (-38, 48, .11), (-49, 30, .072), (-57, 13, .046), (-62, -3, .028)], .18, .0)]
    # A hat keeps the brow clear: only what grows at the temple comes out from under it, and lies there
    under = p + layer([([(-150, 84, .10), (-34, 66, .12), (-49, 46, .09), (-58, 28, .052), (-63, 12, .034), (-66, -5, .020)], .17, .0),
                       ([(150, 82, .10), (34, 72, .115), (42, 53, .090), (52, 34, .050), (59, 16, .032), (64, 0, .020)], .16, .0)], .038, 32, (.96,), tight=.05)
    p += sheet(aside, 7, .14, .032, 31, .80, .93) + sheet(brow, 17, .15, .034, 28, .82, .90) + layer(aside + brow, .040, 25, (1.0, .94, 1.04))
    free = lambda phi, q: .05 + .35 * np.clip((124 - np.abs(phi)) / 10, 0, 1)
    hair = Fine(vol, p, size=SIZE, fill=.017, knit=.007, trim=free)
    hatted = Fine(vol, under, size=SIZE, fill=.020, knit=.007, trim=free)
    return {"open": dict(hair=hair), "cap": dict(hair=Under(hatted, Fit(spring=.7, **BEHIND))), "hat": dict(hair=Under(hatted, Low(spring=.65, **BEFORE)))}

# ------------------------------------------------------------------ Waves

def swell(path, seed, size=.075, start=6.0):
    """Bends a path into long, lazy waves. Where the crests lie depends on how high one is and, a little,
    on which side of the head, so that neighbours lie into each other and a wave runs on round the head."""
    rng = np.random.default_rng(seed)
    y, a = path[:, 1], np.arctan2(path[:, 0], -(path[:, 2] + .1))
    h = np.linspace(4.0, 6.2, 89)
    turns = np.r_[0, np.cumsum(np.diff(h) / np.interp(h, [4.2, 4.8, 5.3, 5.9], [.80, .92, .98, 1.0])[1:])]  # from crest to crest
    beat = 2 * np.pi * np.interp(y, h, turns) + .9 * np.sin(2 * a + .7) + .5 * np.sin(a - .4) + rng.uniform(-.28, .28)
    amp = size * rng.uniform(.8, 1.2) * np.interp(y, [4.2, 4.6, 5.3, start - .25, start], [.75, 1, 1, .4, 0])
    out = np.stack([path[:, 0], 0 * y, path[:, 2] + .12], 1)
    out /= np.maximum(np.linalg.norm(out, axis=1, keepdims=True), 1e-6)
    side = np.cross(out, [0, 1.0, 0])
    return path + side * (np.sin(beat) * amp)[:, None] + out * (np.cos(beat + .5) * amp * .5)[:, None], beat


FALL = (.6, .95, 1, 1.03, 1.05, 1.04, 1, .92, .78, .60, .42, .26, .12)


def flowing(rows, count, wide, thick, seed, size=.075, ends=(.88, 1.06), m=30, vary=.18, jitter=.012, tone=1.0, turn=12, taper=FALL, start=6.0, bed=.4, groups=(), tight=.72, **kw):
    """`count` waving locks between rows of guide points, side by side. groups: where, from the first row (0)
    to the last (1), the hair comes apart towards its ends; what lies between two such places draws together."""
    rng = np.random.default_rng(seed)
    g = np.array(rows)
    s = np.linspace(0, 1, 80)

    def way(x, u):
        i = min(int(x), len(g) - 2)
        c = g[i] * (1 - (x - i)) + g[i + 1] * (x - i)
        p = spline(c[:, :3], 80)
        p = np.stack([np.interp(u, np.r_[s, 1.15], np.r_[p[:, j], p[-1, j] + (p[-1, j] - p[-4, j]) * .15 * 79 / 3]) for j in range(3)], 1)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(c[:, :3], axis=0), axis=1))]
        return p, np.interp(np.minimum(u, 1), run / run[-1], c[:, 3])
    edges = np.r_[0, groups, 1]
    reach = rng.uniform(.90, 1.06, len(edges))  # how long each group is
    out = []
    for k in range(count):
        f = np.clip((k + .5 + rng.uniform(-.2, .2)) / count, 0, 1)
        n = np.searchsorted(edges[1:-1], f)
        u = np.linspace(0, 1, m) * min(rng.uniform(*ends) * (reach[n] if len(groups) else 1), 1.12)
        p, up = way(f * (len(g) - 1), u)
        if len(groups):
            k_ = tight * np.clip((u - .5) / .5, 0, 1)[:, None] ** 1.4
            p = p * (1 - k_) + way((edges[n] + edges[n + 1]) / 2 * (len(g) - 1), u)[0] * k_
        drift = np.cumsum(rng.normal(size=(5, 3)) * jitter * .7, axis=0)
        p = p + np.stack([np.interp(u, np.linspace(0, 1, 5), drift[:, j] - drift[0, j]) for j in range(3)], 1)
        p = press(p, np.maximum(up, .004))
        p, beat = swell(p, seed * 31 + k, size, start)
        w = wide * rng.uniform(1 - vary, 1 + vary)
        out.append(lock(p, w, thick * rng.uniform(.88, 1.12), taper=taper, tone=tone * rng.uniform(.93, 1.07), roll=turn * np.sin(beat + rng.uniform(-.4, .4)) * np.interp(p[:, 1], [5.4, 5.8], [1, 0]), bed=bed, seed=seed + k, **kw))
    return out


def lengths(seed=45):
    """The long lengths under the upper hair: one down the back from ear to ear, one in front of each
    shoulder. They begin well inside it and wave in step with it, so there is no place where one ends and
    the other starts."""
    A = lambda x, y, z: ("at", x, y, z)

    def made(name, rows, count, wide, thick, seed, chain, budget, **kw):
        rows = G(*rows)
        # A plain layer close behind keeps one from looking through between the locks
        inner = [r - np.c_[(r[:, :3] + [0, 0, .12]) * [1, 0, 1], r[:, 3] * 0] * .045 for r in rows]
        locks = flowing(inner, max(count * 2 // 3, 5), wide * 1.2, thick, seed + 53, tone=.9, taper=(.3, .7, 1, 1, 1, 1, 1, .95, .85, .65, .4, .15), **{**kw, "ends": (.84, .90)})
        locks += flowing(rows, count, wide, thick * np.array([1, 1, 1, 1.2, 1.9]), seed, tone=1.05, tip=1.05, taper=(.3, .65, .95, 1, 1.03, 1.03, 1, .95, .87, .76, .62, .49, .38, .28, .19, .10), **kw)
        return dict(name=name, budget=budget, pivot=np.array(chain[0], float), opts=dict(map="over_strands", chain=links(chain, len(chain)), loose=.35), hair=Fine(None, locks, size=SIZE, fill=.065, knit=.018))
    half = lambda s: [(A(s * x0, 5.44, z0), A(s * x1, 5.16, z1), A(s * x2, 4.92, z2), A(s * x3, 4.60, z3), A(s * x4, y, z4)) for x0, z0, x1, z1, x2, z2, x3, z3, x4, z4, y in
                      [(.44, -.03, .51, .055, .55, .20, .49, .43, .36, .54, 4.30), (.375, .135, .44, .26, .455, .40, .39, .53, .27, .60, 4.22), (.215, .285, .24, .432, .25, .522, .215, .585, .15, .64, 4.18)]]
    back = half(-1) + [(A(.00, 5.44, .30), A(.00, 5.12, .46), A(.00, 4.84, .56), A(.00, 4.52, .62), A(.01, 4.16, .645))] + half(1)[::-1]
    front = lambda s, long: [(A(s * .38, 5.42, -.39), A(s * .39, 5.14, -.475), A(s * .375, 4.86, -.55), A(s * .345, 4.58, -.62), A(s * .36, 4.32 + long, -.655)),
                             (A(s * .43, 5.42, -.26), A(s * .46, 5.14, -.36), A(s * .47, 4.86, -.49), A(s * .44, 4.58, -.60), A(s * .41, 4.27 + long, -.65)),
                             (A(s * .46, 5.42, -.10), A(s * .525, 5.18, -.14), A(s * .575, 4.92, -.26), A(s * .55, 4.64, -.46), A(s * .47, 4.36 + long, -.58))]
    return [made("Tail", back, 17, .21, .066, seed, [(0, 5.36, .28), (0, 5.10, .44), (0, 4.86, .52), (0, 4.6, .58), (0, 4.36, .62), (0, 4.16, .64)], (1400, 280), groups=(.25, .50, .74), tight=.93, ends=(.95, 1.03)),
            made("TailL", front(-1, 0), 8, .20, .062, seed + 1, [(-.42, 5.34, -.28), (-.45, 5.08, -.38), (-.465, 4.82, -.50), (-.45, 4.56, -.60), (-.42, 4.30, -.64)], (800, 190), ends=(.84, 1.06), groups=(.6,), tight=.5),
            made("TailR", front(1, .12), 8, .20, .062, seed + 2, [(.42, 5.34, -.28), (.45, 5.08, -.38), (.465, 4.84, -.49), (.45, 4.62, -.58), (.42, 4.42, -.63)], (760, 180), ends=(.84, 1.06), groups=(.45,), tight=.5)]


def gathered(seed):
    """Every lock drawn back flat over the ears and down to the nape."""
    at, out = NAPE + [0, 0, -.03], []
    rows = [[(178, 22), (177, 6), (176, -10), (177, -24)], [(6, 34), (62, 46), (112, 30), (146, -4)], [(24, 29), (62, 36), (106, 20), (141, -12)], [(40, 25), (68, 27), (102, 12), (136, -19)], [(51, 13), (70, 18), (100, 6), (131, -25)],
            [(60, 0), (75, 10), (99, 1), (127, -30)], [(108, -12), (118, -20), (134, -31), (150, -37)], [(120, -33), (130, -37), (143, -40), (158, -42)], [(152, -45), (158, -45), (164, -45), (170, -44)]]
    for s in (-1, 1):
        g = G(*[((s * a[0], a[1], .004), (s * b[0], b[1], .02), (s * c[0], c[1], .026), (s * d[0], d[1], .03), ("at", *(at + [s * .012, 0, 0]))) for a, b, c, d in rows])
        out += combed(g, 17, .10, .026, seed + s, jitter=.006, length=(1, 1), vary=.12, m=11, taper=(.5, 1, 1.05, 1, .8, .6, .45), bed=.5, root=.88, tip=.85)
    return out


def waves():
    """Long and loose, from a soft part a little off the middle. All round the brow the hair rises from its
    roots and falls to either side; at the shoulders it goes on in front of them and down the back, and swings."""
    A = lambda x, y, z: ("at", x, y, z)
    vol = Volume([(0, 90, .085), (10, 34, .012), (11, 48, .03), (12, 64, .05), (28, 38, .02), (-10, 38, .02), (45, 34, .025), (-32, 34, .025), (38, 50, .07), (-24, 50, .07), (45, 62, .10), (-30, 62, .10), (180, 60, .10), (180, 25, .095), (180, -10, .085), (180, -40, .055),
                  (80, 45, .095), (-80, 45, .095), (80, 20, .09), (-80, 20, .09), (90, 0, .09), (-90, 0, .09), (125, 10, .095), (-125, 10, .095), (125, -25, .06), (-125, -25, .06), (58, 14, .035), (-58, 14, .035), (62, -4, .02), (-62, -4, .02)], soft=.09, seed=8)

    def side(s, x):
        """Rows from the brow to the middle of the back. x: how far the part is off the middle, on this side."""
        roots = [((x + s * 2, 29.5, .003), (s * 16, 38, .03), (s * 34, 43, .06), (s * 52, 29, .07), (s * 62, 3, .075), A(s * .385, 5.38, -.42), A(s * .395, 5.12, -.48), A(s * .41, 4.90, -.545)),
                 ((s * 28, 28.4, .003), (s * 36, 35, .022), (s * 48, 32, .045), (s * 58, 16, .058), (s * 65, -4, .066), A(s * .405, 5.36, -.38), A(s * .425, 5.12, -.44), A(s * .44, 4.92, -.51)),
                 ((s * 46, 21, .003), (s * 52, 21, .018), (s * 59, 13, .036), (s * 65, 0, .05), (s * 70, -12, .056), A(s * .425, 5.34, -.33), A(s * .45, 5.10, -.40), A(s * .47, 4.92, -.47))]
        over = [((x + s * 1, 31, .005), (s * 17, 43, .05), (s * 38, 49, .095), (s * 56, 33, .11), (s * 65, 5, .105), A(s * .425, 5.38, -.42), A(s * .415, 5.12, -.475), A(s * .39, 4.88, -.54)),
                ((x + s * 1, 42, .010), (s * 25, 54, .09), (s * 53, 53, .125), (s * 71, 32, .125), (s * 78, 5, .125), A(s * .49, 5.36, -.30), A(s * .485, 5.10, -.37), A(s * .47, 4.88, -.47)),
                ((x + s * 1, 54, .015), (s * 38, 63, .12), (s * 73, 56, .135), (s * 89, 33, .13), (s * 93, 5, .135), A(s * .525, 5.36, -.17), A(s * .535, 5.12, -.20), A(s * .54, 4.90, -.29)),
                ((x + s * 1, 66, .02), (s * 58, 71, .125), (s * 95, 58, .135), (s * 107, 34, .125), (s * 109, 4, .135), A(s * .51, 5.34, .0), A(s * .55, 5.12, .03), A(s * .575, 4.90, .10)),
                ((x + s * 3, 75, .03), (s * 100, 73, .13), (s * 121, 57, .135), (s * 127, 33, .125), (s * 128, 3, .135), A(s * .455, 5.32, .22), A(s * .48, 5.04, .33), A(s * .467, 4.77, .428)),
                ((x + s * 20, 80, .04), (s * 123, 72, .135), (s * 136, 55, .138), (s * 140, 32, .13), (s * 141, 3, .137), A(s * .375, 5.31, .34), A(s * .385, 5.01, .44), A(s * .368, 4.75, .508)),
                ((x + s * 40, 83, .05), (s * 146, 71, .135), (s * 150, 53, .135), (s * 152, 31, .13), (s * 153, 3, .135), A(s * .255, 5.30, .395), A(s * .255, 4.98, .505), A(s * .243, 4.735, .574)),
                ((s * 165, 87, .06), (s * 180, 71, .135), (s * 180, 53, .135), (s * 180, 31, .13), (s * 180, 3, .135), A(0, 5.28, .45), A(0, 4.96, .555), A(0, 4.70, .62))]
        return G(*roots), G(*over)
    # Behind the locks one sees a plain layer that rests on the shoulder, so that one never looks through to the neck
    low = [((s * a, 14, .05), (s * a, -12, .055), A(s * x, 5.30, z), A(s * x * 1.05, 5.10, z * 1.08), A(s * x * 1.09, y, z * 1.18)) for s, a, x, z, y in
           [(1, 70, .39, -.36, 4.92), (1, 84, .43, -.24, 4.90), (1, 98, .465, -.10, 4.86), (1, 112, .465, .06, 4.86), (1, 128, .37, .19, 4.90), (1, 145, .25, .28, 4.88), (1, 163, .12, .34, 4.86), (1, 180, 0, .36, 4.86),
            (-1, 163, .12, .34, 4.86), (-1, 145, .25, .28, 4.88), (-1, 128, .37, .19, 4.90), (-1, 112, .465, .06, 4.86), (-1, 98, .465, -.10, 4.86), (-1, 84, .43, -.24, 4.90), (-1, 70, .39, -.36, 4.92)]]
    p = flowing(G(*low), 20, .25, .055, 41, size=.02, ends=(.98, 1.01), tone=.88, taper=(.7, 1, 1, 1, 1, 1, .9, .5), m=14)
    for s, seed in ((1, 42), (-1, 43)):
        roots, over = side(s, 9)
        p += flowing(roots, 7, .15, np.array([.02, .045, .06, .055, .036]), seed, ends=(.80, .94), tip=.96)
        # Thin and at an end where the lengths come out from under it, or there is a ledge
        p += flowing(over, 16, .20, .070 * np.array([1, 1, 1, 1, .9, .62, .42]), seed + 10, ends=(.96, 1.03), groups=(.15, .31, .43), tight=.1, tip=.96)
    top = Fine(vol, p, size=SIZE, fill=.04, knit=.018)
    # Under a helmet it is gathered low, folded up and pinned, so that nothing hangs out
    flat = Volume([(0, 90, .03), (12, 50, .012), (0, 35, .018), (180, 60, .035), (180, 20, .035), (180, -35, .016), (90, 40, .03), (-90, 40, .03), (110, 0, .024), (-110, 0, .024)], soft=.09, seed=9)
    return {"open": dict(hair=top, tails=lengths(), budget=(4000, 850)),
            "cap": dict(hair=Under(top, Fit(spring=.7, soft=2.2, **opening(CAP_GAP, (.33, .19, .3), 57, .03, ear=.05))), tails=lengths(), budget=(2300, 500)),
            "hat": dict(hair=Under(top, Low(spring=.8, soft=2.2, **opening((0, 5.98, -.62), (.33, .15, .3), 124, wide=16, ear=.05, close=.4))), tails=lengths(), budget=(2300, 500)),
            "lid": dict(hair=Style(flat, gathered(47), size=SIZE), budget=(1340, 300), tails=tucked(48))}
