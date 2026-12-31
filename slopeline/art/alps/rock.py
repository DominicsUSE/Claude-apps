"""Rock faces of the alpine course."""
import os, sys
import numpy as np
from scipy.ndimage import gaussian_filter, minimum_filter, maximum_filter, label, binary_opening, distance_transform_edt
from scipy.spatial import cKDTree
from skimage import measure
import geology as g
import make as mk



def cover(D, m, foot=None, row=0):
    """What lies on a face: fills every step from its lip up, `m` studs back for each row up.
    `foot`: how far out it lies at the bottom, `row` rows up."""
    S = D.copy()
    if foot is not None:
        S[:, :row + 1] = foot
    for j in range(row + 1, D.shape[1]):
        S[:, j] = np.minimum(D[:, j], S[:, j - 1] + m)
    return S


def lying_on(F, m, foot=None, least=.5, lip=.32):
    """The sheet of snow or turf on a face's ledges, and where there is any. It bulges a little over the lip."""
    D, dh = F.D, F.dh
    row = max(int((0 - F.h[0]) / dh), 0)
    S = cover(D, m * dh, foot, row)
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
    parts, _ = label(on)
    big = np.bincount(parts.ravel(), deep.ravel()) * F.du * dh
    on &= big[parts] > 2.5  # crumbs only make noise
    on &= gaussian_filter(np.where(on, tall, 0), (1.2 / F.du, 0)) > least
    # On the big ledges the wind builds the snow out over the edge.
    out = np.minimum(1.5, lip * tall)
    if lip > .3:
        out = out + 2.6 * g.smooth(tall, 4.5, 9) * g.smooth(g.noise(F.S / 13, F.S * 0, 77), -.35, .4)
    S = np.where(on, S - .12 - out * np.exp(-rise / (.45 * tall + .35)), D + .45)
    return S, on


def icicles(F, u0, u1, seed, count=46, sides=5, groups=4, high=62):
    """Ice hanging from the lips where water seeps out, in a few thick groups. Points and triangles in the world."""
    rng = np.random.default_rng(seed)
    D, du, dh = F.D, F.du, F.dh
    i0, i1 = np.searchsorted(F.s, [u0 + 2, u1 - 2])
    # A lip is where the face steps back below: how far it does, a couple of studs down.
    down = max(int(1.6 / dh), 1)
    step = np.zeros_like(D)
    step[:, down:] = D[:, :-down] - D[:, down:]
    step[(F.H < 7) | (F.H > high)] = 0
    lips = (step == maximum_filter(step, (1, int(3 / dh)))) & (step > .9)
    dense = gaussian_filter(np.where(lips, np.minimum(step, 4), 0), (5 / du, 5 / dh))
    dense[:i0] = dense[i1:] = 0
    ice = []
    for _ in range(groups):
        i, j = np.unravel_index(np.argmax(dense), dense.shape)
        if dense[i, j] <= 0:
            break
        spread = rng.uniform(4, 8)
        for a, b in zip(*np.nonzero(lips[max(i - 25, 0):i + 26, max(j - 20, 0):j + 21])):
            a, b = a + max(i - 25, 0), b + max(j - 20, 0)
            thick = np.exp(-((F.s[a] - F.s[i]) / spread) ** 2)
            long = (1.6 + 11 * rng.random() ** 2.6) * thick ** .6 * min(step[a, b] / 1.5, 1.5)
            d = D[a, b] + rng.uniform(.1, .5)
            free = np.flatnonzero(D[a, :b - 1][::-1] < d + .1)  # it stops where rock stands out again
            long = min(long, free[0] * dh if len(free) else long, F.h[b] - 1)
            if long > 1 and rng.random() < .85 * thick:
                ice.append((long, a, F.s[a] + rng.uniform(-.3, .3), F.h[b], d, rng.random() * 6, rng.uniform(.2, .34)))
        x, y = np.ogrid[:dense.shape[0], :dense.shape[1]]
        dense *= 1 - np.exp(-((x - i) * du / 16) ** 2 - ((y - j) * dh / 13) ** 2)
    ice = sorted(ice, reverse=True)[:count]
    if not ice:
        return None
    q = np.arange(sides)
    n = (q + 1) % sides
    one = np.concatenate([np.stack([q, q + sides, n], 1), np.stack([n, q + sides, n + sides], 1), np.stack([q + sides, q + 2 * sides, n + sides], 1), np.stack([n + sides, q + 2 * sides, n + 2 * sides], 1),
                          np.stack([q + 2 * sides, np.full(sides, 3 * sides), n + 2 * sides], 1)])
    V = []
    for long, a, s, h, d, turn, wide in ice:
        wide += .085 * long
        c, r = F.c[a] + F.r[a] * (F.half[a] + d), F.r[a]
        along = np.array([-r[2], 0, r[0]]) * F.side
        t = turn + q / sides * 2 * np.pi
        for y, w in ((.5, wide * 1.5), (-long * .12, wide), (-long * .5, wide * .62)):
            V.append(c + [0, h + y, 0] + along * (np.cos(t) * w + s - F.s[a])[:, None] + r * (np.sin(t) * w * F.side)[:, None])
        V.append((c + [0, h - long, 0] + along * (s - F.s[a]))[None])
    f = (one[None] + (np.arange(len(ice)) * (3 * sides + 1))[:, None, None]).reshape(-1, 3)
    v = np.concatenate(V)
    a, b, c = v[f[0]]
    return v, f if np.cross(b - a, c - a) @ (a - v[:sides].mean(0)) > 0 else f[:, ::-1]


