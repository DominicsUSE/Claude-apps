"""Tops. Each function sews one item: a shell that is cut and draped, then what is stitched on."""
import numpy as np
import cloth as c
import human as h
import make as mk
import studio as st
from garments import *  # the workshop
from garments import NECK, SIDES, P, R

CHEST = (-1, 0, 0)  # `right` for something on the front, read from in front
BACK = (1, 0, 0)

# Letters as pen strokes on a 4 by 6 grid.
PEN = {
    "S": [[(4, 5), (3, 6), (1, 6), (0, 5), (0, 4), (1, 3), (3, 3), (4, 2), (4, 1), (3, 0), (1, 0), (0, 1)]],
    "L": [[(0, 6), (0, 0), (4, 0)]], "O": [[(1, 0), (0, 1), (0, 5), (1, 6), (3, 6), (4, 5), (4, 1), (3, 0), (1, 0)]],
    "P": [[(0, 0), (0, 6), (3, 6), (4, 5), (4, 4), (3, 3), (0, 3)]], "E": [[(4, 6), (0, 6), (0, 0), (4, 0)], [(0, 3), (3, 3)]],
    "I": [[(1, 0), (1, 6)]], "N": [[(0, 0), (0, 6), (4, 0), (4, 6)]], "7": [[(0, 6), (4, 6), (1.4, 0)]],
    "0": [[(1, 0), (0, 1), (0, 5), (1, 6), (3, 6), (4, 5), (4, 1), (3, 0), (1, 0)]], "4": [[(3, 0), (3, 6), (0, 2), (4, 2)]],
}


def shell(F, rows, sleeves=None, hem=2.74, cuff=1.88, pin_hem=True, pin_cuff=True, neck=NECK, ease=.08, arms=1.3, body=1.14, wide=1.02, open_=None, pins=None, chest=.03, **kw):
    """A draped top. Rows and sleeves as `boxy` takes them."""
    o = dict(step=.062, frames=22, bend=4, stiff=18, mass=.35)
    o.update(kw)

    def hold(q):
        parts = [np.clip((q[:, 1] - 4.7) / .2, 0, 1)]
        if pin_hem:
            parts.append(np.clip((hem + .05 - q[:, 1]) / .04, 0, 1))
        if sleeves and pin_cuff:
            parts.append(cuffs_in(q))
        if pins:
            parts.append(pins(q))
        return np.max(parts, 0)
    v, f, _ = cloth(boxy(rows, sleeves, F=F, ease=ease), (-2.2, min(hem - .4, 2.2), -1.6), (2.2, 5.3, .9),
                    [((0, hem, 0), (0, -1, 0)), neck, *(cuff_cut(cuff) if sleeves else [])], F, hold,
                    extra=dict(arms=arms, body=body, wide=wide), open_=open_, **o)
    return clear(v, F, chest=chest), f


def sleeves_only(v, f, x=.7):
    keep = (np.abs(v[f].mean(1)[:, 0]) > x - .05)
    ids, inv = np.unique(f[keep].ravel(), return_inverse=True)
    return v[ids], inv.reshape(-1, 3)


def strokes(g, lines, width, role="second", mat="SmoothPlastic", lift=.018, step=.045, out=(0, 0, 0), far=0, **o):
    """Flat pen strokes printed on the cloth: square ends, sharp corners. `out` is which way the
    viewer is, so that they land on the side meant."""
    from mathutils import Vector
    vs, fs, ns = [], [], []
    out = np.array(out, float)
    for line in lines:
        line = np.asarray(line, float)
        for i in range(len(line) - 1):
            a, b = line[i], line[i + 1]
            d = (b - a) / max(np.linalg.norm(b - a), 1e-9)
            side = np.cross(out, d)
            side *= width / 2 / np.linalg.norm(side)
            # Just far enough past a corner for the next stroke to close it
            past = lambda e: width / 2 * np.sqrt(max(1 - e @ d, 0) / (1 + e @ d)) if 1 + e @ d > .3 else width * .1
            way = lambda k: (line[k + 1] - line[k]) / max(np.linalg.norm(line[k + 1] - line[k]), 1e-9)
            shut = np.linalg.norm(line[0] - line[-1]) < 1e-6
            before = way(i - 1) if i else way(len(line) - 2) if shut else None
            after = way(i + 1) if i < len(line) - 2 else way(0) if shut else None
            a = a - d * (width / 2 if before is None else past(before))
            b = b + d * (width / 2 if after is None else past(after))
            n = max(int(np.linalg.norm(b - a) / step), 1)
            base = len(vs)
            for t in np.linspace(0, 1, n + 1):
                for k in (-1, 1):
                    p = a + (b - a) * t + side * k
                    hit, m, _, _ = g.tree.ray_cast(Vector(p + out * 2), Vector(-out))
                    if hit is None:
                        hit, m, _, _ = g.tree.find_nearest(Vector(p))
                    m = np.array(m[:])
                    m = m if m @ out > 0 else -m
                    vs.append(np.array(hit[:]) + m * lift)
                    ns.append(m)
            for k in range(n):
                q = base + k * 2
                fs += [(q, q + 1, q + 3), (q, q + 3, q + 2)]
    v, f, n = np.array(vs), np.array(fs), np.array(ns)
    if (np.cross(v[f[0][1]] - v[f[0][0]], v[f[0][2]] - v[f[0][0]]) @ n[f[0][0]]) < 0:
        f = f[:, ::-1]
    return g.add(v, f, role, mat, n=n, far=far, **o)


