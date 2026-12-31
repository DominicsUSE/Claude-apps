"""What runs on the Kettle's cable and rails: a cabin of the cable car, a carriage and the engine
of the narrow-gauge railway.

    python vehicles.py <name ...>          packs these
    python vehicles.py --show <name ...>   draws them to $OUT instead

A cabin hangs from its rope at the origin, so all of it is below y = 0 but the rollers. Seen
from inside looking ahead (-Z) the mast passes on its left, so the arm and the lettering are on
the right (+X) and the door is on the left, where the platforms are. Carriages stand on the line
as sights.py lays it: y = 0 is the ballast, the rails are 0.98 above it, 1.75 either side.
"""
import json, os, sys
import numpy as np
from pack import pack
import make as mk
from sights import Bag, UP, beam, box, fan, grid, lathe, noise, put, rgb, slab, smooth, text, toward, tube, turn

CREAM = rgb("CDC3AB")
IRON = rgb("4A4F52")
ZINC = rgb("8E9594")
RUBBER = rgb("26292B")
MODELS = {}


def model(fn):
    MODELS[fn.__name__] = fn
    return fn


def worn(v, c, seed=0, low=None, high=None, bare="8C8A84", much=.5):
    """Old paint: faded in clouds, streaked downwards, and rubbed through near `low`."""
    k = .86 + .2 * noise(v, 2.6, seed) + .1 * noise(v * [1, .12, 1], .35, seed + 3)
    out = np.asarray(c) * k[:, None]
    if low is not None:
        near = smooth(1 - (v[:, 1] - low) / (high - low))
        out = out * (1 - .28 * near * noise(v, .9, seed + 5))[:, None]
        chip = (near * noise(v, .5, seed + 7) > 1 - much)[:, None]
        out = np.where(chip, rgb(bare) * k[:, None], out)
    return out


# ---------------------------------------------------------------- the cabin

# Height, half its width, half its length, radius of its corners: from the floor to the roof.
SHELL = np.array([[-13.5, 2.6, 3.4, 1.0], [-13.2, 2.85, 3.68, 1.1], [-12.3, 3.06, 3.94, 1.2], [-10.7, 3.2, 4.12, 1.3], [-10.3, 3.2, 4.12, 1.3],
                  [-7.5, 2.98, 3.74, 1.25], [-7.05, 2.93, 3.66, 1.25]])
ROOF = np.array([[-7.05, 3.02, 3.76, 1.3], [-6.86, 3.02, 3.76, 1.3], [-6.62, 2.86, 3.58, 1.25], [-6.3, 2.3, 2.95, 1.0], [-6.12, 1.3, 1.8, .6], [-6.08, .2, .4, .1]])
SIDE, END, BEND = 5.64, 3.8, 2.04  # how long a side, an end and a corner are at the sill
ROUND = 2 * (SIDE + END) + 4 * BEND
RIGHT, FRONT, LEFT, BACK = 0, SIDE + BEND, SIDE + END + 2 * BEND, 2 * SIDE + END + 3 * BEND  # where each begins


