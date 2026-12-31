"""Rock faces of the alpine course, and the blocks and snow that lie about below them.

The faces are fitted to the land beside the road. When Land.luau has changed: run land.luau, then this and water.py, and
place.py for what stands anywhere."""
import sys
import numpy as np
from scipy.ndimage import gaussian_filter, gaussian_filter1d, minimum_filter, maximum_filter, grey_dilation, find_objects, label, binary_opening, distance_transform_edt, map_coordinates
from scipy.spatial import cKDTree
from skimage import measure
import geology as g
import make as mk


def cover(D, m, dh):
    """What lies on a face: fills every step from its lip up, `m` back for each one up, and flatter near the lip."""
    S, rise = D.copy(), np.zeros(len(D))
    for j in range(1, D.shape[1]):
        on = S[:, j - 1] + m * dh < D[:, j]
        rise = np.where(on, rise + dh, 0)
        S[:, j] = np.minimum(D[:, j], S[:, j - 1] + (m + 2.2 * np.exp(-rise / 1.1)) * dh)
    return S


def lying_on(F, m, least=.5, lip=.32):
    """The sheet of snow or turf on a face's ledges, and where there is any. It bulges a little over the lip."""
    D, dh = F.D, F.dh
    S = cover(D, m, dh)
    on = binary_opening(D - S > .3, np.ones((int(2.4 / F.du), 1)))  # not in cracks
    share = gaussian_filter(on.astype(float), (1.3 / F.du, .5))
    S = np.where(on, np.minimum(gaussian_filter(np.where(on, S, 0), (1.3 / F.du, .5)) / np.maximum(share, 1e-3), D), D)
    deep = D - S
    rise, tall = np.zeros_like(D), np.zeros_like(D)  # how far above its lip a spot is, and how much there is above it
    for j in range(1, D.shape[1]):
        rise[:, j] = np.where(on[:, j], rise[:, j - 1] + dh, 0)
    tall[:, -1] = rise[:, -1]
    for j in range(D.shape[1] - 2, -1, -1):
        tall[:, j] = np.where(on[:, j], np.maximum(tall[:, j + 1], rise[:, j]), 0)
    # It lies in long strips that thin out towards both ends, and what is short is left out: crumbs only make noise.
    ends = maximum_filter(tall, (1, 5))
    for way in (1, -1):
        e = ends[::way]
        for i in range(1, len(e)):
            e[i] = np.minimum(e[i], e[i - 1] + .30 * F.du)
    tall = np.minimum(tall, ends)
    on &= rise < tall
    parts, _ = label(on)
    long = np.array([0] + [q[0].stop - q[0].start for q in find_objects(parts)]) * F.du
    big = np.bincount(parts.ravel(), deep.ravel(), len(long)) * F.du * dh
    on &= (big[parts] > 2.5) & (long[parts] > 6 * max(F.du / .6, .6))
    on &= gaussian_filter(np.where(on, tall, 0), (1.2 / F.du, 0)) > least
    # On the big ledges the wind builds the snow out over the edge.
    out = np.minimum(1.5, lip * tall)
    if lip > .3:
        out = out + 2.6 * g.smooth(tall, 4.5, 9) * g.smooth(g.noise(F.S / 13, F.S * 0, 77), -.35, .4)
    S = np.where(on, S - .12 - out * np.exp(-rise / (.45 * tall + .35)), D + .45)
    return S, on


def seeps(F, u0, u1, seed, groups=3, high=58):
    """Where water seeps out over a lip of the face: a few lengths of edge, each a list of places (along, up) in cells.
    The rock below them is stained black."""
    rng = np.random.default_rng(seed)
    D, du, dh = F.D, F.du, F.dh
    down = max(int(1.8 / dh), 1)
    step = np.zeros_like(D)  # a lip is where the face steps back below
    step[:, down:] = D[:, :-down] - D[:, down:]
    step[(F.H < 9) | (F.H > high) | (F.S < u0 + 8) | (F.S > u1 - 8)] = 0
    lips = (step == maximum_filter(step, (1, int(3 / dh)))) & (step > .8)
    row = gaussian_filter(np.where(lips, np.minimum(step, 3), 0), (3.5 / du, .8 / dh))  # long level edges count most
    out, stain = [], np.zeros_like(D)
    for _ in range(groups):
        i, j = np.unravel_index(np.argmax(row), row.shape)
        if row[i, j] <= 0:
            break
        wide, edge = rng.uniform(3.5, 7), set()
        for way in (1, -1):  # along the lip both ways, for as long as it goes on
            b = j
            for n in range(int(wide / du)):
                a = i + way * n
                near = np.flatnonzero(lips[a, max(b - 3, 0):b + 4]) if 0 <= a < len(D) else []
                if len(near) == 0:
                    break
                b = max(b - 3, 0) + int(near[np.argmin(np.abs(near - 3))])
                edge.add((a, b))
        if len(edge) > 2:
            out.append(sorted(edge))
            stain[tuple(np.array(out[-1]).T)] = 1
        x, y = np.ogrid[:len(D), :D.shape[1]]
        row *= 1 - np.exp(-((x - i) * du / 22) ** 2 - ((y - j) * dh / 16) ** 2)
    stain = gaussian_filter(run_down(stain, dh, 16), (.8 / du, .5 / dh))
    F.look = F.look * (1 - .5 * g.smooth(stain, .05, .7)[..., None])
    return out


def icicles(F, edges, seed, each=11, sides=5):
    """Ice along the lips that `seeps` found: a fringe that clings to the edge, thin icicles hanging from it, and one or
    two that have grown long. Points, triangles and tones in the world."""
    D, du, dh = F.D, F.du, F.dh
    V, T, C, base = [], [], [], 0

    def put(v, f, tone=1.0):
        nonlocal base
        p, f = F.place(np.asarray(v, float), f)
        V.append(p), T.append(f + base), C.append(np.full(len(p), tone))
        base += len(v)
    ring = np.arange(sides)
    nxt = (ring + 1) % sides
    one = np.concatenate([np.stack([ring, ring + sides, nxt], 1), np.stack([nxt, ring + sides, nxt + sides], 1), np.stack([ring + sides, np.full(sides, 2 * sides), nxt + sides], 1)])
    t = ring / sides * 2 * np.pi
    for n, edge in enumerate(edges):
        rng = np.random.default_rng((seed, n))  # the same ones are long at every level
        long_ones = rng.choice(len(edge), 2, replace=False)
        for k in np.unique(np.linspace(0, len(edge) - 1, min(each, int(len(edge) * du / .55) + 1)).round().astype(int)):
            a, b = edge[k]
            off = min(np.abs(long_ones - k)) * du
            long = rng.uniform(.7, 1.9) + (5.5 * rng.uniform(.6, 1)) * np.exp(-(off / .7) ** 2) + 1.6 * np.exp(-(off / 2.2) ** 2)
            d = D[a, b] + .22
            stop = np.flatnonzero(D[a, :b - 1][::-1] < d + .15)
            long = min(long, stop[0] * dh if len(stop) else long, F.h[b] - 3)
            if long < .6:
                continue
            w = .13 + .042 * long
            x, y = F.s[a] + rng.uniform(-.15, .15), F.h[b] + .25
            v = np.concatenate([np.stack([x + np.cos(t) * r, 0 * t + z, d + np.sin(t) * r], 1) for z, r in ((y, w * 1.6), (y - .3 * long, w))] + [[[x, y - long, d]]])
            put(v, one)
        i, j = np.array(edge)[::max(int(.9 / du), 1)].T
        u = np.linspace(-1, 1, len(i))
        hang = .15 + (1 - u ** 2) * (.5 + .7 * rng.random(len(i)))
        front = np.minimum(D[i, j], D[i, j - 1])
        rows = [(F.h[j] + .45, D[i, np.minimum(j + 1, D.shape[1] - 1)] - .1), (F.h[j], front - .16), (F.h[j] - hang, front + .1)]
        v, f = sheet(np.stack([np.stack([F.s[i], y, d], -1) for y, d in rows], 1))
        put(v, f, .86)  # rock shows through it
    if not V:
        return None
    return np.concatenate(V), np.concatenate(T), np.concatenate(C)


def twice(a):
    """The same values on lines twice as close."""
    for axis in (0, 1):
        a = np.moveaxis(a, axis, 0)
        b = np.empty((2 * len(a) - 1,) + a.shape[1:])
        b[::2], b[1::2] = a, (a[1:] + a[:-1]) / 2
        a = np.moveaxis(b, 0, axis)
    return a


def run_down(source, dh, fall):
    """Carries what starts at a spot down the face, fading over `fall` studs."""
    out, keep = source.copy(), np.exp(-dh / fall)
    for j in range(out.shape[1] - 2, -1, -1):
        out[:, j] = np.maximum(out[:, j], out[:, j + 1] * keep)
    return out