def write_on(g, text, at, size, right=CHEST, up=(0, 1, 0), role="second", width=.03, arc=0.0, slant=0.0, far=0, mat="SmoothPlastic", **o):
    """Lettering, stroke by stroke, centred on a point."""
    right, up, at = np.array(right, float), np.array(up, float), np.array(at, float)
    s = size / 6
    wide = [2 if x == "I" else 4 for x in text]
    gap = 1.9 + width / s
    x0 = -(sum(wide) + gap * (len(text) - 1)) / 2
    g.fine(at, right, up, -2 * x0 * s + width, size + width)
    lines = []
    for ch, w in zip(text, wide):
        for stroke in PEN[ch]:
            lines.append([at + right * (x0 + x + slant * (y - 3)) * s + up * ((y - 3) * s - arc * ((x0 + x) * s) ** 2) for x, y in stroke])
        x0 += w + gap
    strokes(g, lines, width, role, mat, out=np.cross(right, up), far=far, **o)


def circle(r, n=18, a0=0.0, a1=2 * np.pi):
    a = np.linspace(a0, a1, n, endpoint=a1 - a0 < 6.28)
    return [(r * np.cos(t), r * np.sin(t)) for t in a]


def ridge(g, at, s, right, role="second", far=40):
    """The print: a range under a low sun."""
    g.fine(np.array(at) + (0, .3 * s, 0), right, (0, 1, 0), 2 * s, s)
    peak = [(-1, -.1), (-.62, .34), (-.5, .24), (-.12, .78), (.1, .42), (.24, .56), (.58, .12), (.72, .22), (1, -.1)]
    g.patch([(x * s, y * s) for x, y in peak], at, right, role=role, mat="SmoothPlastic", lift=.019, step=.07, tuck=.004, far=far)
    g.patch([(x + .62 * s, y + .62 * s) for x, y in circle(.17 * s, 14)], at, right, role=role, mat="SmoothPlastic", lift=.019, step=.07, tuck=.004)


def front(ys, x=0.0, z=-.95):
    return [(x, y, z) for y in ys]


def buttons(g, ys, x=0.0, r=.028, role="third", mat="SmoothPlastic", **o):
    for y in ys:
        g.patch(circle(r, 10), (x, y, -.8), CHEST, role=role, mat=mat, lift=.03, step=.05, tuck=.02, **o)


def zipper(g, y0, y1, width=.05, half=False):
    """A zip up the front, as far as the front goes. The pull hangs at the bottom of a half zip,
    or just under the chin."""
    low, high = sorted((y0, y1))
    low += 0 if half else .07
    high = min(high, flat(g.tree, front(np.linspace(low, 5.3, 12)))[-1][1] - .02)
    line = front(np.linspace(low, high, 9))
    g.seam(line, width + .05, .018, tone=.72)
    g.seam(line, .022, .034, mat="Metal", color="8d9094", tone=1)
    y = low - .05 if half else high - .16
    g.patch([(-.02, .05), (.02, .05), (.016, -.06), (-.016, -.06)], (0, y, -.8), CHEST, mat="Metal", color="a9adb2", lift=.045, step=.04, tuck=.02)


