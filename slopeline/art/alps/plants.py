"""What grows and lies on the ground of the mountain course, for src/client/Scatter.luau.

One model, "Undergrowth"; every kind is a variant of one mesh in one colour, so that hundreds of
copies draw in one go. KINDS holds their order, which Scatter repeats.

    plants.py
"""
import numpy as np
from pack import pack
from trees import Build, fringe, ratio, spruce, tube, unit
from deadwood import heap

UP = np.array([0.0, 1, 0])


def around(k, n, rng, spread=.5):
    return k * 2.39996 + rng.uniform(-spread, spread)


def out_of(a, lift):
    """A direction: compass angle a, `lift` of it upward."""
    return unit([np.sin(a) * (1 - lift), lift, np.cos(a) * (1 - lift)])


def blade(b, at, way, long, wide, bend, low, high, steps=2):
    """A leaf of grass that narrows to a point and leans over."""
    side = unit(np.cross(way, UP + [.01, 0, .02]))
    v, t, p, d = [], [], np.asarray(at, float), np.asarray(way, float)
    for k in range(steps):
        u = k / steps
        w = wide * (1 - u * .55) / 2
        v += [p - side * w, p + side * w]
        t += [low + (high - low) * u] * 2
        p = p + d * long / steps
        d = unit(d - UP * bend / steps)
    v.append(p)
    t.append(high)
    f = [q for k in range(steps - 1) for q in ((2 * k, 2 * k + 1, 2 * k + 3), (2 * k, 2 * k + 3, 2 * k + 2))] + [(2 * steps - 2, 2 * steps - 1, 2 * steps)]
    b.add(v, f, unit(way * .3 + UP), np.array(t))


def leaf(b, at, way, side, long, wide, tone, up=None):
    """A flat leaf, four points."""
    way, side = unit(way), unit(side)
    v = [at, at + way * long * .5 - side * wide / 2, at + way * long, at + way * long * .5 + side * wide / 2]
    n = np.cross(way, side) if up is None else up
    b.add(v, [(0, 1, 2), (0, 2, 3)], n if n[1] >= 0 else -n, np.array([tone * .8, tone, tone * 1.1, tone]))


def sod(seed, count, wide, tall, bend, base, low, high, wisp=.1, heads=None):
    """A tuft: many blades from a small foot, the outer ones lying flatter."""
    rng = np.random.default_rng(seed)
    b = Build()
    lo, hi = ratio(low, base), ratio(high, base)
    for k in range(count):
        a, u = around(k, count, rng), (k + .5) / count
        r = np.sqrt(u) * wide
        size = tall * (1 - .45 * u) * rng.uniform(.7, 1.15)
        way = out_of(a, .93 - .5 * u * rng.uniform(.6, 1.2))
        mix = rng.uniform(.6, 1.1)
        blade(b, [np.sin(a) * r, -.15, np.cos(a) * r], way, size, wisp * rng.uniform(.8, 1.4), bend * rng.uniform(.5, 1.4), lo * mix, hi * mix, 3 if u < .5 else 2)
    if heads:  # stalks that carry seed
        n, tone, long = heads
        for k in range(n):
            a = around(k, n, rng)
            way = out_of(a, rng.uniform(.8, .95))
            at = np.array([np.sin(a), 0, np.cos(a)]) * wide * .4
            size = long * rng.uniform(.8, 1.15)
            blade(b, at, way, size, .035, .25, hi * .8, hi)
            top = at + way * size * .8
            for j in range(3):
                leaf(b, top + way * j * size * .06, unit(way + out_of(a + j * 2, .3) * .5), np.cross(way, out_of(a + j, 0)), size * .13, .07, ratio(tone, base), UP)
    return b.done(color=base, mat="Grass")


