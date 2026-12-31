"""What stands between the houses: fountains, fences, walls, gardens, carts, wood and washing.

Built with the same tools as the houses (see houses.py) and packed the same way:
`python street.py Name ...`. Fences and walls are lengths of 16 studs that can be laid one
after the other along a slope; their ground is y = 0 and they reach below it.
"""
import sys
import houses as hs
import numpy as np
from houses import Build, IRON, LIME, SNOW, lump, mix, rgb

OLD, PALE = "7D6E5C", "A08C72"  # weathered timber, and timber cut this year


def stones(b, x0, x1, y0, y1, z, out, tone="8E8A82", size=1.15, bulge=.16):
    """One face of a wall of rough stones without mortar: every stone its own size, tone and tilt."""
    look = "stone" if b.lod else "rubble"
    if b.lod:
        for a, c, t in ((y0, 0, .8), (0, y1, 1.0)):
            if c > a:
                b.face(look, [(x0, a, z), (x0, c, z), (x1, c, z), (x1, a, z)], np.array([rgb(tone) * t * .8, rgb(tone) * t, rgb(tone) * t, rgb(tone) * t * .8]), (0, 0, out))
        return
    b.face(look, [(x0, y0, z - out * .22), (x0, y1, z - out * .22), (x1, y1, z - out * .22), (x1, y0, z - out * .22)], rgb(tone) * .34, (0, 0, out))
    y = max(y0, -1.2)
    while y < y1 - .1:
        h = min(b.rng.uniform(.6, 1.05) * size, y1 - y)
        if y1 - y - h < .35:
            h = y1 - y
        x = x0 - b.rng.uniform(0, .6)
        while x < x1:
            w = b.rng.uniform(.9, 2.3) * size
            p, q = max(x, x0) + .05, min(x + w, x1) - .05
            if q - p > .2:
                t = mix(tone, ("77736C", "A09A8C", "86806F")[b.rng.integers(3)], b.rng.uniform(.2, .8)) * (1 + b.off(.08))
                f = out * b.rng.uniform(0, bulge)
                e = .13
                rim = [(p, y + .04 + e), (p + e, y + .04), (q - e, y + .04), (q, y + .04 + e), (q, y + h - .04 - e), (q - e, y + h - .04), (p + e, y + h - .04), (p, y + h - .04 - e)]
                rim = [(u + b.off(.05), v + b.off(.05), z + f) for u, v in rim]
                b.face(look, rim, t, (0, 0, out))
                for i in range(0, 8, 1):
                    a, c = np.array(rim[i]), np.array(rim[(i + 1) % 8])
                    mid = np.array([(p + q) / 2, y + h / 2, 0])
                    if i % 2 and i != 5:
                        continue
                    b.face(look, [a, c, c - [0, 0, f + out * .2], a - [0, 0, f + out * .2]], t * .7, (a + c) / 2 * [1, 1, 0] - mid)
            x += w
        y += h


def coping(b, x0, x1, y, z0, z1, tone="98938A", over=.15):
    """Flat stones laid along the top of a wall."""
    look = "stone" if b.lod else "rubble"
    x = x0
    while x < x1 - .1:
        w = min(b.rng.uniform(1.6, 3.2), x1 - x) if b.lod == 0 else x1 - x0
        if x1 - x - w < .8:
            w = x1 - x
        d = b.off(.08) if b.lod == 0 else 0
        b.box(look, (x + .03, y - .02, z0 - over + d), (x + w - .03, y + .3 + (b.rng.uniform(0, .14) if b.lod == 0 else 0), z1 + over + d), rgb(tone) * (1 + b.off(.1)), "y")
        x += w


def wall(lod, seed=1, high=3.0, x0=-8.1, x1=8.1):
    """A dry stone wall between meadow and road."""
    b = Build(lod, seed)
    if lod == 2:
        b.box("stone", (x0, -4, -.9), (x1, high, .9), "7E7A72", "y")
        b.face("snow", [(x0, high + .1, -.9), (x0, high + .1, .9), (x1, high + .1, .9), (x1, high + .1, -.9)], SNOW, (0, 1, 0))
        return b.pieces(dirt=0, moss=0)
    stones(b, x0, x1, -4, high, -.95, -1)
    stones(b, x0, x1, -4, high, .95, 1)
    for x, w in ((x0, -1), (x1, 1)):
        b.face("stone", [(x, -4, -.9), (x, high, -.9), (x, high, .9), (x, -4, .9)], "6E6A63", (w, 0, 0))
    coping(b, x0, x1, high, -.95, .95)
    if lod == 0:
        for _ in range(9):  # moss in the joints
            x, y = b.rng.uniform(x0 + .5, x1 - .5), b.rng.uniform(.2, high)
            b.face("wood", [(x - .5, y, -1.12), (x - .1, y + .24, -1.13), (x + .45, y + .04, -1.12), (x, y - .2, -1.13)], mix("5E6644", "7B7A4C", b.rng.random()), (0, 0, -1))
    lump(b, x0, x1, -1.1, 1.1, lambda x, z: high + .24, .85)
    return b.pieces(dirt=.4, rays=10)


def retaining(lod, seed=2, high=6.0, x0=-8.1, x1=8.1, rail=True):
    """A wall that holds a terrace: its foot at y = 0 in front, earth behind it."""
    b = Build(lod, seed)
    if lod == 2:
        b.box("stone", (x0, -6, 0), (x1, high + .3, 1.8), "86827A", "yZ")
        b.face("snow", [(x0, high + .5, 0), (x0, high + .5, 1.8), (x1, high + .5, 1.8), (x1, high + .5, 0)], SNOW, (0, 1, 0))
        return b.pieces(dirt=0)
    stones(b, x0, x1, -6, high, 0, -1, size=1.5, tone="938E85")
    for x, w in ((x0, -1), (x1, 1)):
        b.face("stone", [(x, -6, 0), (x, high, 0), (x, high, 2), (x, -6, 2)], "7A766E", (w, 0, 0))
    b.face("stone", [(x0, high - 2, 1.6), (x0, high, 1.6), (x1, high, 1.6), (x1, high - 2, 1.6)], "7A766E", (0, 0, 1))
    coping(b, x0, x1, high, 0, 1.6)
    if lod == 0:
        for x in (-5, 0, 5):  # drains
            b.box("slate", (x - .25, 1.5, -.4), (x + .25, 1.95, .1), "5A5852", "Z")
    if rail:
        for x in np.linspace(x0 + .6, x1 - .6, 4 if lod == 0 else 3):
            b.rod("tin", (x, high + .2, .8), (x, high + 3.3, .8), .1, 5 if lod == 0 else 3, IRON)
        for y in (high + 1.8, high + 3.3):
            b.rod("tin", (x0, y, .8), (x1, y, .8), .09, 5 if lod == 0 else 3, IRON)
    lump(b, x0, x1, -.1, 1.8, lambda x, z: high + .26, .9)
    return b.pieces(dirt=.6, rays=10)


def fence(lod, seed=3, kind="rails", x0=-8, x1=8):
    """Sixteen studs of fence. rails: split larch on posts, for cattle. pickets: round a garden.
    slant: the old kind without a nail, sticks crossed and bound with withies."""
    b = Build(lod, seed)
    way = 3 if lod == 1 else 4
    if kind == "rails":
        for x in (x0 + .3, 0) if lod < 2 else (0,):
            d = b.off(.12)
            b.rod("wood", (x, -2.5, 0), (x + d, 3.9 + b.off(.2), b.off(.1)), .26, 6 if lod == 0 else way, mix(OLD, "8E8272", b.rng.random()), r2=.22)
        for k, y in enumerate((1.0, 2.2, 3.4)):
            for a, c in ((x0 - .3, .3), (-.3, x1 + .5)):
                if lod == 2:
                    a, c = (x0, x1) if a < -1 else (0, 0)
                    if a == c:
                        continue
                z = -.3 if (k + (a < -1)) % 2 else .28
                b.beam("wood", (a, y + b.off(.14), z), (c, y + b.off(.14), z), .22, .42 * (1 if lod < 2 else 1.3), rgb(OLD) * (1 + b.off(.12)), skip="" if lod == 0 else "zZ")
    elif kind == "pickets":
        for x in (x0 + .2, 0) if lod < 2 else ():
            b.box("wood", (x - .22, -2, .1), (x + .22, 3.3, .5), rgb(OLD) * .9, "y")
        for y in (.9, 2.5):
            b.box("wood", (x0, y, .02), (x1, y + .34, .2), rgb(OLD) * .85, "xX")
        if lod == 0:
            n = 19
            for k in range(n):
                x, t = x0 + (x1 - x0) * (k + .5) / n + b.off(.05), rgb(OLD) * b.rng.uniform(.86, 1.16)
                h = 3.3 + b.off(.1)
                p = [(x - .26, .15), (x + .26, .15), (x + .26, h), (x, h + .34), (x - .26, h)]
                b.cutout("wood", p, -.1, .0, t)
        else:
            t = rgb(OLD) * (.8 if lod == 1 else .72)
            b.face("wood", [(x0, .2, -.02), (x0, 3.4, -.02), (x1, 3.4, -.02), (x1, .2, -.02)], t, (0, 0, -1))
            b.face("wood", [(x0, .2, .0), (x0, 3.4, .0), (x1, 3.4, .0), (x1, .2, .0)], t * .8, (0, 0, 1))
    else:
        for x in (-6, -2, 2, 6):
            for m in (-1, 1):
                b.rod("wood", (x + m * .45, -1.6, m * .35), (x - m * .5, 4.6 + b.off(.3), -m * .3), .17, 5 if lod == 0 else 3, rgb(OLD) * (1 + b.off(.14)), r2=.1)
        for k in range(9 if lod == 0 else 5 if lod == 1 else 3):
            x = x0 - 2.6 + k * (2.0 if lod == 0 else 3.6 if lod == 1 else 6)
            b.beam("wood", (x, .1, b.off(.16)), (x + 6.4, 3.6 + b.off(.4), b.off(.16)), .2, .4, rgb(OLD) * b.rng.uniform(.85, 1.2), skip="" if lod == 0 else "zZ")
    if lod == 0 and kind != "slant":
        y = 3.6 if kind == "rails" else 2.86
        lump(b, x0 + .1, x1 - .1, -.24, .3, lambda x, z: y, .4)
    return b.pieces(dirt=.3, rays=8)