class Face:
    """Rock over a stretch of road: a shape fitted to the land, and the solid that breaks out of it. Places on it are
    (along the road, up from it, out from its edge), and `D` is how deep its surface lies for every (along, up)."""

    def __init__(self, land, s0, s1, side, high, wall, step=.6, foot=12.5, low=-4.0, dip=.17, seed=1, close=6.0, follow=False, far=220, above=2, behind=None, jag=0, fall=0, ragged=0, deep=95, out=5.0, part=None, crumb=60, **breaks):
        self.du = self.dh = step
        self.side = side
        self.s = np.arange(s0, s1 + step, step)
        if part:  # only a piece of it
            self.s = self.s[(self.s > part[0]) & (self.s < part[1])]
        self.h = np.arange(low, high + step, step)
        S, H = np.meshgrid(self.s, self.h, indexing="ij")
        self.S, self.H = S, H
        c, r, half = land.point(self.s), land.flatR(self.s) * side, land.half(self.s)
        r = gaussian_filter1d(r, 6 / step, axis=0, mode="nearest"); r /= np.linalg.norm(r, axis=1, keepdims=True)
        self.c, self.r, self.half = c, r, half
        # Where the land itself passes each height.
        ds = np.arange(0, far, 1.0)
        X = c[:, None, 0] + r[:, None, 0] * (half[:, None] + ds)
        Z = c[:, None, 2] + r[:, None, 2] * (half[:, None] + ds)
        G = np.nan_to_num(land.ground(X, Z), nan=-1e3) - c[:, 1:2]
        if close is not None:  # another road may run along the foot: then the face starts beyond that
            other = (land.edge(X, Z) < 3) & (ds > 8) & (ds < 110)
            close = np.where(other.any(1), ds[::-1][np.argmax(other[:, ::-1], 1)] + 5, close)
            close = gaussian_filter1d(maximum_filter(close.astype(float), int(14 / step)), 5 / step, mode="nearest")[:, None]
            G[ds < close] = -1e3
        G = np.maximum.accumulate(G, 1) + ds * 1e-5
        D0 = np.stack([np.interp(self.h, G[i], ds, left=0, right=far + 10) for i in range(len(self.s))])
        if isinstance(land, Hill):
            D0, self.rise = H / land.rise, land.rise
        there = D0 < far + 5
        self.rim = np.inf
        self.D0 = np.where(there, D0, np.where(there, D0, 0).max(1, keepdims=True) + above)  # over a ridge there is no hill
        if behind is not None:  # but the rock goes on up from it, leaning back
            ridge = np.where(there, H, low).max(1, keepdims=True)
            self.D0 = D0 = self.D0 + np.where(there, 0, behind - above + .55 * np.maximum(H - ridge, 0))
        y = c[:, 1:2] + H
        self.y, self.B = y, y + dip * S + g.fbm(S / 80, y / 60, 2, 31) * 9
        # The line the rock is meant to keep: `wall` gives depth for (along, up, among the beds).
        inside = gaussian_filter(minimum_filter(D0, (int(7 / step), int(5 / step)), mode="nearest"), (2.5 / step, 2 / step), mode="nearest") - out
        meant = (gaussian_filter(inside, (14 / step, 9 / step), mode="nearest") if follow else foot) + wall(S, H, self.B)
        k = 5.0  # blend where the two meet
        q = np.clip(.5 + .5 * (inside - meant) / k, 0, 1)
        D = inside * (1 - q) + meant * q - k * q * (1 - q) if close is not None else meant
        # What stands out from that line and what is missing from it, on lines twice as close.
        batter = np.clip(gaussian_filter(np.gradient(gaussian_filter(D, 6 / step, mode="nearest"), step, axis=1), 6 / step, mode="nearest"), 0, 3)
        R, self.light, self.crack = g.relief(*(twice(a) for a in (S, y, self.B)), seed, twice(batter), **breaks)
        D = twice(D)
        if close is None:  # not beside a road: its own outline says where it goes under
            self.open(D + R, crumb, deep)
            return
        S, H, y, there, D0 = (twice(a) for a in (S, H, y, there.astype(float), np.minimum(D0, far + 10)))
        close, step = twice(np.broadcast_to(close, (len(self.s), 2)))[:, :1], step / 2
        near = close + 1.6 * g.facets(S / 9, y / 8, seed + 40)  # never nearer the road than this
        back = minimum_filter(D0, (int(6 / step), int(4 / step)), mode="nearest") - 1.4 - 1.6 * g.facets(S / 8, y / 7, seed + 41)
        back = np.maximum(back, near)  # and never behind the land
        room = np.minimum(gaussian_filter(back - near, 3 / step, mode="nearest"), 14)  # where the two are close, it is flatter
        fit = .25 + .75 * g.smooth(room, 0, 7)
        large = gaussian_filter(R, 9 / step, mode="nearest")  # its large forms give way first
        D = np.clip(D, near + .45 * room, back - .4 * room)
        D = np.clip(D + large, near + .3 * room, back - .3 * room) + (R - large) * fit
        # Where it comes to either limit it keeps its cracks and plates.
        rough = np.clip(R - gaussian_filter(R, 6 / step, mode="nearest"), -1.2, 3.5) * fit
        near, back = near + .5 + 1.2 * fit + rough, np.maximum(back + .3 - 1.4 * fit + .4 * rough, near + .3)
        D = near + np.logaddexp(0, (D - near) / .5) * .5
        D = back - np.logaddexp(0, (back - D) / .5) * .5
        # Its rim runs into the land, along the top and at both ends.
        top = np.where(there > .5, H, -99).max(1)  # the land ends below the top of some faces
        top = gaussian_filter1d(minimum_filter(top, int(5 / step)), 4 / step, mode="nearest")[:, None]
        lean = S + .35 * H + 5 * g.noise(H / 21, S / 60, seed + 71)
        peaks = sum(k * np.abs(2 * g.noise(lean / wide + 7.7, S * 0, seed + 70 + n)) for n, (k, wide) in enumerate(((.62, 64), (.26, 24), (.12, 9))))
        rim = above - jag * np.minimum(peaks, 1.3)  # a skyline of leaning teeth, few of them high
        rim = rim - fall * (2 * (S - s0) / (s1 - s0) - 1) ** 2  # and lower towards both ends
        rim = np.minimum(top + rim, self.h[-1] - 2)
        self.rim = rim[::2, ::2]
        tail = (rim - H) / (30 if jag else 9)  # teeth lean back to an edge, they have no flat tops
        drawn = ragged * g.smooth(g.noise(H / 75, S * 0, seed + 60), -.4, .4)  # its ends keep no straight line
        wide = 14 + .4 * ragged + jag
        ends = np.minimum((S - s0 - drawn) / wide + .12 * g.noise(H / 23, H * 0, 3), (s1 - S - drawn[:, ::-1]) / wide + .12 * g.noise(H / 23, H * 0, 4))
        tail = np.minimum(tail, ends)
        if jag:
            tail = np.minimum.accumulate(tail, 1)  # a top that stands free does not hang over its foot
        t = g.smooth(tail, 0, 1)
        under = np.where(there > .5, np.minimum(D0, D + 30) + 20, D + 26 if jag else 1e3)
        D = under * (1 - t) + D * t
        back = None
        if jag:  # riders see such a top from its end too: behind its edge it goes down again
            i, j = np.arange(len(S)), np.argmax(H >= rim, 1)
            crest, edge = (gaussian_filter1d(a[i, j], 3 / step)[:, None] for a in (D, H))
            back = crest - 1 + 1.1 * (edge - H) + 3 * g.facets(S / 13, H / 13, seed + 42)
            back = (back - 60 * (1 - there) * (1 - g.smooth(ends, -.1, .5)))[::2, ::2]  # above the land nothing is left of it at its ends
            self.D0 = np.where(there[::2, ::2] > .5, self.D0, back + 4)
        self.open(D, crumb, deep, back)

    def open(self, D, crumb, deep, back=None):
        """Makes the solid out of the depths of its surface, which are given on lines twice as close."""
        step = self.du
        self.D = D[::2, ::2]
        shown = self.D < self.D0 + 4
        low = np.floor((self.D[shown].min() - 6) / step) * step
        self.d = np.arange(low, min(np.percentile(self.D[shown], 99.7) + 10, low + deep), step)
        D = np.minimum(D, self.d[-1] + 20)
        D = gaussian_filter(D, .9, mode="nearest")
        steep = np.sqrt(1 + (np.hypot(*np.gradient(D, step / 2))) ** 2)
        mean = gaussian_filter(D, 9 / step, mode="nearest")[::2, ::2]
        skew = 1 / (1 + np.hypot(*np.gradient(mean, step)))  # hardly any where the wall itself turns away
        self.f = np.empty(self.D.shape + (len(self.d),), np.float32)
        i, j = np.indices(self.D.shape, np.float32)
        for k, d in enumerate(self.d):
            # The cracks do not run square into the hill, nor the beds level: so lips overhang, and one side of a
            # corner is undercut.
            off = np.clip(d - mean, -12, 12) / step * skew
            at = [2 * (i - .3 * off), 2 * (j + .2 * off)]
            self.f[..., k] = np.clip((d - map_coordinates(D, at, order=1, mode="nearest")) / map_coordinates(steep, at, order=1, mode="nearest") / step, -.5, .5)
            if back is not None:
                self.f[..., k] = np.minimum(self.f[..., k], np.clip((back - d) / 1.5 / step, -.5, .5))
        # No stone hangs in the air, and no hollow is kept that nobody can see.
        parts, _ = label(self.f > 0)
        much = np.bincount(parts.ravel())
        self.f[(parts > 0) & (much[parts] < .02 * much[1:].max())] = -.5
        self.D = self.front()
        # What only just looks out of the hill is left out: crumbs of rock with no body.
        parts, _ = label(self.D < self.D0 + 1)
        body = (parts > 0) & (np.bincount(parts.ravel())[parts] * step * step > crumb)
        self.shown = maximum_filter(body, int(14 / step)).astype(np.float32)
        rock = (self.f[::2, ::2, ::2] > 0).astype(np.float32)
        self.full = [(r, gaussian_filter(rock, r / 2 / step, mode="nearest")) for r in (2.2, 5.5, 13.0)]

    def front(self):
        """How deep the solid's surface lies, seen from the front, at every (along, up)."""
        on = self.f > 0
        k = np.argmax(on, 2)
        i, j = np.indices(k.shape)
        a, b = self.f[i, j, np.maximum(k - 1, 0)], self.f[i, j, k]
        t = np.where(k > 0, b / np.maximum(b - a, 1e-6), 0)
        return np.where(on.any(2), self.d[k] - np.clip(t, 0, 1) * self.du, self.d[-1])

    def place(self, v, f):
        """Points of the face as points in the world, and their triangles the right way round."""
        k = np.clip((v[:, 0] - self.s[0]) / self.du, 0, len(self.s) - 1.001)
        i, t = k.astype(int), (k % 1)[:, None]
        c, r = self.c[i] * (1 - t) + self.c[i + 1] * t, self.r[i] * (1 - t) + self.r[i + 1] * t
        p = c + r * (np.interp(v[:, 0], self.s, self.half) + v[:, 2])[:, None]
        p[:, 1] = c[:, 1] + v[:, 1]
        return p, f if self.side > 0 else f[:, ::-1]

    def turned(self, v, n):
        """Directions on the face as directions in the world."""
        r = self.r[np.clip(np.round((v[:, 0] - self.s[0]) / self.du).astype(int), 0, len(self.s) - 1)]
        along = np.stack([r[:, 2], 0 * r[:, 0], -r[:, 0]], 1) * self.side
        return along * n[:, :1] + np.array([0, 1.0, 0]) * n[:, 1:2] + r * n[:, 2:]

    def read(self, a, v, every=1):
        """A value kept for every cube, at points of the face."""
        at = (v - [self.s[0], self.h[0], self.d[0]]) / (self.du * every)
        return map_coordinates(a, at.T, order=1, mode="nearest")

    def under(self, a, v):
        """A value kept for every (along, up)."""
        return map_coordinates(a, [(v[:, 0] - self.s[0]) / self.du, (v[:, 1] - self.h[0]) / self.dh], order=1, mode="nearest")

    def skin(self, f, u0, u1, count, blur=0.0, every=1, near=34.0, hidden=2.5, keep=None):
        """The surface of a solid between two places along the face, with about `count` triangles, more of them low down
        where riders look. blur: how small things may be that are left out (studs). What the hill hides goes."""
        step = self.du
        i0, i1 = max(int((u0 - self.s[0]) / step) - 6 * every, 0), min(int((u1 - self.s[0]) / step) + 6 * every + 1, len(self.s))
        f = f(i0, i1) if f else self.f[i0:i1]
        if blur:
            f = gaussian_filter(f, blur / step, mode="nearest")
        v, t, _, _ = measure.marching_cubes(f[::every, ::every, ::every], 0, gradient_direction="ascent")
        v = v * step * every + [self.s[i0], self.h[0], self.d[0]]
        seen = (v[:, 2] < self.under(self.D0, v) + hidden) & (v[:, 0] > u0) & (v[:, 0] < u1) & (self.under(self.shown, v) > .3)
        if keep is not None:
            seen &= keep(v)
        t = t[seen[t].any(1)]
        ids, inv = np.unique(t.ravel(), return_inverse=True)
        if len(ids) < 12:
            return None
        v, t = v[ids], inv.reshape(-1, 3)
        # Squeezed towards the top, so that thinning it out keeps less there.
        w, mid = 1 / (1 + np.maximum(v[:, 1], 0) / near), (u0 + u1) / 2
        q = np.stack([(v[:, 0] - mid) * w, near * np.log1p(np.maximum(v[:, 1], 0) / near) + np.minimum(v[:, 1], 0), v[:, 2] * w], -1)
        q, t = mk.fewer(q, t, count)
        h = np.where(q[:, 1] > 0, near * np.expm1(np.maximum(q[:, 1], 0) / near), q[:, 1])
        w = 1 / (1 + np.maximum(h, 0) / near)
        return np.stack([q[:, 0] / w + mid, h, q[:, 2] / w], 1), t

    def paint(self, snowy=1.0, warm=.35):
        """What colours the face where it stands: layers, stains, and what grows on it. Kept for every (along, up)."""
        D, du, dh, U, y, B = self.D, self.du, self.dh, self.S, self.y, self.B
        layer = g.noise(B / 7, U / 160, 61) * .5 + g.noise(B / 19, U / 200, 62)
        t = (1 + .10 * layer + .07 * g.fbm(U / 13, y / 10, 3, 63))[..., None]
        tone = t * (np.array([1, 1, 1]) + np.clip(g.noise(B / 24, U / 130, 64) + warm - .2, -.5, 1)[..., None] * np.array([.02, .0, -.03]))
        ledge = gaussian_filter((D - cover(D, 1.0, dh) > .5).astype(float), (.8 / du, .4 / dh))
        # Water comes over a ledge in the same places every year and leaves the rock black below.
        wet = g.smooth(g.noise(U / 5.5, B / 90, 65) + .55 * g.noise(U / 2.3, B / 60, 66), .22, .62)
        black = run_down(ledge * wet, dh, 26) * (.55 + .45 * g.smooth(g.noise(U / 34, y / 40, 67), -.3, .4))
        tone = tone * (1 - g.smooth(black, .06, .6)[..., None] * np.array([.52, .49, .44]))
        rusty = g.smooth(g.noise(U / 9, B / 50, 68), .30, .62) * g.smooth(g.noise(U / 47, y / 30, 69), .0, .35)
        rust = run_down(ledge * rusty, dh, 15)
        tone = tone * (1 - g.smooth(rust, .06, .7)[..., None] * np.array([.02, .09, .19]))
        for at, wide in WET:  # and always black beside a fall
            wet = np.exp(-np.abs((U - at + 3 * g.noise(y / 17, U / 30, 71)) / wide) ** 3)
            tone = tone * (1 - .66 * wet[..., None] * np.array([.98, .95, .88]))
        moss = g.smooth(g.fbm(U / 8, y / 8, 3, 70) + 1.1 * (1 - snowy) - .55, 0, .5)
        self.moss = moss * (1 - .75 * snowy)
        for at, wide in WET:
            self.moss = self.moss * (1 - .8 * np.exp(-((U - at) / wide) ** 2))
        self.look = tone

    def shade(self, v, n, inward):
        """Tones, rgb, for points of the face. n: which way each faces. inward: a step from each towards the middle of
        the triangles it belongs to, so that one side of an edge takes nothing from the other."""
        q = v + .3 * inward
        up = np.array([0, 1.0, 0])
        way = n * .8 + up * .55
        sky = np.ones(len(v))
        for (r, full), k in zip(self.full, (.42, .40, .34)):
            sky *= 1 - k * np.clip((self.read(full, q + way * r, 2) - .22) / .5, 0, 1)
        block = self.under(self.light[::2, ::2], q - n * .8)
        tone = np.stack([self.under(self.look[..., k], q) for k in range(3)], 1)
        flat = g.smooth(n[:, 1], .55, .85)
        tone = tone + (1.02 - tone) * .6 * flat[:, None]  # what faces up is dry and bleached
        tone = tone * (1 + .20 * (block - .5))[:, None]
        moss = self.under(self.moss, q) * (.35 + .65 * g.smooth(n[:, 1], -.2, .5))
        tone = tone * (1 - moss[:, None] * np.array([.15, .09, .24]))
        return np.clip(tone * sky[:, None], .10, 1.24)

    def laid(self, what="Snow", least=(.45, .8, 1.6), bare=None, slope=1.5):
        """Depth of the snow or turf that lies on the face, at every (along, up), for each level of detail; inside the
        rock where there is none. least: how high it has to lie to count: from far only the large ledges show. The
        coarser the rock, the thicker what lies on it, or the two would run through each other. bare: where none is.
        slope: how far back snow goes for each stud up."""
        out = []
        far = maximum_filter(self.D, int(3.2 / self.du) + 1) + 1.6  # inside the rock on every side, round corners too
        for high, lift in zip(least, (0, .4, 1.2)):
            S, on = lying_on(self, *((slope, high, .32) if what == "Snow" else (2.4, high, .12)))
            for at, wide in WET:
                on &= np.abs(self.S - at) > wide * .6
            if bare is not None:
                on &= ~bare
            on &= self.H < self.rim + 1  # behind a ridge nothing would stop it: it would go on up into the air
            out.append(np.where(on, S - lift * self.du / .6, far + 3 * lift * self.du / .6))
        return out

    def cut(self, sheet_, tone, u0, u1, count, keep=None, near=45.0, soft=0):
        """The part between two places along the face, with `count` triangles: more of them low down, where riders look."""
        i0, i1 = max(int((u0 - self.s[0]) / self.du), 0), min(int((u1 - self.s[0]) / self.du) + 1, len(self.s))
        S, H, D = self.S[i0:i1], self.H[i0:i1], sheet_[i0:i1]
        # Squeezed towards the top, so that thinning it out keeps less there.
        w = 1 / (1 + np.maximum(H, 0) / near)
        mid = (u0 + u1) / 2
        q = np.stack([(S - mid) * w, near * np.log1p(np.maximum(H, 0) / near) + np.minimum(H, 0), D * w], -1)
        v, f = sheet(q, None if keep is None else keep[i0:i1])
        ids, inv = np.unique(f.ravel(), return_inverse=True)
        if len(ids) < 4:
            return None
        v, f = v[ids], inv.reshape(-1, 3)
        v, f = mk.fewer(tidy(v, f, soft), f, count)
        h = np.where(v[:, 1] > 0, near * np.expm1(np.maximum(v[:, 1], 0) / near), v[:, 1])
        w = 1 / (1 + np.maximum(h, 0) / near)
        s, d = v[:, 0] / w + mid, v[:, 2] / w
        k = np.clip((s - self.s[0]) / self.du, 0, len(self.s) - 1.001)
        i, t = k.astype(int), (k % 1)[:, None]
        c, r = self.c[i] * (1 - t) + self.c[i + 1] * t, self.r[i] * (1 - t) + self.r[i + 1] * t
        half = np.interp(s, self.s, self.half)
        p = c + r * (half + d)[:, None]
        p[:, 1] = c[:, 1] + h
        j = np.clip(np.round((h - self.h[0]) / self.dh).astype(int), 0, len(self.h) - 1)
        if self.side > 0:  # so that both sides of a road face it
            f = f[:, ::-1]
        return p, f, tone[np.round(k).astype(int), j] if np.ndim(tone) else tone