def fern(seed, fronds, long, base, tone):
    """Arching fronds from one crown, narrower toward their tips, their leaflets cut."""
    rng = np.random.default_rng(seed)
    b = Build()
    c = ratio(tone, base)
    for k in range(fronds):
        a = 6.283 * k / fronds + rng.uniform(-.25, .25)
        size, d = long * rng.uniform(.75, 1.1), out_of(a, rng.uniform(.62, .8))
        side, p, n = unit(np.cross(d, UP)), np.array([np.sin(a), 0, np.cos(a)]) * .12, 9
        for j in range(n):
            u = j / (n - 1)
            nxt = p + d * size / n
            w = size * .3 * np.sin(np.pi * min(u * .8 + .2, 1)) ** .8
            up = unit(np.cross(side, d))
            up = up if up[1] > 0 else -up
            shade = c * (.7 + .4 * u) * rng.uniform(.92, 1.08)
            for s in (-1, 1):
                b.add([p, nxt, p + side * s * w + d * w * .45 - UP * w * .22], [(0, 1, 2)], unit(up + UP * .5), np.array([shade * .8, shade * .8, shade * 1.15]))
            p, d = nxt, unit(d - UP * .15 * (1 + u))
    return b.done(color=base, mat="LeafyGrass")


def bush(seed, twigs, leaves, wide, tall, base, tone, tip, wood, size=.2, blossom=None):
    """A low shrub: a mound of small leaves over its twigs."""
    rng = np.random.default_rng(seed)
    b = Build()
    c, e, w = ratio(tone, base), ratio(tip, base), ratio(wood, base)
    phase = rng.uniform(0, 6)

    def crust(a, r):
        edge = wide * (1 + .22 * np.sin(a * 2 + phase) + .13 * np.sin(a * 3 - phase))
        return np.array([np.sin(a) * r * edge, tall * (1 - r ** 2.4 * .85) * (1 + .14 * np.sin(a * 5 + r * 4)), np.cos(a) * r * edge])
    for k in range(twigs):
        a, r = around(k, twigs, rng), np.sqrt(rng.uniform(0, .9))
        top = crust(a, r)
        foot = top * [.25, 0, .25]
        blade(b, foot, unit(top - foot), np.linalg.norm(top - foot), .06, .1, w * .8, w)
    for k in range(leaves):
        a, r = around(k, leaves, rng), np.sqrt((k + .5) / leaves)
        p = crust(a, r) * rng.uniform(.8, 1.02)
        n = unit(np.array([np.sin(a) * r, .55, np.cos(a) * r]) + rng.normal(0, .35, 3))
        way = unit(np.cross(n, rng.normal(size=3)))
        mix = c * rng.uniform(.7, 1.1) if rng.random() > .25 else e
        leaf(b, p, way, np.cross(n, way), size * rng.uniform(.8, 1.3), size * .62, mix * (.6 + .5 * p[1] / tall), unit(n + UP * .4))
    if blossom:
        for k in range(blossom[0]):
            a, r = around(k, blossom[0], rng), np.sqrt(rng.uniform(0, .8))
            p = crust(a, r) + UP * .06
            for j in range(4):
                d = out_of(j * 1.57 + a, .45)
                leaf(b, p, d, np.cross(d, UP), .17, .13, ratio(blossom[1], base) * rng.uniform(.85, 1.1), UP)
    return b.done(color=base, mat="LeafyGrass")


def moss(seed, wide):
    rng = np.random.default_rng(seed)
    b = Build()
    base = "77804A"
    for k in range(4):
        a = around(k, 4, rng)
        r = 0 if k == 0 else wide * rng.uniform(.5, .8)
        w = wide * (1 if k == 0 else rng.uniform(.4, .65))
        v, f = heap(b, [np.sin(a) * r, -.06, np.cos(a) * r], w, w * rng.uniform(.75, 1), w * .42, rng, rings=3, sides=9)
        n = unit((v - [np.sin(a) * r, -w * .5, np.cos(a) * r]))
        b.add(v, f, n, np.clip(.62 + n[:, 1:2] * .45 + rng.uniform(-.08, .08, (len(v), 1)), 0, 1.2) * ratio(["6B7440", "77804A", "5E6B3C", "868A52"][k], base))
    return b.done(color=base, mat="LeafyGrass")