def fountain(lod, seed=4, H=5.2):
    """The well on the square: eight slabs of stone, a pillar with two spouts, flowers on top."""
    b = Build(lod, seed)
    n = 8
    a = (np.arange(n) + .5) / n * 2 * np.pi
    tone = "9A958A"
    at = lambda r, y: [np.array([np.cos(q) * r, y, np.sin(q) * r]) for q in a]
    for r, y0, y1 in ((H + 1.4, -3, .45),):
        p, q = at(r, y0), at(r, y1)
        for i in range(n):
            j = (i + 1) % n
            b.face("slate", [p[i], q[i], q[j], p[j]], "7F7B73", p[i] + p[j] - [0, 2 * y0, 0])
        b.face("slate", q, "8E8A80", (0, 1, 0))
    low, high, lip, inn, bed = at(H, .4), at(H, 3.0), at(H + .25, 3.0), at(H - .75, 3.45), at(H - .75, 2.4)
    top = at(H + .25, 3.45)
    for i in range(n):
        j = (i + 1) % n
        out = low[i] + low[j] - [0, .8, 0]
        t = rgb(tone) * (1 + b.off(.06))
        b.face("lime", [low[i], high[i], high[j], low[j]], t, out)
        b.face("lime", [lip[i], top[i], top[j], lip[j]], t * 1.08, out)
        b.face("lime", [top[i], inn[i], inn[j], top[j]], t * 1.12, (0, 1, 0))
        b.face("lime", [inn[i], bed[i], bed[j], inn[j]], t * .7, -out)
        if lod == 0:
            m, r = (low[i] + low[j]) / 2, (low[j] - low[i]) * .34
            u = out / np.linalg.norm(out) * .04
            b.face("lime", [m - r + [0, .5, 0] + u, m - r + [0, 2.1, 0] + u, m + r + [0, 2.1, 0] + u, m + r + [0, .5, 0] + u], t * .84, out)
            b.beam("lime", low[i] - low[i] * [.02, 0, .02], high[i], .5, .5, t * 1.04, up=(low[i][0], 0, low[i][2]), skip="zZ")
    b.face("water", [p + [0, .5, 0] for p in bed], "4C6468", (0, 1, 0))
    b.lathe("lime", [(1.15, .4), (1.15, 3.6), (.8, 4.0), (.72, 8.2), (1.05, 8.6), (1.05, 9.1), (.6, 9.3)] if lod < 2 else [(1, .4), (.8, 9.1)], 8 if lod == 0 else 5, tone, soft=False)
    if lod == 0:
        b.lathe("lime", [(.55, 9.2), (.8, 9.9), (.62, 10.6), (.2, 10.9), (.34, 11.2), (0, 11.6)], 8, "8F8B80")
        for m in (-1, 1):
            b.tube("tin", [(m * .6, 6.8, 0), (m * 1.9, 7.0, 0), (m * 2.5, 6.7, 0)], .13, 5, "6A5A40")
            b.tube("water", [(m * 2.5, 6.7, 0), (m * 2.75, 5.6, 0), (m * 2.85, 2.9, 0)], .11, 4, "B4C6CA")
        for q in range(8):
            c = np.array([np.cos(q * .785) * .95, 8.95, np.sin(q * .785) * .95])
            for k in range(3):
                p = c + [b.off(.3), b.off(.25), b.off(.3)]
                b.face("petal" if k else "bloom", [p + [-.3, 0, .1], p + [0, .32, 0], p + [.3, 0, -.1]], .9 + k * .1 if k else "4F5E38", (c[0], .6, c[2]))
    with b.small():
        for i in range(n):  # snow along the rim
            j = (i + 1) % n
            lift = np.array([0, .5, 0])
            m = lambda p, q: (p + q) / 2 + lift
            b.face("snow", [top[i], m(top[i], inn[i]), m(top[j], inn[j]), top[j]], SNOW, low[i] + low[j])
            b.face("snow", [inn[i], m(top[i], inn[i]), m(top[j], inn[j]), inn[j]], SNOW, (0, 1, 0))
    return b.pieces(dirt=.5)


def trough(lod, seed=5, long=9.0):
    """A drinking trough hollowed from one trunk, with a wooden pipe that never stops."""
    b = Build(lod, seed)
    h, r = long / 2, 1.25
    m = 5 if lod == 0 else 3
    a = np.linspace(np.pi, 2 * np.pi, m + 1)
    ring = lambda x, s, y: [np.array([x, y + np.sin(q) * r * s, np.cos(q) * r * s]) for q in a]
    A, B, C, D = ring(-h, 1, 2.3), ring(h, 1, 2.3), ring(-h + .6, .8, 2.3), ring(h - .6, .8, 2.3)
    for i in range(m):
        out = A[i] + A[i + 1] - [2 * A[i][0], 4.6, 0]
        b.face("wood", [A[i], A[i + 1], B[i + 1], B[i]], rgb("75675A") * (1 + b.off(.08)), out)
        b.face("wood", [C[i], C[i + 1], D[i + 1], D[i]], rgb("4E463C"), -out)
    for P, Q, w in ((A, C, -1), (B, D, 1)):
        b.face("wood", P, "8D7C68", (w, 0, 0))
        b.face("wood", [P[0], Q[0], Q[-1], P[-1]], "8D7C68", (0, 1, 0))
    for k in (0, -1):
        e = A[k][2], C[k][2]
        b.face("wood", [(-h, 2.3, e[0]), (h, 2.3, e[0]), (h - .6, 2.3, e[1]), (-h + .6, 2.3, e[1])], "85756A", (0, 1, 0))
    b.face("water", [(-h + .6, 2.1, -r * .78), (h - .6, 2.1, -r * .78), (h - .6, 2.1, r * .78), (-h + .6, 2.1, r * .78)], "4C6468", (0, 1, 0))
    for x in (-h * .62, h * .62):
        b.box("wood", (x - .5, -1.5, -1.1), (x + .5, 1.25, 1.1), "62564A", "y")
    b.box("wood", (h - 1.9, -1.5, 1.4), (h - 1.2, 5.6, 2.1), "7A6B5A", "y")
    b.rod("wood", (h - 1.55, 4.7, 2.3), (h - 1.55, 4.3, -.2), .24, 6 if lod == 0 else 4, "857460")
    if lod == 0:
        b.tube("water", [(h - 1.55, 4.2, -.25), (h - 1.55, 3.4, -.42), (h - 1.55, 2.1, -.46)], .12, 4, "B4C6CA")
        lump(b, h - 2.0, h - 1.1, 1.3, 2.2, lambda x, z: 5.55, .5)
    lump(b, -h, h, r * .8, r * 1.02, lambda x, z: 2.28, .35)
    return b.pieces(dirt=.3, rays=10)


