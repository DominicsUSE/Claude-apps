"""Dead and felled wood: snags, stumps, fallen trunks, windthrow and the stacks at the forest road.

Every model comes bare first and then the same shapes under snow, so the server asks for
variant n where the ground is clear and n + COUNT where it is white.

    deadwood.py [name ...]
"""
import sys
import numpy as np
from pack import pack
from trees import Build, tube, unit, ratio, hexed, grid

BASE = "C8B8A4"  # what the tones multiply; pale, so that bark and saw faces can share a piece
UP = np.array([0.0, 1, 0])


def shade(c):
    return ratio(c, BASE)


def disc(b, at, way, r, sides, rim, heart, turn=0.0, rough=0.0, rng=None):
    """A cut or broken end: rings of light and dark round the heart."""
    way = unit(way)
    side = unit(np.cross(way, UP if abs(way[1]) < .9 else [1.0, 0, 0]))
    other = np.cross(way, side)
    a = np.linspace(0, 2 * np.pi, sides, endpoint=False) + turn
    v, t = [np.asarray(at, float) + way * rough * .3], [heart]
    for k, (u, tone) in enumerate(((.55, heart * .9), (1.0, rim))):
        for x in a:
            lift = rng.uniform(-1, 1) * rough if rng is not None and rough else 0
            v.append(at + (np.cos(x) * side + np.sin(x) * other) * r * u + way * lift)
            t.append(tone * (1 if k else 1 + .06 * np.cos(x * 3)))
    f = [(0, 1 + j, 1 + (j + 1) % sides) for j in range(sides)]
    f += [q for j in range(sides) for q in ((1 + j, 1 + sides + j, 1 + sides + (j + 1) % sides), (1 + j, 1 + sides + (j + 1) % sides, 1 + (j + 1) % sides))]
    b.add(v, f, way, np.array(t))


def bark(rng, base, light=.16, moss=None, moss_up=0.0):
    """Tones for a stem: darker furrows, a paler weather side, and moss low down."""
    c = shade(base)
    ph = rng.uniform(0, 6, 3)

    def tone(k, a):
        t = c * (1 + light * np.cos(a - ph[0]) + .12 * np.cos(a * 5 + ph[1] + k * 1.7) + .06 * np.cos(k * 2.3 + ph[2]))
        if moss is not None and k < moss_up and np.cos(a - ph[0] + 2.4) > -.2 + k / max(moss_up, 1):
            t = t * .35 + shade(moss) * .65
        return t
    return tone


def snowline(b, path, radii, sides=5, cover=.9, thick=.35, sag=0.0):
    """Snow lying along the top of a stem that lies or leans."""
    path, radii = np.asarray(path, float), np.asarray(radii, float)
    way = unit(np.gradient(path, axis=0))
    side = unit(np.cross(way, UP))
    v, n = [], []
    a = np.linspace(-1.15, 1.15, sides) * cover
    ends = np.minimum(np.linspace(0, 1, len(path)) * 6, np.linspace(1, 0, len(path)) * 6).clip(0, 1)
    for k in range(len(path)):
        up = unit(np.cross(side[k], way[k]))
        d = np.sin(a)[:, None] * side[k] + np.cos(a)[:, None] * up
        r = radii[k] * 1.02 + thick * ends[k] * (.55 + .45 * np.cos(k * 1.9)) * np.cos(a / cover * 1.3).clip(0, 1)
        v.append(path[k] + d * r[:, None])
        n.append(d * .5 + up * .7)
    b.add(np.concatenate(v), grid(len(path), sides, flip=False), np.concatenate(n), .97)


def snow_piece(b):
    return b.done(color="F2F6FA", mat="Snow")


