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
from styles import CAP_GAP, NAPE, tucked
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


LINKS = (5.56, 5.31, 5.06, 4.81, 4.55, 4.28)  # how high the links of the chains begin that long hair swings on


class Curtain(Fine):
    """One sheet of hair from the crown to its tips. chains: the ways down it that swing, side by side from the
    front of one shoulder round the back to the other. No part of it is laid on another, so there is nowhere
    for it to begin; it only comes apart where a shoulder divides it. part: for each lock whether it
    goes in front of a shoulder (-1, 1) or down the back (0)."""

    def __init__(self, *a, chains, part, **kw):
        super().__init__(*a, **kw)
        self.chains, self.part = [np.array(c) for c in chains], np.array(part)

    def grip(self, v):
        """What moves each point: at most four bones, and how much of each, summing to 255. Bone 0 is the head."""
        n, N = len(LINKS) - 1, len(self.chains)
        y = v[:, 1]
        # Which chains it hangs between
        at = np.stack([np.stack([np.interp(-y, -c[:, 1], c[:, j]) for j in (0, 2)], 1) for c in self.chains], 1)
        q = v[:, None, [0, 2]] - at[:, :-1]
        way = np.diff(at, axis=1)
        t = np.clip((q * way).sum(2) / (way ** 2).sum(2), 0, 1)
        off = np.linalg.norm(q - way * t[..., None], axis=2)
        k = off.argmin(1)
        u = k + t[np.arange(len(v)), k]
        own = self.part[self.L["id"][self.tree.query(v, k=5)[1]]]  # the part of most of the nearest locks: -1 front, 0 back, 1 front
        side = np.sign(np.round(own.mean(1)))
        shut = np.where(side < 0, 0, np.where(side > 0, N - 1, np.clip(u, 1, N - 2)))
        g = np.clip((5.10 - y) / .16, 0, 1)
        g = g * g * (3 - 2 * g)
        u = u * (1 - g) + shut * g
        c = np.minimum(u.astype(int), N - 2)
        t = u - c
        t = t * t * (3 - 2 * t)
        # Which links of them
        along = np.interp(-y, -np.array(LINKS), np.arange(n + 1) + 1.0)
        mid = np.clip(along - .5, 1, n)
        j = np.minimum(mid.astype(int), n - 1)
        x = mid - j
        x = x * x * (3 - 2 * x)
        free = np.clip((along - 1) / .5, 0, 1) * np.clip(scalp().near_gap(v)[0] / .05, 0, 1)
        free = free * free * (3 - 2 * free)
        w = np.zeros((len(v), 1 + N * n))
        w[:, 0] = 1 - free
        r = np.arange(len(v))
        for a, wa in ((c, 1 - t), (c + 1, t)):
            for b, wb in ((j, 1 - x), (j + 1, x)):
                w[r, 1 + a * n + b - 1] += free * wa * wb
        order = np.argsort(-w, 1)[:, :4]
        top = np.take_along_axis(w, order, 1)
        top[top < .02] = 0
        top = np.round(top / top.sum(1, keepdims=True) * 255).astype(np.int64)
        top[:, 0] += 255 - top.sum(1)
        return np.where(top > 0, order, order[:, :1]), top