def shut(D, du, dh, scales=((1.4, .5), (4, .8), (11, 1.0)), deep=(1.6, 4.5, 11)):
    """Sky light a face gets, 1 where it stands free: from how far each spot lies behind those round it."""
    out = np.ones_like(D)
    for (s, k), d in zip(scales, deep):
        behind = D - gaussian_filter(D, (s / du, s / dh), mode="nearest")
        out *= 1 - k * .62 * np.clip(behind / d, 0, 1) ** .8
        out *= 1 + .10 * np.clip(-behind / d, 0, 1)
    return out


def run_down(source, dh, fall):
    """Carries what starts at a spot down the face, fading over `fall` studs."""
    out, keep = source.copy(), np.exp(-dh / fall)
    for j in range(out.shape[1] - 2, -1, -1):
        out[:, j] = np.maximum(out[:, j], out[:, j + 1] * keep)
    return out


class Face:
    """A face over a stretch of road, as depth behind the road's edge for every (along, up)."""

    def __init__(self, land, s0, s1, side, high, wall, du=.6, dh=.55, foot=8.0, low=-4.0, dip=.17, end=(1, 1), seed=1, small=14, step=1.0, flags=.12, close=6.0, big=1.0, follow=False, far=220, ragged=0):
        self.du, self.dh, self.side = du, dh, side
        self.s = np.arange(s0, s1 + du, du)
        self.h = np.arange(low, high + dh, dh)
        S, H = np.meshgrid(self.s, self.h, indexing="ij")
        self.S, self.H = S, H
        c, r, half = land.point(self.s), land.flatR(self.s) * side, land.half(self.s)
        from scipy.ndimage import gaussian_filter1d
        r = gaussian_filter1d(r, 6 / du, axis=0, mode="nearest"); r /= np.linalg.norm(r, axis=1, keepdims=True)
        self.c, self.r, self.half = c, r, half
        # Where the land itself passes each height.
        ds = np.arange(0, far, 1.0)
        U = S * 1.0
        X = c[:, None, 0] + r[:, None, 0] * (half[:, None] + ds)
        Z = c[:, None, 2] + r[:, None, 2] * (half[:, None] + ds)
        G = np.nan_to_num(land.ground(X, Z), nan=-1e3) - c[:, 1:2]
        if close is not None:  # another road may run along the foot: then the face starts beyond that
            other = (land.edge(X, Z) < 3) & (ds > 8) & (ds < 110)
            close = np.where(other.any(1), ds[::-1][np.argmax(other[:, ::-1], 1)] + 5, close)
            close = gaussian_filter1d(maximum_filter(close.astype(float), int(14 / du)), 5 / du, mode="nearest")[:, None]
            G[ds < close] = -1e3
        G = np.maximum.accumulate(G, 1) + ds * 1e-5
        D0 = np.stack([np.interp(self.h, G[i], ds, left=0, right=far + 10) for i in range(len(self.s))])
        if isinstance(land, Hill):
            D0 = H / land.rise
        self.D0 = D0
        inside = gaussian_filter(minimum_filter(D0, (int(7 / du), int(5 / dh)), mode="nearest"), (2.5 / du, 2 / dh), mode="nearest") - 2.6
        # The line the rock is meant to keep: `wall` gives depth for (along 0..1, up).
        y = c[:, 1:2] + H
        B = y + dip * U + g.fbm(U / 80, y / 60, 2, 31) * 9
        self.B = B
        meant = (gaussian_filter(inside, (14 / du, 9 / dh), mode="nearest") if follow else foot) + wall(S, H, B)
        k = 5.0  # blend where the two meet
        q = np.clip(.5 + .5 * (inside - meant) / k, 0, 1)
        D = inside * (1 - q) + meant * q - k * q * (1 - q) if close is not None else meant
        fall, self.piece, self.near, self.kind = g.fracture(U, B, du * dh, seed, small=small * (.4 + .6 * g.smooth(H, 12, 60)), step=step)
        fall = fall - gaussian_filter(fall, (26 / du, 26 / dh), mode="nearest")
        thin = np.where(self.kind < flags, .55 * (g.hashed(np.floor(B / 1.25 + .4 * g.noise(U / 9, B / 9, 8)), np.floor(U / 5 + 3 * g.hashed(np.floor(B / 1.25)))) - .3), 0)
        rough = g.fbm(U / 4.5, y / 3.5, 3, 41) * .22
        self.fall = fall
        D = D + fall + thin + rough + g.fbm(U / 46, y / 60, 2, 43) * 4.5 * big
        if close is None:  # not beside a road: its own outline says where it goes under
            self.D, self.y = D, y
            return
        near = close + .3 * np.maximum(fall + rough, 0)  # never nearer the road than this
        D = near + np.logaddexp(0, (D - near) / .8) * .8
        back = np.maximum(minimum_filter(D0, (int(6 / du), int(4 / dh)), mode="nearest") - 1.1 + rough, near)
        D = back - np.logaddexp(0, (back - D) / .7) * .7  # and never behind the land
        # Rim: runs into the land.
        crest_ = np.where(D0 < far + 5, H, -99).max(1)  # the land ends below the top of some faces
        crest_ = gaussian_filter1d(minimum_filter(crest_, int(5 / du)), 4 / du, mode="nearest")[:, None]
        self.here = (H < np.minimum(crest_ + 1.5, self.h[-1] - dh)) & (D0 < far + 5)
        # Where the land turns away from the road there is a flank, not a face; seen from the side a sheet over it would be all steps.
        flank = np.abs(np.gradient(gaussian_filter(D0, (4 / du, 1 / dh), mode="nearest"), du, axis=0)) > 2.4
        flank = binary_opening(flank, np.ones((int(5 / du), int(9 / dh))))
        self.here &= ~flank
        tail = (np.minimum(crest_ + 2, self.h[-1]) - H) / 7
        if flank.any(): tail = np.minimum(tail, distance_transform_edt(~flank, sampling=(du, dh)) / 11)
        drawn = ragged * g.smooth(g.fbm(H / 30, B / 24, 2, seed + 60), -.4, .4)  # its ends keep no straight line
        if end[0]: tail = np.minimum(tail, (S - s0 - drawn) / 11 + .15 * g.noise(H / 9, H * 0, 3))
        if end[1]: tail = np.minimum(tail, (s1 - S - drawn[:, ::-1]) / 11 + .15 * g.noise(H / 9, H * 0, 4))
        t = g.smooth(tail, 0, 1)
        self.D = (D0 + 4) * (1 - t) + D * t
        self.y = y

    def at(self, D):
        """Points in the world for a sheet of depths."""
        out = self.c[:, None, :] + self.r[:, None, :] * (self.half[:, None] + D)[..., None]
        out[..., 1] = self.c[:, 1:2] + self.H
        return out


    def colours(self, snowy=1.0, warm=.35):
        """Tones, rgb, for every spot: light from the sky, layers, stains and what grows."""
        D, du, dh, U, y, B = self.D, self.du, self.dh, self.S, self.y, self.B
        sky = shut(D, du, dh)
        flat = g.smooth(np.gradient(gaussian_filter(D, .8), dh, axis=1), .75, 1.3)  # faces up: open to the sky, and dry
        sky = sky + (np.maximum(sky, .92) - sky) * flat
        layer = g.noise(B / 7, U / 160, 61) * .6 + g.noise(B / 19, U / 200, 62)
        t = (1 + .15 * layer + .18 * (self.kind - .5) + .08 * g.fbm(U / 13, y / 10, 3, 63))[..., None]
        tone = t * (np.array([1, 1, 1]) + np.clip(g.noise(B / 24, U / 130, 64) + warm - .2, -.5, 1)[..., None] * np.array([.05, .0, -.075]))
        fresh = g.smooth(self.kind, .93, .95)[..., None]  # where a piece came off not long ago
        tone = tone * (1 + fresh * np.array([.24, .17, .06]))
        ledge = gaussian_filter((D - cover(D, 1.0 * dh) > .5).astype(float), (.8 / du, .4 / dh))
        # Water comes over a ledge in the same places every year and leaves the rock black below.
        wet = g.smooth(g.noise(U / 5.5, B / 90, 65) + .55 * g.noise(U / 2.3, B / 60, 66), .22, .62)
        black = (1 - flat) * run_down(ledge * wet, dh, 26) * (.55 + .45 * g.smooth(g.noise(U / 34, y / 40, 67), -.3, .4))
        tone = tone * (1 - g.smooth(black, .06, .6)[..., None] * np.array([.60, .56, .49]))
        rusty = g.smooth(g.noise(U / 9, B / 50, 68), .30, .62) * g.smooth(g.noise(U / 47, y / 30, 69), .0, .35)
        rust = (1 - flat) * run_down(ledge * rusty, dh, 15)
        tone = tone * (1 - g.smooth(rust, .06, .7)[..., None] * np.array([.02, .17, .36]))
        for at, wide in WET:  # and always black beside a fall
            wet = np.exp(-np.abs((U - at + 3 * g.noise(y / 17, U / 30, 71)) / wide) ** 3) * (1 - .3 * flat)
            tone = tone * (1 - .5 * wet[..., None] * np.array([.98, .95, .88]))
        moss = g.smooth(g.fbm(U / 8, y / 8, 3, 70) + 1.1 * (1 - snowy) - .55, 0, .5) * (.35 + .65 * g.smooth(-np.gradient(sky, axis=1), -.02, .02))
        tone = tone * (1 - moss[..., None] * np.array([.12, .08, .22]) * (1 - .5 * snowy))
        self.sky = sky
        return np.clip(tone * sky[..., None], .10, 1.24)

    def cut(self, sheet_, tone, u0, u1, count, keep=None, near=45.0, soft=0):
        """The part between two places along the face, with `count` triangles: more of them low down, where riders look."""
        i0, i1 = max(int((u0 - self.s[0]) / self.du), 0), min(int((u1 - self.s[0]) / self.du) + 1, len(self.s))
        S, H, D = self.S[i0:i1], self.H[i0:i1], sheet_[i0:i1]
        # Squeezed towards the top, so that thinning it out keeps less there.
        w = 1 / (1 + np.maximum(H, 0) / near)
        mid = (u0 + u1) / 2
        q = np.stack([(S - mid) * w, near * np.log1p(np.maximum(H, 0) / near) + np.minimum(H, 0), D * w], -1)
        here = getattr(self, "here", None)
        if here is not None:
            keep = here if keep is None else keep & here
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