def funnel(g, high=.2, role="main", mat="Fabric", snug=0.0, tone=1.0, foot=.08, flare=.6, plane=None):
    """A stand-up collar, sewn over the edge of the shell and closing in round the neck."""
    a, ring = neck_ring(g.v, g.f, plane, 44)
    mid = ring.mean(0)
    d = (ring - mid) * [1, 0, 1]
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    up = np.array([0, 1.0, 0])
    fold = .01 * np.sin(a * 5 + .7)[:, None]
    top = about_neck(a, 4.98 + high - .1 * (1 + np.cos(a)) / 2 + .012 * np.sin(a * 3), .39 - snug, .34 - snug)
    at = lambda k, off: ring + (top - ring) * [k ** flare, k, k ** flare] + d * off
    rows = [sewn_down(g, ring + d * (foot + .02) - up * (foot * .5 + .02), -.004), sewn_down(g, ring + d * foot - up * foot * .5, .016), at(.12, .03), at(.5, .03 + fold), at(.92, .012),
            at(1, 0), at(1, -.022), at(.9, -.035), at(.4, -.03), ring - d * .05 - up * .03]
    v, f = loft(rows, True)
    f = outward(v, f, mid + np.array([0, .02, 0]))
    g.add(v, f, role, mat, tone=np.repeat([.75, .92, 1, 1, 1, 1, .85, .65, .5, .4], len(a)) * tone, far=110)
    return a, ring


def shirt_collar(g, role="main", mat="Fabric", stand=.1, fall=.17, point=.1, gap=.16, tone=1.0):
    """Folded over, with two points in front."""
    a, ring = neck_ring(g.v, g.f, None, 60)
    keep = np.abs(a) > gap
    a, ring = a[keep], ring[keep]
    o = np.argsort(np.where(a > 0, a, a + 2 * np.pi))
    a, ring = a[o], ring[o]
    mid = ring.mean(0)
    d = (ring - mid) * [1, 0, 1]
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    up = np.array([0, 1.0, 0])
    near = np.clip(1 - np.abs(np.abs(a) - gap) / .75, 0, 1)[:, None] ** 1.6  # toward the points
    turn = np.sign(a)[:, None] * np.array([-1.0, 0, 0])
    edge = ring + d * (.1 + .03 * near) + up * (stand - fall - point * near) + turn * .07 * near
    # the fall must lie on what is under it
    from mathutils import Vector
    for k, p in enumerate(edge):
        q, n, _, _ = g.tree.find_nearest(Vector(p))
        q, n = np.array(q[:]), np.array(n[:])
        if (p - q) @ n < .04:
            edge[k] = q + n * .04
    snug = .3 * (1 - np.cos(a))[:, None]  # the band closes in round the back of the neck
    top = ring * (1 - snug) + about_neck(a, ring[:, 1]) * snug + up * stand
    over = top + d * .035 - up * .005
    rows = [ring + d * .005 - up * .04, (ring + top) / 2 - d * .005, top, over, (over + edge) / 2 + d * .02, edge]
    v, f = loft(rows)
    f = outward(v, f, mid + np.array([0, -.4, 0]))
    v, f = thick(v, f, .022)
    g.add(v, f, role, mat, far=130, tone=np.full(len(v), tone))


def cuff_band(g, t=1.76, role="main", mat="Fabric", tone=.9, width=.02):
    """Where the cuff is sewn on."""
    lines = [slice_ring(*g.parts[0][0].ready, along(s + "LowerArm", 0, -.9 * (t - 1), 0), down(s + "LowerArm"), .5) for s, _ in SIDES]
    g.seam(lines, width, .01, role, mat, tone=tone)


def hem_line(g, y, role="main", mat="Fabric", width=.016, tone=.78):
    g.seam([slice_ring(*g.parts[0][0].ready, (0, y, -.06), (0, -1, 0), 1.3, .02)], width, .017, role, mat, tone=tone)