class Under(Curtain):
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
    """Grown out: from a loose part it falls across the brow and over one ear, is pushed back behind the
    other, lies in layers down the back and turns out where it meets the neck."""
    vol = Volume([(0, 90, .09), (0, 70, .09), (0, 40, .055), (50, 50, .065), (-50, 50, .075), (180, 74, .09), (180, 50, .075), (180, 25, .065), (180, 0, .05), (180, -35, .025),
                  (75, 40, .05), (70, 20, .04), (-70, 30, .05), (95, 20, .045), (-95, 15, .05), (125, 20, .055), (-125, 20, .055), (125, -20, .03), (-125, -20, .035), (62, 5, .018), (-62, 5, .018)], line=SHAG, wave=1.0, soft=.06, seed=6)
    # Underneath: it follows the neck, a few wide strands of unlike length that lean the same way
    neck = [([(108, 24, .05), (113, 2, .06), (118, -18, .05), (124, -31, .04), (132, -39, .03)], .21, .01),
            ([(132, 24, .06), (135, 0, .07), (141, -24, .055), (149, -41, .04), (161, -52, .03)], .27, .03, 4),
            ([(152, 24, .06), (155, -4, .07), (161, -28, .055), (169, -47, .042), (182, -61, .032)], .27, .05, 4),
            ([(178, 24, .06), (178, -4, .07), (181, -28, .055), (186, -44, .042), (195, -53, .03)], .25, .02),
            ([(204, 24, .06), (199, -2, .07), (198, -27, .055), (202, -43, .042), (213, -57, .032)], .25, .04, 4),
            ([(228, 24, .06), (222, 0, .07), (218, -25, .055), (219, -38, .04), (225, -46, .03)], .25, .02),
            ([(252, 22, .055), (246, -2, .065), (239, -20, .055), (237, -30, .04), (239, -37, .03)], .20, .02)]
    p = sheet(neck, 24, .17, .045, 29, .91, .92) + clumps(neck, .050, 21, tone=.93)
    # Pushed back behind the ear, from the part to the neck
    p += clumps([([(30, 40, .045), (46, 32, .055), (64, 18, .05), (84, 8, .045), (104, -3, .06), (116, -20, .055)], .16, 0),
                 ([(26, 58, .09), (50, 47, .09), (74, 30, .075), (95, 13, .065), (112, -8, .065), (125, -30, .05)], .20, .0),
                 ([(34, 74, .11), (68, 60, .115), (90, 40, .105), (106, 18, .095), (119, -6, .085), (133, -30, .07)], .22, .0)], .055, 22)
    # Over the other ear and back from it
    p += clumps([([(-22, 62, .12), (-50, 44, .11), (-66, 24, .085), (-72, 4, .07), (-68, -14, .055)], .13, .0),
                 ([(-30, 70, .125), (-64, 52, .125), (-80, 30, .11), (-90, 9, .105), (-101, -10, .10)], .20, -.02),
                 ([(-60, 80, .125), (-88, 58, .13), (-98, 33, .115), (-107, 9, .11), (-120, -17, .085)], .22, -.03)], .058, 23)
    # Down the back in uneven layers
    p += clumps([([(90, 80, .11), (112, 56, .12), (122, 30, .115), (132, 4, .10), (145, -20, .08)], .22, .02),
                 ([(40, 84, .11), (140, 62, .115), (145, 34, .11), (153, 4, .10), (166, -28, .075)], .26, .03, 4),
                 ([(0, 84, .11), (168, 64, .12), (168, 38, .12), (174, 10, .11), (187, -16, .09)], .24, .03),
                 ([(0, 82, .11), (194, 64, .115), (191, 36, .11), (193, 6, .10), (203, -32, .07)], .25, .03, 4),
                 ([(-60, 82, .11), (222, 60, .12), (215, 34, .12), (213, 6, .11), (220, -20, .085)], .24, .02),
                 ([(-80, 80, .11), (244, 58, .115), (237, 32, .11), (232, 4, .10), (232, -27, .07)], .22, .02)], .060, 24)
    # Shorter ones on top of those, that part a little at the crown and lie down again at their ends
    p += clumps([([(60, 84, .12), (120, 68, .155), (127, 46, .145), (136, 26, .135), (149, 9, .118)], .17, .05),
                 ([(-10, 86, .13), (172, 72, .165), (180, 50, .155), (189, 26, .14), (203, 4, .118)], .21, .06),
                 ([(20, 84, .12), (150, 68, .155), (158, 44, .14), (165, 22, .125), (170, 0, .105)], .16, -.04, 2),
                 ([(-70, 82, .13), (232, 66, .155), (227, 44, .15), (228, 24, .135), (237, 2, .112)], .18, .05),
                 ([(-50, 78, .13), (-86, 64, .15), (-106, 44, .14), (-116, 25, .125), (-129, 6, .108)], .16, -.05, 2),
                 ([(44, 78, .125), (84, 62, .145), (106, 42, .13), (120, 22, .115), (134, 5, .10)], .16, .05, 2)], .058, 26)
    # Tousled over the top: strands that have not made up their mind
    p += clumps([([(130, 78, .12), (66, 84, .175), (26, 72, .185), (18, 56, .155), (22, 43, .11)], .14, -.05, 2),
                 ([(-170, 76, .12), (-60, 86, .185), (-14, 72, .19), (-14, 56, .165), (-28, 41, .115)], .15, .06, 2),
                 ([(-130, 72, .12), (-76, 78, .18), (-44, 65, .18), (-50, 48, .145), (-64, 34, .11)], .14, -.05, 2),
                 ([(10, 78, .13), (100, 82, .18), (138, 72, .18), (152, 58, .16), (161, 44, .14)], .14, .06, 2),
                 ([(-20, 76, .13), (-100, 78, .175), (-138, 66, .175), (-150, 50, .155), (-146, 36, .14)], .13, .05, 2)], .056, 27, tone=1.04)
    # The fringe, one sweep from the part over the brow to the other temple, in three groups
    aside = [([(150, 82, .11), (40, 70, .125), (44, 50, .10), (50, 31, .065), (58, 12, .042), (63, -8, .035)], .18, .0),
             ([(150, 84, .11), (24, 70, .135), (26, 52, .12), (32, 36, .08), (42, 20, .05), (54, 4, .036)], .17, .0)]
    brow = [([(165, 84, .11), (14, 68, .15), (14, 50, .135), (11, 36, .09), (6, 26, .06), (-2, 18, .045)], .14, .0),
            ([(170, 84, .11), (6, 68, .15), (4, 50, .14), (-2, 34, .09), (-12, 18, .058), (-27, 5, .042)], .25, .04, 4),
            ([(-175, 84, .11), (-4, 68, .15), (-8, 50, .14), (-15, 33, .09), (-24, 18, .058), (-34, 8, .042)], .20, .03),
            ([(-165, 84, .11), (-16, 68, .15), (-23, 50, .14), (-32, 32, .09), (-43, 14, .058), (-53, -4, .045)], .26, .02, 4),
            ([(-150, 84, .11), (-26, 68, .14), (-37, 48, .12), (-49, 28, .085), (-58, 9, .058), (-65, -15, .045)], .20, .0)]
    p += sheet(brow, 21, .16, .042, 28, .93) + clumps(aside + brow, .046, 25)
    hair = Fine(vol, p, size=SIZE, fill=.04, knit=.018, trim=lambda phi, q: .4 * np.clip((124 - np.abs(phi)) / 10, 0, 1))
    return {"open": dict(hair=hair), "cap": dict(hair=Under(hair, Fit(spring=.7, **BEHIND))), "hat": dict(hair=Under(hair, Low(spring=.65, **BEFORE)))}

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