def creased(v, f, tone, limit=40):
    """Splits points along hard edges, so flat pieces of rock look flat and their edges sharp."""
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


def level(F, tone, lying, lies, ice, u0, u1, rock, top, origin, what):
    """One level of detail of a stretch of face: rock, what lies on its ledges, and ice."""
    out, lie = [], SNOW if what == "Snow" else TURF
    if not top:  # far away one mesh is all of it, and what lies there is only paler
        a, b = (np.array([int(h[k:k + 2], 16) for k in (0, 2, 4)]) for h in (ROCK, lie))
        base = np.maximum(a, b)
        c = np.where(lies[..., None], b / base, tone * BRIGHT * a / base)
        p, f, c = F.cut(np.where(lies, lying, F.D), c, u0 - .6, u1 + .6, rock)
        v, f, n, c = creased(p - origin, f, c)
        return [light(pack.piece(v, f, n, c, "%02X%02X%02X" % tuple(base), "Rock"))]
    p, f, c = F.cut(F.D, tone, u0 - .6, u1 + .6, rock)
    v, f, n, c = creased(p - origin, f, c)
    out.append(light(pack.piece(v, f, n, c * BRIGHT, ROCK, "Rock")))
    q = F.cut(lying, 1.0, u0 - .6, u1 + .6, top, keep=lies)
    if q is not None:
        v, f, n, _ = creased(q[0] - origin, q[1], 1.0, 62)
        out.append(light(pack.piece(v, f, n, 1.0, lie, what)))
    if ice and top > 100:
        near = top > 400
        q = icicles(F, u0, u1, ice, *((46, 5) if near else (20, 3)))
        if q is not None:
            v, f, n, _ = creased(q[0] - origin, q[1], 1.0, 80)
            out.append(light(pack.piece(v, f, n, 1.0, ICE, "Ice", alpha=.12)))
    return out