def checks(part, cell=.24, dark=.42, black=.16):
    """Buffalo check woven into the near level: crossing bands of a darker yarn, each cut clean.
    Trunk and sleeves are cut from their own cloth, each with bands round it and along it."""
    def woven(lev, n, frame):
        for m in range(n // 2):
            a = frame(lev[0])[0]
            lev, _ = mk.isocut(lev, np.sin(a - m * 2 * np.pi / n))
        t = frame(lev[0])[1]
        for m in range(int(np.floor(t.min() / cell)), int(np.ceil(t.max() / cell)) + 1):
            lev, _ = mk.isocut(lev, frame(lev[0])[1] - m * cell)
        a, t = frame(lev[0][lev[1]].mean(1))
        kind = np.floor(a / (2 * np.pi) * n).astype(int) % 2 + np.floor(t / cell).astype(int) % 2
        got = [(x, mk.pick(lev, kind == k)) for k, x in enumerate((1.0, dark, black))]
        return [(g[0], g[1], g[2], g[3] * x, g[4]) for x, g in got if g]

    lev = part.levels[0]
    mid = lev[0][lev[1]].mean(1)
    where = np.zeros(len(mid), int)
    frames = [(16, lambda p: (np.arctan2(p[:, 0], -(p[:, 2] + .05)), p[:, 1]))]
    for s, k in SIDES:
        for b, base in ((s + "UpperArm", 0), (s + "LowerArm", .96)):
            q = (mid - P[b]) @ R[b]
            on = (mid[:, 0] * k > .72) & (q[:, 1] < (0 if base else .3))
            where[on] = len(frames)
            frames.append((8, lambda p, b=b, base=base: ((lambda q: (np.arctan2(q[:, 0], -q[:, 2]), q[:, 1] - base))((p - P[b]) @ R[b]))))
    out = []
    for i, (n, frame) in enumerate(frames):
        if (where == i).any():
            out += woven(mk.pick(lev, where == i), n, frame)
    far = part.levels[1]
    part.levels = [mk.join(out), far and (*far[:3], far[3] * .62, far[4])]


OVERSIZE = [(2.4, .68, .6, -.13), (2.75, .72, .6, -.12), (3.1, .76, .57, -.09), (3.7, .8, .54, -.05), (4.25, .82, .5, -.05), (4.6, .67, .4, 0), (4.95, .34, .3, .02)]
REGULAR = [(2.4, .62, .56, -.12), (2.75, .64, .55, -.11), (3.1, .66, .52, -.08), (3.7, .71, .48, -.05), (4.25, .77, .46, -.04), (4.6, .64, .38, 0), (4.95, .34, .3, .02)]
TRIM = [(2.4, .58, .53, -.12), (2.75, .59, .5, -.1), (3.1, .58, .45, -.07), (3.7, .65, .43, -.04), (4.25, .72, .43, -.04), (4.6, .6, .36, 0), (4.95, .33, .29, .02)]


def Tee():
    """Two sizes up, sleeves to the elbow, printed front and back."""
    F = form()
    v, f = shell(F, OVERSIZE, [(0, .31), (.5, .33), (1.15, .34)], hem=2.42, cuff=.98, pin_hem=False, pin_cuff=False, arms=1.02, body=1.05, wide=1.05, bend=1.2, mass=.3, frames=26)
    g = Garment(v, f, F, near=3400, far=700)
    rib_collar(g, high=.055, out=.01, role="main", ribs=26)
    armholes(g, x=.92)
    write_on(g, "SLOPELINE", (0, 4.16, -.8), .108, width=.022)
    ridge(g, (0, 3.98, .9), .46, BACK)
    write_on(g, "SLOPELINE", (0, 3.78, .9), .095, BACK, width=.02)
    hem_line(g, 2.5)
    return g.parts, F


def raglan(v):
    x = np.abs(v[:, 0])
    return np.where(v[:, 1] < 3.9, .84, .27 + (4.92 - v[:, 1]) * .56) - x


def Sweat():
    """Loopback crew with sleeves set in on the slant, in their own colour."""
    F = form()
    v, f = shell(F, REGULAR, [(0, .24), (.5, .25), (1, .245), (1.5, .24), (2.1, .2)], arms=1.32, body=1.16)
    g = Garment(v, f, F, near=3400, far=700, hem=False)
    g.block((raglan, "second", None))
    ribbed(g, F)
    rib_collar(g, high=.11)
    # stitching down the slant, and the V under the collar
    line = [[(k * (.29 + (4.9 - y) * .56), y, z) for y in np.linspace(4.85, 4.0, 6)] for _, k in SIDES for z in (-.5, .5)]
    g.seam(line, .022, .012, tone=.8)
    g.seam([[(.13, 4.72, -.7), (0, 4.55, -.7), (-.13, 4.72, -.7)]], .02, .012, tone=.8)
    write_on(g, "SLOPE", (0, 4.12, -.8), .185, width=.04, slant=.18, far=60)
    g.seam([[(.36, 3.96, -.8), (0, 3.94, -.9), (-.36, 3.96, -.8)]], .028, .016, "second", "SmoothPlastic", tone=1)
    return g.parts, F


def gape(y):
    return .13 + .07 * np.clip((4.6 - y) / 1.6, 0, 1.3)


def Flannel():
    """An overshirt in buffalo check, open over a plain tee."""
    F = form()

    def open_(v):
        s = np.where(v[:, 2] < .02, np.abs(v[:, 0]) - gape(v[:, 1]), 1)
        tail = v[:, 1] - (2.52 + .2 * np.sin(np.arctan2(v[:, 0], v[:, 2] + .1)) ** 2)
        return np.minimum(s, tail)
    v, f = shell(F, OVERSIZE, [(0, .27), (.5, .285), (1, .275), (1.5, .26), (2.1, .2)], hem=2.3, pin_hem=False, open_=open_, arms=1.36, body=1.06, bend=1.5, mass=.3, frames=26, chest=.085)
    g = Garment(v, f, F, near=1900, far=700)
    g.parts[0][0].woven = True
    shirt_collar(g, gap=.3, tone=.7)
    cuff_band(g, 1.74, tone=.55)
    for _, k in SIDES:
        g.seam([[(k * (gape(y) + .045), y, -.9) for y in np.linspace(4.7, 2.7, 9)]], .08, .014, tone=.5)
        g.patch([(-.15, -.18), (.15, -.18), (.15, .15), (-.15, .15)], (k * .42, 4.05, -.8), CHEST, tone=.6, lift=.022, step=.08)
        g.patch([(-.16, -.02), (0, -.07), (.16, -.02), (.16, .06), (-.16, .06)], (k * .42, 4.19, -.8), CHEST, tone=.42, lift=.036, step=.08)
    buttons(g, (4.3, 3.9, 3.5), x=-(gape(3.8) + .05), role="second", color="d8d0c0")
    # The tee under it: front only
    tee = boxy([(y, a - .06, b - .05, z) for y, a, b, z in TRIM], F=F, ease=.03)
    v, f = c.solid(tee, (-1.1, 2.2, -1.2), (1.1, 5.3, .7), .075)
    mid = v[f].mean(1)
    on = (mid[:, 1] > 3.0) & (mid[:, 1] < 4.93 + .33 * mid[:, 2]) & (np.abs(mid[:, 0]) < np.where(mid[:, 1] > 4.6, .3, gape(mid[:, 1]) + .12)) & (mid[:, 2] < .1)
    ids, inv = np.unique(f[on].ravel(), return_inverse=True)
    g.add(v[ids], inv.reshape(-1, 3), "third", near=900, far=160, w=smooth_weights(v[ids], inv.reshape(-1, 3), F.weights(v[ids], 40)))
    return g.parts, F


def Coach():
    """Nylon, pressed studs, a pointed collar, gathered cuffs, and the print across the back."""
    F = form()
    v, f = shell(F, REGULAR, [(0, .245), (.5, .26), (1, .255), (1.5, .25), (2.1, .2)], hem=2.5, arms=1.28, body=1.12, bend=1.0, mass=.25, stiff=30)
    g = Garment(v, f, F, near=3600, far=720, mat="SmoothPlastic")
    shirt_collar(g, mat="SmoothPlastic", gap=.12)
    g.seam(front(np.linspace(4.78, 2.6, 12)), .17, .014, mat="SmoothPlastic", tone=.93)
    g.seam([front(np.linspace(4.78, 2.6, 12), k * .08) for k in (-1, 1)], .012, .028, mat="SmoothPlastic", tone=.7)
    buttons(g, np.linspace(4.6, 3.12, 5), role="second", mat="Metal", color="b9bcc0")
    for _, k in SIDES:
        g.seam([(k * .3, 3.4, -.9), (k * .46, 3.02, -.9)], .06, .016, mat="SmoothPlastic", tone=.7)
    armholes(g, mat="SmoothPlastic")
    cuff_band(g, 1.78, mat="SmoothPlastic", tone=.75)
    hem_line(g, 2.62, mat="SmoothPlastic")
    ridge(g, (0, 4.05, .9), .46, BACK)
    write_on(g, "SLOPELINE", (0, 3.84, .9), .118, BACK, width=.024, far=50)
    write_on(g, "SL", (.42, 4.2, -.8), .13, width=.026)
    return g.parts, F


def Denim():
    """The four-panel jacket: yoke, pointed flaps, waistband, worn pale along every seam."""
    F = form()
    v, f = shell(F, REGULAR, [(0, .225), (.5, .225), (1, .215), (1.5, .205), (2.1, .18)], hem=2.82, arms=1.16, body=1.04, bend=9, stiff=30, mass=.5)
    tone = np.full(len(v), .9)
    for s, _ in SIDES:
        q = (v - P[s + "LowerArm"]) @ R[s + "LowerArm"]
        tone += .12 * np.exp(-(np.linalg.norm(q - (0, .02, .25), axis=1) / .25) ** 2)
    tone += .1 * np.exp(-((v[:, 1] - 4.62) / .16) ** 2)
    g = Garment(v, f, F, near=3400, far=700, tone=np.clip(tone, 0, 1.02))
    shirt_collar(g, gap=.14)
    stitch = lambda lines, **o: g.seam(lines, .009, .02, "second", tone=.82, step=.06, **o)
    yoke = [[(k * x, 4.32 - .1 * (1 - abs(x - .36) / .3), -.9) for x in (.08, .22, .36, .5, .64)] for _, k in SIDES]
    g.seam(yoke, .03, .012, tone=.72)
    stitch([[(x, y - .03, z) for x, y, z in l] for l in yoke])
    g.seam([[(x, 4.3, .9) for x in np.linspace(-.66, .66, 9)]], .03, .012, tone=.72)
    stitch([[(x, 4.27, .9) for x in np.linspace(-.66, .66, 9)]])
    for _, k in SIDES:
        # The two seams that run in to the waist from under the pocket
        for x0, x1 in ((.2, .14), (.52, .36)):
            l = [(k * (x0 + (x1 - x0) * t), 4.1 - 1.12 * t, -.9) for t in np.linspace(0, 1, 6)]
            g.seam([l], .026, .012, tone=.74)
            stitch([[(x + k * .024, y, z) for x, y, z in l]])
        g.seam([[(k * (.4 - .1 * t), 4.25 - 1.25 * t, .9) for t in np.linspace(0, 1, 6)]], .026, .012, tone=.74)
        g.patch([(-.16, .07), (.16, .07), (.16, -.05), (0, -.13), (-.16, -.05)], (k * .36, 4.12, -.8), CHEST, lift=.03, tone=.94, step=.08)
        stitch([[(k * .36 + x, 4.13 + y, -.9) for x, y in ((-.13, -.04), (0, -.1), (.13, -.04))]])
        buttons(g, (4.05,), x=k * .36, r=.022, mat="Metal", color="b08a55")
    g.seam(front(np.linspace(4.78, 2.9, 10)), .12, .014, tone=.9)
    stitch([front(np.linspace(4.78, 2.9, 10), k * .05) for k in (-1, 1)])
    buttons(g, np.linspace(4.64, 3.2, 5), mat="Metal", color="b08a55")
    ring_at = slice_ring(*g.parts[0][0].ready, (0, 3.0, -.06), (0, -1, 0), 1.3, .02)
    g.seam([ring_at], .02, .012, tone=.7)
    stitch([ring_at + (0, .03, 0), ring_at - (0, .1, 0)])
    armholes(g, tone=.72)
    cuff_band(g, 1.74, tone=.7)
    return g.parts, F


def Wind():
    """A light pull-on shell with a front pouch, a half zip and a block of colour over the chest."""
    F = form()
    v, f = shell(F, OVERSIZE, [(0, .265), (.5, .29), (1, .29), (1.5, .28), (2.1, .2)], hem=2.6, arms=1.36, body=1.2, bend=.8, mass=.22, stiff=30)
    g = Garment(v, f, F, near=3800, far=740, mat="SmoothPlastic", hem=False)
    band = lambda v: np.maximum(np.maximum(4.05 - v[:, 1], v[:, 1] - 4.28), np.abs(v[:, 0]) - .78)
    g.block((lambda v: 4.28 - v[:, 1], "second", None), (band, "third", None))
    funnel(g, .24, "second", "SmoothPlastic")
    zipper(g, 5.02, 4.0, half=True)
    g.patch([(-.4, -.26), (.4, -.26), (.4, .24), (-.4, .24)], (0, 3.36, -.9), CHEST, mat="SmoothPlastic", lift=.05, tone=.97, step=.11, far=30)
    g.patch([(-.42, -.05), (.42, -.05), (.42, .09), (-.42, .09)], (0, 3.6, -.9), CHEST, mat="SmoothPlastic", role="second", lift=.07, step=.1, far=20)
    buttons(g, (3.6,), x=.3, r=.022, mat="Metal", color="b9bcc0")
    buttons(g, (3.6,), x=-.3, r=.022, mat="Metal", color="b9bcc0")
    ribbed(g, F, hem=2.62, role="second", deep=.09)
    armholes(g, x=.92, mat="SmoothPlastic")
    write_on(g, "SL", (-.4, 4.14, -.8), .11, role="main", width=.024)
    return g.parts, F


def rims(v, f, n=26, rounds=8):
    """The open edges of a mesh as smooth closed lines of n points."""
    e = {}
    for t in f:
        for a, b in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
            e.pop((b, a), None) if (b, a) in e else e.setdefault((a, b), 1)
    step, out = dict(e.keys()), []
    while step:
        a, b = step.popitem()
        loop = [a]
        while b != a and b in step:
            loop.append(b)
            b = step.pop(b)
        if b != a or len(loop) < 12:
            continue
        p = v[loop]
        for _ in range(rounds):
            p = p * .4 + (np.roll(p, 1, 0) + np.roll(p, -1, 0)) * .3
        s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(np.r_[p, p[:1]], axis=0), axis=1))]
        at = np.linspace(0, s[-1], n, endpoint=False)
        out.append(np.stack([np.interp(at, s, np.r_[p[:, k], p[0, k]]) for k in range(3)], 1))
    return out