def flowing(rows, count, wide, thick, seed, size=.075, ends=(.88, 1.06), m=30, vary=.18, jitter=.012, tone=1.0, turn=12, taper=FALL, start=6.0, bed=.4, groups=(), tight=.72, apart=.5, **kw):
    """`count` waving locks between rows of guide points, side by side. groups: where, from the first row (0)
    to the last (1), the hair comes apart towards its ends; what lies between two such places draws together,
    from `apart` of the way down."""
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
        u = np.linspace(0, 1, m) * min(rng.uniform(*ends) * (reach[n] ** (1 - apart) if len(groups) else 1), 1.12)
        p, up = way(f * (len(g) - 1), u)
        if len(groups):
            k_ = tight * np.clip((u - apart) / (1 - apart), 0, 1)[:, None] ** 1.4
            p = p * (1 - k_) + way((edges[n] + edges[n + 1]) / 2 * (len(g) - 1), u)[0] * k_
        drift = np.cumsum(rng.normal(size=(5, 3)) * jitter * .7, axis=0)
        p = p + np.stack([np.interp(u, np.linspace(0, 1, 5), drift[:, j] - drift[0, j]) for j in range(3)], 1)
        p = press(p, np.maximum(up, .004))
        p, beat = swell(p, seed * 31 + k, size, start)
        w = wide * rng.uniform(1 - vary, 1 + vary)
        out.append(lock(p, w, thick * rng.uniform(.88, 1.12), taper=taper, tone=tone * rng.uniform(.93, 1.07), roll=turn * np.sin(beat + rng.uniform(-.4, .4)) * np.interp(p[:, 1], [5.4, 5.8], [1, 0]), bed=bed, seed=seed + k, **kw))
    return out


LONG = (.6, .95, 1, 1.03, 1.05, 1.05, 1.04, 1.03, 1.02, 1.0, .96, .89, .77, .60, .40, .15)