def crest(tall, wild, seed, lean=.09, shelf=8, noses=(), every=25, deep=4.5):
    """A wall that leans back a little up to a shelf, then goes on. Long ledges follow the beds, dying out and taking
    over from each other. noses: (along, up, out) where it bulges over."""
    def wall(S, H, B):
        a = tall + wild * g.noise(S / 50, 0 * S, seed)
        d = lean * np.maximum(H, 0) + shelf * g.smooth(H, a, a + 7) + 4 * g.noise(S / 48, H / 60, seed + 1)
        k = np.floor(B / every)
        lies = B - (k + .5 + .3 * (g.hashed(k, seed=seed) - .5)) * every
        there = g.smooth(g.noise(S / 42, k * 3.7, seed + 2), -.25, .2)
        d = d + deep * there * (g.smooth(lies, -.3, .5) - g.smooth(lies, 0, every * .55))
        for s, h, out in noses:
            d = d - out * np.exp(-((S - s) / 17) ** 2) * np.exp(-((H - h) / np.where(H > h, 24, 13)) ** 2)
        return d
    return wall


def benches(seed, every=22, deep=5, out=3, long=42):
    """Ledges along the beds of a face that otherwise keeps to the land."""
    def wall(S, H, B):
        k = np.floor(B / every)
        lies = B - (k + .5 + .4 * (g.hashed(k, seed=seed) - .5)) * every
        there = g.smooth(g.noise(S / long, k * 3.7, seed + 2), -.3, .15)
        return 3 * g.noise(S / 40, H / 50, seed + 1) - out + deep * there * (g.smooth(lies, -.3, .5) - g.smooth(lies, 0, every * .7))
    return wall