def noise(p, size, seed=0):
    """Soft lumps, -1 to 1."""
    r = np.random.default_rng(seed)
    out = np.zeros(len(p))
    for k in range(3):
        d = r.normal(size=(5, 3))
        out += np.sin((p / size * (1.7 ** k)) @ d.T * 2 + r.uniform(0, 6.3, 5)).sum(1) / 5 / 1.4 ** k
    return out / 1.6


def Fleece():
    """High pile with a nylon chest pocket and bindings."""
    F = form()
    v, f = shell(F, OVERSIZE, [(0, .26), (.5, .28), (1, .275), (1.5, .265), (2.1, .21)], hem=2.6, arms=1.2, body=1.08, bend=14, mass=.5, ease=.1)
    lumps = noise(v, .16, 3) * .6 + noise(v, .08, 5) * .5
    v = v + mk.normals(v, f) * (.02 * lumps)[:, None]
    g = Garment(v, f, F, near=5200, far=760, hem=False, tone=np.clip(.9 + .13 * lumps, .6, 1.03))
    funnel(g, .24, "main", snug=-.02)
    zipper(g, 5.0, 2.68)
    g.patch([(-.17, -.17), (.17, -.17), (.17, .15), (-.17, .15)], (.38, 4.14, -.8), CHEST, role="second", mat="SmoothPlastic", lift=.035, step=.08, far=16)
    g.seam([[(.23, 4.26, -.9), (.53, 4.26, -.9)]], .02, .05, mat="Metal", color="8d9094", tone=1)
    for _, k in SIDES:
        g.seam([(k * .3, 3.35, -.9), (k * .42, 2.95, -.9)], .045, .02, "second", "SmoothPlastic")
    ribbed(g, F, hem=2.62, role="second", deep=.1)
    return g.parts, F