def mane(x, tall=lambda el: 1.0):
    """The locks of long hair that is parted `x` degrees off the middle, the part each belongs to and the chains
    it swings on. All round the brow it rises from its roots and falls to either side, in front of the
    shoulders and behind them. tall: how much of its body it keeps, by elevation."""
    A = lambda x, y, z: ("at", x, y, z)
    fit = lambda rows: G(*[[q if q[0] == "at" else (q[0], q[1], q[2] * tall(q[1])) for q in r] for r in rows])

    def brow(s):
        """The first hair at the forehead and the temple, that frames the face."""
        return [((x + s * 2, 29.5, .003), (s * 16, 38, .03), (s * 34, 43, .06), (s * 52, 29, .07), (s * 62, 3, .075), A(s * .385, 5.38, -.42), A(s * .39, 5.12, -.47), A(s * .39, 4.90, -.52), A(s * .37, 4.70, -.57)),
                ((s * 28, 28.4, .003), (s * 36, 35, .022), (s * 48, 32, .045), (s * 58, 16, .058), (s * 65, -4, .066), A(s * .405, 5.36, -.38), A(s * .415, 5.12, -.43), A(s * .42, 4.92, -.48), A(s * .41, 4.72, -.54)),
                ((s * 46, 21, .003), (s * 52, 21, .018), (s * 59, 13, .036), (s * 65, 0, .05), (s * 70, -12, .056), A(s * .425, 5.34, -.33), A(s * .44, 5.10, -.38), A(s * .45, 4.92, -.42), A(s * .44, 4.74, -.49))]

    def front(s):
        long = .06 if s > 0 else 0
        return [((x + s * 1, 31, .005), (s * 17, 43, .05), (s * 38, 49, .095), (s * 56, 33, .11), (s * 65, 5, .105), A(s * .425, 5.38, -.42), A(s * .41, 5.12, -.47), A(s * .39, 4.86, -.53), A(s * .365, 4.60, -.585), A(s * .36, 4.33 + long, -.625)),
                ((x + s * 1, 42, .010), (s * 25, 54, .09), (s * 53, 53, .125), (s * 71, 32, .125), (s * 78, 5, .125), A(s * .485, 5.36, -.30), A(s * .48, 5.10, -.36), A(s * .47, 4.86, -.44), A(s * .445, 4.60, -.53), A(s * .42, 4.30 + long, -.60)),
                ((x + s * 1, 54, .015), (s * 38, 63, .12), (s * 73, 56, .135), (s * 90, 33, .13), (s * 95, 5, .135), A(s * .52, 5.36, -.15), A(s * .535, 5.10, -.13), A(s * .545, 4.92, -.20), A(s * .52, 4.66, -.40), A(s * .47, 4.38 + long, -.54))]

    def back(s):
        return [((x + s * 1, 62, .02), (s * 54, 69, .125), (s * 90, 58, .135), (s * 104, 34, .125), (s * 106, 4, .135), A(s * .515, 5.34, -.02), A(s * .54, 5.10, .03), A(s * .555, 4.95, .13), A(s * .52, 4.74, .34), A(s * .45, 4.42, .455)),
                ((x + s * 3, 73, .03), (s * 96, 73, .13), (s * 119, 57, .135), (s * 125, 33, .125), (s * 126, 3, .135), A(s * .455, 5.32, .20), A(s * .47, 5.06, .27), A(s * .47, 4.84, .36), A(s * .42, 4.58, .45), A(s * .36, 4.30, .49)),
                ((x + s * 20, 80, .04), (s * 123, 72, .135), (s * 136, 55, .138), (s * 140, 32, .13), (s * 141, 3, .137), A(s * .375, 5.31, .32), A(s * .385, 5.04, .365), A(s * .375, 4.80, .41), A(s * .33, 4.54, .47), A(s * .28, 4.24, .51)),
                ((x + s * 40, 83, .05), (s * 146, 71, .135), (s * 150, 53, .135), (s * 152, 31, .13), (s * 153, 3, .135), A(s * .255, 5.30, .385), A(s * .26, 5.02, .415), A(s * .25, 4.78, .445), A(s * .22, 4.52, .49), A(s * .19, 4.20, .525))]
    middle = [((-165, 87, .06), (180, 71, .135), (180, 53, .135), (180, 31, .13), (180, 3, .135), A(0, 5.28, .42), A(0, 5.0, .44), A(0, 4.76, .46), A(0, 4.5, .505), A(.01, 4.18, .54))]
    F, B, C = {s: fit(front(s)) for s in (-1, 1)}, {s: fit(back(s)) for s in (-1, 1)}, fit(middle)
    round_ = [*B[-1], C[0], *B[1][::-1]]
    # Behind the locks one sees a plain layer, so that one never looks through to the neck
    inner = lambda rows: [np.concatenate([r[3:5] - np.c_[(r[3:5, :3] - CORE) * .06, r[3:5, 3] * 0], r[5:] - np.c_[(r[5:, :3] + [0, 0, .06]) * [1, 0, 1], r[5:, 3] * 0] * .10]) for r in rows]
    locks, part = [], []

    def add(got, own):
        locks.extend(got)
        part.extend([own] * len(got))
    lay = dict(taper=LONG, m=46, tight=.75, apart=.66, tip=1.0)
    full = .070 * np.array([1, 1, 1, 1, 1, 1, 1.05, 1.2, 1.7])
    add(flowing(inner(round_), 14, .23, .055, 41, ends=(.86, .92), tone=.88, taper=(.8, 1, 1, 1, 1, 1, .95, .8, .5, .15)), 0)
    for s, seed in ((1, 42), (-1, 43)):
        add(flowing(inner(F[s]), 5, .20, .050, seed + 20, ends=(.84, .90), tone=.88, taper=(.8, 1, 1, 1, 1, 1, .95, .8, .5, .15)), s)
        add(flowing(fit(brow(s)), 7, .15, np.array([.02, .045, .06, .06, .06, .07]), seed, ends=(.80, 1.0), taper=LONG, m=40, tip=.98), s)
        add(flowing(F[s], 8, .19, full, seed + 10, ends=(.94, 1.04), groups=(.55,), **lay), s)
    add(flowing(round_, 25, .20, full, 55, ends=(.94, 1.04), groups=(.16, .38, .60, .85), **lay), 0)

    def chain(row):
        p = spline(row[:, :3], 200)
        p = p[p[:, 1].argmax():]
        return [[float(np.interp(-y, -p[:, 1], p[:, j])) if j != 1 else y for j in range(3)] for y in LINKS]
    chains = [chain((F[-1][0] + F[-1][1] * 2) / 3), chain(B[-1][0]), chain(B[-1][2]), chain(C[0]), chain(B[1][2]), chain(B[1][0]), chain((F[1][0] + F[1][1] * 2) / 3)]
    return locks, part, chains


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
    """Long and loose, from a soft part a little off the middle, to below the shoulders."""
    heights = [(0, 90, .085), (10, 34, .012), (11, 48, .03), (12, 64, .05), (28, 38, .02), (-10, 38, .02), (45, 34, .025), (-32, 34, .025), (38, 50, .07), (-24, 50, .07), (45, 62, .10), (-30, 62, .10), (180, 60, .10), (180, 25, .095), (180, -10, .085), (180, -40, .055),
               (80, 45, .095), (-80, 45, .095), (80, 20, .09), (-80, 20, .09), (90, 0, .09), (-90, 0, .09), (125, 10, .095), (-125, 10, .095), (125, -25, .06), (-125, -25, .06), (58, 14, .035), (-58, 14, .035), (62, -4, .02), (-62, -4, .02)]

    def made(tall=lambda el: 1.0):
        locks, part, chains = mane(9, tall)
        return Curtain(Volume([(p, e, max(h * tall(e), .008)) for p, e, h in heights], soft=.09, seed=8), locks, size=SIZE, fill=.04, knit=.018, chains=chains, part=part)
    # Under a hat it has been pressed flat and falls straight down from the rim, with a body that comes back slowly
    low = made(lambda el: float(np.interp(el, [-30, -5, 20, 40], [.85, .72, .5, .45])))
    hang = dict(loose=.6, thick=.085, ears=True)
    # Under a helmet it is gathered low, folded up and pinned, so that nothing hangs out
    flat = Volume([(0, 90, .03), (12, 50, .012), (0, 35, .018), (180, 60, .035), (180, 20, .035), (180, -35, .016), (90, 40, .03), (-90, 40, .03), (110, 0, .024), (-110, 0, .024)], soft=.09, seed=9)
    return {"open": dict(hair=made(), opts=hang, budget=(5600, 1200)),
            "cap": dict(hair=Under(low, Fit(spring=.7, soft=2.2, **opening(CAP_GAP, (.33, .19, .3), 57, .03))), opts=hang, budget=(4300, 900)),
            "hat": dict(hair=Under(low, Low(spring=.8, soft=2.2, **opening((0, 5.98, -.62), (.33, .15, .3), 124, wide=16, close=.4))), opts=hang, budget=(4300, 900)),
            "lid": dict(hair=Style(flat, gathered(47), size=SIZE), budget=(1240, 240), tails=tucked(48, when="nape"))}