def flowers(seed, count, wide, tall, petals, span, cup, color, eye, base="7C8A54", leaves=3, long=.4):
    """A patch of one flower, on stems, over its own leaves."""
    rng = np.random.default_rng(seed)
    b = Build()
    green, c, dot = ratio("66793F", base), ratio(color, base), ratio(eye, base)
    for k in range(count):
        a, r = around(k, count, rng, .8), np.sqrt((k + .5) / count) * wide
        foot = np.array([np.sin(a) * r, -.05, np.cos(a) * r])
        way = out_of(rng.uniform(0, 6.28), rng.uniform(.84, .97))
        size = tall * rng.uniform(.7, 1.15)
        blade(b, foot, way, size, .05, .06, green * .7, green)
        top = foot + way * size
        side = unit(np.cross(way, [1, .1, .2]))
        other = np.cross(way, side)
        t = rng.uniform(0, 6)
        for j in range(petals):
            d = np.cos(t + j * 6.283 / petals) * side + np.sin(t + j * 6.283 / petals) * other
            e = np.cross(way, d)
            tip = top + (d + way * cup) * span
            b.add([top, top + (d * .62 + way * cup * .7) * span - e * span * .36, tip, top + (d * .62 + way * cup * .7) * span + e * span * .36], [(0, 1, 2), (0, 2, 3)], unit(way + UP), np.array([dot, c * .92, c * rng.uniform(.95, 1.1), c * .92]))
        for j in range(leaves):
            d = out_of(rng.uniform(0, 6.28), rng.uniform(.25, .6))
            leaf(b, foot, d, np.cross(d, UP), long * rng.uniform(.7, 1.2), long * .4, green * rng.uniform(.75, 1.1), unit(UP + d * .3))
    return b.done(color=base, mat="Grass")


def litter(seed, wide, tones, base, bits, size, slim, deep=.16):
    """Fallen needles or leaves: a worn patch with a ragged rim, and single ones about it."""
    rng = np.random.default_rng(seed)
    b = Build()
    n, phase = 26, rng.uniform(0, 6)
    a = np.linspace(0, 2 * np.pi, n, endpoint=False)
    v, t = [np.array([0, deep, 0])], [ratio(tones[0], base) * .9]
    for u, y in ((.45, deep * .95), (.8, deep * .6), (1, -.1)):
        w = wide * u * (1 + (.16 * np.sin(a * 2 + phase) + .13 * np.sin(a * 5 - phase) + rng.uniform(-.2, .14, n)) * u)
        for x, r in zip(a, w):
            v.append(np.array([np.sin(x) * r, y + rng.uniform(-.02, .02), np.cos(x) * r]))
            t.append(ratio(tones[rng.integers(len(tones))], base) * rng.uniform(.8, 1.05))
    f = [(0, 1 + k, 1 + (k + 1) % n) for k in range(n)]
    for j in range(2):
        for k in range(n):
            p, q, r, s = 1 + j * n + k, 1 + j * n + (k + 1) % n, 1 + (j + 1) * n + (k + 1) % n, 1 + (j + 1) * n + k
            f += [(p, r, q), (p, s, r)]
    b.add(v, f, UP, np.array(t))
    for k in range(bits):
        x, r = around(k, bits, rng), wide * np.sqrt(rng.uniform(.1, 1.6))
        d = out_of(rng.uniform(0, 6.28), rng.uniform(0, .3))
        p = np.array([np.sin(x) * r, .03 + max(deep * (1 - (r / wide) ** 2), 0), np.cos(x) * r])
        leaf(b, p, d, np.cross(d, UP), size * rng.uniform(.7, 1.3), size * slim, ratio(tones[rng.integers(len(tones))], base) * rng.uniform(.85, 1.25), UP)
    return b.done(color=base, mat="Ground")