def fitted(name, stretches, what="Snow", snowy=.86, counts=((3400, 700), (950, 200), (420, 0)), reach=(170, 480, 1300), foot=4.9):
    """Faces that belong to one place each: every variant stands where the road is `mid` studs down."""
    variants, spots = [], []
    for s0, s1, side, parts, options in stretches:
        F = face_of((s0, s1, side, parts, options))
        tone = F.colours(snowy)
        lying, lies = lying_on(F, 1.5, foot, lip=.32 if what == "Snow" else .2)
        for at, wide in WET:
            lies &= np.abs(F.S - at) > wide * .6
        ice = 500 + s0 if snowy > .5 else 0
        cuts = np.linspace(s0, s1, parts + 1)
        for a, b in zip(cuts[:-1], cuts[1:]):
            mid = int(round((a + b) / 8)) * 4
            spots.append((mid, side))
            # From a point on the face itself, for the distance is measured to it.
            origin = land.point(float(mid), side * (land.half(float(mid)) + 14), 24)
            variants.append([level(F, tone, lying, lies, ice, a, b, n, k, origin, what) for n, k in counts])
    for k in range(0, len(variants), 2):
        letter = "ABCDEFGH"[k // 2]
        pack.pack(name + letter, variants[k:k + 2], reach)
        print("\t" + ", ".join(f"{{ {s}, {d} }}" for s, d in spots[k:k + 2]))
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


def crag(steep, wide, tall, seed, above=.62, roof=.8, lean=.24, ledges=(24, 4.5), dip=.12, fine=.6, top=6, out=2.0, broken=.12, **options):
    """A face that grows out of an even slope: upright in front, broken off at the top, gone into the hill at its ends.
    Its middle is at the origin."""
    hill = Hill(steep)
    low, high = -tall * .62, tall * above

    def wall(S, H, B):
        flat = 1 / hill.rise
        base = -tall * .42 + tall * .10 * g.noise(S / wide * 4, S * 0, seed)
        crown = tall * (.44 + .15 * g.noise(S / wide * 5, S * 0 + 3, seed) + broken * g.noise(np.floor(S / wide * 7 + .3 * g.noise(H / 9, S / 30, seed + 1)) * 1.7, S * 0, seed + 2))
        ends = np.abs(S) / (wide / 2) + .16 * g.noise(H / tall * 3, S / 60, seed + 3)
        crown = crown - tall * .75 * g.smooth(ends, .45, 1.0) ** 1.5  # lower towards its ends
        front = base * flat - out + lean * (H - base)
        every, deep = ledges
        k = np.floor(B / every)
        lies = B - (k + .5) * every
        front = front + deep * g.smooth(g.noise(S / (wide * .3), k * 3.7, seed + 4), -.3, .2) * (g.smooth(lies, -.3, .5) - g.smooth(lies, 0, every * .6))
        slope = H * flat
        gone = np.maximum(np.clip((H - crown) / roof, 0, 1), np.maximum(g.smooth(ends, .86, 1.04), g.smooth(base - H, 6, 12)))
        return np.minimum(front, slope + top) * (1 - gone) + (slope + top) * gone
    return Face(hill, -wide / 2, wide / 2, 1, high, wall, du=fine, dh=fine * .92, foot=0, low=low, dip=dip, seed=seed, close=None, **options)


def standing(F, tone, lying, lies, rock, top):
    """A level of a face that can stand anywhere. Its ledges take their stuff from the server's part called Ledge."""
    out = []
    p, f, c = F.cut(F.D, tone, F.s[0], F.s[-1], rock, near=1e5, keep=F.shown)
    v, f, n, c = creased(p, f, c)
    out.append(light(pack.piece(v, f, n, c * BRIGHT, ROCK, "Rock", role="Face")))
    into = lying + np.maximum(F.D0 + 2.5 - lying, 0) * g.smooth(F.D - F.D0, -2, 1)  # the snow on top runs out into the hillside behind it
    q = F.cut(into, 1.0, F.s[0], F.s[-1], top, keep=lies & (into < F.D0 + 2), near=1e5) if top else None
    if q is not None:
        v, f, n, _ = creased(q[0], q[1], 1.0, 62)
        out.append(light(pack.piece(v, f, n, 1.0, SNOW, "Snow", role="Ledge")))
    return out


def whole(shown, du, dh, least=60):
    """Leaves out crumbs of a face that show on their own."""
    parts, _ = label(shown)
    return shown & (np.bincount(parts.ravel())[parts] * du * dh > least)


def crags():
    """For land of about 58 degrees, 70 to 120 studs across."""
    made = []
    for k, (wide, tall, o) in enumerate([
        (118, 84, dict(dip=.10)), (96, 96, dict(dip=-.16, step=1.2, lean=.2)), (128, 66, dict(dip=.20, flags=.3)), (84, 74, dict(dip=-.06, ledges=(17, 5.5)))]):
        F = crag(58, wide, tall, 300 + k, small=16, big=1.5, fine=.7, **o)
        F.shown = whole(F.D < F.D0 + 4.5, F.du, F.dh, 400)
        tone = F.colours(.5)
        lying, lies = lying_on(F, 1.5)
        made.append([standing(F, tone, lying, lies, n, m) for n, m in ((2300, 420), (650, 120), (170, 40))])
    return made


def outcrops():
    """Ribs of the beds that break out of a hillside of about 33 degrees."""
    made = []
    for k, (wide, tall, o) in enumerate([
        (46, 15, dict(dip=.10)), (34, 21, dict(dip=-.14, lean=.10)), (58, 12, dict(dip=.05, ledges=(5, 1.8))), (28, 14, dict(dip=.22, lean=.05)), (40, 18, dict(dip=-.05, ledges=(7, 2.5)))]):
        F = crag(33, wide, tall, 400 + k, small=5, big=.6, step=.75, fine=.36, top=4, out=1.2, flags=.2, above=1.75, roof=tall * .8, broken=.30, **{"ledges": (9, 2.2), "lean": .16, **o})
        F.shown = whole(F.D < F.D0 + 3, F.du, F.dh)
        tone = F.colours(.5)
        lying, lies = lying_on(F, 1.45, least=.35)
        lies = binary_opening(lies & (g.fbm(F.S / 11, (F.D + F.H) / 13, 2, 480 + k) > -.13), np.ones((7, 4)))  # bare rock shows through on top
        made.append([standing(F, tone, lying, lies, n, m) for n, m in ((1200, 310), (360, 90), (100, 26))])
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
        near, tops = [], []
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
            for count, top in ((460, 170), (150, 60), (44, 20)):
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
                    parts.append(light(blanket(full, top, 900 + k)))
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
WET = [(3556, 10), (3848, 9), (7716, 9), (8172, 10)]

# Faces that are fitted to one place each: from, to, side, in how many pieces, shape.
CORNICE = [
    (3292, 3600, 1, 3, dict(high=140, wall=crest(52, 16, 81, noses=((3470, 40, 5),)), seed=11, dip=-.15)),
    (3632, 4056, -1, 4, dict(high=150, wall=crest(48, 15, 71, noses=((3772, 36, 6), (3950, 46, 5))), seed=1, dip=.17)),
]
BENDS = [
    (7604, 7944, 1, 3, dict(high=140, follow=True, wall=benches(27, 21, 6), seed=34, dip=-.12)),
    (7988, 8404, -1, 4, dict(high=130, follow=True, wall=benches(29, 23, 6), seed=35, dip=.15)),
]


def face_of(stretch):
    s0, s1, side, _, options = stretch
    return Face(land, s0, s1, side, **options)


def cornice():
    return fitted("Cornice", CORNICE, counts=((3150, 600), (900, 180), (420, 0)))


def quarry():
    """The mountain above the gallery, and the old slate quarry behind the dirt track."""
    return fitted("Quarry", [
        (4316, 4496, 1, 2, dict(high=128, follow=True, wall=benches(21, 24, 6), seed=31, dip=.12)),
        (4496, 5072, 1, 6, dict(high=140, low=-13, follow=True, wall=benches(23, 27, 8, 3, 80), seed=32, dip=.05, step=1.3, small=15, flags=.3)),
    ], snowy=.7, counts=((2700, 520), (800, 150), (420, 0)), foot=None)


def across():
    """The wall on the far side of the ravine at the first bend."""
    return fitted("Across", [
        (3296, 3596, -1, 3, dict(high=176, low=-92, du=1.3, dh=1.2, follow=True, wall=benches(25, 30, 8, 4), seed=33, dip=.10, small=24, step=1.7, big=1.8, close=96.0)),
    ], counts=((1900, 420), (650, 150), (300, 0)), reach=(260, 520, 1300), foot=None)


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
    return line, Face(line, 0, line.long, 1 if way > 0 else -1, high=high, low=-40, du=1.0, dh=.95, follow=True, wall=benches(25, 28, 7, 4), seed=37 + mid, dip=.14, small=20, step=1.5, big=1.4, close=2.0)


def flank():
    """Corners that face riders: one as they leave the first bend of the pass, one before the last bends."""
    variants, spots = [], []
    for k, one in enumerate(FLANKS):
        line, F = flank_of(one)
        mid, side = one[2]
        what, snowy = one[4:]
        lying, lies = lying_on(F, 1.5, None, lip=.32 if what == "Snow" else .2)
        origin = land.point(float(mid), side * (land.half(float(mid)) + 14), 24)
        tone, ice = F.colours(snowy), 537 if what == "Snow" else 0
        variants.append([level(F, tone, lying, lies, ice, 0, line.long, n, m, origin, what) for n, m in ((3400, 650), (950, 200), (360, 0))])
        spots.append((mid, side))
        pack.pack("Flank" + "AB"[k], [variants[k]], (260, 560, 1300))
    return variants, spots


def valley():
    """The wall across the ravine that closes the view above the last bends."""
    return fitted("Valley", [
        (7596, 7964, -1, 4, dict(high=196, low=-52, du=1.3, dh=1.2, follow=True, wall=benches(28, 31, 8, 4), seed=36, dip=-.09, small=24, step=1.7, big=1.8, close=88.0)),
    ], what="Grass", snowy=.2, counts=((2800, 550), (800, 170), (300, 0)), reach=(260, 560, 1300), foot=None)


def bends():
    """The bends above the village: grass on the ledges, moss below them."""
    return fitted("Bend", BENDS, what="Grass", snowy=.12, counts=((3300, 700), (900, 200), (420, 0)), foot=None)


def kit():
    """What can lie anywhere."""
    made = crags()
    for k in (0, 2):
        pack.pack("Crag" + "AB"[k // 2], made[k:k + 2], (170, 430, 1200))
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