def Gilet():
    """Down between stitched lines, over a heavy sweatshirt."""
    F = form()
    v, f = shell(F, REGULAR, [(0, .23), (.5, .245), (1, .24), (1.5, .235), (2.1, .2)], arms=1.32, body=1.0)
    v, f = sleeves_only(v, f, .62)
    g = Garment(v, f, F, role="second", near=1500, far=300, hem=False)
    ribbed(g, F, hem=None, role="second")
    rows = [(y, a + .05, b + .05, z) for y, a, b, z in REGULAR[:-1]] + [(4.95, .36, .33, .02)]
    q, t = c.solid(boxy(rows, F=F, ease=.13), (-1.3, 2.3, -1.4), (1.3, 5.3, .9), .06)
    z = np.zeros((len(q), 3))
    lev = (q, t, z, z, z)
    for fn in (lambda p: p[:, 1] - 2.7, lambda p: np.where(np.abs(p[:, 0]) > .45, np.maximum(((p[:, 1] - 4.36) / .4) ** 2 + ((p[:, 2] + .02) / .33) ** 2 - 1, .66 - np.abs(p[:, 0])), 1), lambda p: 5.07 + .33 * p[:, 2] - p[:, 1]):
        lev, gone = mk.isocut(lev, fn(lev[0]))
        lev = mk.pick(lev, ~gone)
    q, t = lev[0], lev[1]
    n = mk.normals(q, t)
    at = (q[:, 1] - 2.7) / .27 + .06 * np.sin(q[:, 0] * 5)
    full = np.abs(np.sin(at * np.pi)) ** .55
    zip_ = np.exp(-(q[:, 0] / .07) ** 2) * (q[:, 2] < 0)
    crease = noise(q * [1, .4, 1], .1, 7) * (1 - full) * .02
    q = clear(q + n * (.1 * full * (1 - .8 * zip_) - .03 + crease)[:, None], F, .17)
    vest = Garment(q, t, F, near=4200, far=520, mat="SmoothPlastic", tone=.72 + .28 * full)
    hem = [l for l in rims(q, t) if np.abs(l[:, 0]).min() > .4]
    for loop in hem:  # bound armholes
        v, f = rope(np.r_[loop, loop[:2]], .03, 6)
        vest.add(v, f, mat="SmoothPlastic", tone=np.full(len(v), .7), far=40)
    funnel(vest, .27, "main", "SmoothPlastic", snug=-.06, tone=.97, foot=.05, plane=((0, 5.02, .03), NECK[1]))
    zipper(vest, 5.05, 2.78)
    for _, k in SIDES:
        vest.seam([(k * .34, 3.4, -.95), (k * .44, 3.05, -.95)], .05, .02, mat="SmoothPlastic", tone=.6)
    vest.patch([(-.09, -.05), (.09, -.05), (.09, .05), (-.09, .05)], (-.36, 4.22, -.9), CHEST, role="second", lift=.02, step=.07)
    return vest.parts + g.parts, F