def twigfall(seed, long, thick, green):
    """A branch that came down, with its side twigs; `green` ones still have needles."""
    rng = np.random.default_rng(seed)
    b = Build()
    base = "A89682"
    wood = ratio("6E6054", base)
    q = np.linspace(0, 1, 6)
    line = np.stack([(q - .4) * long, .1 + thick + np.sin(q * 5) * .08, np.sin(q * 2.4) * long * .1], 1)
    tube(b, line, thick * (1 - q * .8), 5, np.repeat([wood], 6, 0))
    for k in range(9):
        u = rng.uniform(.25, .98)
        at = np.array([np.interp(u, q, line[:, i]) for i in range(3)])
        s = 1 if k % 2 else -1
        d = unit(np.array([.9, rng.uniform(-.05, .35), s * rng.uniform(.5, 1.1)]))
        size = long * .3 * (1.15 - u) * rng.uniform(.8, 1.3)
        tube(b, [at, at + d * size * .5 + UP * .03, at + d * size], [thick * .32, thick * .24, thick * .06], 3, np.repeat([wood * rng.uniform(.85, 1.1)], 3, 0))
        if green:
            for j in range(7):
                p = at + d * size * (.2 + .13 * j)
                e = unit(d + np.cross(d, UP) * (1 if j % 2 else -1) * .9)
                leaf(b, p, e, np.cross(e, UP), .55, .2, ratio("4E6244", base) * rng.uniform(.8, 1.1), UP)
    return b.done(color=base, mat="Wood")


def cones(seed):
    rng = np.random.default_rng(seed)
    b = Build()
    base = "A08468"
    for k in range(4):
        a, r = around(k, 4, rng), .35 * k
        d = out_of(rng.uniform(0, 6.28), rng.uniform(-.05, .12))
        at = np.array([np.sin(a) * r, .12, np.cos(a) * r])
        q = np.linspace(0, 1, 6)
        tube(b, at + d * q[:, None] * .55, .125 * np.array([.5, 1.05, .95, 1, .7, .2]), 6, [ratio("7A5E45", base) * (1.15 if i % 2 else .75) for i in range(6)])
    return b.done(color=base, mat="Wood")


def stalks(seed, base="B7A57E"):
    """Last year's stems and seed heads, standing out of the snow."""
    rng = np.random.default_rng(seed)
    b = Build()
    c = ratio("9A8762", base)
    for k in range(9):
        a, r = around(k, 9, rng), .55 * np.sqrt(k / 9)
        way, size = out_of(rng.uniform(0, 6.28), rng.uniform(.82, .97)), rng.uniform(1.1, 2.6)
        foot = np.array([np.sin(a) * r, -.2, np.cos(a) * r])
        blade(b, foot, way, size, .06, .2, c * .8, c)
        if k % 3 == 0:  # an umbel
            for j in range(6):
                d = unit(way * .8 + out_of(j * 1.05, .2) * .7)
                leaf(b, foot + way * size * .93, d, np.cross(d, UP), .3, .05, c * 1.05, UP)
        else:
            for j in range(3):
                leaf(b, foot + way * size * (.7 + .1 * j), unit(way + out_of(a + j * 2.2, .2) * .5), np.cross(way, out_of(j, 0)), .24, .07, c * 1.15, UP)
    return b.done(color=base, mat="Grass")


def seedling(seed, tall, wide, skin):
    """A young spruce no higher than a rider, painted with the same boughs as the big ones."""
    t = spruce(seed, 27, 1, wide * 27 / tall, .4, whorl=2.7, each=5, gaps=.1, dead=0)
    b = Build()
    for q in t["boughs"]:
        fringe(b, q, 1, t["rng"], hang=(1.1, .7))
    p = b.done(color="FFFFFF", mat="Grass", skin=skin)
    return dict(p, v=p["v"] * tall / 27)