def heap(b, at, wide, deep, tall, rng, rings=3, sides=9):
    """A low mound of snow, soil or slash, sunk into the ground at its rim."""
    a = np.linspace(0, 2 * np.pi, sides, endpoint=False)
    v, ph = [np.asarray(at, float) + UP * tall], rng.uniform(0, 6)
    for k in range(1, rings + 1):
        u = k / rings
        w = u * (1 + .16 * np.cos(a * 2 + ph) + .1 * np.cos(a * 3 - ph))
        v += list(np.asarray(at) + np.stack([np.cos(a) * w * wide, tall * (1 - u ** 1.7 * 1.35) * np.ones(sides), np.sin(a) * w * deep], 1))
    f = [(0, 1 + (j + 1) % sides, 1 + j) for j in range(sides)]
    for k in range(rings - 1):
        for j in range(sides):
            p, q, r, s = 1 + k * sides + j, 1 + k * sides + (j + 1) % sides, 1 + (k + 1) * sides + (j + 1) % sides, 1 + (k + 1) * sides + j
            f += [(p, q, r), (p, r, s)]
    return np.array(v), f


def snag(seed, tall, girth, broken, limbs, snowy, detail):
    """A dead spruce still standing: grey, its bark falling, stubs where the boughs were."""
    rng = np.random.default_rng(seed)
    sides, rings = ((9, 11), (6, 7), (4, 4))[detail]
    y = np.linspace(-3, tall, rings)
    u = (y / tall).clip(0, 1)
    bow = np.stack([np.sin(u * 2.6 + seed) * .35 * u * girth, y, np.sin(u * 1.9) * .3 * u * girth], 1)
    r = girth * (1 - u * (.62 if broken else .93)) * (1 + .55 * np.exp(-np.maximum(y, 0) / 1.6))
    b, snow = Build(), Build()
    grey, dark = shade("8E867B"), shade("5E5248")
    ph = rng.uniform(0, 6)

    def tone(k, a):  # patches of bark still hold on below
        held = np.sin(a * 2 + ph + k * .9) > .2 + u[k] * 1.6
        return (dark if held else grey) * (1 + .13 * np.cos(a * 4 + k))
    tube(b, bow, r, sides, tone, lobes=.4, seed=seed)
    if broken and detail < 2:  # splinters where it snapped
        top, w = bow[-1], r[-1]
        for k in range(7 if detail == 0 else 4):
            a = k * 2.4
            d = np.array([np.cos(a), 0, np.sin(a)])
            q = np.stack([d * w * .75, d * w * .5]) + top - UP * .5
            e = np.cross(d, UP) * w * .42
            tip = top + d * w * .7 + UP * rng.uniform(.6, 3.2) * w
            b.add([q[0] - e, q[0] + e, tip, q[1] - e, q[1] + e], [(0, 1, 2), (4, 3, 2), (3, 0, 2), (1, 4, 2)], [d, d, d, -d, -d], grey * 1.12)
    count = (limbs, limbs * 2 // 3, limbs // 3)[detail]
    for k in range(count):
        at = tall * (.2 + .74 * (k + rng.uniform(0, .8)) / count)
        a = k * 2.4 + rng.uniform(-.5, .5)
        base = np.array([np.interp(at, y, bow[:, 0]), at, np.interp(at, y, bow[:, 2])])
        long = rng.uniform(.8, 1) * (1.1 + 5.4 * np.sin(np.pi * min(at / tall * 1.02, 1)) * rng.uniform(.25, 1))
        d = np.array([np.cos(a), -rng.uniform(.05, .45), np.sin(a)])
        q = np.linspace(0, 1, 4 if detail == 0 else 2)[:, None]
        line = base + d * long * q + UP * q ** 2 * long * rng.uniform(-.1, .3)
        rad = girth * .13 * (1 - q[:, 0] * .8)
        tube(b, line, rad, 4 if detail == 0 else 3, np.repeat([grey * rng.uniform(.75, 1.02)], len(line), 0))
        if snowy and detail == 0 and long > 2:
            snowline(snow, line, rad, 3, thick=.3)
    out = [b.done(color=BASE, mat="Wood")]
    if snowy and detail < 2:
        v, f = heap(snow, [0, -.35, 0], girth * 3.1, girth * 2.9, 1.1, rng)
        snow.add(v, f, unit(v * [1, 0, 1] * .4 + UP), .97)
        out.append(snow_piece(snow))
    return out


def stump(seed, r, tall, old, snowy, detail):
    rng = np.random.default_rng(seed)
    sides = (12, 8, 6)[detail]
    y = np.array([-1.6, -.2, tall * .3, tall * .7, tall])[: 5]
    if detail:
        y = np.array([-1.6, .1, tall])
    rad = r * (1 + .75 * np.exp(-np.maximum(y, 0) / (tall * .33)))
    b, snow = Build(), Build()
    path = np.stack([np.zeros(len(y)), y, np.zeros(len(y))], 1)
    tube(b, path, rad, sides, bark(rng, "5F5348" if not old else "6E675E", moss="5F6B3C" if old else None, moss_up=4), lobes=.55, seed=seed)
    heart = shade("7B7064" if old else "B89A74")
    disc(b, path[-1], UP, r * 1.0, sides, shade("6A5F53") if old else shade("8F7656"), heart, rough=.16 if old else .04, rng=rng)
    if detail == 0:  # roots running into the ground, and the lip where the tree tore off as it fell
        for k in range(5):
            a = k * 1.26 + rng.uniform(-.2, .2)
            d = np.array([np.cos(a), 0, np.sin(a)])
            q = np.linspace(0, 1, 4)[:, None]
            line = d * r * (1.05 + 1.5 * q) + UP * (tall * .26 * (1 - q) ** 2 - .5 * q)
            tube(b, line, r * .3 * (1 - q[:, 0] * .7), 5, bark(rng, "5F5348", moss="5F6B3C" if old else None, moss_up=2))
        w = np.cross(UP, [1.0, 0, .3])
        b.add([[-r * .5, tall, r * .1], [r * .5, tall, r * .2], [r * .1, tall + r * .42, r * .16], [-r * .3, tall + r * .25, r * .12]], [(0, 1, 2), (0, 2, 3), (2, 1, 0), (3, 2, 0)], w, shade("A88A64") if not old else shade("77705F"))
    out = [b.done(color=BASE, mat="Wood")]
    if snowy and detail < 2:
        v, f = heap(snow, [0, tall - .15, 0], r * 1.12, r * 1.08, r * .62, rng, sides=9 if detail == 0 else 6)
        snow.add(v, f, unit(v * [1, 0, 1] * .5 + UP), .98)
        out.append(snow_piece(snow))
    return out


def fallen(seed, long, girth, old, snowy, detail, limbs=12):
    """A trunk on the ground along X, its thick end at -X."""
    rng = np.random.default_rng(seed)
    sides, rings = ((8, 10), (6, 6), (4, 3))[detail]
    x = np.linspace(0, 1, rings)
    r = girth * (1 - .62 * x)
    path = np.stack([(x - .5) * long, r * .62 + np.sin(x * 5 + seed) * .12, np.sin(x * 3.1 + seed) * .5], 1)
    b, snow = Build(), Build()
    tube(b, path, r, sides, bark(rng, "6B6054" if old else "65574A", moss="616C40" if old else None, moss_up=rings))
    disc(b, path[0], -np.eye(3)[0], r[0], max(sides, 6), shade("6E6050"), shade("9C8262") if not old else shade("7A6F61"), rough=.25 if old else .03, rng=rng)
    disc(b, path[-1], np.eye(3)[0], r[-1], max(sides, 6), shade("6E6050"), shade("8D7A62"), rough=.2, rng=rng)
    for k in range((limbs, limbs // 2, 0)[detail]):
        u = rng.uniform(.2, .97)
        a = rng.uniform(-1.9, 1.9)
        at = np.array([np.interp(u, x, path[:, i]) for i in range(3)])
        d = unit(np.array([.35, np.cos(a), np.sin(a)]))
        size = rng.uniform(.7, 3.4) * (1 if abs(a) < 1.3 else .5)
        q = np.linspace(0, 1, 3)[:, None]
        tube(b, at + d * size * q + UP * -.2 * size * q ** 2, girth * .12 * (1 - q[:, 0] * .75), 4 if detail == 0 else 3, np.repeat([shade("7C7268") * rng.uniform(.8, 1.05)], 3, 0))
    out = [b.done(color=BASE, mat="Wood")]
    if snowy and detail < 2:
        snowline(snow, path, r, 5 if detail == 0 else 3, thick=.55)
        out.append(snow_piece(snow))
    return out


def pile(seed, rows, long, snowy, detail):
    """Round timber from the thinning, stacked on two bearers beside the forest road."""
    rng = np.random.default_rng(seed)
    b, snow = Build(), Build()
    sides = (9, 6, 5)[detail]
    tops = {}
    for z in (-long * .32, long * .32):  # bearers
        tube(b, [[-rows[0] * .86 - .8, .3, z], [rows[0] * .86 + .8, .3, z]], [.36, .36], 5, np.repeat([shade("665A4E")], 2, 0))
    for layer, count in enumerate(rows):
        for k in range(count):
            r = rng.uniform(.66, .9)
            x = (k - (count - 1) / 2) * 1.68 + rng.uniform(-.06, .06)
            y = .62 + .82 + layer * 1.45 + rng.uniform(-.05, .05)
            shift, skew = rng.uniform(-.45, .45), rng.uniform(-.06, .06)
            ends = [np.array([x - skew, y, shift - long / 2]), np.array([x + skew, y, shift + long / 2])]
            tone = bark(rng, rng.choice(["6A5A4A", "756452", "5E5145", "7D6C58"]))
            line = np.linspace(ends[0], ends[1], 4 if detail == 0 else 2)
            tube(b, line, np.linspace(r, r * .9, len(line)), sides, tone)
            cut = rng.uniform(.88, 1.06)
            for e, w in ((0, -1), (1, 1)):
                disc(b, ends[e] + [0, 0, w * .01], [0, 0, w], r if e == 0 else r * .9, max(sides, 6), shade("7C684F"), shade("B0916A") * cut, turn=rng.uniform(0, 1), rng=rng)
            tops[round(x / .84)] = (line, np.linspace(r, r * .9, len(line)))
    if detail < 2:  # posts that keep the ends from rolling
        for x in (-rows[0] * .86 - .45, rows[0] * .86 + .45):
            for z in (-long * .3, long * .3):
                tube(b, [[x, -1.5, z], [x * 1.04, len(rows) * 1.45 + .4, z]], [.24, .2], 5, np.repeat([shade("85735E")], 2, 0))
    out = [b.done(color=BASE, mat="Wood")]
    if snowy and detail < 2:
        for line, r in tops.values():  # on every log that has none over it
            snowline(snow, line, r, 5 if detail == 0 else 3, cover=1.05, thick=.5)
        out.append(snow_piece(snow))
    return out


def windthrow(seed, long, girth, plate, snowy, detail):
    """A spruce the storm laid down: the plate of roots stands up with the soil still in it. Trunk along +X."""
    rng = np.random.default_rng(seed)
    b, snow, earth = Build(), Build(), Build()
    sides, rings = ((8, 10), (6, 6), (4, 3))[detail]
    x = np.linspace(0, 1, rings)
    r = girth * (1 - .8 * x) * (1 + .6 * np.exp(-x * 14))
    lift = plate * .5 * (1 - x) ** 1.6
    path = np.stack([x * long, lift + r * .6, np.sin(x * 2.4 + seed) * .8], 1)
    tube(b, path, r, sides, bark(rng, "65574A"))
    n = (17, 11, 7)[detail]
    a = np.linspace(0, 2 * np.pi, n, endpoint=False)
    rim = plate * (1 + .16 * np.cos(a * 3 + seed) + .1 * np.cos(a * 5 + 1) + rng.uniform(-.1, .1, n))
    mid = np.array([-.4, plate * .5 + .2, 0])
    front, back = [mid + [-1.3, 0, 0]], [mid + [.7, 0, 0]]
    for u in (.55, 1):
        for k, t in enumerate(a):
            p = mid + np.array([0, np.sin(t) * rim[k] * u * .92, np.cos(t) * rim[k] * u])
            front.append(p + [-(1.9 if u < 1 else .5) + rng.uniform(-.6, .6), rng.uniform(-.3, .3), rng.uniform(-.3, .3)])
            back.append(p + [.45 if u < 1 else 0, 0, 0])
    f = [(0, 1 + (k + 1) % n, 1 + k) for k in range(n)] + [q for k in range(n) for q in ((1 + k, 1 + (k + 1) % n, 1 + n + (k + 1) % n), (1 + k, 1 + n + (k + 1) % n, 1 + n + k))]
    for side, pts in ((-1, front), (1, back)):
        pts = np.array(pts)
        nn = unit((pts - mid) * [0, .7, .7] / plate + [side, 0, 0])
        tone = np.array([ratio(rng.choice(["5C4C3B", "4E4133", "6B5A46"]), "8A745B") if side < 0 else ratio("56583A", "8A745B") for _ in pts])
        earth.add(pts, f if side > 0 else [q[::-1] for q in f], nn, tone)
    if detail < 2:
        for k in range((44, 16)[detail]):  # roots, torn off or bent back
            t = k * 2.4 + rng.uniform(-.3, .3)
            d = np.array([-rng.uniform(.05, .5), np.sin(t), np.cos(t)])
            if d[1] < -.55:
                continue
            q = np.linspace(0, 1, 4 if detail == 0 else 3)[:, None]
            size = plate * rng.uniform(.35, .75)
            out_from = rng.uniform(.2, .8)
            line = mid + [-1.2, 0, 0] + d * plate * out_from + d * size * q + np.array([-rng.uniform(.1, .9), rng.uniform(-.7, .3), rng.uniform(-.5, .5)]) * q ** 2 * size * .7
            tube(b, line, girth * rng.uniform(.13, .26) * (1 - q[:, 0] * .85), 4 if detail == 0 else 3, np.repeat([shade("7D6A55") * rng.uniform(.75, 1.1)], len(line), 0))
        for k in range((26, 12)[detail]):  # its boughs, long dead
            u = rng.uniform(.22, .96)
            t = rng.uniform(-2, 2)
            at = np.array([np.interp(u, x, path[:, i]) for i in range(3)])
            d = unit(np.array([.55, np.cos(t), np.sin(t)]))
            size = rng.uniform(2, 6.5) * (1.1 - u * .6) * (1 if abs(t) < 1.4 else .45)
            q = np.linspace(0, 1, 4 if detail == 0 else 2)[:, None]
            tube(b, at + d * size * q - UP * size * .28 * q ** 2, girth * .14 * (1 - q[:, 0] * .8), 3, np.repeat([shade("7A7066") * rng.uniform(.75, 1.05)], len(q), 0))
        v, f2 = heap(earth, [-plate * .35, -.4, 0], plate * .7, plate * .95, .9, rng)  # the soil that fell out
        if not snowy:
            earth.add(v, f2, unit(v * [.05, 0, .05] + UP), ratio("574836", "8A745B"))
    out = [b.done(color=BASE, mat="Wood"), earth.done(color="8A745B", mat="Ground")]
    if snowy and detail < 2:
        snowline(snow, path[1:], r[1:], 5 if detail == 0 else 3, thick=.6)
        top = np.array([mid + [-.35, np.sin(t) * p * .92 - .1, np.cos(t) * p] for t, p in zip(np.linspace(.35, np.pi - .35, 7), np.interp(np.linspace(.35, np.pi - .35, 7), a, rim))])
        snowline(snow, top, np.full(7, .55), 5, thick=.7)
        v, f2 = heap(snow, [-plate * .35, -.4, 0], plate * .7, plate * .95, .9, rng)
        snow.add(v, f2, unit(v * [.05, 0, .05] + UP), .97)
        out.append(snow_piece(snow))
    return out


def both(make, shapes):
    return [[make(*shape, snowy, detail) for detail in range(3)] for snowy in (False, True) for shape in shapes]


MODELS = {
    "Snag": lambda: both(snag, ((1, 44, .95, False, 34), (2, 25, 1.1, True, 12), (3, 13, 1.25, True, 5))),
    "Stump": lambda: both(stump, ((1, 1.25, 1.5, False), (2, 1.0, 1.1, True), (3, 1.5, 2.3, True))),
    "Log": lambda: both(fallen, ((1, 33, 1.1, True), (2, 19, .8, True), (3, 26, .85, False))),
    "Logpile": lambda: both(pile, ((1, (7, 6, 5, 3), 13), (2, (5, 4, 2), 13))),
    "Windthrow": lambda: both(windthrow, ((1, 46, 1.25, 5.6), (2, 34, 1.0, 4.4))),
}

if __name__ == "__main__":
    for name in sys.argv[1:] or MODELS:
        pack(name, MODELS[name](), reach=(65, 170, 600))