def Shell():
    """A close jacket for the race: stretch panels at the side, storm collar, taped zip."""
    F = form()
    v, f = shell(F, TRIM, [(0, .215), (.5, .215), (1, .205), (1.5, .195), (2.1, .17)], hem=2.66, arms=1.08, body=1.03, ease=.075, bend=6, stiff=30, mass=.4)
    g = Garment(v, f, F, near=3600, far=720, mat="SmoothPlastic", hem=False)

    def side(p):  # under the arm and down the ribs
        x = np.abs(p[:, 0])
        q = x - (.4 + .16 * np.clip((p[:, 1] - 3.0) / 1.2, 0, 1) ** 1.5)
        return np.maximum(np.maximum(-q, p[:, 1] - 4.12), x - .78)

    def sleeve(p):  # a band down the outside of the arm
        out = np.full(len(p), 1.0)
        for s, k in SIDES:
            for b in ("UpperArm", "LowerArm"):
                l = (p - P[s + b]) @ R[s + b]
                on = (p[:, 0] * k > .55) & (l[:, 1] < .12)
                a = np.abs(np.arctan2(l[:, 2], l[:, 0] * k))
                out = np.where(on, np.minimum(out, a - .42), out)
        return out
    g.block((side, "third", "Fabric"), (sleeve, "second", None))
    funnel(g, .25, "main", "SmoothPlastic", foot=.06)
    zipper(g, 5.05, 2.7)
    ribbed(g, F, wrist=(.17, .16), hem=2.7, role="third", deep=.1)
    armholes(g, mat="SmoothPlastic")
    write_on(g, "SLOPELINE", (.0, 4.24, .9), .105, BACK, width=.02)
    write_on(g, "07", (0, 3.86, .9), .36, BACK, width=.066, slant=.1, far=40)
    write_on(g, "SL", (-.32, 4.26, -.8), .13, width=.028)
    return g.parts, F