def beechling(seed):
    """A thin young beech or alder with its first leaves."""
    rng = np.random.default_rng(seed)
    b = Build()
    base = "93A562"
    wood = ratio("6F6759", base)
    for k in range(3):
        way = out_of(around(k, 3, rng), rng.uniform(.8, .93))
        size = rng.uniform(2.4, 3.6)
        blade(b, way * [.15, 0, .15], way, size, .1, .12, wood * .8, wood)
        for j in range(16):
            u = .25 + .75 * j / 16
            a = j * 2.4
            d = unit(way * .4 + out_of(a, .15))
            p = way * size * u
            twig = rng.uniform(.25, .9) * (1.2 - u)
            leaf(b, p + d * twig, d, np.cross(d, UP), .5, .34, ratio(rng.choice(["8FA35A", "7F9450", "9DAF6A"]), base) * rng.uniform(.8, 1.1), unit(UP + d * .4))
            if j % 2:
                blade(b, p, d, twig, .04, 0, wood, wood, 1)
    return b.done(color=base, mat="LeafyGrass")


def sheet(seed, wide, long, rows, ragged, tone):
    """Something flat on the ground whose rim dives under it, so its edge is where the land cuts it.
    rows: how far out each ring lies and how high. tone(ring, spokes): the shades of a ring."""
    rng = np.random.default_rng(seed)
    n = 40
    a = np.linspace(0, 2 * np.pi, n, endpoint=False)
    phase = rng.uniform(0, 6, 3)
    rim = 1 + ragged * (np.sin(a * 2 + phase[0]) + .7 * np.sin(a * 3 + phase[1]) + .6 * np.sin(a * 7 + phase[2]) + rng.uniform(-.5, .5, n))
    v, t = [np.array([[0, rows[0][1], 0]])], [tone(0, 1, rng)]
    for k, (u, y) in enumerate(rows[1:], 1):
        w = u * (1 + (rim - 1) * min(u * 1.2, 1))
        v.append(np.stack([np.sin(a) * w * long, y + rng.uniform(-.02, .02, n), np.cos(a) * w * wide], 1))
        t.append(tone(k, n, rng))
    f = [(0, 1 + k, 1 + (k + 1) % n) for k in range(n)]
    for j in range(len(rows) - 2):
        for k in range(n):
            p, q, r, s = 1 + j * n + k, 1 + j * n + (k + 1) % n, 1 + (j + 1) * n + (k + 1) % n, 1 + (j + 1) * n + k
            f += [(p, r, q), (p, s, r)]
    return np.concatenate(v), f, np.concatenate(t), np.stack([np.sin(a) * rim * long, 0 * a, np.cos(a) * rim * wide], 1), rng


def trodden(seed):
    """Earth that hooves keep bare: pocked, damp in the middle, with sods left standing at its rim."""
    base = "8A7460"
    soils = [ratio(c, base) for c in ("463B30", "52453A", "5E5042", "4C4035")]

    def tone(ring, n, rng):
        return np.array([soils[rng.integers(4)] * rng.uniform(.86, 1.1) * (.9 + .05 * ring) for _ in range(n)])
    v, f, t, rim, rng = sheet(seed, 2.9, 3.6, ((0, .05), (.3, .11), (.55, .06), (.8, .09), (1, -.02), (1.18, -.4)), .17, tone)
    b = Build()
    b.add(v, f, UP, t)
    for k in range(46):
        at = rim[rng.integers(len(rim))] * (rng.uniform(.9, 1.12) if k % 5 else rng.uniform(.5, .85))
        for _ in range(5):
            blade(b, at + rng.normal(0, .17, 3) * [1, 0, 1], out_of(rng.uniform(0, 6.28), rng.uniform(.5, .9)), rng.uniform(.35, .85), .13, .5, ratio("4F6236", base), ratio("7F8C52", base), 1)
    return b.done(color=base, mat="Ground")