def tidy(v, f, rounds=4):
    """Takes the saw teeth out of the open edges of a sheet."""
    e = np.sort(np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]), 1)
    e, n = np.unique(e, axis=0, return_counts=True)
    e = e[n == 1]
    v = v.copy()
    for _ in range(rounds):
        s, c = np.zeros_like(v), np.zeros(len(v))
        for a, b in ((0, 1), (1, 0)):
            np.add.at(s, e[:, a], v[e[:, b]])
            np.add.at(c, e[:, a], 1)
        on = c == 2
        v[on] = v[on] * .5 + s[on] / 2 * .5
    return v


def creased(v, f, tone, limit=40, whence=False):
    """Splits points along hard edges, so flat pieces of rock look flat and their edges sharp. whence: gives, in place of
    the tones, a step from every point towards the middle of its triangles."""
    fn = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    un = fn / np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-12)
    corner = f.ravel()
    order = np.argsort(corner, kind="stable")
    start = np.searchsorted(corner[order], np.arange(len(v) + 1))
    n, near = np.empty((len(corner), 3)), np.cos(np.radians(limit))
    for a in range(len(v)):
        c = order[start[a]:start[a + 1]]
        t = c // 3
        n[c] = ((un[t] @ un[t].T > near)[..., None] * fn[t][None]).sum(1)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
    key = np.concatenate([corner[:, None], np.round(n * 24).astype(int)], 1)
    _, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    if whence:
        to = np.repeat(v[f].mean(1), 3, 0) - v[corner]
        to = np.stack([np.bincount(inv, to[:, k]) for k in range(3)], 1) / np.bincount(inv)[:, None]
        return v[corner[first]], inv.reshape(-1, 3), n[first], to
    return v[corner[first]], inv.reshape(-1, 3), n[first], tone[corner[first]] if np.ndim(tone) else tone