def lamp(lod, seed=6, tall=12.5):
    """A street lamp: iron post, one curl of a bracket, a four-sided lantern. The light in it is the server's."""
    b = Build(lod, seed)
    n = 7 if lod == 0 else 4 if lod == 1 else 3
    if lod == 0:
        b.lathe("tin", [(.55, -2), (.55, .5), (.42, .8), (.42, 2.0), (.26, 2.5), (.2, 3.0)], 8, "4A4D4C", soft=False)
    b.rod("tin", (0, 2.4 if lod == 0 else -2, 0), (0, tall, 0), .17 if lod < 2 else .22, n, "4A4D4C", r2=.13)
    if lod == 0:
        b.tube("tin", [(0, tall - 2.2, 0), (0, tall - 1.2, -.9), (0, tall - .3, -1.7), (0, tall - .1, -2.4)], .08, 5, "4A4D4C")
        b.lathe("tin", [(.2, tall), (.26, tall + .2), (0, tall + .6)], 7, "4A4D4C")
    b.rod("tin", (0, tall - .1, 0), (0, tall - .1, -2.9), .1, 5 if lod == 0 else 3, "4A4D4C")
    with b.at(0, tall - .5, -2.7):
        top, low = .72, .5
        c = lambda s, y: [np.array([x * s, y, z * s]) for x, z in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        P, Q = c(top, -.5), c(low, -2.1)
        R, T = c(top + .22, -.45), np.array([0, .25, 0])
        for i in range(4):
            j = (i + 1) % 4
            out = P[i] + P[j] + [0, 1.0, 0]
            b.face("tin", [R[i], T, R[j]], "44474A", out + [0, 1, 0])
            if lod == 0:
                b.beam("tin", P[i], Q[i], .1, .1, "3A3D3F", up=(P[i][0], 0, P[i][2]), skip="zZ")
                b.beam("tin", Q[i], Q[j], .12, .1, "3A3D3F", skip="zZ")
        b.face("tin", R, "2F3234", (0, -1, 0))
        b.face("tin", Q, "3A3D3F", (0, -1, 0))
        if lod == 0:
            for i in range(4):
                b.face("snow", [R[i] * [.96, 1, .96] + [0, .1, 0], T + [0, .32, 0], R[(i + 1) % 4] * [.96, 1, .96] + [0, .1, 0]], SNOW, R[i] + R[(i + 1) % 4] + [0, 1.6, 0])
    return b.pieces(dirt=0, rays=0)


def bench(lod, seed=7, long=6.4):
    """A bench of two half trunks: seat and back."""
    b = Build(lod, seed)
    h = long / 2
    for x in (-h + .9, h - .9):
        b.box("wood", (x - .4, -1.5, -.7), (x + .4, 1.45, .7), "6B5C4C", "y")
        if lod < 2:
            b.beam("wood", (x, 1.3, .7), (x, 3.7, 1.35), .5, .3, "6B5C4C", up=(0, 0, 1))
    for z in (-.6, 0, .6) if lod == 0 else (0,):
        w = .27 if lod == 0 else .87
        b.box("wood", (-h, 1.45, z - w), (h, 1.75, z + w), rgb("94816A") * (1 + b.off(.07)), "" if lod == 0 else "y", long=3.5 if lod == 0 else 0)
    if lod < 2:
        for y, z in ((2.5, .92), (3.25, 1.12)) if lod == 0 else ((2.9, 1.0),):
            b.box("wood", (-h, y - .3, z - .1), (h, y + .3, z + .1), rgb("94816A") * (1 + b.off(.07)))
    lump(b, -h, h, -.85, .7, lambda x, z: 1.74, .7)
    return b.pieces(dirt=.2, rays=8)


def stop(lod, seed=8):
    """The bus stop: three boarded walls, a shingled roof, a bench, the timetable and its yellow disc."""
    b = Build(lod, seed, timber="86705A")
    H, D = 7.2, 3.2
    b.box("slate", (-H - .5, -4, -D - 1.6), (H + .5, .15, D + .4), "8F8C84", "y")
    for x in (-H, H):
        for z, y in ((-D, 8.7), (D, 7.6)):
            b.box("timber", (x - .3, 0, z - .3), (x + .3, y, z + .3), .8, "yY")
        b.box("stone", (x - .4, 0, -D + .3), (x + .4, 2.2, D), "8F8B82", "y")
        for q in range(6 if lod == 0 else 1):
            n = 6 if lod == 0 else 1
            z0, z1 = -D + .3 + (2 * D - .6) * q / n, -D + .3 + (2 * D - .6) * (q + 1) / n
            t = .84 * (1 + b.off(.1))
            for m in (-1, 1):
                b.face("timber", [(x + m * .12, 2.2, z0 + .03), (x + m * .12, 6.9 if lod == 0 else 7.4, z0 + .03), (x + m * .12, 6.9 if lod == 0 else 7.4, z1 - .03), (x + m * .12, 2.2, z1 - .03)], t * (1 if m * x > 0 else .8), (m, 0, 0))
    n = 13 if lod == 0 else 1
    for k in range(n):
        x0, x1 = -H + 2 * H * k / n, -H + 2 * H * (k + 1) / n
        for m in (-1, 1):
            b.face("timber", [(x0 + .03, 0, D + m * .1), (x0 + .03, 7.6, D + m * .1), (x1 - .03, 7.6, D + m * .1), (x1 - .03, 0, D + m * .1)], .84 * (1 + b.off(.1)) * (1 if m > 0 else .82), (0, 0, m))
    b.box("timber", (-H - .9, 8.5, -D - .3), (H + .9, 9.1, -D + .3), .72)
    b.box("wood", (-H + .5, 1.75, D - 1.6), (H - .5, 2.05, D - .1), "8E7B64")
    for x in (-5, 0, 5):
        b.box("wood", (x - .2, 0, D - 1.3), (x + .2, 1.75, D - .2), "6B5C4C", "yY")
    # The roof leans back from the road.
    front, back = (-D - 2.2, 9.7), (D + 1.4, 7.7)
    rows = 5 if lod == 0 else 1
    for k in range(rows):
        z0, y0 = back[0] + (front[0] - back[0]) * k / rows, back[1] + (front[1] - back[1]) * k / rows
        z1, y1 = back[0] + (front[0] - back[0]) * (k + 1) / rows, back[1] + (front[1] - back[1]) * (k + 1) / rows
        for q in range(9 if lod == 0 else 1):
            m = 9 if lod == 0 else 1
            x0, x1 = -H - 1.3 + (2 * H + 2.6) * q / m, -H - 1.3 + (2 * H + 2.6) * (q + 1) / m
            t = rgb("77706A") * (1 + b.off(.1))
            b.face("shingle", [(x0, y0 + .5, z0), (x0, y1 + .25, z1 - .2), (x1, y1 + .25, z1 - .2), (x1, y0 + .5, z0)], t, (0, 1, 0))
            if lod == 0:
                b.face("shingle", [(x0, y0 + .5, z0), (x1, y0 + .5, z0), (x1, y0 + .22, z0), (x0, y0 + .22, z0)], t * .55, (0, 0, 1))
    b.face("timber", [(-H - 1.3, back[1], back[0]), (-H - 1.3, front[1], front[0]), (H + 1.3, front[1], front[0]), (H + 1.3, back[1], back[0])], .55, (0, -1, 0))
    for m in (-1, 1):
        x = m * (H + 1.35)
        b.beam("timber", (x, back[1] + .15, back[0]), (x, front[1] + .15, front[0]), .22, .8, .66)
    b.box("timber", (-H - 1.4, front[1] - .3, front[0] - .1), (H + 1.4, front[1] + .45, front[0] + .12), .66)
    if lod < 2:
        # The timetable and a poster on the back wall.
        for x, w, t in ((-4.4, 1.5, "D3CDBE"), (4.2, 1.9, "8AA0A8")):
            b.box("wood", (x - w / 2 - .15, 3.4, D - .24), (x + w / 2 + .15, 6.4, D - .1), "5F5142", "Z")
            b.face("goods", [(x - w / 2, 3.55, D - .26), (x - w / 2, 6.25, D - .26), (x + w / 2, 6.25, D - .26), (x + w / 2, 3.55, D - .26)], t, (0, 0, -1))
            for k in range(5 if lod == 0 else 0):
                b.face("goods", [(x - w * .4, 4.0 + k * .45, D - .28), (x - w * .4, 4.14 + k * .45, D - .28), (x + w * (.36 - .14 * (k % 3)), 4.14 + k * .45, D - .28), (x + w * (.36 - .14 * (k % 3)), 4.0 + k * .45, D - .28)], "4C5358", (0, 0, -1))
    # The post with the disc, at the kerb.
    b.rod("tin", (H + 3, -3, -D - 1.6), (H + 3, 9.6, -D - 1.6), .13, 6 if lod == 0 else 3, "8E9499")
    n = 12 if lod == 0 else 6
    a = np.arange(n) / n * 2 * np.pi
    for m in (-1, 1):
        for r, t, d in ((1.05, "5A5D58", .06), (.95, "C2A03E", .08)):
            b.face("goods", [(H + 3 + m * d, 9.6 + np.sin(q) * r, -D - 1.6 + np.cos(q) * r) for q in a], t, (m, 0, 0))
    lump(b, -H - 1.3, H + 1.3, front[0], back[0], lambda x, z: np.interp(z, [front[0], back[0]], [front[1] + .3, back[1] + .4]), 1.3)
    return b.pieces(dirt=.4, rays=12)


def board(lod, seed=9, kind="notices"):
    """notices: the parish board under its little roof. ways: a post with the yellow arrows of the paths."""
    b = Build(lod, seed, timber="7D6853")
    if kind == "ways":
        b.box("timber", (-.24, -2, -.24), (.24, 9.4, .24), .9, "y")
        b.lathe("tin", [(.36, 9.4), (0, 9.8)], 4, IRON, soft=False, turn=45)
        for y, turn, long, m in ((8.5, 12, 4.2, 1), (7.5, -28, 3.8, -1), (6.5, 40, 3.6, 1), (5.4, -8, 3.4, -1)):
            with b.at(0, y, -.3 if m > 0 else -.32, turn):
                p = [(-.5, -.38), (long - .6, -.38), (long, 0), (long - .6, .38), (-.5, .38)]
                p = [(m * x, h) for x, h in p]
                p = p if m > 0 else p[::-1]
                if lod < 2:
                    b.cutout("goods", p, -.05, .05, "BFA044")
                else:
                    b.face("goods", [(x, h, 0) for x, h in p], "BFA044", (0, 0, -1))
                if lod == 0:
                    q = [(m * (long - .75), -.36), (m * (long - .55), -.36), (m * (long - .02), 0), (m * (long - .55), .36), (m * (long - .75), .36), (m * (long - .3), 0)]
                    for (x0, x1) in ((.1, long * .55),):
                        for h in (.1, -.2):
                            u, v = sorted((m * x0, m * (x1 if h > 0 else x1 * .7)))
                            b.face("goods", [(u, h, -.07), (u, h + .12, -.07), (v, h + .12, -.07), (v, h, -.07)], "33342F", (0, 0, -1))
        return b.pieces(dirt=.2, rays=0)
    for x in (-3, 3):
        b.box("timber", (x - .26, -2, -.26), (x + .26, 7.2, .26), .85, "y")
    b.box("timber", (-2.8, 2.9, -.1), (2.8, 6.4, .15), .95)
    if lod < 2:
        for x0, x1, y0, y1, t in ((-2.5, -1.2, 4.3, 6.1, "D5CFC0"), (-1.0, .3, 3.9, 5.7, "C7B98E"), (.55, 2.4, 4.9, 6.1, "D5CFC0"), (.6, 1.4, 3.2, 4.6, "9FB0A8"), (1.6, 2.5, 3.3, 4.7, "D0A79A"), (-2.4, -1.3, 3.1, 4.1, "D9D4C8")):
            d = b.off(.05)
            b.face("goods", [(x0, y0, -.14), (x0 + d, y1, -.14), (x1 + d, y1, -.14), (x1, y0, -.14)], t, (0, 0, -1))
            for k in range(3 if lod == 0 else 0):
                y = y1 - .35 - k * .3
                b.face("goods", [(x0 + .18, y, -.16), (x0 + .18, y + .1, -.16), (x1 - .2 - .15 * k, y + .1, -.16), (x1 - .2 - .15 * k, y, -.16)], "5A5E5C", (0, 0, -1))
    for m in (-1, 1):
        q = [(-3.9, 7.0, m * 1.5), (-3.9, 8.1, 0), (3.9, 8.1, 0), (3.9, 7.0, m * 1.5)]
        b.face("shingle", q, np.array([rgb("6E665E"), rgb("827A70"), rgb("827A70"), rgb("6E665E")]), (0, 1, m * .6))
        b.face("timber", [np.array(p) - [0, .2, 0] for p in q], .5, (0, -1, -m * .6))
        b.face("timber", [q[0], q[3], np.array(q[3]) - [0, .22, 0], np.array(q[0]) - [0, .22, 0]], .6, (0, 0, m))
    for x in (-3.9, 3.9):
        b.face("timber", [(x, 6.8, -1.5), (x, 8.1, 0), (x, 6.8, 1.5)], .7, (x, 0, 0))
    lump(b, -3.9, 3.9, -1.4, 1.4, lambda x, z: 8.15 - abs(z) * .72, .8)
    return b.pieces(dirt=.3, rays=8)


def garden(lod, seed=10, W=8.0, D=5.5):
    """A kitchen garden behind pickets: beds of cabbages, lettuce and leeks, beans on poles, a path of boards."""
    b = Build(lod, seed)
    # Bare earth, a little proud of the grass.
    for x0, x1 in ((-W + .6, -.8), (.8, W - .6)):
        for z0, z1 in ((-D + .7, -.5), (.5, D - .7)):
            b.box("earth", (x0, -1, z0), (x1, .38, z1), rgb("5C4C3B") * (1 + b.off(.08)), "y")
    b.face("earth", [(-W, .08, -D), (-W, .08, D), (W, .08, D), (W, .08, -D)], "75654F", (0, 1, 0))
    if lod == 2:
        for x0, x1 in ((-W + .6, -.8), (.8, W - .6)):
            b.box("green", (x0 + .3, .3, -D + 1), (x1 - .3, .9, D - 1), "56683E", "y")
        b.face("snow", [(-W, .7, -D), (-W, .7, D), (W, .7, D), (W, .7, -D)], SNOW, (0, 1, 0))
        return b.pieces(dirt=0, rays=0)
    # Pickets all round, with a gap for the gate at the front.
    runs = [((-W, -D), (-1.3, -D)), ((1.3, -D), (W, -D)), ((W, -D), (W, D)), ((W, D), (-W, D)), ((-W, D), (-W, -D))]
    for (xa, za), (xb, zb) in runs:
        long = np.hypot(xb - xa, zb - za)
        with b.at(xa, 0, za, turn=-np.degrees(np.arctan2(zb - za, xb - xa))):
            for y in (.7, 2.1):
                b.box("wood", (0, y, -.02), (long, y + .28, .14), rgb(OLD) * .85, "xX")
            for x in np.linspace(.15, long - .15, max(int(long / 5), 1) + 1):
                b.box("wood", (x - .18, -1.5, .1), (x + .18, 2.9, .4), rgb(OLD) * .85, "y")
            if lod:
                b.face("wood", [(0, .15, -.05), (0, 2.8, -.05), (long, 2.8, -.05), (long, .15, -.05)], rgb(OLD) * .78, (0, 0, -1))
                b.face("wood", [(0, .15, .0), (0, 2.8, .0), (long, 2.8, .0), (long, .15, .0)], rgb(OLD) * .62, (0, 0, 1))
                continue
            n = int(long / .82)
            for k in range(n):
                x, h = long * (k + .5) / n, 2.75 + b.off(.12)
                t = rgb(OLD) * b.rng.uniform(.86, 1.16)
                p = [(x - .22, .12, -.1), (x - .22, h, -.1), (x, h + .28, -.1), (x + .22, h, -.1), (x + .22, .12, -.1)]
                b.face("wood", p, t, (0, 0, -1)), b.face("wood", np.array(p) + [0, 0, .08], t * .75, (0, 0, 1))
    if lod == 0:
        for x in np.arange(-D + .6, D - .3, 1.0):
            b.box("wood", (-.6, .06, x), (.6, .16, x + .85), rgb("85755F") * (1 + b.off(.1)), "y")
    rows = [(-W + 1.3, "cabbage"), (-W + 2.9, "cabbage"), (-W + 4.4, "leek"), (-W + 5.8, "lettuce"), (1.6, "lettuce"), (2.8, "lettuce"), (4.2, "bean"), (6.2, "cabbage")]
    for x, kind in rows:
        for z0, z1 in ((-D + 1.1, -.8), (.9, D - 1.1)):
            if kind == "bean":
                for z in np.arange(z0, z1 + .1, 1.5):
                    for m in (-1, 1):
                        b.beam("wood", (x + m * .7, 0, z), (x - m * .12, 5.6, z), .12, .12, "85755F", skip="zZ")
                    for k in range(9 if lod == 0 else 3):
                        y = .4 + 4.6 * (k + .5) / (9 if lod == 0 else 3)
                        s = (.55 if lod == 0 else 1.1)
                        p = np.array([x + b.off(.5) * (1 - y / 6), y, z + b.off(.2)])
                        leaf(b, p, s, mix("4C6034", "7C8B4E", b.rng.random()))
                continue
            step = dict(cabbage=1.3, leek=.55, lettuce=.95)[kind] * (1 if lod == 0 else 2)
            for z in np.arange(z0, z1, step):
                p = np.array([x + b.off(.1), .38, z + b.off(.1)])
                if kind == "leek":
                    for m in (-1, 1):
                        b.face("green", [p + [-.08, 0, 0], p + [m * .35, 1.1, .1], p + [.08, 0, 0]], "5F7752", (0, .3, -1))
                        b.face("green", [p + [-.08, 0, 0], p + [m * .35, 1.1, .1], p + [.08, 0, 0]], "56704C", (0, .3, 1))
                    continue
                r, t = (.55, ("6F8662", "5B7356")) if kind == "cabbage" else (.38, ("8A9A54", "6E8246"))
                n = 6 if lod == 0 else 4
                for i in range(n):
                    u, v = i / n * 2 * np.pi, (i + 1) / n * 2 * np.pi
                    a, c = p + [np.cos(u) * r, .1, np.sin(u) * r], p + [np.cos(v) * r, .1, np.sin(v) * r]
                    m = p + [np.cos((u + v) / 2) * r * .5, r * .95, np.sin((u + v) / 2) * r * .5]
                    b.face("green", [a, m, c], np.array([rgb(t[1]), rgb(t[0]) * 1.1, rgb(t[1])]), m - p + [0, .2, 0])
                b.face("green", [p + [np.cos(i * 2.1) * r * .5, r * .9, np.sin(i * 2.1) * r * .5] for i in range(3)], rgb(t[0]) * 1.1, (0, 1, 0))
    if lod == 0:  # a watering can by the gate
        with b.at(2.0, .1, -D + .5):
            b.rod("tin", (0, 0, 0), (0, .9, 0), .38, 8, "8B9296")
            b.rod("tin", (.3, .2, 0), (1.0, .95, 0), .07, 4, "8B9296")
            b.tube("tin", [(-.3, .2, 0), (-.7, .8, 0), (0, 1.3, 0)], .05, 4, "8B9296")
    # Winter: one white cover with the rows showing through as waves.
    n, m = (13, 9) if lod == 0 else (5, 4)
    xs, zs = np.linspace(-W + .1, W - .1, n), np.linspace(-D + .1, D - .1, m)
    v = np.array([(x, .75 + .35 * np.sin(x * 2.1) * (1 if abs(x) > 1 else 0) + .2 * np.sin(z * 1.3 + x), z) for x in xs for z in zs])
    f = np.array([t for i in range(n - 1) for j in range(m - 1) for t in ((i * m + j, i * m + j + 1, (i + 1) * m + j + 1), (i * m + j, (i + 1) * m + j + 1, (i + 1) * m + j))])
    b.add("snow", v, f, SNOW)
    return b.pieces(dirt=0, rays=8)


def leaf(b, p, s, t):
    """One leaf seen from both sides."""
    a = b.rng.uniform(0, 2 * np.pi)
    u, w = np.array([np.cos(a), .25, np.sin(a)]) * s, np.array([-np.sin(a), -.35, np.cos(a)]) * s * .8
    q = [p - u * .6, p + w * .5, p + u * .6, p - w * .5]
    for m in (-1, 1):
        b.face("green", q, t if m > 0 else t * .75, np.array([0, m, 0]) + np.array([np.cos(a), 0, np.sin(a)]) * .1)


def woodpile(lod, seed=11, kind="stack"):
    """stack: split logs under a cover of boards. trunks: larch waiting for the saw. block: where it is split."""
    b = Build(lod, seed)
    if kind == "trunks":
        r = .95
        long = 9
        for row, n in enumerate((4, 3, 2)):
            for k in range(n):
                x, y = (k - (n - 1) / 2) * r * 2.02, r * .95 + row * r * 1.72
                s, d = r * b.rng.uniform(.88, 1.05), b.off(.5)
                sides = 9 if lod == 0 else 6 if lod == 1 else 4
                t = rgb("6F5D4D") * (1 + b.off(.12))
                b.rod("wood", (x, y, -long + d), (x, y, long + d), s, sides, t, caps=False)
                for z, w in ((-long + d, -1), (long + d, 1)):
                    a = np.arange(sides) / sides * 2 * np.pi
                    b.face("wood", [(x + np.cos(q) * s, y + np.sin(q) * s, z) for q in a], "94795B", (0, 0, w))
                    if lod == 0:
                        b.face("wood", [(x + np.cos(q) * s * .62, y + np.sin(q) * s * .62, z + w * .02) for q in a], "B0926D", (0, 0, w))
        for z in (-5.5, 5.5):
            for m in (-1, 1):
                b.rod("wood", (m * 4.3, -1.6, z), (m * 4.0, 3.6, z), .22, 5 if lod == 0 else 3, "7A6B5A")
        lump(b, -2.9, 2.9, -long, long, lambda x, z: 5.1 - x * x * .28, .9)
        return b.pieces(dirt=.4, rays=12)
    if kind == "block":
        n = 9 if lod == 0 else 5
        b.lathe("wood", [(1.15, -1), (1.05, 1.9)], n, "75624F", soft=True)
        b.face("wood", [(np.cos(q) * 1.05, 1.9, np.sin(q) * 1.05) for q in np.arange(n) / n * 2 * np.pi], "A98C69", (0, 1, 0))
        if lod == 0:
            b.beam("wood", (.1, 2.0, 0), (1.9, 3.7, .5), .16, .24, "A08A6C")
            b.beam("tin", (-.35, 1.75, -.1), (.35, 2.5, .1), .22, .8, "8E9499", up=(1, -.6, 0))
        for k in range(26 if lod == 0 else 9 if lod == 1 else 0):
            a, r = b.rng.uniform(0, 6.28), 1.6 + abs(b.rng.normal(0, 1.5))
            x, z = np.cos(a) * r + 1.4, np.sin(a) * r * .8 + .4
            y = max(.25, 1.6 - np.hypot(x - 3, z) * .5) * b.rng.random() + .15
            with b.at(x, y, z, b.rng.uniform(0, 360), b.off(25)):
                b.add("wood", [(-.35, -.2, -.8), (.35, -.2, -.8), (0, .35, -.8), (-.35, -.2, .8), (.35, -.2, .8), (0, .35, .8)],
                      [(0, 2, 1), (3, 4, 5), (0, 3, 5), (0, 5, 2), (1, 2, 5), (1, 5, 4)], mix("A78B69", "7C654C", b.rng.random()))
        lump(b, 1.5, 5, -1.5, 1.6, lambda x, z: 1.1 - .3 * abs(x - 3), .7)
        return b.pieces(dirt=0, rays=10)
    for x in (-5.4, 5.4):
        b.box("wood", (x - .2, -1.5, -1.0), (x + .2, 5.4, -.6), "6E5F50", "y"), b.box("wood", (x - .2, -1.5, .6), (x + .2, 5.0, 1.0), "6E5F50", "y")
    if lod == 2:
        b.box("wood", (-5.4, -1, -1.6), (5.4, 4.8, 1.0), "7E6A54", "y")
    with b.at(z=1.0):
        hs.firewood(b, -5.2, 5.2, .15, 4.7, deep=2.4)
    b.face("wood", [(-5.2, 0, 1.02), (-5.2, 4.7, 1.02), (5.2, 4.7, 1.02), (5.2, 0, 1.02)], "7C654C", (0, 0, 1))
    n = 5 if lod == 0 else 1
    for k in range(n):
        z0, z1 = -2.3 + 4.1 * k / n, -2.3 + 4.1 * (k + 1) / n
        y = 5.6 - .14 * z0
        b.box("wood", (-6, y - .3, z0 + .02), (6, y - .1 + (k % 2) * .08, z1 + .1), rgb(OLD) * (1 + b.off(.12)))
    lump(b, -6, 6, -2.2, 1.8, lambda x, z: 5.55 - .14 * z, 1.0)
    return b.pieces(dirt=.4, rays=10)


def wheel(b, x, y, z, r, w, spokes=10, tone="6B5C4B", rim=IRON):
    """A cart wheel standing in the plane across x."""
    n = 14 if b.lod == 0 else 8 if b.lod == 1 else 6
    a = np.arange(n) / n * 2 * np.pi
    at = lambda s, d: [np.array([x + d, y + np.sin(q) * s, z + np.cos(q) * s]) for q in a]
    if b.lod:
        for m in (-1, 1):
            b.face("wood", at(r, m * w), rgb(tone) * .8, (m, 0, 0))
        return
    O, I = [at(r, m * w) for m in (-1, 1)], [at(r * .86, m * w) for m in (-1, 1)]
    for i in range(n):
        j = (i + 1) % n
        up = O[0][i] - [x - w, y, z]
        b.face("tin", [O[0][i], O[1][i], O[1][j], O[0][j]], rim, up)
        b.face("wood", [I[0][i], I[1][i], I[1][j], I[0][j]], rgb(tone) * .7, -up)
        for m in (0, 1):
            b.face("wood", [O[m][i], I[m][i], I[m][j], O[m][j]], tone, (m * 2 - 1, 0, 0))
    b.rod("wood", (x - w * 2, y, z), (x + w * 2, y, z), r * .16, 7, rgb(tone) * .9)
    for k in range(spokes):
        q = k / spokes * 2 * np.pi
        b.beam("wood", (x, y, z), (x, y + np.sin(q) * r * .88, z + np.cos(q) * r * .88), w * 1.1, .16, tone, up=(1, 0, 0), skip="zZ")


def cart(lod, seed=12, load="hay"):
    """A ladder wagon, with hay or with churns on it. Its shaft lies toward -Z."""
    b = Build(lod, seed)
    for x in (-2.5, 2.5):
        wheel(b, x, 1.55, -3.6, 1.55, .13), wheel(b, x, 1.85, 3.4, 1.85, .13, 12)
    b.beam("wood", (0, 2.0, -11), (0, 2.5, 5), .4, .45, "75644F")
    for z, y in ((-3.6, 1.55), (3.4, 1.85)):
        b.box("wood", (-2.4, y - .2, z - .25), (2.4, y + .25, z + .25), "6B5C4B")
    b.box("wood", (-1.7, 2.7, -5.6), (1.7, 3.0, 5.6), "7D6E5C")
    for m in (-1, 1):
        for q, y in ((1.75, 3.0), (2.5, 5.1)):
            b.beam("wood", (m * q, y, -6), (m * q, y, 6), .2, .24, "85745F")
        n = 9 if lod == 0 else 4 if lod == 1 else 0
        for k in range(n):
            z = -5.4 + 10.8 * k / max(n - 1, 1)
            b.beam("wood", (m * 1.75, 3.0, z), (m * 2.5, 5.1, z), .14, .14, "85745F", up=(0, 0, 1), skip="zZ")
    if load == "hay":
        heap(b, 0, 3.0, 0, 2.7, 4.2, 6.3)
    else:
        for x, z in ((-.8, -4), (.8, -3.6), (-.7, -1.6), (.8, -1.2), (-.8, 1)):
            churn(b, x, 3.0, z)
    lump(b, -2.2, 2.2, -5.4, 5.4, lambda x, z: (6.9 if load == "hay" else 3.0) - x * x * .22 - z * z * .045 * (load == "hay"), 1.0)
    return b.pieces(dirt=0, rays=10)


def heap(b, x, y, z, w, h, d, tone="A08D55"):
    """Hay: a soft heap with stalks sticking out of it."""
    n, m = (11, 6) if b.lod == 0 else (7, 3) if b.lod == 1 else (5, 2)
    a, r = np.arange(n) / n * 2 * np.pi, np.linspace(0, 1, m + 1)
    v = [np.array([x, y + h, z])]
    for k in range(1, m + 1):
        s = np.sin(r[k] * np.pi / 2) ** .8
        for q in a:
            j = 1 + (b.off(.09) if b.lod == 0 else 0)
            v.append(np.array([x + np.cos(q) * w * s * j, y + h * (np.cos(r[k] * np.pi / 2) ** .8) * j - (.3 if k == m else 0), z + np.sin(q) * d * s * j]))
    f = [(0, 1 + (i + 1) % n, 1 + i) for i in range(n)]
    for k in range(m - 1):
        for i in range(n):
            j = (i + 1) % n
            p = 1 + k * n
            f += [(p + i, p + j, p + n + j), (p + i, p + n + j, p + n + i)]
    v = np.array(v)
    t = rgb(tone) * (1 + .16 * hs.grain(v, 1.1, 4) + .1 * hs.grain(v, .5, 8))[:, None] if b.lod == 0 else np.repeat(rgb(tone)[None], len(v), 0)
    b.add("straw", v, np.array(f), t)
    for _ in range(150 if b.lod == 0 else 0):
        k = b.rng.integers(1, len(v))
        p = v[k] + (v[b.rng.integers(1, len(v))] - v[k]) * b.rng.uniform(0, .12)
        o = p - [x, y + h * .3, z]
        o = o / np.linalg.norm(o)
        u = np.cross(o, [b.off(1), b.off(1), b.off(1)])
        u = u / max(np.linalg.norm(u), .1)
        s = b.rng.uniform(.4, .9)
        e = p + u * s + o * s * .35 - [0, .15, 0]
        b.face("straw", [p - np.cross(u, o) * .05, e, p + np.cross(u, o) * .05], mix(tone, ("C2B074", "7F7242")[b.rng.integers(2)], .6), o)


def churn(b, x, y, z, s=1.0, tone="969CA0"):
    with b.at(x, y, z):
        b.lathe("tin", [(.52 * s, 0), (.52 * s, 1.35 * s), (.33 * s, 1.75 * s), (.36 * s, 2.0 * s), (.42 * s, 2.05 * s), (.4 * s, 2.25 * s), (0, 2.3 * s)] if b.lod == 0 else [(.52 * s, 0), (.35 * s, 2.2 * s), (0, 2.25 * s)], 9 if b.lod == 0 else 5, tone)


def churns(lod, seed=13):
    """The milk stand by the farm road: a table at the height of a truck bed, and this morning's churns."""
    b = Build(lod, seed)
    for x in (-2.7, 2.7):
        for z in (-1, 1):
            b.box("wood", (x - .22, -2, z - .22), (x + .22, 2.9, z + .22), "6E5F50", "yY")
    for k in range(5 if lod == 0 else 1):
        n = 5 if lod == 0 else 1
        b.box("wood", (-3.2, 2.9, -1.4 + 2.8 * k / n + .02), (3.2, 3.15, -1.4 + 2.8 * (k + 1) / n - .02), rgb("8A7862") * (1 + b.off(.1)))
    for x, z, s in ((-2.1, .1, 1.05), (-.9, -.35, 1.0), (.35, .3, 1.05), (2.2, -.2, .8)):
        churn(b, x, 3.15, z, s)
    lump(b, -3.2, 3.2, -1.4, 1.4, lambda x, z: 3.1, .5)
    return b.pieces(dirt=0, rays=8)


def sled(lod, seed=14, kind="horn"):
    """horn: the long-horned sledge that brings hay and wood down in winter. play: two small ones and a shovel."""
    b = Build(lod, seed)

    def runner(x, long, high, r, tone):
        path = [(x, high * 2.2, -long * .5 - 1.6), (x, high * 1.2, -long * .5 - 1.1), (x, .35, -long * .5 - .1), (x, .18, -long * .3), (x, .18, long * .5)]
        path = path if lod < 2 else [path[1], path[3], path[4]]
        for p, q in zip(path[:-1], path[1:]):
            b.beam("wood", p, q, r, r * 1.5, tone)
    if kind == "horn":
        for x in (-1.7, 1.7):
            runner(x, 9, 2.1, .32, "8B7256")
            for z in (-3, 0, 3):
                b.box("wood", (x - .16, .3, z - .2), (x + .16, 1.9, z + .2), "75644F")
            b.beam("wood", (x, 1.95, -4.6), (x, 1.95, 4.4), .3, .3, "8B7256")
        for z in np.linspace(-4, 4, 8 if lod == 0 else 3):
            b.box("wood", (-2.0, 2.05, z - .28), (2.0, 2.3, z + .28), rgb("94805F") * (1 + b.off(.1)))
        for x, y, z in ((-1.1, 2.85, 0), (0, 2.85, .3), (1.1, 2.85, -.2), (-.55, 3.8, .1), (.55, 3.8, -.1)):
            b.rod("wood", (x, y, z - 3.4), (x, y, z + 3.4), .54, 8 if lod == 0 else 4, rgb("73604E") * (1 + b.off(.1)), caps=False)
            for m in (-1, 1):
                n = 8 if lod == 0 else 4
                b.face("wood", [(x + np.cos(q) * .54, y + np.sin(q) * .54, z + m * 3.4) for q in np.arange(n) / n * 2 * np.pi], "A98C69", (0, 0, m))
        if lod == 0:
            for z in (-1.8, 1.8):
                b.tube("tin", [(-1.75, 2.3, z), (-1.7, 3.2, z), (-.6, 4.4, z), (.6, 4.4, z), (1.7, 3.2, z), (1.75, 2.3, z)], .06, 4, "4A4D4C")
        lump(b, -1.6, 1.6, -3.3, 3.3, lambda x, z: 4.3 - x * x * .5, .8)
    else:
        for x, z, turn, t in ((-1.6, 0, 14, "8A3B36"), (1.8, .7, -22, "94805F")):
            with b.at(x, 0, z, turn):
                for m in (-.55, .55):
                    runner(m, 2.6, .8, .13, t)
                for k in (-.36, 0, .36) if lod == 0 else (0,):
                    e = .14 if lod == 0 else .5
                    b.box("wood", (k - e, .95, -1.6), (k + e, 1.08, 1.4), rgb("A98F6C") * (1 + b.off(.08)))
                for q in (-.9, .9) if lod < 2 else ():
                    b.box("wood", (-.6, .2, q - .08), (.6, .95, q + .08), t)
        b.beam("wood", (4.0, 1.3, .4), (4.3, 5.4, 1.2), .15, .15, "94805F")
        b.beam("tin", (3.9, .1, .1), (4.0, 1.5, .45), 1.3, .12, "8E9499", up=(0, 0, 1))
    return b.pieces(dirt=0, rays=10)


def skis(lod, seed=15):
    """A rack outside the inn: skis stood in pairs, poles over their tips."""
    b = Build(lod, seed)
    for x in (-4.2, 4.2):
        b.box("wood", (x - .2, -1.5, -.2), (x + .2, 4.4, .2), "6E5F50", "y")
        b.box("wood", (x - .2, 0, -1.2), (x + .2, .35, 1.2), "6E5F50")
    for y, z in ((3.9, 0), (.7, -.4)):
        b.box("wood", (-4.4, y, z - .15), (4.4, y + .35, z + .15), "85745F")
    n = 7
    for k in range(n if lod < 2 else 3):
        x = -3.6 + 7.2 * k / (n - 1 if lod < 2 else 2)
        t = ("8A3B36", "3E5468", "C9C2B2", "4F6350", "B08A48", "5C5148", "7C8B94")[k % 7]
        tall = 6.2 + b.off(.4)
        lean = b.off(3)
        for m in (0, .42):
            with b.at(x + m, .02, -.75, lean=-10, roll=lean):
                b.box("goods", (-.17, 0, -.05), (.17, tall - .5, .05), t)
                b.beam("goods", (0, tall - .5, 0), (0, tall, -.22), .3, .08, t, up=(0, 0, 1))
                if lod == 0:
                    b.box("goods", (-.15, tall * .4, -.16), (.15, tall * .4 + .7, -.04), "3A3D40", "Z")
        if lod == 0 and k % 2 == 0:
            for m in (-.3, .75):
                b.beam("tin", (x + m, 0, -1.0), (x + m + .1, 4.6, .1), .07, .07, "9DA3A8", skip="zZ")
                b.box("goods", (x + m, 4.4, 0), (x + m + .2, 5.0, .2), "2F3234")
    lump(b, -4.4, 4.4, -.2, .2, lambda x, z: 4.2, .35)
    return b.pieces(dirt=0, rays=6)


def laundry(lod, seed=16, long=13.0):
    """Washing on a line between two posts, blown a little out of true."""
    b = Build(lod, seed)
    h = long / 2
    for m in (-1, 1):
        b.box("wood", (m * h - .2, -2, -.2), (m * h + .2, 7.6, .2), "75665A", "y")
        b.box("wood", (m * h - .14, 7.1, -1.2), (m * h + .14, 7.4, 1.2), "75665A")
        if lod < 2:
            b.beam("wood", (m * h, 3.5, 0), (m * (h + 2.2), -.5, 0), .22, .22, "75665A")
    line = lambda x: 7.4 - .7 * (1 - (x / h) ** 2)
    for z in (-1, 1) if lod < 2 else ():
        b.tube("tin", [(x, line(x), z) for x in np.linspace(-h, h, 7 if lod == 0 else 3)], .035, 3, "8E9499")
    things = [(-1, -5.4, 3.0, 4.4, "D8D5CB"), (-1, -2.0, 3.0, 4.2, "C7CCD0"), (-1, 1.5, 1.7, 2.4, "7E8FA0"), (-1, 3.5, 1.9, 2.6, "A8756A"),
              (1, -4.6, 1.4, 1.8, "C9B98E"), (1, -2.9, 1.4, 1.8, "8B9A7E"), (1, -.9, 3.3, 4.6, "DAD6CC"), (1, 2.8, 1.2, 3.0, "4F5F70")]
    for z, x0, w, tall, t in things:
        n, m = (6, 4) if lod == 0 else (2, 2) if lod == 1 else (1, 1)
        phase = b.rng.uniform(0, 6)
        v = []
        for i in range(n + 1):
            for j in range(m + 1):
                x, s = x0 + w * i / n, j / m
                v.append((x + .06 * np.sin(s * 3 + phase), line(x) - tall * s * (1 - .02 * np.sin(i * 2)), z + s * (.34 * np.sin(i / n * 7 + phase) + .5)))
        f = np.array([q for i in range(n) for j in range(m) for q in ((i * (m + 1) + j, i * (m + 1) + j + 1, (i + 1) * (m + 1) + j + 1), (i * (m + 1) + j, (i + 1) * (m + 1) + j + 1, (i + 1) * (m + 1) + j))])
        b.add("cloth", v, f, t), b.add("cloth", v, f[:, ::-1], rgb(t) * .86)
        if lod == 0:
            for x in (x0 + .1, x0 + w - .1):
                b.box("wood", (x - .05, line(x) - .22, z - .08), (x + .05, line(x) + .16, z + .08), "A98F6C")
    if lod == 0:
        with b.at(-.6, 0, -.2):  # the basket
            b.lathe("wood", [(.8, .05), (1.1, 1.1), (1.0, 1.1), (.72, .2)], 10, "94805F", soft=False)
            b.lathe("cloth", [(1.0, .8), (.6, 1.25), (0, 1.35)], 7, "CBC8BE")
    return b.pieces(dirt=0, rays=6)


def apple(lod, seed=17, tall=13.0, bloom=.35):
    """An old apple tree in an orchard: short leaning trunk, a broad low crown, the first blossom."""
    b = Build(lod, seed)
    fork = np.array([b.off(.6), tall * .3, b.off(.6)])
    n = 7 if lod == 0 else 4 if lod == 1 else 3
    b.rod("wood", (0, -2, 0), fork, .75, n, "655A4E", r2=.5, caps=False)
    clumps = [(fork + [0, tall * .42, 0], tall * .25), (fork + [0, tall * .22, 0], tall * .26)]
    for k in range(8):
        a = k * .785 + b.off(.25)
        out = np.array([np.cos(a), 0, np.sin(a)])
        e = fork + out * tall * b.rng.uniform(.22, .34) + [0, tall * b.rng.uniform(.14, .38), 0]
        if lod < 2 and k % 2 == 0:
            m = (fork + e) / 2 + [0, tall * .02, 0]
            b.rod("wood", fork, m, .36, max(n - 2, 3), "655A4E", r2=.25, caps=False), b.rod("wood", m, e, .25, max(n - 2, 3), "655A4E", r2=.1, caps=False)
        clumps.append((e, tall * b.rng.uniform(.15, .21)))
    if lod == 2:
        clumps = [(fork + [0, tall * .3, 0], tall * .42)]
    for c, r in clumps:
        m = 5 if lod == 0 else 6
        rings = [(.0, -.55), (.8, -.35), (1, .05), (.66, .5), (0, .72)]
        a = np.arange(m) / m * 2 * np.pi + b.rng.uniform(0, 1)
        s = .86 if lod == 0 else 1.05
        v = np.array([(c[0] + np.cos(q) * w * r * s, c[1] + y * r * s, c[2] + np.sin(q) * w * r * s) for w, y in rings for q in a])
        f = [t for i in range(len(rings) - 1) for j in range(m) for t in ((i * m + j, (i + 1) * m + j, (i + 1) * m + (j + 1) % m), (i * m + j, (i + 1) * m + (j + 1) % m, i * m + (j + 1) % m))]
        y = (v[:, 1] - c[1]) / r
        base = mix("5C6C40", "B9B6A6", bloom * .6) if lod else rgb("4C5C34")
        round_ = v - c + [0, .01, 0]
        b.add("green", v, np.array(f), base * np.clip(.84 + y * .3 + .14 * hs.grain(v, 1.7, seed), .45, 1.25)[:, None], round_ / np.linalg.norm(round_, axis=1)[:, None])
        for _ in range(int((62, 13, 0)[lod] * (r / (tall * .18)) ** 2)):
            d = b.rng.normal(size=3)
            d /= np.linalg.norm(d)
            if d[1] < -.7:
                continue
            p = c + d * r * [1.0, .72, 1.0] * b.rng.uniform(.8, 1.16)
            white = b.rng.random() < bloom * (.6 + d[1] * .6)
            t = rgb(mix("CFC8BE", "D3B8B4", b.rng.random()) if white else mix("5A6D3C", "87965A", b.rng.random())) * (.84 + .16 * d[1])
            u = np.cross(d, b.rng.normal(size=3))
            u /= np.linalg.norm(u)
            w = np.cross(d, u)
            s = (b.rng.uniform(.22, .36) if white else b.rng.uniform(.4, .68)) * (1 if lod == 0 else 2)
            tilt = d * b.off(.45)
            b.face("green", [p - u * s, p + w * s * .55 + tilt * s, p + u * s, p - w * s * .55 - tilt * s], t, d)
    return b.pieces(dirt=0, rays=10, reach=5)


def hay(lod, seed=18, kind="man"):
    """man: three stacks round their poles. rack: a drying rack, half hung."""
    b = Build(lod, seed)
    if kind == "man":
        for x, z, s in ((-4, .6, 1), (.2, -1.6, .88), (4.3, 1.0, 1.06)):
            heap(b, x, .2, z, 1.9 * s, 5.2 * s, 1.8 * s, "9A8A55")
            b.rod("wood", (x, -1, z), (x + b.off(.2), 6.8 * s, z), .13, 4, "7D6E5C")
        return b.pieces(dirt=0, rays=8)
    for x in (-7, 0, 7):
        for m in (-1, 1):
            b.beam("wood", (x, -1, m * 1.8), (x, 6.2, -m * .1), .25, .3, "75665A", up=(1, 0, 0))
    for y in (1.6, 3.1, 4.6, 5.9):
        for m in (-1, 1) if y < 5.9 else (0,):
            b.beam("wood", (-8, y, m * (6.2 - y) * .28), (8, y, m * (6.2 - y) * .28), .2, .24, "85745F")
    if lod < 2:
        heap(b, -3.7, .9, 0, 3.4, 5.0, 1.6, "9A8A55")
    return b.pieces(dirt=0, rays=8)


def bees(lod, seed=19):
    """A bee house: twelve painted hive fronts under a long roof."""
    b = Build(lod, seed, timber="7D6853")
    H = 8
    for x in (-H, 0, H):
        b.box("stone", (x - .5, -4, -1.6), (x + .5, .6, 2.6), "8F8B82", "y")
    b.box("timber", (-H - .2, .5, -1.8), (H + .2, 1.0, 2.8), .7)
    for x, w in ((-H, -1), (H, 1)):
        b.face("timber", [(x, 1, -1.7), (x, 6.2, -1.7), (x, 7.0, .4), (x, 6.0, 2.7), (x, 1, 2.7)], .82, (w, 0, 0))
    b.face("timber", [(-H, 1, 2.7), (-H, 6, 2.7), (H, 6, 2.7), (H, 1, 2.7)], .8, (0, 0, 1))
    b.face("timber", [(-H, 1, -1.5), (-H, 6.2, -1.5), (H, 6.2, -1.5), (H, 1, -1.5)], .45, (0, 0, -1))
    colors = ("7E8FA0", "B9A05A", "8C4A44", "D2CBBB", "6B7F6C", "A8805A")
    for r in range(2):
        for k in range(6 if lod < 2 else 3):
            n = 6 if lod < 2 else 3
            x0, x1 = -H + .35 + (2 * H - .7) * k / n + .12, -H + .35 + (2 * H - .7) * (k + 1) / n - .12
            y = 1.25 + r * 2.45
            b.box("goods", (x0, y, -1.75), (x1, y + 2.1, -1.5), colors[(k * 2 + r * 3) % 6], "Z")
            if lod == 0:
                b.box("goods", (x0 + .5, y + .25, -1.78), (x1 - .5, y + .5, -1.7), "2B2A28", "Z")
                b.box("wood", (x0 + .3, y + .05, -2.2), (x1 - .3, y + .2, -1.7), "94805F", "Z")
    for m, z0, z1, y0, y1 in ((-1, .4, -3.4, 7.3, 6.1), (1, .4, 3.8, 7.3, 5.9)):
        n = 12 if lod == 0 else 1
        for k in range(n):
            x0, x1 = -H - 1.2 + (2 * H + 2.4) * k / n, -H - 1.2 + (2 * H + 2.4) * (k + 1) / n
            t = rgb("77706A") * (1 + b.off(.1))
            b.face("shingle", [(x0, y0, z0), (x0, y1, z1), (x1, y1, z1), (x1, y0, z0)], np.array([t, t * .86, t * .86, t]), (0, 1, m * .3))
        b.face("timber", [(-H - 1.2, y0 - .3, z0), (-H - 1.2, y1 - .3, z1), (H + 1.2, y1 - .3, z1), (H + 1.2, y0 - .3, z0)], .5, (0, -1, 0))
        b.face("timber", [(-H - 1.2, y1, z1), (-H - 1.2, y1 - .3, z1), (H + 1.2, y1 - .3, z1), (H + 1.2, y1, z1)], .6, (0, 0, m))
    lump(b, -H - 1.1, H + 1.1, -3.3, 3.7, lambda x, z: 7.3 - abs(z - .4) * .36, 1.1)
    return b.pieces(dirt=.3, moss=.4, rays=10)


def cross(lod, seed=20):
    """A wayside cross under its own two boards, with a bunch of flowers."""
    b = Build(lod, seed, timber="6B5745")
    b.box("stone", (-1.1, -2, -1.1), (1.1, .8, 1.1), "8F8B82", "y")
    b.box("timber", (-.32, .8, -.28), (.32, 10.2, .28), .9, "y")
    b.box("timber", (-2.2, 6.6, -.24), (2.2, 7.2, .24), .9)
    for m in (-1, 1):
        q = [(0, 11.2, -1.3), (m * 2.9, 9.0, -1.3), (m * 2.9, 9.0, .5), (0, 11.2, .5)]
        b.face("shingle", q, "77706A", (m * .6, 1, 0)), b.face("timber", np.array(q) - [0, .18, 0], .6, (-m * .6, -1, 0))
        b.face("timber", [q[0], q[1], np.array(q[1]) - [0, .4, 0], np.array(q[0]) - [0, .4, 0]], .7, (0, 0, -1))
        b.face("snow", np.array(q) + [0, .45, 0], SNOW, (m * .6, 1, 0))
        b.face("snow", [q[0], q[1], np.array(q[1]) + [0, .45, 0], np.array(q[0]) + [0, .45, 0]], SNOW, (0, 0, -1))
    if lod < 2:
        for k in range(12 if lod == 0 else 4):
            p = np.array([b.off(.6), 1.2 + b.off(.35), -.5 + b.off(.3)])
            b.face("bloom", [p + [-.22, 0, 0], p + [0, .32, 0], p + [.22, 0, 0]], ("A0474B", "D2CBBB", "4F5E38")[k % 3], (0, .4, -1))
    return b.pieces(dirt=.3, moss=.3, rays=8)


def terrace(lod, seed=21, W=17.0, D=7.5, shade=True):
    """The inn's terrace: a stone platform with a railing, tables, benches and sunshades."""
    b = Build(lod, seed, timber="7D6853", paint="8A5A48")
    top = 1.6
    if lod < 2:
        stones(b, -W, W, -5, top, -D, -1, size=1.3)
        for m in (-1, 1):
            with b.at(m * W, 0, 0, turn=-m * 90):
                stones(b, -D, D, -5, top, 0, -1, size=1.3)
    else:
        b.box("stone", (-W, -5, -D), (W, top, D), "86827A", "yY")
    b.face("slate", [(-W, top + .02, -D), (-W, top + .02, D), (W, top + .02, D), (W, top + .02, -D)], "8E8A82", (0, 1, 0))
    if lod == 0:
        for x in np.arange(-W + 2, W, 3.4):  # joints of the paving
            b.box("slate", (x, top, -D + .2), (x + .1, top + .04, D), "6E6A63", "yxXzZ")
        for z in np.arange(-D + 2.4, D, 2.6):
            b.box("slate", (-W, top, z), (W, top + .045, z + .1), "6E6A63", "yxXzZ")
    # The railing, open in the middle where the steps come up.
    for a, c in ((-W + .3, -3), (3, W - .3)):
        hs.rail(b, a, c, top, -D + .4, h=3.0, kind="vase", tone=.85)
        for x in (a, (a + c) / 2, c):
            b.box("timber", (x - .24, top, -D + .15), (x + .24, top + 3.4, -D + .65), .8, "y")
        if lod < 2:
            hs.flowers(b, a + .6, c - .6, top + 2.3, -D - .1)
    for m in (-1, 1):
        with b.at(m * (W - .4), 0, 0, turn=-m * 90):
            hs.rail(b, -D + .4, D - .4, top, 0, h=3.0, kind="vase", tone=.85)
    for k in range(3 if lod < 2 else 0):
        b.box("slate", (-2.8, top - (k + 1) * .55 - 3, -D - 1.1 * (k + 1)), (2.8, top - (k + 1) * .55, -D - 1.1 * k), "918D84", "yZ")
    for x in (-11.5, 0, 11.5) if W > 14 else (-6, 6):
        if lod < 2:
            with b.at(x, top, .6 if x else 1.6):
                table(b)
        if shade:
            parasol(b, x + (2.6 if x else 0), top, .6 if x else 1.6)
    lump(b, -W, W, -D + .8, D, lambda x, z: top, .8)
    return b.pieces(dirt=.4, rays=10)


def table(b):
    b.box("wood", (-2.6, 2.3, -1.0), (2.6, 2.5, 1.0), "94816A")
    for z in (-1.9, 1.9):
        b.box("wood", (-2.6, 1.3, z - .4), (2.6, 1.48, z + .4), "85745F")
        for x in (-2, 2):
            b.box("wood", (x - .12, 0, z - .3), (x + .12, 1.3, z + .3), "6E5F50", "yY")
    for x in (-1.8, 1.8):
        b.box("wood", (x - .14, 0, -.7), (x + .14, 2.3, .7), "6E5F50", "yY")


def parasol(b, x, y, z, r=3.6, tone="C9BFA8", band="8A5A48"):
    """An open sunshade of eight panels."""
    b.rod("tin", (x, y, z), (x, y + 7.4, z), .09, 5 if b.lod == 0 else 3, "A98F6C")
    n = 8 if b.lod == 0 else 6 if b.lod == 1 else 4
    a = np.arange(n) / n * 2 * np.pi
    P = [np.array([x + np.cos(q) * r, y + 5.9, z + np.sin(q) * r]) for q in a]
    tip = np.array([x, y + 7.4, z])
    for i in range(n):
        p, q = P[i], P[(i + 1) % n]
        out = (p + q) / 2 - [x, y + 5.9, z]
        t = rgb(tone if i % 2 or b.lod else band)
        b.face("cloth", [p, tip, q], np.array([t * .92, t, t * .92]), out + [0, 3, 0])
        b.face("cloth", [p - [0, .06, 0], tip - [0, .06, 0], q - [0, .06, 0]], t * .55, -out - [0, 3, 0])
        if b.lod == 0:
            b.face("cloth", [p, q, (q + p) / 2 - [0, .75, 0] + out * .02, p - [0, .5, 0]], t * .9, out)


def tractor(lod, seed=22, paint="5C6F5A"):
    """A small narrow tractor of the sixties, the kind every hill farm still starts by hand."""
    b = Build(lod, seed, paint=paint)

    def tyre(x, r, w, z, hub):
        n = 16 if lod == 0 else 9 if lod == 1 else 6
        a = np.arange(n) / n * 2 * np.pi
        prof = [(r * .62, -w), (r * .93, -w), (r, -w * .7), (r, w * .7), (r * .93, w), (r * .62, w)] if lod == 0 else [(r * .9, -w), (r, 0), (r * .9, w)] if lod == 1 else [(r, -w), (r, w)]
        v = np.array([(x + d, r + np.sin(q) * s, z + np.cos(q) * s) for s, d in prof for q in a])
        f = [t for i in range(len(prof) - 1) for j in range(n) for t in ((i * n + j, (i + 1) * n + j, (i + 1) * n + (j + 1) % n), (i * n + j, (i + 1) * n + (j + 1) % n, i * n + (j + 1) % n))]
        b.add("rubber", v, np.array(f), "34363A")
        if lod == 0:
            for j in range(n):  # lugs
                q = a[j]
                c = np.array([x, r + np.sin(q) * r, z + np.cos(q) * r])
                o = np.array([0, np.sin(q), np.cos(q)])
                t = np.array([0, np.cos(q), -np.sin(q)])
                m = 1 if j % 2 else -1
                b.beam("rubber", c + [m * w * .75, 0, 0] + t * .12 * r, c - t * .06 * r, .16, .22, "2B2D30", up=o)
        for m in (-1, 1):
            b.face("goods", [(x + m * w * (.9 if lod else .6), r + np.sin(q) * r * (.62 if lod == 0 else .6), z + np.cos(q) * r * (.62 if lod == 0 else .6)) for q in a], hub, (m, 0, 0))
            if lod == 0:
                b.rod("goods", (x + m * w * .55, r, z), (x + m * w * .95, r, z), r * .2, 7, rgb(hub) * .7)
    for x in (-1, 1):
        tyre(x * 2.5, 2.35, .62, 2.6, "9A8E78"), tyre(x * 2.1, 1.3, .36, -3.9, "9A8E78")
    # Hood, with its grille and lamps.
    for y0, y1, w, z0, z1, t in ((2.0, 3.9, .95, -4.9, -.4, 1.0), (3.9, 4.35, .7, -4.8, -.4, 1.08)):
        b.box("paint", (-w, y0, z0), (w, y1, z1), t, "y")
    b.box("goods", (-.7, 2.2, -5.0), (.7, 3.8, -4.85), "3A3D40", "Z")
    if lod == 0:
        for x in (-.45, -.15, .15, .45):
            b.box("tin", (x - .05, 2.3, -5.06), (x + .05, 3.7, -4.98), "8E9499", "Z")
        for m in (-1, 1):
            b.rod("goods", (m * 1.25, 3.4, -4.7), (m * 1.25, 3.4, -4.1), .36, 9, "4A4D4C")
            b.face("goods", [(m * 1.25 + np.cos(q) * .3, 3.4 + np.sin(q) * .3, -4.73) for q in np.arange(9) / 9 * 6.283], "D6D3C6", (0, 0, -1))
            for k in range(5):
                b.box("goods", (m * .95, 2.9, -3.6 + k * .5), (m * .99, 3.6, -3.35 + k * .5), "3A3D40", "X" if m < 0 else "x")
    b.box("rubber", (-.55, 1.3, -4.4), (.55, 2.1, 3.0), "45474A", "Y")
    b.box("rubber", (-2.2, 1.1, -4.05), (2.2, 1.45, -3.75), "45474A")
    b.box("rubber", (-2.4, 2.0, 2.2), (2.4, 2.7, 3.0), "45474A")
    for m in (-1, 1):  # mudguards over the big wheels
        pts = [(-.05, 3.4), (.7, 4.9), (2.6, 5.35), (4.5, 4.7)]
        for (za, ya), (zb, yb) in zip(pts[:-1], pts[1:]):
            q = [(m * 1.75, ya, za), (m * 1.75, yb, zb), (m * 3.2, yb, zb), (m * 3.2, ya, za)]
            b.face("paint", q, 1.0, (0, 1, -.2)), b.face("paint", q, .5, (0, -1, .2))
    b.box("paint", (-1.7, 1.9, -.3), (1.7, 2.15, 1.9), .8)
    b.box("goods", (-.75, 3.2, 1.7), (.75, 3.5, 3.0), "3A3632")
    b.beam("goods", (0, 3.5, 3.0), (0, 4.6, 3.3), 1.5, .2, "3A3632", up=(0, 0, 1))
    b.rod("goods", (0, 2.1, 2.6), (0, 3.2, 2.4), .14, 4, "45474A")
    b.rod("tin", (0, 3.8, -.4), (0, 4.9, .7), .08, 4, "45474A")
    if lod < 2:
        n = 12 if lod == 0 else 6
        ring = [np.array([np.cos(q) * .8, 4.95 + np.sin(q) * .5, .75 + np.sin(q) * -.45]) for q in np.arange(n + 1) / n * 2 * np.pi]
        for p, q in zip(ring[:-1], ring[1:]):
            b.beam("goods", p, q, .1, .1, "2B2D30", skip="zZ")
        b.rod("tin", (.55, 4.2, -2.9), (.55, 6.9, -2.9), .13, 6 if lod == 0 else 3, "5A5753")
        b.rod("tin", (.55, 4.9, -2.9), (.55, 6.1, -2.9), .24, 7 if lod == 0 else 4, "6B6660")
    lump(b, -.9, .9, -4.9, -.4, lambda x, z: 4.3, .6)
    return b.pieces(dirt=0, rays=10)


def stairs(lod, seed=25, high=6.0, wide=3.2):
    """A flight of stone steps up to a terrace six studs higher; its top edge is at z = 0."""
    b = Build(lod, seed)
    n = 9 if lod == 0 else 4 if lod == 1 else 2
    run = 10.5
    for k in range(n):
        y0, z = high * (k + 1) / n, -run + run * k / n
        b.box("slate", (-wide, y0 - high / n - (.6 if k == 0 else 0), z), (wide, y0, z + run / n + .1), rgb("97938A") * (1 + b.off(.07)), "yZxX")
    for m in (-1, 1):
        x0, x1 = sorted((m * wide, m * (wide + 1.0)))
        side_ = [(-run - .6, -5), (-run - .6, 1.0), (0, high + .9), (1.2, high + .9), (1.2, -5)]
        for x, w in ((x0, -1), (x1, 1)):
            b.face("stone", [(x, y, z) for z, y in side_], "8E8A82", (w, 0, 0))
        b.face("slate", [(x0 - .1, side_[1][1], side_[1][0]), (x0 - .1, high + .9, 0), (x1 + .1, high + .9, 0), (x1 + .1, side_[1][1], side_[1][0])], "A09C92", (0, 1, -.5))
        b.face("slate", [(x0 - .1, high + .9, 0), (x0 - .1, high + .9, 1.2), (x1 + .1, high + .9, 1.2), (x1 + .1, high + .9, 0)], "A09C92", (0, 1, 0))
        b.face("stone", [(x0, -5, side_[0][0]), (x0, 1, side_[0][0]), (x1, 1, side_[0][0]), (x1, -5, side_[0][0])], "8E8A82", (0, 0, -1))
        if lod < 2:
            c = (x0 + x1) / 2
            b.rod("tin", (c, 1.0, -run), (c, 4.2, -run), .1, 5 if lod == 0 else 3, IRON), b.rod("tin", (c, high + .9, 0), (c, high + 4, 0), .1, 5 if lod == 0 else 3, IRON)
            b.rod("tin", (c, 4.2, -run), (c, high + 4, 0), .1, 5 if lod == 0 else 3, IRON)
    return b.pieces(dirt=.5, rays=10)


def mast(lod, seed=23, tall=26.0):
    """One mast of the chairlift. Its arm lies across, along x, with a row of wheels under each end."""
    b = Build(lod, seed)
    n = 8 if lod == 0 else 5 if lod == 1 else 4
    b.box("stone", (-1.5, -6, -1.5), (1.5, .7, 1.5), "8F8F8B", "y")
    b.rod("tin", (0, .6, 0), (0, tall, 0), .85, n, "7F8587", r2=.5, caps=False)
    b.beam("tin", (-5.4, tall, 0), (5.4, tall, 0), .7, .8, "7F8587")
    for x in (-5, 5):
        if lod == 0:
            b.beam("tin", (x * .35, tall - 2.6, 0), (x * .8, tall - .3, 0), .3, .3, "7F8587", skip="zZ")
            b.beam("tin", (x, tall + .5, -2.4), (x, tall + .5, 2.4), .3, .4, "5F6568")
            for z in (-1.9, -.65, .65, 1.9):
                b.rod("tin", (x - .16, tall + 1.0, z), (x + .16, tall + 1.0, z), .42, 9, "4A4D4F")
        elif lod == 1:
            b.box("tin", (x - .2, tall + .3, -2.4), (x + .2, tall + 1.3, 2.4), "5F6568")
    if lod == 0:  # rungs up one side
        for k in range(22):
            b.box("tin", (-.55, 2 + k * 1.05, -1.25 + k * .014), (.55, 2.08 + k * 1.05, -1.17 + k * .014), "9DA3A8")
        for x in (-.55, .55):
            b.beam("tin", (x, 1.5, -1.2), (x, 25, -.9), .08, .08, "9DA3A8", skip="zZ")
    lump(b, -1.6, 1.6, -1.6, 1.6, lambda x, z: .65, .6)
    return b.pieces(dirt=0, rays=8)


def chair(lod, seed=24):
    """A double chair of slats, hanging from the rope at y = 0. It faces -Z."""
    b = Build(lod, seed)
    path = [(0, 0, 0), (0, -1.2, .35), (0, -5.2, .9), (0, -6.3, .7)]
    if lod < 2:
        b.tube("tin", path, .12, 5 if lod == 0 else 3, "5F6568")
    else:
        b.beam("tin", path[0], path[-1], .2, .2, "5F6568", skip="zZ")
    b.box("tin", (-2.6, -6.4, .55), (2.6, -6.2, .8), "5F6568")
    for x in (-2.5, 2.5) if lod < 2 else ():
        b.beam("tin", (x, -6.3, .7), (x, -9.4, .5), .12, .12, "5F6568", skip="zZ"), b.beam("tin", (x, -9.4, .5), (x, -9.5, -1.6), .12, .12, "5F6568", skip="zZ")
        b.beam("tin", (x, -8.0, .6), (x, -7.9, -1.5), .1, .1, "5F6568", skip="zZ")
    m = 4 if lod == 0 else 1
    for k in range(m):
        z = -1.6 + 2.0 * k / m
        b.box("wood", (-2.4, -9.4, z + .03), (2.4, -9.2, z + 2.0 / m - .05), "8A7660")
        y = -9.0 + 2.2 * k / m
        b.box("wood", (-2.4, y, .5), (2.4, y + 2.2 / m - .1, .66), "8A7660")
    lump(b, -2.4, 2.4, -1.6, .4, lambda x, z: -9.2, .5)
    return b.pieces(dirt=0, rays=0)


hs.LOOKS.update({
    "rubble": dict(mat="Rock"),
    "water": dict(mat="Glass"),
    "earth": dict(mat="Ground"),
    "green": dict(mat="Grass"),
    "straw": dict(mat="Grass"),
    "rubber": dict(mat="SmoothPlastic"),
})

NEAR, WIDE = (75, 260, 1000), (95, 330, 1200)
THINGS = {
    "Drystone": dict(make=[(wall, {}), (wall, dict(seed=31, high=2.6))], reach=NEAR),
    "Terracewall": dict(make=[(retaining, {}), (retaining, dict(seed=32, high=4.2, rail=False))], reach=WIDE),
    "Farmfence": dict(make=[(fence, {}), (fence, dict(seed=33, kind="pickets")), (fence, dict(seed=34, kind="slant"))], reach=NEAR),
    "Villagewell": dict(make=[(fountain, {}), (trough, {})], reach=WIDE),
    "Streetlamp": dict(make=[(lamp, {})], reach=NEAR),
    "Logbench": dict(make=[(bench, {})], reach=NEAR),
    "Busstop": dict(make=[(stop, {})], reach=WIDE),
    "Noticeboard": dict(make=[(board, {}), (board, dict(kind="ways"))], reach=NEAR),
    "Garden": dict(make=[(garden, {}), (garden, dict(seed=35, W=6.5, D=6.5))], reach=NEAR),
    "Woodpile": dict(make=[(woodpile, {}), (woodpile, dict(kind="trunks")), (woodpile, dict(kind="block"))], reach=NEAR),
    "Haycart": dict(make=[(cart, {}), (cart, dict(seed=36, load="churns"))], reach=NEAR),
    "Churns": dict(make=[(churns, {})], reach=NEAR),
    "Sled": dict(make=[(sled, {}), (sled, dict(kind="play"))], reach=NEAR),
    "Skirack": dict(make=[(skis, {})], reach=NEAR),
    "Laundry": dict(make=[(laundry, {})], reach=NEAR),
    "Appletree": dict(make=[(apple, {}), (apple, dict(seed=37, tall=11, bloom=.6)), (apple, dict(seed=38, tall=14.5, bloom=.2))], reach=(80, 300, 1200)),
    "Haystack": dict(make=[(hay, {}), (hay, dict(kind="rack"))], reach=NEAR),
    "Beehouse": dict(make=[(bees, {})], reach=WIDE),
    "Wayside": dict(make=[(cross, {})], reach=NEAR),
    "Innterrace": dict(make=[(terrace, {}), (terrace, dict(shade=False)), (terrace, dict(seed=39, W=10.5, D=6))], reach=WIDE),
    "Tractor": dict(make=[(tractor, {})], reach=NEAR),
    "Stairs": dict(make=[(stairs, {})], reach=WIDE),
    "Liftmast": dict(make=[(mast, {})], reach=WIDE),
    "Liftchair": dict(make=[(chair, {})], reach=(80, 280, 900)),
}

if __name__ == "__main__":
    for name in sys.argv[1:] or THINGS:
        thing = THINGS[name]
        hs.pk.pack(name, [[make(lod, **kw) for lod in range(3)] for make, kw in thing["make"]], thing["reach"], by="art/alps/street.py")