def Leathers():
    """Hide, cut for a crouch, with padding under the shoulder, the elbow and down the spine."""
    F = form()
    v, f = shell(F, TRIM, [(0, .22), (.5, .215), (1, .205), (1.5, .195), (2.1, .17)], hem=2.7, arms=1.07, body=1.02, ease=.08, bend=12, stiff=40, mass=.6)
    n = mk.normals(v, f)
    pad = np.zeros(len(v))
    for s, k in SIDES:
        a = (v - P[s + "UpperArm"]) @ R[s + "UpperArm"]
        pad = np.maximum(pad, np.clip(1.15 - np.linalg.norm((a - (k * .16, .02, 0)) / (.26, .3, .26), axis=1), 0, .3) / .3)
        e = (v - P[s + "LowerArm"]) @ R[s + "LowerArm"]
        pad = np.maximum(pad, np.clip(1.15 - np.linalg.norm((e - (0, -.04, .2)) / (.17, .24, .16), axis=1), 0, .3) / .3)
    spine = np.clip(1.1 - np.linalg.norm((v - (0, 4.2, .48)) / (.2, .55, .3), axis=1), 0, .4) / .4
    v = v + n * (.045 * np.minimum(pad, 1) + .08 * spine)[:, None]
    g = Garment(v, f, F, near=3800, far=720, mat="Leather")

    def shoulders(p):
        x = np.abs(p[:, 0])
        return np.where(p[:, 1] > 3.95, .42 + (4.75 - p[:, 1]) * .5, .82) - x

    def flank(p):
        return np.maximum(.44 + .1 * (p[:, 1] - 2.7) - np.abs(p[:, 0]), p[:, 1] - 4.0)
    g.block((flank, "second", None), (shoulders, "second", None), (lambda p: np.maximum(shoulders(p), -(shoulders(p) + .07)), "third", None))
    funnel(g, .22, "main", "Leather", foot=.06, flare=1)
    zipper(g, 5.0, 2.76)
    # Ribs of stretch over each shoulder blade
    for _, k in SIDES:
        g.fine((k * .38, 3.96, .9), BACK, (0, 1, 0), .56, .5)
        g.seam([[(k * (.2 + .03 * i), 4.0 - .05 * i, .9), (k * (.5 + .02 * i), 4.12 - .05 * i, .8)] for i in range(5)], .024, .026, mat="Fabric", color="2b2c2f", tone=1, step=.035)
    armholes(g, mat="Leather", tone=.7)
    write_on(g, "07", (0, 3.4, .9), .34, BACK, role="third", width=.07, far=40)
    cuff_band(g, 1.72, mat="Leather", tone=.6, width=.03)
    return g.parts, F