def sheet(P, keep=None):
    """A grid of points as triangles."""
    n, m = P.shape[:2]
    i = np.arange(n * m).reshape(n, m)
    a, b, c, d = i[:-1, :-1].ravel(), i[1:, :-1].ravel(), i[:-1, 1:].ravel(), i[1:, 1:].ravel()
    f = np.stack([np.stack([a, b, c], 1), np.stack([c, b, d], 1)], 1).reshape(-1, 3)
    if keep is not None:
        f = f[keep.ravel()[f].any(1)]
    return P.reshape(-1, 3), f


# ------------------------------------------------------------------ faces fitted to the land

ROCK, SNOW, TURF, ICE = "A9ABAE", "E9EEF3", "6B7448", "BFD3DE"
BRIGHT = .8  # tones run past 1 on fresh rock, colours cannot: ROCK is lighter by as much


def light(p, places=12, turns=8, shades=5):
    """Rounds a piece to coarser steps, which nobody sees on rock and which pack to half the size."""
    low = p["v"].min(0)
    step = max(np.ptp(p["v"], 0).max() / 16000, 1 / 512) * places  # whole multiples of the packer's own unit
    p["v"] = low + np.round((p["v"] - low) / step) * step
    o = np.round((mk.oct8(p["n"]) - 127) / turns) * turns / 127
    z = 1 - np.abs(o).sum(1)
    x, y = o[:, 0].copy(), o[:, 1].copy()
    o[:, 0] = np.where(z < 0, (1 - np.abs(y)) * np.where(x >= 0, 1, -1), x)
    o[:, 1] = np.where(z < 0, (1 - np.abs(x)) * np.where(y >= 0, 1, -1), y)
    n = np.c_[o, z]
    p["n"] = n / np.linalg.norm(n, axis=1, keepdims=True)
    p["tone"] = np.round(p["tone"] * 200 / shades) * shades / 200
    return p


def rock_of(F, u0, u1, count, blur, every, limit, hidden, **o):
    """The rock itself between two places: points on the face, triangles, normals and tones."""
    v, f = F.skin(None, u0, u1, count, blur * F.du / .6, every, hidden=hidden, **o)
    v, f, n, to = creased(v, f, None, limit, True)
    return v, f, n, F.shade(v, n, to)


def laid_over(F, thick, bare, soft):
    """Snow or turf on a low rib, laid from above: soft cushions that lean against whatever stands behind them, thickest
    in the middle and gone towards each lip. bare: how much of the rock shows through. soft: how round their outline is."""
    rock = F.f > 0
    hill = np.broadcast_to(F.d * F.rise, (len(F.s), len(F.d)))
    top = np.maximum(np.where(rock.any(1), F.h[len(F.h) - 1 - np.argmax(rock[:, ::-1], 1)], -99), hill)
    n = int(5 / F.du)
    away = np.hypot(*np.mgrid[-n:n + 1, -n:n + 1]) * F.du
    banked = np.minimum(grey_dilation(top, structure=-.7 * away - .3), top + 1.6 * thick)
    banked = gaussian_filter(np.maximum(banked, top), .6 / F.du, mode="nearest")
    S, D = np.meshgrid(F.s, F.d, indexing="ij")
    step = np.hypot(*np.gradient(gaussian_filter(top, .8 / F.du, mode="nearest"), F.du)) > 1.7  # it does not hang down over one
    on = (np.hypot(*np.gradient(banked, F.du)) < 1.1) & ~step & (top > hill + .5) & (g.fbm(S / 9, D / 9, 2, 71) > bare)
    on = gaussian_filter(binary_opening(on, iterations=2).astype(float), soft / F.du) > .5  # no corners, and no crumbs
    on &= ~step
    parts, _ = label(on)
    size = np.bincount(parts.ravel())[1:] * F.du ** 2
    on &= np.append(0, size)[parts] >= min(160, size.max())  # a small one is only a white square on the rock
    sheet = np.where(on, banked - .4 + .8 * thick * (1 - np.exp(-distance_transform_edt(on) * F.du / 1.4)), -99)
    H = F.h[None, :, None]
    return (np.clip(np.minimum(sheet[:, None] - H, H - top[:, None] + 1.5) / F.du, -1, 1) * .5).astype(np.float32)