def skin(u, y, off=0.0, table=SHELL):
    """A point of the shell: u studs round it at the sill, from the back of the right side
    forward, at height y; `off` stands it out from the surface."""
    u, y = np.broadcast_arrays(np.asarray(u, float) % ROUND, np.asarray(y, float))
    w, l, r = (np.interp(y, table[:, 0] if table[0, 0] < table[-1, 0] else table[::-1, 0], table[:, k]) for k in (1, 2, 3))
    out = np.zeros(u.shape + (3,))
    nx, nz = np.zeros(u.shape), np.zeros(u.shape)
    at = 0
    for k, long in enumerate((SIDE, BEND, END, BEND, SIDE, BEND, END, BEND)):
        t = np.clip((u - at) / long, 0, 1)
        here = (u >= at) & (u <= at + long + 1e-9)
        if k % 2 == 0:
            a = np.radians(90 * (k // 2)) * np.ones_like(t)
            half = (l - r) if k % 4 == 0 else (w - r)
            along = half * (1 - 2 * t)
        else:
            a = np.radians(90 * (k // 2) + 90 * t)
            along = np.where(True, 0, t)
        n = np.stack([np.cos(a), -np.sin(a)], -1)  # x, z of the way out
        if k % 2 == 0:
            tang = np.stack([np.sin(a), np.cos(a)], -1)
            flat = {0: w, 1: l, 2: w, 3: l}[k // 2]
            p = n * flat[..., None] + tang * along[..., None]
        else:
            corner = {1: (1, -1), 3: (-1, -1), 5: (-1, 1), 7: (1, 1)}[k]
            p = np.stack([corner[0] * (w - r), corner[1] * (l - r)], -1) + n * r[..., None]
        out[..., 0] = np.where(here, p[..., 0], out[..., 0])
        out[..., 2] = np.where(here, p[..., 1], out[..., 2])
        nx, nz = np.where(here, n[..., 0], nx), np.where(here, n[..., 1], nz)
        at += long
    out[..., 1] = y
    out[..., 0] += nx * off
    out[..., 2] += nz * off
    return out


def rounds(lod):
    """Stops round the shell: few along the flats, more in the corners."""
    flat, bend = [(6, 5), (2, 3), (1, 1)][lod]
    us, at = [], 0
    for k, long in enumerate((SIDE, BEND, END, BEND) * 2):
        n = flat if k % 2 == 0 else bend
        us += [at + long * q / n for q in range(n)]
        at += long
    return np.array(us + [ROUND - 1e-6])


def sheet(us, ys, off=0.0, table=SHELL, inward=False):
    v, f = grid(skin(*np.meshgrid(us, ys), off, table))
    away = v - [0, 0, 0]
    away[:, 1] = 0
    good = (mk.normals(v, f) * away).sum(1).mean() > 0
    return v, f if good != inward else f[:, ::-1]


def loop(u0, u1, y0, y1, r, n=4):
    """The outline of a window with round corners, on the shell."""
    out = []
    for cu, cy, a0 in ((u1 - r, y1 - r, 0), (u0 + r, y1 - r, 90), (u0 + r, y0 + r, 180), (u1 - r, y0 + r, 270)):
        for a in np.radians(np.linspace(a0, a0 + 90, n + 1)):
            out.append([cu + r * np.cos(a), cy + r * np.sin(a)])
    return np.array(out)


Y0, Y1 = -10.3, -7.5  # sill and head of the windows
PANES = [(RIGHT + .12, RIGHT + 2.74), (RIGHT + 2.9, RIGHT + SIDE - .12), (FRONT - .5, FRONT + END + .5),
         (LEFT + .1, LEFT + 1.0), (LEFT + 1.3, LEFT + 2.72), (LEFT + 2.92, LEFT + 4.34), (LEFT + 4.64, LEFT + SIDE - .1), (BACK - .5, BACK + END + .5)]


@model
def KettleCabin():
    """A cabin for eight from about 1980: a moulded shell in faded paint under an aluminium roof."""
    def cabin(lod, paint, seed):
        b, g, w = Bag(), Bag(), Bag()
        us = rounds(lod)
        P = "SmoothPlastic"
        # The shell below the windows
        if lod < 2:
            ys = [-13.5, -13.2, -12.75, -12.3, -11.7, -11.25, -10.95, -10.7, -10.3] if lod == 0 else [-13.5, -12.3, -11.25, -10.95, -10.3]
            for y0, y1 in zip(ys[:-1], ys[1:]):
                v, f = sheet(us, [y0, y1])
                band = y0 == -11.25
                b.add((v, f), P, tone=worn(v, CREAM if band else paint, seed, None if band or lod else -13.6, -11.9, much=.36), angle=50)
        else:
            v, f = sheet(us, [-13.5, -12.3, -10.3])
            b.add((v, f), P, tone=paint * .93)
        b.add(toward(fan(skin(us[:-1], -13.5)), (0, -1, 0)), P, tone=IRON * .8)
        # Pillars and the band over the windows
        if lod < 2:
            edge = sorted((a % ROUND, c % ROUND) for a, c in PANES)
            for (_, a), (c, _) in zip(edge, edge[1:] + edge[:1]):
                c = c if c > a else c + ROUND
                v, f = sheet(np.linspace(a, c, max(int((c - a) / .4), 1) + 1 if lod == 0 else 3 if c - a > .5 else 2), [Y0, Y1])
                b.add((v, f), P, tone=worn(v, CREAM, seed + 2), angle=50)
            v, f = sheet(us, [Y1, -7.05])
            b.add((v, f), P, tone=worn(v, CREAM, seed + 2), angle=50)
            v, f = sheet(us, [Y0, Y1], -.09)
            g.add((v, f), "Glass", tone=rgb("71858E"), alpha=.35, angle=60)
            b.add(toward(fan(skin(us[:-1], -13.3 if lod == 0 else -10.6, -.15)), UP), P, tone=rgb("3C3F40"))
        else:
            v, f = sheet(us, [Y0, Y1])
            b.add((v, f), P, tone=rgb("6F7E86"))
            for u in (0, SIDE / 2, SIDE, FRONT, FRONT + END, LEFT, LEFT + SIDE / 2, LEFT + SIDE, BACK, BACK + END):
                v, f = sheet([u - .22, u + .22], [Y0, Y1], .02)
                b.add((v, f), P, tone=CREAM * .95)
            v, f = sheet(us, [Y1, -7.05])
            b.add((v, f), P, tone=CREAM * .95)
        if lod == 0:
            # Rounded panes in rubber
            for u0, u1 in PANES:
                r = .36
                rim = loop(u0, u1, Y0, Y1, r)
                box_ = np.array([[u1, Y1], [u0, Y1], [u0, Y0], [u1, Y0]])
                for k in range(4):  # what fills the corners outside the curve
                    pts = np.r_[box_[k:k + 1], rim[k * 5:k * 5 + 5]]
                    v, f = fan(skin(pts[:, 0], pts[:, 1]))
                    away = v.mean(0) * [1, 0, 1]
                    b.add(toward((v, f), away), P, tone=worn(v, CREAM, seed + 2), angle=50)
                n = 5
                fine = np.concatenate([np.linspace(rim[k], rim[(k + 1) % len(rim)], n + 1 if np.linalg.norm(rim[k] - rim[(k + 1) % len(rim)]) > .6 else 2)[:-1] for k in range(len(rim))])
                mid = fine.mean(0)
                inner = mid + (fine - mid) * (1 - .1 / np.maximum(np.abs([u1 - u0, Y1 - Y0]) / 2, .1))
                rows = np.array([skin(q[:, 0], q[:, 1], o) for q, o in ((mid + (fine - mid) * 1.03, .025), (inner, .025), (inner, -.09))])
                rows = np.concatenate([rows, rows[:, :1]], 1)
                b.add(toward(grid(rows[:2]), mid_way(rows[0])), P, tone=RUBBER)
                b.add(grid(rows[1:]), P, tone=RUBBER)
                b.add((grid(rows[1:])[0], grid(rows[1:])[1][:, ::-1]), P, tone=RUBBER)
            # What you see through them: the lining, two benches, a pole
            b.add(sheet(us, [-13.3, -10.35], -.16, inward=True), P, tone=rgb("8B8678"))
            b.add(sheet(us, [Y1, -7.05], -.1, inward=True), P, tone=CREAM * .8)
            b.add(toward(fan(skin(us[:-1], -7.06)), (0, -1, 0)), P, tone=CREAM * .7)
            for (_, a), (c, _) in zip(edge, edge[1:] + edge[:1]):
                c = c if c > a else c + ROUND
                b.add(sheet(np.linspace(a - .1, c + .1, max(int((c - a) / .5), 1) + 1), [Y0, Y1], -.1, inward=True), P, tone=CREAM * .75)
            for z in (-2.7, 2.7):
                b.add(box((4.7, .28, 1.5), (0, -11.7, z), bevel=.08), P, tone=rgb("5B4636"))
                b.add(box((4.5, 1.5, .22), (0, -10.8, z * 1.24), bevel=.06), P, tone=rgb("5B4636"))
                b.add(box((4.4, 1.3, .2), (0, -12.5, z * .8)), P, tone=rgb("6C6A62"))
            # The door: two leaves that slide on a rail over them, a sill, a grip on each
            for u in (LEFT + 1.15, LEFT + 2.82, LEFT + 4.49):
                b.add(sheet([u - .035, u + .035], [-13.2, -12.75, -12.3, -11.7, -10.7, Y0], .015), P, tone=RUBBER)
            for y in (-13.12, -7.32):
                b.add(sheet(np.linspace(LEFT + 1.15, LEFT + 4.49, 4), [y - .035, y + .035], .02), P, tone=RUBBER)
            line = skin(np.linspace(LEFT + .1, LEFT + 5.5, 5), -7.2, .14)
            b.add(tube(line, .07, 5, True), P, tone=ZINC)
            for u in (LEFT + 2.62, LEFT + 3.02):
                b.add(tube(np.array([skin(u, y, o) for y, o in ((-10.55, 0), (-10.62, .16), (-11.5, .16), (-11.57, 0))]), .055, 5), P, tone=ZINC)
            q = skin(LEFT + 2.82, -13.38, .28)
            b.add(box((.8, .12, 3.4), q, bevel=.04), P, tone=ZINC * .9)
            # A rack for skis beside the letters, and a rubber strip that takes the knocks
            for y in (-11.0, -12.75):
                a, c = skin(SIDE - .25, y, .2), skin(SIDE - 1.55, y, .2)
                b.add(beam(a, c, .12, .16), P, tone=ZINC * .85)
                for u in np.linspace(SIDE - .3, SIDE - 1.5, 5):
                    b.add(beam(skin(u, y, 0), skin(u, y, .42), .07, .07), P, tone=ZINC * .85)
            line = skin(rounds(1), -13.0, .06)
            b.add(tube(line, .11, 5), P, tone=RUBBER * 1.2)
            t, tf = text("KETTELBAHN", .74, .02, 1.05)
            b.add((skin(2.15 + t[:, 0], -12.0 + t[:, 1], .02 + t[:, 2]), tf), P, tone=CREAM, angle=20)
            for u in (FRONT + END / 2, BACK + END / 2):  # the peak, at either end
                for y0, y1, c, off in ((0, 1, CREAM, .02), (.62, 1, paint * .55, .035)):
                    q = [[[u + side * (.8 * (1 - h)) + .12 * h, -12.55 + 1.05 * h] for side in (-1, 1)] for h in np.linspace(y0, y1, 5)]
                    q = np.array(q)
                    v, f = grid(skin(q[..., 0], q[..., 1], off))
                    b.add(toward((v, f), v.mean(0) * [1, 0, 1]), P, tone=c)
        # Roof: aluminium, with a gutter, two ribs and the frame the arm takes hold of
        roof = ROOF if lod == 0 else ROOF[[0, 2, 4]]
        ring = np.array([skin(us, y, 0, ROOF) for y in roof[:, 0]])
        if len(roof) > 3:  # the lip stands straight up, which heights alone cannot say
            ring[0], ring[1] = skin(us, -7.05, .1), skin(us, -6.86, 0, ROOF)
        v, f = grid(ring)
        f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
        b.add((v, f), P, tone=worn(v, rgb("9A9D99"), seed + 4), angle=40)
        b.add(toward(fan(ring[-1][:-1]), UP), P, tone=rgb("9A9D99") * .95)
        if lod < 2:
            b.add(toward(fan(skin(us[:-1], -7.05, .1)), (0, -1, 0)), P, tone=rgb("7C7F7C"))
        arm = [[.86, .5, 0], [1.62, -.5, 0], [1.62, -3.5, 0], [.12, -5.1, 0], [0, -6.1, 0]]
        if lod == 0:
            for a, c, h in zip(np.array(arm[:-1]), np.array(arm[1:]), (.75, .62, .56, .5)):
                lap = (c - a) / np.linalg.norm(c - a) * .16
                b.add(beam(a - lap, c + lap, h, .34, up=(0, 0, 1), bevel=.06), P, tone=ZINC * .86)
            for z in (-1.35, 1.35):
                b.add(put(lathe([(0, 0), (.22, 0), (.26, .16), (.2, .32), (.26, .48), (0, .5)], 8), (0, -5.85, z)), P, tone=RUBBER)
            b.add(beam((0, -5.3, -1.7), (0, -5.3, 1.7), .3, .34, bevel=.05), P, tone=ZINC * .86)
            # The carriage: four rollers between two plates, on the rope
            for x, y, h in ((.5, .32, 1.35), (-.46, .68, .6)):
                q = np.array([[-1.75, -h * .3], [-1.3, -h / 2], [1.3, -h / 2], [1.75, -h * .3], [1.75, h * .2], [1.1, h / 2], [-1.1, h / 2], [-1.75, h * .2]])
                rows = np.array([[[x + o, y + p[1], p[0]] for p in q] for o in (-.08, .08)])
                rim = grid(np.concatenate([rows, rows[:, :1]], 1))
                b.add((rim[0], outward_from(rim, (x, y, 0))), P, tone=IRON * 1.1, angle=20)
                for o in (0, 1):
                    b.add(toward(fan(rows[o]), (o * 2 - 1, 0, 0)), P, tone=IRON * 1.1)
            for z in (-1.3, -.45, .45, 1.3):
                b.add(put(lathe([(0, -.24), (.42, -.24), (.33, 0), (.42, .24), (0, .24)], 12), (0, .56, z), turn("z", 90)), P, tone=rgb("6B6A66"), angle=30)
                b.add(put(lathe([(0, 0), (.14, 0), (.1, .12), (0, .12)], 6), (.58, .56, z), turn("z", -90)), P, tone=ZINC)
        else:
            sides = [None, .5, .62][lod]
            for a, c in zip(np.array(arm[:-1]), np.array(arm[1:])):
                lap = (c - a) / np.linalg.norm(c - a) * .2
                b.add(beam(a - lap, c + lap, sides, sides * .7, up=(0, 0, 1)), P, tone=ZINC * .84)
            b.add(box((1.0, 1.0, 3.2), (.05, .5, 0)), P, tone=IRON)
            if lod == 1:
                b.add(box((.3, .34, 3.4), (0, -5.3, 0)), P, tone=ZINC * .84)
        # Snow lies on the roof round the frame, thicker to the rear, and has slid a little to one side
        n, m = [(28, 6), (12, 3), (8, 2)][lod]
        a = np.linspace(0, 2 * np.pi, n + 1)
        rows = []
        for t in np.linspace(1, 0, m + 1):
            q = np.c_[np.cos(a), np.sin(a)]
            q = np.sign(q) * np.abs(q) ** .62 * [2.78, 3.5] * t
            p = np.c_[q[:, 0] + .1, 0 * a, q[:, 1] + .06]
            lump = .55 + .75 * noise(p, 2.2, seed + 11) + .12 * p[:, 2] / 3.5
            lump = lump * (1 - t ** 5) ** .5
            under = np.interp(np.maximum(np.abs(q[:, 0]) / 2.86, np.abs(q[:, 1]) / 3.58), [0, .46, .8, 1.0], [-6.1, -6.14, -6.33, -6.66])
            p[:, 1] = under + .46 * lump - .05
            rows.append(p)
        v, f = grid(np.array(rows))
        f = f if (mk.normals(v, f) @ UP).mean() > 0 else f[:, ::-1]
        w.add((v, f), "Snow", tone=rgb("E8EDF2") * (.95 + .06 * noise(v, 1.2, seed))[:, None], angle=80)
        return b.level([3.2, 0, 0][lod], .5, 14, lift=.06) + g.level() + w.level()
    reds = (rgb("78453C"), 3), (rgb("4D5E53"), 8)
    return [[cabin(k, *c) for k in range(3)] for c in reds], (130, 330, 1200)


# ---------------------------------------------------------------- the train

RED = rgb("6B2C27")
RAIL = .975
WHEEL = 1.12


def arched(x, eave, crown, wide):
    """Height of a carriage roof across it."""
    return eave + (crown - eave) * np.sqrt(np.clip(1 - (np.asarray(x) / wide) ** 2, 0, 1)) ** 1.25


def roof_of(b, lod, z0, z1, wide, eave, crown, c, seed):
    n, m = [(13, 13), (7, 3), (5, 1)][lod]
    xs = wide * np.sin(np.radians(np.linspace(-90, 90, n)))
    zs = np.linspace(z0, z1, m + 1)
    X, Z = np.meshgrid(xs, zs)
    v, f = grid(np.stack([X, arched(X, eave, crown, wide), Z], -1))
    b.add(toward((v, f), UP), "SmoothPlastic", tone=c * (.8 + .28 * noise(v * [1, 1, .5], 2.4, seed) - .16 * noise(v * [.3, 1, 1], 1.1, seed + 2))[:, None], angle=50)
    line = [[x, arched(x, eave, crown, wide)] for x in xs]
    for z, way in ((z0, -1), (z1, 1)):
        q = np.array([[x, y, z] for x, y in line])
        b.add(toward(fan(q), (0, 0, way)), "SmoothPlastic", tone=c * .8)
    b.add(toward(grid(np.array([[[x, eave, z] for x in (-wide, wide)] for z in (z0, z1)])), (0, -1, 0)), "SmoothPlastic", tone=rgb("5B5348"))
    for s in (-1, 1):
        b.add(box((.16, .3, z1 - z0), (s * wide, eave + .02, (z0 + z1) / 2)), "SmoothPlastic", tone=c * .62)
    if lod == 0:
        for z in np.linspace(z0 + 1.6, z1 - 1.6, int((z1 - z0) / 3.3)):  # the seams of the sheet
            b.add(toward(grid(np.array([[[x, arched(x, eave, crown, wide) + .03, z + o] for x in xs] for o in (-.06, .06)])), UP), "SmoothPlastic", tone=c * .66, angle=50)


def wheels(b, lod, z, frame=2.35):
    """One axle with its wheels, boxes and springs."""
    P = "SmoothPlastic"
    n = [16, 8, 0][lod]
    if lod == 2:
        b.add(box((4.6, 1.9, 1.9), (0, RAIL + WHEEL, z)), P, tone=rgb("403C38"))
        return
    for s in (-1, 1):
        if lod == 0:
            rim = lathe([(0, -.1), (.3, -.24), (.42, -.12), (.86, -.12), (.9, -.22), (WHEEL, -.22), (WHEEL, .16), (WHEEL + .16, .2), (WHEEL + .16, .3), (0, .3)], n)
            b.add(put(rim, (s * 1.75, RAIL + WHEEL, z), turn("z", 90 * s)), P, tone=rgb("4E4944"), angle=30)
            b.add(box((.5, .7, .8), (s * frame, RAIL + WHEEL, z), bevel=.08), P, tone=rgb("3B3937"))
            for k, long in enumerate((2.3, 1.7, 1.1)):  # leaves of the spring
                b.add(box((.3, .1, long), (s * frame, RAIL + WHEEL + .62 - .11 * k, z)), P, tone=rgb("35322F"))
        else:
            b.add(put(lathe([(0, 0), (WHEEL, 0), (WHEEL, .4), (0, .4)], n), (s * 2.1, RAIL + WHEEL, z), turn("z", 90 * s)), P, tone=rgb("46413D"))


def side_wall(b, g, lod, x, z0, z1, floor, sill, y0, y1, eave, holes, low, band, seed):
    """A side of a vehicle at x: panel below, windows between posts, a board over them."""
    s = np.sign(x)
    P = "SmoothPlastic"
    if lod == 0:  # matchboard: every board a little different, a groove between
        n = max(int(round((z1 - z0) / .82)), 1)
        for k in range(n):
            a, c = z0 + (z1 - z0) * k / n + .025, z0 + (z1 - z0) * (k + 1) / n - .025
            v, f = grid(np.array([[[x, y, z] for z in (a, c)] for y in np.linspace(floor, sill, 5)]))
            v[:, 0] -= s * .12 * np.clip((floor + .5 - v[:, 1]) / .5, 0, 1)
            b.add(toward((v, f), (s, 0, 0)), P, tone=worn(v, low * (.92 + .14 * noise(np.array([[0, 0, k * 1.7]]), 1, seed)[0]), seed, floor - .1, floor + 1.5, much=.34))
        b.add(box((.1, sill - floor, z1 - z0), (x - s * .08, (sill + floor) / 2, (z0 + z1) / 2)), P, tone=low * .4)
    else:
        v, f = grid(np.array([[[x, y, z] for z in (z0, z1)] for y in (floor, sill)]))
        b.add(toward((v, f), (s, 0, 0)), P, tone=low * .92)
    b.add(box((.3, .2, z1 - z0), (x, sill, (z0 + z1) / 2)), P, tone=band * .95)
    zs = [z0] + [q for h in holes for q in h] + [z1]
    for k in range(0, len(zs), 2):
        v, f = box((.16, eave - sill, zs[k + 1] - zs[k]), (x - s * .08, (eave + sill) / 2, (zs[k] + zs[k + 1]) / 2))
        b.add((v, f), P, tone=worn(v, band, seed + 1), angle=20)
    for a, c in holes:
        m = (a + c) / 2
        for q0, q1 in ((sill, y0), (y1, eave)):
            v, f = box((.16, q1 - q0, c - a), (x - s * .08, (q0 + q1) / 2, m))
            b.add((v, f), P, tone=worn(v, band, seed + 1), angle=20)
        pane = np.array([[x - s * .13, y, z] for y, z in ((y0, a), (y0, c), (y1, c), (y1, a))])
        if lod < 2:
            g.add(toward(fan(pane), (s, 0, 0)), "Glass", tone=rgb("71858E"), alpha=.35)
        else:
            b.add(toward(fan(pane + [s * .08, 0, 0]), (s, 0, 0)), P, tone=rgb("5C6970"))
        if lod == 0:
            wood = rgb("6A4A36")
            for z in (a + .06, c - .06):
                b.add(box((.12, y1 - y0, .12), (x - s * .02, (y0 + y1) / 2, z)), P, tone=wood)
            for y in (y0 + .06, y1 - .06, y1 - (y1 - y0) * .3):
                b.add(box((.12, .12, c - a), (x - s * .02, y, m)), P, tone=wood)


def coupling(b, lod, z, way):
    P = "SmoothPlastic"
    b.add(box((6.0, .75, .4), (0, 2.75, z)), P, tone=rgb("3A3836"))
    if lod == 0:
        b.add(put(lathe([(0, 0), (.34, 0), (.3, .5), (.2, .6), (.2, .95), (.72, 1.0), (.74, 1.14), (.4, 1.24), (0, 1.26)], 12), (0, 2.75, z), turn("x", 90 * way)), P, tone=rgb("4A4744"), angle=30)
        b.add(beam((-.5, 2.3, z + way * .2), (-.5, 1.7, z + way * .9), .16), P, tone=rgb("4A4744"))
        for x in (-1.6, 1.6):  # air hoses
            b.add(tube([[x, 2.6, z + way * .2], [x, 2.2, z + way * .6], [x * .9, 1.75, z + way * .55]], .09, 5), P, tone=RUBBER)
    elif lod == 1:
        b.add(box((1.0, 1.0, 1.1), (0, 2.75, z + way * .6)), P, tone=rgb("4A4744"))


@model
def KettleCar():
    """A carriage of the rack railway, about 1912: a boarded body with open platforms at its ends."""
    W, FLOOR, SILL, EAVE = 3.72, 3.1, 5.35, 8.45

    def car(lod):
        b, g = Bag(), Bag()
        P = "SmoothPlastic"
        L, END_ = 12.6, 15.6  # end walls, and the ends of the platforms
        pitch = 2 * (L - .5) / 8
        holes = [(-L + .5 + pitch * k + .32, -L + .5 + pitch * (k + 1) - .32) for k in range(8)]
        for s in (-1, 1):
            side_wall(b, g, lod, s * W, -L, L, FLOOR, SILL, 5.6, 7.75, EAVE, holes, RED, CREAM, 5 + s)
        for way in (-1, 1):  # end walls: boards, a door in the middle, a window either side
            z = way * L
            for x0, x1, y0, y1, c in ((-W, -1.35, FLOOR, SILL, RED), (1.35, W, FLOOR, SILL, RED), (-W, -3.2, SILL, 7.75, CREAM), (3.2, W, SILL, 7.75, CREAM),
                                      (-1.8, -1.35, SILL, 7.75, CREAM), (1.35, 1.8, SILL, 7.75, CREAM), (-1.35, 1.35, FLOOR, 5.6, rgb("6A4A36"))):
                v, f = box((x1 - x0, y1 - y0, .14), ((x0 + x1) / 2, (y0 + y1) / 2, z - way * .07))
                b.add((v, f), P, tone=worn(v, c, 9 + way), angle=20)
            xs = np.linspace(-W, W, 9)
            v, f = slab(np.r_[[[-W, 7.75], [W, 7.75]], np.c_[xs, arched(xs, EAVE, 10.35, W + .32) - .06][::-1]], z - .07, z + .07)
            b.add((v, f), P, tone=worn(v, CREAM, 9 + way), angle=20)
            for x0, x1 in ((-3.2, -1.8), (-1.2, 1.2), (1.8, 3.2)):
                q = np.array([[x, y, z - way * .1] for x, y in ((x0, 5.35), (x1, 5.35), (x1, 7.75), (x0, 7.75))])
                (g if lod < 2 else b).add(toward(fan(q), (0, 0, way)), "Glass" if lod < 2 else P, tone=rgb("71858E") if lod < 2 else rgb("5C6970"), **(dict(alpha=.35) if lod < 2 else {}))
            b.add(box((7.0, .3, END_ - L), (0, FLOOR - .1, way * (L + END_) / 2)), P, tone=rgb("6D655A"))
            if lod < 2:
                e = way * (END_ - .15)
                for x in (-3.3, 3.3):
                    b.add(box((.22, EAVE - FLOOR, .22), (x, (EAVE + FLOOR) / 2, e)), P, tone=RED)
                for x0, x1 in ((-3.3, -.9), (.9, 3.3)):
                    b.add(box((x1 - x0, .16, .18), ((x0 + x1) / 2, FLOOR + 2.7, e)), P, tone=RED)
                    b.add(box((x1 - x0, .1, .1), ((x0 + x1) / 2, FLOOR + .35, e)), P, tone=RED)
                    for x in np.linspace(x0, x1, 9 if lod == 0 else 4)[(0 if x0 > 0 else 1):(-1 if x0 > 0 else None)]:
                        b.add(box((.07 if lod == 0 else .14, 2.5, .07), (x, FLOOR + 1.45, e)), P, tone=RED * .9)
            if lod == 0:
                e = way * (END_ - .15)
                b.add(put(tube([[.55 * np.cos(t), 0, .55 * np.sin(t)] for t in np.linspace(0, 2 * np.pi, 13)], .05, 4), (2.2, FLOOR + 3.0, e - way * .4)), P, tone=IRON)
                b.add(tube([[2.2, FLOOR, e - way * .4], [2.2, FLOOR + 3.0, e - way * .4]], .06, 5), P, tone=IRON)
                for x in (-3.55, 3.55):  # steps and grab rails
                    for k, y in enumerate((2.35, 1.6)):
                        b.add(box((.8, .1, 1.7), (x + np.sign(x) * .22 * k, y, way * (L + 1.5))), P, tone=rgb("5E574D"))
                    for z in (L + .55, L + 2.45):
                        b.add(box((.08, 1.7, .5), (x, 2.3, way * z)), P, tone=IRON)
                        b.add(tube([[x + np.sign(x) * .12, FLOOR + .5, way * z], [x + np.sign(x) * .12, FLOOR + 3.2, way * z]], .05, 4), P, tone=rgb("A08A5C"))
                for x in (-2.5, 2.5):  # a lamp either side of the door
                    b.add(put(lathe([(0, 0), (.3, 0), (.34, .3), (0, .34)], 10), (x, 8.75, way * (END_ + .02)), turn("x", 90 * way)), P, tone=rgb("B9B4A2"))
            coupling(b, lod, way * END_, way)
        roof_of(b, lod, -END_ - .3, END_ + .3, W + .32, EAVE, 10.35, rgb("77797A"), 4)
        if lod < 2:
            for z in (-9, -3, 3, 9):  # torpedo ventilators
                b.add(box((.5, .3, .5), (0, 10.4, z)), P, tone=rgb("65676A"))
                b.add(put(lathe([(.12, -.75), (.3, -.5), (.36, 0), (.3, .5), (.12, .75)], 9 if lod == 0 else 5), (0, 10.72, z), turn("x", 90)), P, tone=rgb("6C6E70"))
        # Below: sole bars, tie rods, a battery box, a tank for the brake, the two bogies
        for s in (-1, 1):
            b.add(box((.3, .7, 2 * END_), (s * 3.2, 2.72, 0)), P, tone=rgb("3F3B38"))
            if lod == 0:
                b.add(tube([[s * 2.9, 2.5, -7.0], [s * 2.9, 1.5, -2.6], [s * 2.9, 1.5, 2.6], [s * 2.9, 2.5, 7.0]], .08, 4), P, tone=rgb("35322F"))
                for z in (-2.6, 2.6):
                    b.add(box((.16, 1.0, .16), (s * 2.9, 2.0, z)), P, tone=rgb("35322F"))
        b.add(box((6.2, .3, 2 * L), (0, FLOOR - .2, 0)), P, tone=rgb("4A443D"))
        if lod < 2:
            b.add(box((1.2, 1.3, 3.2), (2.4, 1.85, .2), bevel=.06 if lod == 0 else 0), P, tone=rgb("4A3A33"))
            b.add(put(lathe([(0, -1.7), (.5, -1.65), (.6, -1.4), (.6, 1.4), (.5, 1.65), (0, 1.7)], 10 if lod == 0 else 6), (-2.3, 1.85, .3), turn("x", 90)), P, tone=rgb("413E3B"))
        for c in (-9.4, 9.4):
            for s in (-1, 1):
                if lod == 0:
                    q = np.array([[-3.1, 1.95], [-2.3, 2.5], [2.3, 2.5], [3.1, 1.95], [3.1, 1.65], [2.2, 1.65], [1.2, 1.25], [-1.2, 1.25], [-2.2, 1.65], [-3.1, 1.65]])
                    v, f = slab(q, -.09, .09)
                    b.add((v[:, [2, 1, 0]] + [s * 2.35, 0, c], f[:, ::-1]), P, tone=rgb("3B3937"), angle=20)
                else:
                    b.add(box((.3, .7, 5.6), (s * 2.35, 2.0, c)), P, tone=rgb("3B3937"))
            for z in (-1.75, 1.75):
                wheels(b, lod, c + z)
        if lod == 0:
            for k in range(8):  # seats, backs together at every post
                z = -L + .5 + pitch * k
                if 0 < k < 8:
                    for x in (-2.35, 2.35):
                        b.add(box((2.4, 2.4, .16), (x, FLOOR + 2.0, z)), P, tone=rgb("8A6A48"))
                        b.add(box((2.4, .16, 2.0), (x, FLOOR + 1.35, z)), P, tone=rgb("7E6142"))
            b.add(box((2 * W - .3, .1, 2 * L), (0, FLOOR + .05, 0)), P, tone=rgb("5B5348"))
            for s in (-1, 1):
                b.add(toward(grid(np.array([[[s * (W - .2), y, z] for z in (-L, L)] for y in (FLOOR, SILL)])), (-s, 0, 0)), P, tone=rgb("7A6A50"))
                R = turn("y", 90 * s)
                b.add(put(text("KETTELBAHN", 1.05, .03, 1.1, apart=1.25), (s * (W + .01), 4.35, 0), R), P, tone=CREAM * .95, angle=20)
                for z, words in ((-L + 1.7, "B 7"), (L - 1.7, "B 7")):
                    b.add(put(text(words, .75, .03), (s * (W + .01), 4.3, z), R), P, tone=CREAM * .95, angle=20)
        elif lod == 1:
            b.add(box((2 * W - .3, .1, 2 * L), (0, SILL - .3, 0)), P, tone=rgb("4F473C"))
        return b.level([3.2, 0, 0][lod], .48, 12, lift=.05) + g.level()
    return [[car(k) for k in range(3)]], (150, 420, 1400)


@model
def KettleLoco():
    """The engine: a box cab with a rack wheel under it, side rods, and one bow on the wire."""
    W, FLOOR, SILL, EAVE = 3.72, 3.0, 5.7, 8.6

    def loco(lod):
        b, g = Bag(), Bag()
        P = "SmoothPlastic"
        L, NOSE = 8.6, 10.3  # where the sides end, and how far the fronts stand out
        doors = [(-7.9, -6.3), (6.3, 7.9)]
        for s in (-1, 1):
            holes = [(-7.7, -6.5), (-5.8, -4.6), (4.6, 5.8), (6.5, 7.7)]
            side_wall(b, g, lod, s * W, -L, L, FLOOR, SILL, 5.95, 7.8, EAVE, holes, RED, RED, 12 + s)
            # Cream line under the windows, louvres between the cabs
            b.add(box((.06, .3, 2 * L), (s * (W + .03), SILL - .42, 0)), P, tone=CREAM)
            if lod == 0:
                b.add(box((.1, 4.3, 7.6), (s * (W + .02), 5.85, 0)), P, tone=RED * .55)
                for x0 in (-3.0, 0, 3.0):
                    for y in np.arange(3.95, 7.9, .32):
                        b.add(put(box((.08, .3, 2.3)), (s * (W + .13), y, x0), turn("z", 28 * s)), P, tone=RED * .92)
                    for z in (x0 - 1.22, x0 + 1.22):
                        b.add(box((.18, 4.3, .14), (s * (W + .08), 5.85, z)), P, tone=RED)
                for a, c in doors:
                    for z in (a, c):
                        b.add(box((.05, 5.2, .07), (s * (W + .01), 5.6, z)), P, tone=RED * .4)
                        b.add(tube([[s * (W + .22), 3.6, z + np.sign(z) * .2 * (1 if abs(z) > 7 else -1)], [s * (W + .22), 6.6, z + np.sign(z) * .2 * (1 if abs(z) > 7 else -1)]], .06, 5), P, tone=rgb("A08A5C"))
                    b.add(box((.8, .1, 1.5), (s * (W + .05), 2.1, (a + c) / 2)), P, tone=rgb("5E574D"))
                R = turn("y", 90 * s)
                b.add(put(text("5", 1.1, .04), (s * (W + .02), 4.3, 5.2), R), P, tone=CREAM, angle=20)
                b.add(put(text("5", 1.1, .04), (s * (W + .02), 4.3, -5.2), R), P, tone=CREAM, angle=20)
            elif lod == 1:
                b.add(box((.12, 4.0, 7.4), (s * (W + .02), 5.8, 0)), P, tone=RED * .7)
        for way in (-1, 1):  # the front: a flat middle and two cheeks drawn back
            plan = [(-W, L), (-1.7, NOSE), (1.7, NOSE), (W, L)]
            for k in range(3):
                (x0, z0), (x1, z1) = plan[k], plan[k + 1]
                at = lambda t, y, o=0: np.array([x0 + (x1 - x0) * t, y, way * (z0 + (z1 - z0) * t)]) + np.array([(z0 - z1), 0, (x1 - x0) * way]) / np.hypot(x1 - x0, z1 - z0) * o * [1, 1, 1]
                t0, t1 = (.1, .9) if k == 1 else (.16, .84)
                for a, c, y0, y1, col in ((0, 1, FLOOR, 4.2, RED), (0, 1, 4.2, 5.95, RED), (0, 1, 7.8, EAVE, RED), (0, t0, 5.95, 7.8, RED), (t1, 1, 5.95, 7.8, RED)):
                    v, f = grid(np.array([[at(t, y) for t in np.linspace(a, c, 4)] for y in np.linspace(y0, y1, 3)]))
                    b.add(toward((v, f), at(.5, 5, 1) - at(.5, 5)), P, tone=worn(v, col, 15, FLOOR, 4.4, much=.34), angle=30)
                q = np.array([at(t, y, -.1) for t, y in ((t0, 5.95), (t1, 5.95), (t1, 7.8), (t0, 7.8))])
                (g if lod < 2 else b).add(toward(fan(q), at(.5, 5, 1) - at(.5, 5)), "Glass" if lod < 2 else P, tone=rgb("71858E") if lod < 2 else rgb("5C6970"), **(dict(alpha=.35) if lod < 2 else {}))
                b.add(beam(at(0, SILL - .42, .03), at(1, SILL - .42, .03), .08, .3), P, tone=CREAM)
                if lod == 0:
                    for a, c in ((at(t0, 5.95, .03), at(t1, 5.95, .03)), (at(t0, 7.8, .03), at(t1, 7.8, .03)), (at(t0, 5.95, .03), at(t0, 7.8, .03)), (at(t1, 5.95, .03), at(t1, 7.8, .03))):
                        b.add(beam(a, c, .13), P, tone=RUBBER)
            for x, y in ((-1.35, 4.05), (1.35, 4.05), (0, 8.24)):  # lamps
                z = way * NOSE
                if lod < 2:
                    b.add(put(lathe([(0, 0), (.42, 0), (.46, .34), (.38, .36), (.34, .28), (0, .3)], 12 if lod == 0 else 6), (x, y, z), turn("x", 90 * way)), P, tone=np.array(rgb("C9C4AE")))
            coupling(b, lod, way * (NOSE + .1), way)
            if lod < 2:  # guard plates down to the rail
                v, f = grid(np.array([[[x, 2.35, way * (NOSE + .2)] for x in (-3, 0, 3)], [[x, 1.25, way * (NOSE + .55 - abs(x) * .1)] for x in (-3, 0, 3)]]))
                b.add(toward((v, f), (0, 0, way)), P, tone=rgb("4A4744"))
                b.add(toward((v, f), (0, 0, -way)), P, tone=rgb("3A3836"))
        # Roof, drawn in to the fronts like the body
        n = [13, 7, 5][lod]
        xs = np.sin(np.radians(np.linspace(-90, 90, n)))
        rows = []
        for z, w, up in ((-NOSE - .3, 1.85, .32), (-NOSE + .5, 2.2, .72), (-L, W + .25, 1), (0, W + .25, 1), (L, W + .25, 1), (NOSE - .5, 2.2, .72), (NOSE + .3, 1.85, .32)):
            rows.append([[x * w, EAVE + 1.45 * up * np.sqrt(max(1 - x * x, 0)) ** 1.25, z] for x in xs])
        v, f = grid(np.array(rows))
        grey = rgb("707274")
        b.add(toward((v, f), UP), P, tone=grey * (.78 + .3 * noise(v, 2.2, 21))[:, None], angle=50)
        for row, way in ((rows[0], -1), (rows[-1], 1)):
            b.add(toward(fan(np.array(row)), (0, 0, way)), P, tone=grey * .7)
        for s in (-1, 1):  # its edge all round, and the soffit
            rim = np.array([row[0 if s < 0 else -1] for row in rows])
            v, f = grid(np.array([rim, rim - [0, .2, 0]]))
            b.add(toward((v, f), (s, 0, 0)), P, tone=grey * .6)
        ring = np.array([row[0] for row in rows] + [row[-1] for row in rows[::-1]])
        b.add(toward(fan(ring - [0, .2, 0]), (0, -1, 0)), P, tone=rgb("4A443D"))
        # On the roof: starting resistances under a hood, horn, the bow and its frame
        top = 9.95
        b.add(box((3.0, .8, 5.2), (0, top + .3, -4.6), bevel=.12 if lod == 0 else 0), P, tone=rgb("63666A"))
        if lod == 0:
            for z in np.arange(-6.8, -2.3, .5):
                for s in (-1, 1):
                    b.add(box((.06, .5, .2), (s * 1.52, top + .3, z)), P, tone=rgb("3D4042"))
            for s in (-1, 1):
                b.add(put(lathe([(.08, 0), (.1, .5), (.26, .8)], 8), (s * .4 - 1.9, top - .5, -8.4), turn("x", -90)), P, tone=rgb("A08A5C"))
        for x in (-1.3, 1.3):
            for z in (1.2, 5.0):
                if lod < 2:
                    b.add(put(lathe([(.24, 0), (.24, .1), (.14, .16), (.24, .24), (.14, .32), (.2, .42), (0, .42)], 8 if lod == 0 else 4), (x, top - .35, z)), P, tone=rgb("5B3F33"))
        k = [5, 3, 3][lod]
        r = [.07, .09, .12][lod]
        wire = 11.82
        dark = rgb("5A3530")
        for x in (-1.3, 1.3):
            b.add(tube([[x, top + .1, 1.0], [x, top + .1, 5.2]], r, k), P, tone=dark)
            for a, c in ((1.2, .1), (5.0, 6.1)):  # the knees of the diamond
                b.add(tube([[x, top + .15, 3.1 + (a - 3.1) * .55], [x, top + .85, c]], r, k), P, tone=dark)
                b.add(tube([[x, top + .85, c], [x * .8, wire - .12, 3.1 + (a - 3.1) * .12]], r, k), P, tone=dark)
        for z in (.1, 6.1):
            b.add(tube([[-1.3, top + .85, z], [1.3, top + .85, z]], r, k), P, tone=dark)
        for z in (2.85, 3.35):
            b.add(tube([[-2.3, wire - .55, z], [-1.7, wire - .1, z], [1.7, wire - .1, z], [2.3, wire - .55, z]], r * 1.2, k), P, tone=rgb("4B4F52"))
        # Below: frames outside the wheels, three axles, a jackshaft between, the rods
        for s in (-1, 1):
            b.add(box((.34, 1.1, 2 * L + 1.4), (s * 3.05, 2.5, 0)), P, tone=rgb("3A3633"))
            if lod == 0:
                y = RAIL + WHEEL - .45
                b.add(box((.2, .34, 11.0), (s * 2.75, y, 0), bevel=.04), P, tone=rgb("8E8B84"))
                for z in (-5.4, -1.8, 1.8, 5.4):
                    b.add(put(lathe([(0, 0), (.34, 0), (.34, .3), (.2, .36), (0, .36)], 9), (s * 2.7, y, z), turn("z", -90 * s)), P, tone=rgb("8E8B84"))
                for z in (-7.2, 7.2):
                    b.add(box((1.3, 1.2, 1.3), (s * 2.7, 2.0, z), bevel=.1), P, tone=rgb("46403B"))
        b.add(box((5.6, 1.0, 2 * L), (0, 2.5, 0)), P, tone=rgb("332F2C"))
        for z in (-5.4, 0, 5.4):
            wheels(b, lod, z, 2.2)
        if lod == 0:
            for way in (-1, 1):  # the desk and the wall behind the driver
                b.add(box((5.6, 1.0, 1.1), (0, 5.2, way * 8.6)), P, tone=rgb("5B5F57"))
                b.add(box((2 * W - .4, 5.2, .2), (0, 5.8, way * 4.2)), P, tone=rgb("8B8672"))
        elif lod == 1:
            b.add(box((2 * W - .5, .2, 2 * L), (0, 5.6, 0)), P, tone=rgb("4F473C"))
        return b.level([3.0, 0, 0][lod], .48, 12, lift=.05) + g.level()
    return [[loco(k) for k in range(3)]], (150, 420, 1400)


def mid_way(row):
    p = np.asarray(row).mean(0)
    return p * [1, 0, 1]


def outward_from(m, middle):
    v, f = m
    c = v[f].mean(1) - np.asarray(middle, float)
    a, b, d = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    bad = (np.cross(b - a, d - a) * c).sum(1) < 0
    f = f.copy()
    f[bad] = f[bad][:, ::-1]
    return f


if __name__ == "__main__":
    drawn = "--show" in sys.argv
    for name in [a for a in sys.argv[1:] if a[0] != "-"]:
        variants, reach = MODELS[name]()
        print(name, [[(sum(len(p["f"]) for p in lev), len(lev)) for lev in v] for v in variants], reach, flush=True)
        if drawn:
            from show import show
            o = json.loads(os.environ.get("LOOK", "{}"))
            show([variants[k] for k in o.pop("variants", range(len(variants)))], f"{os.environ['OUT']}/{name}.png", **o)
        else:
            pack(name, variants, reach, by="vehicles.py")