def windrow(seed):
    """Snow the wind laid down behind nothing much: long, low, steeper to one side. Its rim takes the
    light as the snow round it does, so that only the swell of it shows."""
    v, f, t, _, _ = sheet(seed, 3.2, 7.5, ((0, 1.05), (.25, .98), (.5, .66), (.75, .26), (1, -.1), (1.15, -.5)), .09, lambda ring, n, rng: np.full((n, 3), 1.0))
    v[:, 2] -= v[:, 1].clip(0) * 1.1  # the crest hangs to the lee
    swell = np.stack([v[:, 0] / 7.5 ** 2 * 1.6, np.ones(len(v)), v[:, 2] / 3.2 ** 2 * 1.6], 1)
    fade = np.clip(1.25 - np.hypot(v[:, 0] / 7.5, v[:, 2] / 3.2), 0, 1)[:, None]
    b = Build()
    b.add(v, f, unit(swell * [1, 0, 1] * fade + UP), t)
    return b.done(color="EEF2F6", mat="Snow")


KINDS = {
    "tussock": lambda: sod(1, 64, .55, 1.9, .9, "B9AE78", "7E8055", "B4A873"),
    "straw": lambda: sod(2, 52, .6, 2.2, 1.3, "C2B484", "857B55", "BBAC7C", heads=(5, "A8966A", 2.6)),
    "meadow": lambda: sod(3, 72, .8, 1.5, .8, "8E9C5C", "617243", "87965A"),
    "hay": lambda: sod(4, 60, .8, 1.8, .7, "8E9C5C", "66774A", "93A062", heads=(9, "A7986C", 2.7)),
    "fern": lambda: fern(5, 9, 2.5, "7F9553", "6C8547"),
    "blueberry": lambda: bush(6, 22, 150, 1.2, 1.0, "86965A", "667C44", "9A6A4C", "6A5B48", size=.27),
    "alpenrose": lambda: bush(7, 12, 170, 1.55, 1.35, "7F8F56", "55703F", "6F8448", "6A5B48", size=.36, blossom=(9, "B0586A")),
    "moss": lambda: moss(8, .95),
    "gentian": lambda: flowers(9, 11, .9, .42, 5, .19, .45, "33489A", "7F92C4", base="7A86A8", leaves=5, long=.34),
    "buttercup": lambda: flowers(10, 12, 1.1, 1.15, 5, .13, .5, "CDAA38", "A8892C", base="B4A060", leaves=4, long=.55),
    "clover": lambda: flowers(11, 14, 1.0, .6, 6, .13, .7, "CBB4BC", "B98A9A", base="B0A49E", leaves=5, long=.32),
    "needles": lambda: litter(12, 3.1, ["5B4735", "66503B", "4D3D2F", "6E5840"], "8A7056", 110, .4, .14),
    "leaves": lambda: litter(13, 2.6, ["7B5F42", "6A5039", "8A6B49", "5C4835"], "A08262", 120, .4, .62, deep=.12),
    "branch": lambda: twigfall(14, 6.0, .16, False),
    "bough": lambda: twigfall(15, 4.6, .13, True),
    "cones": lambda: cones(16),
    "stalks": lambda: stalks(17),
    "seedling": lambda: seedling(18, 3.4, 1.35, "spruce"),
    "seedling2": lambda: seedling(19, 5.0, 1.8, "spruce"),
    "snowling": lambda: seedling(19, 4.6, 1.7, "spruce_snow"),
    "beechling": lambda: beechling(20),
    "rush": lambda: sod(21, 58, .75, 2.5, .3, "76804F", "3F4C2C", "68763F", wisp=.09),
    "earth": lambda: trodden(22),
    "windrow": lambda: windrow(23),
}

if __name__ == "__main__":
    made = {name: make() for name, make in KINDS.items()}
    print(", ".join(f"{name} {len(p['f'])}" for name, p in made.items()))
    pack("Undergrowth", [[[p]] for p in made.values()], reach=(100,))