def lying_of(F, lying, u0, u1, count, blur, every, **o):
    """What lies on its ledges, as a solid of its own that thins out into the rock: its edges are where it goes under."""
    def solid(i0, i1):
        if lying.ndim == 3:  # it is one already
            return lying[i0:i1]
        return np.clip((F.d - lying[i0:i1, :, None]) / F.du * .5, -.5, .5).astype(np.float32)

    near = np.ones_like(F.D) if lying.ndim == 3 else maximum_filter((lying < F.D + .3).astype(np.float32), int(2.4 / F.du) + 1)

    def clear(v):  # what lies in the rock is not kept, nor what shows in a hollow of it where nothing lies
        return (F.read(F.f, v) < .25) & (F.under(near, v) > .5)
    q = F.skin(solid, u0, u1, count, max(blur, .75) * F.du / .6, every, keep=clear, **o)
    if q is None:
        return None
    v, f, n, _ = creased(*q, None, 66, True)
    sky = 1 - .22 * np.clip((F.read(F.full[1][1], v + n * 3 + [0, 2.5, 0], 2) - .25) / .5, 0, 1)
    return v, f, n, sky[:, None] * np.array([1, 1, 1.0]) + (1 - sky[:, None]) * np.array([-.05, .02, .10])


# Blur, how coarse, which edges stay hard, and how far into the hill it goes on: from afar the land itself is coarser.
NEAR, MIDDLE, FAR = (0, 1, 30, 3), (.85, 2, 40, 8), (1.6, 3, 50, 14)
LEVELS = NEAR, MIDDLE, FAR


def level(F, lying, ice, u0, u1, rock, top, origin, what, how):
    """One level of detail of a stretch of face: rock, what lies on its ledges, and ice."""
    lie, (blur, every, *_) = SNOW if what == "Snow" else TURF, how

    def made(q, color, mat, k=1.0, **o):
        v, f, n, c = q
        p, f = F.place(v, f)
        return light(pack.piece(p - origin, f, F.turned(v, n), c * k, color, mat, **o))
    if how is FAR:  # one body is all of it, and only its tone tells where something lies
        v, f, n, c = rock_of(F, u0 - .6, u1 + .6, rock + top, *how)
        a, b = (np.array([int(h[k:k + 2], 16) for k in (0, 2, 4)]) for h in (ROCK, lie))
        base = np.maximum(a, b)
        on = gaussian_filter((F.D - lying > .3).astype(float), (2 / F.du, 1 / F.dh))
        on = (g.smooth(F.under(on, v + [0, 1.5, 0]), .15, .55) * g.smooth(n[:, 1], -.05, .4))[:, None]
        return [made((v, f, n, BRIGHT * a * c * (1 - on) + b * on), "%02X%02X%02X" % tuple(base), "Rock", 1 / base)]
    # Whoever sees the nearest level stands at the foot of it.
    stone, laid = rock_of(F, u0 - .6, u1 + .6, rock, *how, near=16 if how is NEAR else 34), lying_of(F, lying, u0 - .6, u1 + .6, top, blur, every)
    out = [made(stone, ROCK, "Rock", BRIGHT)]
    if laid:
        out.append(made(laid, lie, what))
    if ice:
        q = icicles(F, ice, int(u0), *((11, 5) if how is NEAR else (5, 3)))
        if q is not None:
            v, f, n, c = creased(q[0] - origin, *q[1:], 80)
            out.append(light(pack.piece(v, f, n, c, ICE, "Ice", alpha=.2)))
    return out


def crest(tall, wild, seed, lean=.09, shelf=8, noses=()):
    """A wall that leans back a little up to a shelf, then goes on. noses: (along, up, out) where it bulges over."""
    def wall(S, H, B):
        a = tall + wild * g.noise(S / 50, 0 * S, seed)
        d = lean * np.maximum(H, 0) + shelf * g.smooth(H, a, a + 7) + 4 * g.noise(S / 48, H / 60, seed + 1)
        for s, h, out in noses:
            d = d - out * np.exp(-((S - s) / 17) ** 2) * np.exp(-((H - h) / np.where(H > h, 24, 13)) ** 2)
        return d
    return wall


def close_by(seed, out=3):
    """A wall that keeps to the land, `out` before it."""
    return lambda S, H, B: 3 * g.noise(S / 60, H / 70, seed + 1) - out


def fitted(name, stretches, what="Snow", snowy=.86, counts=((5400, 900), (1400, 260), (540, 90)), reach=(170, 480, 1300), least=(.45, .8, 1.6), bare=None, slope=1.5):
    """Faces that belong to one place each: every variant stands where the road is `mid` studs down."""
    variants, spots = [], []
    for stretch in stretches:
        s0, s1, side, parts, _ = stretch
        cuts = np.linspace(s0, s1, parts + 1)
        for a, b in zip(cuts[:-1], cuts[1:]):
            F = face_of(stretch, (a - 24, b + 24))
            F.paint(snowy)
            ice = seeps(F, a, b, int(500 + a)) if snowy > .8 else None
            mid = int(round((a + b) / 8)) * 4
            spots.append((mid, side))
            # From a point on the face itself, for the distance is measured to it.
            origin = land.point(float(mid), side * (land.half(float(mid)) + 14), 24)
            variants.append([level(F, lying, ice, a, b, n, k, origin, what, how) for (n, k), lying, how in zip(counts, F.laid(what, least, bare and bare(F), slope), LEVELS)])
    for k, v in enumerate(variants):
        pack.pack(name + "ABCDEFGHIJ"[k], [v], reach)
        print("\t%s = { %d, %d }," % (name + "ABCDEFGHIJ"[k], *spots[k]))
    return variants, spots


class Hill:
    """An even slope for faces that can stand anywhere: it rises towards +Z, `steep` degrees, from y = 0 at the origin."""
    def __init__(self, steep):
        self.rise = np.tan(np.radians(steep))

    def ground(self, x, z):
        return z * self.rise

    def point(self, s, lateral=0.0, up=0.0):
        s = np.asarray(s, float)
        return np.stack([s, 0 * s, 0 * s], -1)

    def half(self, s):
        return 0 * np.asarray(s, float)

    def flatR(self, s):
        return np.broadcast_to([0, 0, 1.0], np.shape(s) + (3,)).copy()


def crag(steep, across, tall, seed, above=.62, roof=.8, lean=.24, dip=.12, step=.6, top=17, out=2.0, teeth=.16, **options):
    """A face that grows out of an even slope: upright in front, broken off at the top, gone into the hill at its ends.
    Its middle is at the origin."""
    hill = Hill(steep)
    low, high = -tall * .62, tall * above

    def wall(S, H, B):
        flat = 1 / hill.rise
        base = -tall * .42 + tall * .10 * g.noise(S / across * 4, S * 0, seed)
        slant = S / across + .35 * H / tall  # its top is an edge of leaning teeth, not a row of steps
        crown = tall * (.50 + .13 * g.noise(S / across * 4, S * 0 + 3, seed) - teeth * np.abs(2 * g.noise(slant * 5, S * 0, seed + 1)) - .4 * teeth * np.abs(2 * g.noise(slant * 13, S * 0, seed + 2)))
        ends = np.abs(S) / (across / 2) + .16 * g.noise(H / tall * 3, S / 60, seed + 3)
        crown = crown - tall * .75 * g.smooth(ends, .45, 1.0) ** 1.5  # lower towards its ends
        front = base * flat - out + lean * (H - base)
        slope = H * flat
        gone = np.maximum(np.clip((H - crown) / roof, 0, 1), np.maximum(g.smooth(ends, .86, 1.04), g.smooth(base - H, 6, 12)))
        return np.minimum(front, slope + top) * (1 - gone) + (slope + top) * gone
    return Face(hill, -across / 2 - 14, across / 2 + 14, 1, high, wall, step=step, foot=0, low=low, dip=dip, seed=seed, close=None, **options)


def standing(F, lying, rock, top, how):
    """A level of a face that can stand anywhere. Its ledges take their stuff from the server's part called Ledge."""
    a, b, far, how = F.s[0], F.s[-1], dict(near=1e5), (*how[:3], how[3] * F.du / .6)
    v, f, n, c = rock_of(F, a, b, rock, *how, **far)
    p, f = F.place(v, f)
    out = [light(pack.piece(p, f, F.turned(v, n), c * BRIGHT, ROCK, "Rock", role="Face"))]
    q = lying_of(F, lying, a, b, top, *how[:2], **far)
    if q:
        v, f, n, c = q
        p, f = F.place(v, f)
        out.append(light(pack.piece(p, f, F.turned(v, n), c, SNOW, "Snow", role="Ledge")))
    return out


def crags():
    """For land of about 58 degrees, 70 to 120 studs across."""
    made = []
    for k, (wide, tall, o) in enumerate([
        (118, 84, dict(dip=.10)), (96, 96, dict(dip=-.16, lean=.2)), (128, 66, dict(dip=.20)), (84, 74, dict(dip=-.06)),
        (106, 72, dict(dip=-.12, lean=.28)), (78, 92, dict(dip=.07, lean=.17))]):
        F = crag(58, wide, tall, 300 + k, wide=46, thick=24, joint=15, ledge=1.6, **o)
        F.paint(.5)
        made.append([standing(F, lying, n, m, how) for (n, m), lying, how in zip(((4200, 700), (1200, 240), (400, 150)), F.laid(), LEVELS)])
    return made


def outcrops():
    """Ribs of the beds that break out of a hillside of about 33 degrees."""
    made = []
    for k, (wide, tall, o) in enumerate([
        (46, 15, dict(dip=.10)), (34, 21, dict(dip=-.14, lean=.10)), (58, 12, dict(dip=.05)), (28, 14, dict(dip=.22, lean=.05)), (40, 18, dict(dip=-.05))]):
        F = crag(33, wide, tall, 400 + k, wide=17, thick=8, joint=6.5, bold=.36, grain=.45, step=.36, top=10, crumb=60, out=1.2, above=1.75, roof=tall * .8, teeth=.22, **{"lean": .16, **o})
        F.paint(.5)
        made.append([standing(F, lying, n, m, how) for (n, m), lying, how in zip(((1130, 250), (310, 160), (108, 72)), [laid_over(F, *q) for q in ((1.7, -.4, .8), (2.1, -.45, 1.7), (2.8, -.5, 2.6))], LEVELS)])
    return made


# ------------------------------------------------------------------ blocks


def block(seed, size, cuts=9, notch=1, layers=0.0, round_=.028, tilt=8, wild=.35):
    """A block of rock: a box along its joints with corners cut off, a piece or two broken out, and its beds showing.
    size: half lengths. Returns a field that is below 0 inside, and its reach."""
    rng = np.random.default_rng(seed)
    a = np.asarray(size, float)
    turn = _turn(rng.uniform(-tilt, tilt), rng.uniform(-6, 6), rng.uniform(-tilt, tilt))
    normals, far = [], []
    for k in range(3):
        for s in (-1, 1):
            m = np.eye(3)[k] * s + rng.normal(0, wild * .28, 3)
            m /= np.linalg.norm(m)
            normals.append(m), far.append(a[k] * rng.uniform(.88, 1.06))
    for _ in range(cuts):
        m = rng.normal(0, 1, 3) * [1, .8, 1]
        m /= np.linalg.norm(m)
        normals.append(m), far.append(np.sqrt(((m * a) ** 2).sum()) * rng.uniform(.80, 1.12) * 1.08)
    normals, far = np.array(normals), np.array(far)
    bites = []
    for _ in range(notch):
        c = rng.choice([-1, 1], 3) * a * rng.uniform(.75, 1.05, 3)
        c[1] = abs(c[1])
        w = a * rng.uniform(.35, .75, 3)
        bites.append((c, w, _turn(rng.uniform(-9, 9), rng.uniform(-14, 14), rng.uniform(-9, 9))))
    r = a.min()

    def field(p):
        q = p @ turn
        if layers:
            t = q[:, 1] / (r * layers) + seed
            k = np.floor(t)
            in_ = (hashed3(k, 1, seed) - .3) * r * .16 + .05 * r * np.exp(-((t - k - .5) / .5 - np.sign(t - k - .5)) ** 2 / .02)
            q = q * (1 + (in_ / a.max())[:, None] * [1, 0, 1])
        d = q @ normals.T - far
        k = round_ * r
        out = np.logaddexp.reduce(d / k, 1) * k
        for c, w, t in bites:
            z = np.abs((q - c) @ t) - w
            out = np.maximum(out, -(np.logaddexp.reduce(z / (k * .6), 1) * k * .6))
        return out + (g.noise(p[:, 0] / r * 1.9 + p[:, 1] * .7 / r, p[:, 2] / r * 1.9 - p[:, 1] * .9 / r, seed) * .035 + g.noise(p[:, 0] / r * 5 + p[:, 1] / r * 3, p[:, 2] / r * 5, seed + 1) * .014) * r
    return field, np.linalg.norm(a) * 1.05


def hashed3(k, j, seed):
    return g.hashed(k, np.full(np.shape(k), j), seed=seed)


def _turn(x, y, z):
    x, y, z = np.radians([x, y, z])
    cx, sx, cy, sy, cz, sz = np.cos(x), np.sin(x), np.cos(y), np.sin(y), np.cos(z), np.sin(z)
    return np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]]) @ np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]) @ np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]])


def carve(field, low, high, step):
    axes = [np.arange(a, b + step, step) for a, b in zip(low, high)]
    grid = np.stack(np.meshgrid(*axes, indexing="ij"), -1).reshape(-1, 3)
    d = np.concatenate([field(grid[k:k + 60000]) for k in range(0, len(grid), 60000)]).reshape([len(a) for a in axes])
    d[0], d[-1], d[:, 0], d[:, -1], d[:, :, 0], d[:, :, -1] = 1, 1, 1, 1, 1, 1
    v, f, _, _ = measure.marching_cubes(d, 0, spacing=(step,) * 3)
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    if np.einsum("ij,ij->i", a - v.mean(0), np.cross(b - v.mean(0), c - v.mean(0))).sum() < 0:
        f = f[:, ::-1]
    return v + low, f


def boulders():
    """Blocks that have come down: y = 0 is the ground they are bedded in. About 7 studs across."""
    make = [
        ("squared", [(1, (3.6, 2.7, 3.1), (0, 1.3, 0), dict(notch=2))]),
        ("slab", [(2, (4.6, 1.35, 3.4), (0, 1.0, 0), dict(notch=1, layers=.8, tilt=12))]),
        ("worn", [(3, (3.5, 2.8, 3.3), (0, 1.2, 0), dict(notch=0, cuts=26, round_=.09, wild=.7))]),
        ("split", [(4, (2.0, 2.9, 3.0), (-2.2, 1.4, 0), dict(notch=1)), (5, (1.9, 2.5, 2.8), (2.35, .9, .5), dict(notch=1, tilt=14))]),
        ("wedge", [(26, (4.0, 2.3, 2.6), (0, .9, 0), dict(notch=1, tilt=24, wild=.7))]),
        ("three", [(7, (2.7, 2.1, 2.4), (-1.6, 1.0, .4), dict(notch=1)), (8, (1.9, 1.5, 1.7), (2.6, .6, -1.0), dict(notch=1)), (9, (1.2, 1.0, 1.1), (.8, .35, -3.0), dict(notch=0))]),
        ("layered", [(10, (3.4, 2.4, 2.7), (0, 1.1, 0), dict(notch=1, layers=.52, tilt=10))]),
        ("tall", [(11, (2.3, 3.7, 2.2), (0, 2.2, 0), dict(notch=2, tilt=14))]),
    ]
    bare, capped = [], []
    for k, (_, blocks) in enumerate(make):
        near = []
        for seed, size, at, o in blocks:
            field, reach = block(700 + seed, size, **o)
            v, f = carve(field, np.full(3, -reach), np.full(3, reach), reach / 30)
            near.append((v + at, f, len(f)))
        full = [(v, f) for v, f, _ in near]
        every = np.concatenate([v for v, _ in full])
        tree = cKDTree(every)
        ground = g.smooth(every[:, 1], -.3, 1.6)
        n = np.concatenate([mk.normals(v, f) for v, f in full])
        # How shut in a spot is: how much rock stands in front of it, near by.
        far = np.array([len(x) for x in tree.query_ball_point(every + n * 1.3, 1.25)], float)
        dark = 1 - .5 * g.smooth(far / np.median(far + 1), 1.0, 2.6)
        lichen = g.smooth(g.fbm(every[:, 0] / 1.6 + every[:, 1], every[:, 2] / 1.6, 3, 90 + k) + .5 * n[:, 1], .15, .7)
        shade = (.90 + .16 * g.fbm(every[:, 0] / 2.6, every[:, 1] / 1.7 + every[:, 2] / 2.6, 2, 95 + k)) * dark * (.62 + .38 * ground)
        tone = shade[:, None] * (1 - lichen[:, None] * np.array([.05, .04, .17]))
        for out, cap in ((bare, False), (capped, True)):
            levels = []
            for count, top, lift in ((460, 170, .03), (150, 60, .16), (40, 24, .36)):  # coarse rock would come through its snow
                parts = []
                total = sum(c for _, _, c in near)
                for v, f, c in near:
                    a, b = mk.fewer(v, f, int(count * c / total))
                    _, i = tree.query(a, k=min(5, len(every)))
                    a, b, m, t = creased(a, b, tone[i].mean(1), 24)
                    side = np.round(m * 2.2).astype(int)  # no two sides broke or weathered quite alike
                    t = t * (.90 + .22 * g.hashed(side[:, 0], side[:, 1], side[:, 2], seed=k))[:, None]
                    parts.append(light(pack.piece(a, b, m, t * BRIGHT, ROCK, "Rock", role="Face")))
                if cap:
                    snow = blanket(full, top, 900 + k)
                    snow["v"] = snow["v"] + [0, lift, 0]
                    parts.append(light(snow))
                levels.append(pack.merge(parts))
            out.append(levels)
    return bare, capped


def blanket(meshes, count, seed, thick=.55, wind=(.92, .38)):
    """What has settled on blocks: a sheet over their tops, thickest away from the wind, thin at its edges."""
    v = np.concatenate([a for a, _ in meshes])
    step = .22
    low, high = v[:, [0, 2]].min(0) - 1, v[:, [0, 2]].max(0) + 1
    shape = np.ceil((high - low) / step).astype(int) + 1
    top = np.full(shape, -9.0)
    for a, f in meshes:  # the highest surface above each spot
        p = np.concatenate([a[f].mean(1), a, (a[f[:, 0]] + a[f[:, 1]]) / 2])
        i = np.round((p[:, [0, 2]] - low) / step).astype(int)
        np.maximum.at(top, (i[:, 0], i[:, 1]), p[:, 1])
    top = maximum_filter(top, 3)
    rock = top > .25
    flat = np.where(rock, top, -1)
    gx, gz = np.gradient(gaussian_filter(flat, 1.2), step)
    level_ = rock & (np.hypot(gx, gz) < .8)
    level_ = binary_opening(level_, np.ones((4, 4)))
    parts, _ = label(level_)
    level_ &= np.bincount(parts.ravel())[parts] * step * step > 2.2
    level_ = gaussian_filter(level_.astype(float), 2) > .5
    inside, outside = distance_transform_edt(level_) * step, distance_transform_edt(~level_) * step
    X, Z = np.meshgrid(low[0] + np.arange(shape[0]) * step, low[1] + np.arange(shape[1]) * step, indexing="ij")
    lee = g.smooth(X * wind[0] + Z * wind[1], -4, 3)
    much = thick * (.45 + .75 * lee) * (1 - np.exp(-inside / .6)) * (1 + .3 * g.noise(X / 1.7, Z / 1.7, seed))
    on = level_ & rock
    soft = gaussian_filter(np.where(on, top, 0), 2) / np.maximum(gaussian_filter(on.astype(float), 2), 1e-4)
    # Rounded off where it hangs over the edge of the block.
    y = np.where(outside > 0, soft - .04 - .7 * outside, np.maximum(soft, top - .2) + much)
    p, f = sheet(np.stack([X, y, Z], -1), outside < .5)
    ids, inv = np.unique(f.ravel(), return_inverse=True)
    p, f = p[ids], inv.reshape(-1, 3)[:, ::-1]
    p, f = mk.fewer(tidy(p, f, 12), f, count)
    p, f, n, _ = creased(tidy(p, f, 1), f, 1.0, 75)
    return pack.piece(p, f, n, 1.0, SNOW, "Snow", role="Ledge")


def stones(w, h, seed, size, low, share=.9, step=.42):
    """Loose stones lying close together over a patch: height above it at each spot, and a shade for each stone.
    size(x, z) gives how large they are there, low(x, z) how much of the patch they cover."""
    rng = np.random.default_rng(seed)
    x, z = np.arange(-w / 2, w / 2 + step, step), np.arange(-h / 2, h / 2 + step, step)
    X, Z = np.meshgrid(x, z, indexing="ij")
    Y, T = np.zeros(X.shape), np.full(X.shape, .55)
    n = int(w * h * share / 1.6)
    px, pz = rng.uniform(-w / 2, w / 2, n), rng.uniform(-h / 2, h / 2, n)
    r = size(px, pz) * rng.uniform(.55, 1.35, n) * (1 + 1.1 * (rng.random(n) < .07))
    keep = rng.random(n) < low(px, pz)
    for k in np.argsort(r):
        if not keep[k]:
            continue
        i0, i1 = np.searchsorted(x, [px[k] - r[k] * 1.5, px[k] + r[k] * 1.5])
        j0, j1 = np.searchsorted(z, [pz[k] - r[k] * 1.5, pz[k] + r[k] * 1.5])
        a, b = X[i0:i1, j0:j1] - px[k], Z[i0:i1, j0:j1] - pz[k]
        if a.size == 0:
            continue
        # The upper hull of a handful of planes.
        turn = rng.random() * 6.3
        top = np.full(a.shape, r[k] * rng.uniform(.5, .85))
        top = top + (a * np.cos(turn) + b * np.sin(turn)) * rng.uniform(0, .35)
        for q in range(5):
            t = turn + (q + rng.uniform(-.25, .25)) / 5 * 2 * np.pi
            top = np.minimum(top, (r[k] * rng.uniform(.72, 1.05) - (a * np.cos(t) + b * np.sin(t))) * rng.uniform(1.3, 2.6))
        on = top > Y[i0:i1, j0:j1]
        Y[i0:i1, j0:j1] = np.where(on, top, Y[i0:i1, j0:j1])
        T[i0:i1, j0:j1] = np.where(on, rng.uniform(.74, 1.06), T[i0:i1, j0:j1])
    return X, Z, Y, T


def screes():
    """Fans of broken stone, small at the top and large at the foot. They lie flat here: the server tilts them to the
    slope, which rises towards +Z."""
    made = []
    for k, (w, h) in enumerate([(34, 46), (26, 34), (44, 36)]):
        def spread(x, z, w=w, h=h, k=k):
            t = z / h + .5  # 0 at the foot, 1 at the top
            wide = (.16 + .84 * (1 - np.clip(t, 0, 1)) ** .8) * w / 2 * .92
            edge = np.abs(x + 3 * g.noise(z / 11, x * 0, 800 + k)) / wide
            foot = g.smooth(t, .02, .16 + .06 * g.noise(x / 6, x * 0, 810 + k))
            return (1 - g.smooth(edge + .22 * g.noise(x / 4, z / 4, 820 + k), .62, 1.0)) * foot * (1 - g.smooth(t, .9, 1))
        X, Z, Y, T = stones(w, h, 830 + k, lambda x, z: .55 + 1.15 * np.clip(.62 - z / h, 0, 1) ** 1.6, spread, 1.5)
        body = spread(X, Z)
        lies = gaussian_filter(body, 3)
        Y = Y + 1.3 * g.smooth(lies, .1, .7) - 1.15
        dark = 1 - .45 * np.clip((gaussian_filter(Y, 2.2) - Y) / .5, 0, 1)
        tone = (T * dark)[..., None] * (1 + g.noise(X / 9, Z / 9, 840 + k)[..., None] * np.array([.03, 0, -.05]))
        v, f = sheet(np.stack([X, Y, Z], -1), Y > -.85)
        f = f[:, ::-1]
        tree, levels = cKDTree(v), []
        for n in (2300, 620, 130):
            a, b = mk.fewer(v, f, n)
            _, i = tree.query(a)
            a, b, m, t = creased(a, b, tone.reshape(-1, 3)[i], 30)
            levels.append([light(pack.piece(a, b, m, t * BRIGHT, ROCK, "Rock", role="Face"))])
        made.append(levels)
    return made


def remnants():
    """Old snow left in hollows: thin, melted back in bays round its edge, dirty, and darkest where it is thinnest."""
    made = []
    for k, (l, w) in enumerate([(26, 15), (18, 18), (38, 13)]):
        x, z = np.linspace(-.62, .62, 74), np.linspace(-.62, .62, 60)
        X, Z = np.meshgrid(x, z, indexing="ij")
        a = np.arctan2(Z, X)
        r = np.hypot(X, Z) / (.40 + .075 * g.noise(np.cos(a) * 1.6 + k * 7, np.sin(a) * 1.6, 870 + k) + .045 * g.noise(np.cos(a) * 5, np.sin(a) * 5 + k, 880 + k))
        thick = np.maximum(1 - r, 0) ** .55
        cups = .5 + .5 * g.noise(X * l / 1.5, Z * w / 1.5, 890 + k)  # the sun melts it into shallow cups
        Y = 1.25 * thick - .16 * cups * g.smooth(thick, .2, .6) - .35
        dirt = g.smooth(1 - thick, .15, .85) * .45 + .25 * g.smooth(g.fbm(X * l / 4, Z * w / 4, 3, 895 + k), 0, .5) + .10 * cups
        tone = 1 - dirt[..., None] * np.array([.30, .34, .42])
        v, f = sheet(np.stack([X * l, Y, Z * w], -1), Y > -.34)
        f, tree = f[:, ::-1], cKDTree(v)
        made.append([])
        for n in (520, 150, 36):
            a_, b = mk.fewer(tidy(v, f, 3), f, n)
            _, i = tree.query(a_)
            a_, b, m, t = creased(a_, b, tone.reshape(-1, 3)[i], 70)
            made[-1].append([light(pack.piece(a_, b, m, t, SNOW, "Snow"))])
    return made


def drifts():
    """Wind drifts: a sharp lip where the wind scours, a long soft tail behind. The wind blows towards +X."""
    made = []
    for k, (l, w, h) in enumerate([(22, 12, 2.6), (15, 15, 2.0), (30, 11, 3.2)]):
        x, z = np.linspace(-.32, 1, 60), np.linspace(-1, 1, 44)
        X, Z = np.meshgrid(x, z, indexing="ij")
        bend = X - .22 * Z * Z - .06 * g.noise(Z * 2, Z * 0, 850 + k)  # horns trail on both sides
        lip = np.where(bend < 0, np.maximum(1 + bend / .20, 0) ** 1.7, np.maximum(1 - bend / 1.0, 0) ** 1.5)
        across = np.maximum(1 - (np.abs(Z) * (1 + .25 * X)) ** 2.2, 0)
        Y = h * lip * across * (1 + .16 * g.noise(X * 5, Z * 3, 860 + k)) - .35
        v, f = sheet(np.stack([X * l * .75, Y, Z * w / 2], -1), Y > -.3)
        f = f[:, ::-1]
        made.append([])
        for n in (320, 100, 30):
            a, b = mk.fewer(tidy(v, f, 3), f, n)
            a, b, m, _ = creased(a, b, 1.0, 48)
            made[-1].append([light(pack.piece(a, b, m, 1.0, SNOW, "Snow"))])
    return made


# Where water.py lets water run down a face: along the road, how far to each side the rock stays wet.
WET = [(3500, 10), (3864, 9), (8092, 6), (8236, 6)]

# Faces that are fitted to one place each: from, to, side, in how many pieces, shape.
CORNICE = [
    (3292, 3600, 1, 3, dict(high=140, wall=crest(52, 16, 81, noses=((3470, 40, 5),)), seed=11, dip=-.15, out=7.5)),
    (3632, 4056, -1, 4, dict(high=150, wall=crest(48, 15, 71, noses=((3772, 36, 6), (3950, 46, 5))), seed=1, dip=.17, out=7.5)),
]
CLOSE = dict(wide=46, thick=28, joint=12.5, bold=1.1)  # riders pass within a few studs, and see little more than the foot
BENDS = [
    (7604, 7944, 1, 3, dict(high=140, follow=True, wall=close_by(27), seed=34, dip=-.12, **CLOSE)),
    (7988, 8404, -1, 4, dict(high=130, follow=True, wall=close_by(29), seed=45, dip=.15, **CLOSE)),
]


def face_of(stretch, part=None):
    s0, s1, side, _, options = stretch
    return Face(land, s0, s1, side, part=part, **options)


def cornice():
    return fitted("Cornice", CORNICE)


HUGE = dict(step=1.2, wide=84, thick=46, joint=28, bold=1.8, grain=2.2, deep=130)  # how walls are broken that nobody comes near
TALL = dict(wide=74, thick=42, joint=24, bold=1.6, grain=1.8)

QUARRY = [
    (4316, 4496, 1, 2, dict(high=128, follow=True, wall=close_by(21), seed=31, dip=.12)),
    (4496, 5072, 1, 6, dict(high=140, low=-13, follow=True, wall=close_by(23), seed=32, dip=.05, step=.9, wide=70, thick=32, joint=22, bold=1.4, grain=1.6)),
]
ACROSS = [(3296, 3596, -1, 3, dict(high=176, low=-92, follow=True, wall=close_by(25, 4), seed=33, dip=.10, close=96.0, **HUGE))]
VALLEY = [(7596, 7964, -1, 4, dict(high=196, low=-52, follow=True, wall=close_by(28, 4), seed=36, dip=-.09, close=88.0, **HUGE))]
# So far from the road the land goes on. Its brow is a cut edge, and rock has to stand before it and so much above.
RIM, ABOVE = 206, 60
RAVINE = [
    (5772, 6100, 1, 3, dict(high=196, low=-56, follow=True, wall=close_by(27, 4), seed=35, dip=.06, close=60.0, far=RIM, above=ABOVE, jag=28, fall=20, ragged=20, step=.9, deep=190, **TALL)),
    (6180, 6364, 1, 1, dict(high=236, low=14, follow=True, wall=close_by(26, 4), seed=38, dip=.06, close=100.0, far=RIM, above=ABOVE, jag=28, fall=16, ragged=20, step=.9, deep=240, **TALL)),
]
CROWN = [(3576, 3880, -1, 3, dict(high=318, low=112, follow=True, wall=close_by(27, 4), seed=39, dip=.17, close=30.0, far=RIM, above=57, behind=4, jag=46, fall=50, ragged=16, step=1.0, deep=225, ledge=.5, **TALL))]


def quarry():
    """The mountain above the gallery, and the old slate quarry behind the dirt track."""
    return fitted("Quarry", QUARRY, snowy=.7, counts=((3600, 700), (1000, 200), (400, 70)))


def across():
    """The wall on the far side of the ravine at the first bend."""
    return fitted("Across", ACROSS, counts=((2400, 480), (800, 170), (360, 60)), reach=(260, 520, 1300))


def thawed(F, dry=0.0):
    """Where the snow in the gorge has gone: low down nearly all of it. dry: how much less of it stays at each place."""
    return g.noise(F.S / 34, F.D / 22, 95) - .95 + 1.3 * g.smooth(F.H, 40, 150) - dry < 0


def ravine():
    """The wall that leads along the gorge to the fall. It makes the skyline there."""
    return fitted("Ravine", RAVINE, snowy=.6, counts=((3800, 500), (1200, 200), (460, 70)), reach=(260, 520, 1300), least=(.8, 1, 1.6), bare=thawed, slope=2.4)


def crown():
    """The top of the mountain above the cornice, where the land alone would be a row of spikes against the sky. Its foot
    stands behind the head of the cornice."""
    return fitted("Crown", CROWN, snowy=.7, counts=((3400, 600), (1100, 240), (440, 90)), reach=(260, 520, 1300), least=(.8, 1, 1.6), slope=2)


class Line:
    """The land seen from a straight line between two places, for a wall that stands across the road's own direction."""
    def __init__(self, a, b, y):
        self.a, self.along = np.array([a[0], y, a[1]]), np.array([b[0] - a[0], 0, b[1] - a[1]])
        self.long = np.linalg.norm(self.along)
        self.along = self.along / self.long
        self.ground, self.edge = land.ground, land.edge

    def point(self, s, lateral=0.0, up=0.0):
        return self.a + self.along * np.asarray(s, float)[..., None]

    def half(self, s):
        return 0 * np.asarray(s, float)

    def flatR(self, s):
        return np.broadcast_to(np.array([-self.along[2], 0, self.along[0]]), np.shape(s) + (3,)).copy()


FLANKS = [  # from one place beside the road to another, both { along, out }; where the model belongs; how high; what lies on it
    ((3570, 146), (3606, 16), (3620, -1), 170, "Snow", .86),
    ((7552, 26), (7576, 158), (7624, 1), 170, "Grass", .15),
]


def flank_of(one):
    a, b, (mid, side), high, _, _ = one
    a, b = (land.point(float(s), side * (land.half(float(s)) + out))[[0, 2]] for s, out in (a, b))
    line = Line(a, b, land.point(float(mid))[1])
    way = line.flatR(0.0) @ (land.point(float(mid) + 40) - land.point(float(mid)))
    return line, Face(line, 0, line.long, 1 if way > 0 else -1, high=high, low=-40, follow=True, wall=close_by(25, 4), seed=37 + mid, dip=.14, close=2.0, **{**HUGE, "step": 1.0})


def flank():
    """Corners that face riders: one as they leave the first bend of the pass, one before the last bends."""
    variants, spots = [], []
    for k, one in enumerate(FLANKS):
        line, F = flank_of(one)
        mid, side = one[2]
        what, snowy = one[4:]
        F.paint(snowy)
        origin = land.point(float(mid), side * (land.half(float(mid)) + 14), 24)
        variants.append([level(F, lying, None, 0, line.long, n, m, origin, what, how) for (n, m), lying, how in zip(((3800, 700), (1100, 220), (400, 70)), F.laid(what), LEVELS)])
        spots.append((mid, side))
        pack.pack("Flank" + "AB"[k], [variants[k]], (260, 560, 1300))
    return variants, spots


def valley():
    """The wall across the ravine that closes the view above the last bends."""
    return fitted("Valley", VALLEY, what="Grass", snowy=.2, counts=((3000, 600), (900, 190), (380, 70)), reach=(260, 560, 1300))


def bends():
    """The bends above the village: grass on the ledges, moss below them."""
    return fitted("Bend", BENDS, what="Grass", snowy=.12, counts=((5200, 1000), (1300, 280), (500, 100)))


def kit():
    """What can lie anywhere."""
    made = crags()
    for k, one in enumerate(made):
        pack.pack("Crag" + "ABCDEF"[k], [one], (170, 430, 1200))
    pack.pack("Outcrop", outcrops(), (110, 300, 850))
    bare, capped = boulders()
    pack.pack("Boulder", bare, (70, 190, 520))
    pack.pack("BoulderSnow", capped, (70, 190, 520))
    pack.pack("Scree", screes(), (90, 260, 700))
    pack.pack("Drift", drifts(), (80, 220, 600))
    pack.pack("OldSnow", remnants(), (70, 200, 520))


if __name__ == "__main__":
    import land, pack
    for name in sys.argv[1:] or ["cornice"]:
        globals()[name]()
