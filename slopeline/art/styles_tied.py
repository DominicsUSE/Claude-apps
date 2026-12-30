"""Hair that is wound up and pinned."""
import numpy as np
from hair import guide
from tress import Style, Volume, combed, lock
from styles import CAP_GAP, NAPE, links, pulled, tie


def wound(at, way, wide, high, seed, first=(1, 0, 0), turns=.88, rope=.104, lean=(.0, .0), over=True):
    """A knot of two ropes of hair that wind round one another, from the band out over the widest
    part and in again to the middle of the top, and a thinner one thrown across them. wide, high:
    half its width and half its height at the middle of a rope; lean: how far its top sits to one side."""
    rng = np.random.default_rng(seed)
    way = np.array(way, float) / np.linalg.norm(way)
    a = np.array(first, float) - np.dot(first, way) * way
    a /= np.linalg.norm(a)
    b = np.cross(way, a)
    C = np.array(at, float)
    out = [lock([C - way * high * 1.1, C, C + way * high * .85], wide * 1.25, wide * 1.25, taper=(.8, 1, .8), up=a, tone=.62, rib=0, bed=.5)]

    def coil(turn, down, fat, tone, flat=1.08, swell=0.0, sink=0.0):
        down = np.radians(down)
        r = (wide + swell) * (1 + .06 * np.sin(turn + 1.1)) * np.sin(down)
        d = np.outer(np.cos(turn), a) + np.outer(np.sin(turn), b)
        p = C + d * r[:, None] + np.outer((high + swell) * np.cos(down) + .16 * high * np.sin(turn + .6) - sink, way) + np.outer((1 - np.cos(down)) / 2, a * lean[0] + b * lean[1])
        o = d * (np.sin(down) * high)[:, None] + np.outer(np.cos(down) * wide, way)
        o /= np.linalg.norm(o, axis=1, keepdims=True)
        return lock(p, fat, fat * flat, taper=(1, 1), up=o, tone=tone, root=.86, tip=.98, rib=.09, bed=.5)
    m = 40
    u = np.linspace(0, 1, m)
    # one round close to the band, which the others rest on
    out.append(coil(np.linspace(.5, .5 + 2.3 * np.pi, m), np.interp(u, [0, .15, .85, 1], [126, 120, 116, 104]), rope * np.interp(u, [0, .12, .5, .88, 1], [.5, .9, .95, .9, .4]), .92))
    for k in range(2):
        out.append(coil(np.pi * k + 2 * np.pi * (turns + .1 * k) * u, np.interp(u, [0, .2, .82, 1], [104, 88, 34, 4 + 12 * k]), rope * np.interp(u, [0, .15, .5, .85, 1], [.55, 1, 1.08, 1.02, .72]) * (1 - .08 * k), .97 + .09 * k, sink=.16 * high * np.clip((u - .8) / .2, 0, 1) ** 2))
    if over:  # goes under at both ends
        out.append(coil(np.linspace(2.4, 5.6, m), np.interp(u, [0, .3, .7, 1], [100, 58, 54, 92]), rope * np.interp(u, [0, .2, .5, .8, 1], [.35, .72, .8, .7, .3]), 1.1, .8, swell=rope * .34 * np.sin(np.pi * u) ** .6))
    return out


def wisps(rows, seed, wide=.044, thick=.030):
    """Short strands that got away at the hairline: rows of guide points, thin and a little bent."""
    rng = np.random.default_rng(seed)
    out = []
    for r in rows:
        g = guide(*r)
        out.append(lock(g[:, :3], wide * rng.uniform(.85, 1.15), thick, taper=(.8, 1, .95, .8, .55, .2), tone=rng.uniform(.98, 1.08), rib=.1, root=.9, bed=.3))
    return out


def fan(rows, T, before, seed, k):
    """Hair combed from the hairline to one point, in a single fan from ear to ear, so that no seam
    shows over the forehead. rows: three points each for the right half, the left mirrors them."""
    g = [guide((s * a[0], a[1], .004), (s * b[0], b[1], .028 * k), (s * c[0], c[1], .045 * k), ("at", *(before + [s * .015, 0, 0])), ("at", *T)) for s, half in ((-1, rows[::-1]), (1, rows)) for a, b, c in half]
    thin = np.interp(np.linspace(0, 1, 11), [0, .1, .35, 1], [.25, .6, 1, 1])  # drawn flat at the hairline
    return combed(g, 54, .105, .030 * thin, seed, jitter=.006, length=(1, 1), vary=.12, m=11, taper=(.6, 1, 1.05, 1, .8, .55, .4), bed=.5, root=.88, tip=.85)


def raised(T, way, seed, lift=1.0):
    """The hair of the whole head drawn up, each lock by the shortest way over the skull."""
    unit = lambda q: q / np.linalg.norm(q)
    aim, rows = unit(T - [0, 5.68, -.19]), []
    for phi, el in [(3, 28), (14, 28.5), (28, 28), (40, 24), (50, 15), (57, 2), (64, -10), (84, 1), (97, 1), (108, -14), (118, -30), (135, -39), (155, -44), (177, -46)]:
        a, e = np.radians(phi), np.radians(el)
        d = np.array([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)])
        over = [unit((1 - t) * d + t * aim) for t in (.32, .66)]
        rows.append([(phi, el)] + [(np.degrees(np.arctan2(q[0], -q[2])), np.degrees(np.arcsin(q[1])) - 4.5 * (phi > 40)) for q in over])
    return fan(rows, T, T - np.asarray(way) * .035, seed, lift)


def swept(T, seed, lift=1.0):
    """The hair of the whole head drawn low to the nape: from the front it goes back over the ears,
    never under them, and down behind them."""
    rows = [((3, 28), (60, 45), (118, 22)), ((14, 28.5), (66, 38), (119, 15)), ((28, 28), (72, 30), (120, 9)), ((40, 24), (78, 24), (121, 4)), ((50, 15), (83, 18), (122, 0)),
            ((57, 2), (84, 12), (122, -4)), ((64, -10), (83, 7), (123, -8)), ((84, 1), (104, 1), (127, -13)), ((97, 1), (112, -4), (132, -17)), ((108, -14), (121, -17), (141, -23)),
            ((118, -30), (133, -30), (150, -31)), ((135, -39), (146, -37), (158, -35)), ((155, -44), (163, -41), (169, -37)), ((177, -46), (178, -43), (179, -38))]
    return fan(rows, T, T + [0, .01, -.04], seed, lift)


def bun():
    """A top knot. Under a cap the knot is worn low and sits in the opening at the back; under other
    hats it lies flat on the nape, and under a helmet it is folded away."""
    flat = lambda k: Volume([(0, 90, .05 * k), (0, 35, .024), (180, 60, .05 * k), (180, 20, .036 * k), (180, -35, .014), (90, 40, .036 * k), (-90, 40, .034 * k), (110, 0, .02), (-110, 0, .02)], soft=.10, seed=21)
    loose = lambda n=4: wisps([[(47, 19, .01), (49, 10, .03), (55, -6, .05), (60, -24, .055), (61, -42, .045), (57, -54, .03)], [(56, 4, .012), (61, -8, .03), (65, -22, .036), (68, -36, .02)],
                           [(-49, 17, .01), (-52, 8, .03), (-57, -6, .045), (-59, -20, .045), (-55, -33, .03)],
                           [(150, -38, .012), (153, -45, .015), (158, -50, .012), (165, -54, .008)]][:n], 5)
    band = "8C5A6B"
    T, way = np.array([.005, 6.165, .055]), np.array([.03, .95, .29])
    way = way / np.linalg.norm(way)
    top = dict(hair=Style(flat(1), raised(T + way * .02, way, 71) + loose() + wound(T + way * .122, way, .156, .100, 7, first=(1, 0, .3), lean=(.016, .01), rope=.110), fill=.016),
               tails=[dict(name="Tie", role="tie", hair=tie(T + way * .012, way, .078, .046), budget=(200, 50), pivot=T, opts=dict(color=band))])
    # Through the opening of a cap: the neck of the knot is as narrow as the opening asks
    T2, way2 = CAP_GAP + [0, 0, -.02], np.array([0, .06, 1.0])
    C2 = CAP_GAP + [.004, .0, .084]
    chain = links([T2, C2, C2 + [0, 0, .09]], 3)
    cap = dict(hair=Style(flat(.8), pulled(CAP_GAP + [0, .02, -.03], 62, .5) + loose(3)), tails=[
        dict(name="TailBun", hair=Style(None, wound(C2, way2, .128, .062, 8, first=(0, 1, 0), rope=.092), size=.011, fill=.014), budget=(1200, 260), pivot=T2, opts=dict(map="over_strands", chain=chain, loose=.12)),
        dict(name="Tie", role="tie", hair=tie(T2, way2, .055, .036), budget=(200, 50), pivot=T2, opts=dict(color=band, chain=chain, link=1))])
    way3 = np.array([0, -.22, 1.0])
    low = dict(hair=Style(flat(.7), swept(NAPE + [0, 0, .015], 73, .7) + loose(3) + wound(NAPE + [.006, -.076, .036], way3, .106, .045, 9, first=(0, 1, 0), rope=.080), fill=.016))
    lid = dict(hair=Style(flat(.7), swept(NAPE + [0, 0, .02], 73, .7) + wound(NAPE + [.004, -.030, .022], (0, -.12, 1.0), .092, .032, 10, first=(0, 1, 0), rope=.070), fill=.016))
    return {"open": top, "cap": cap, "hat": low, "lid": lid}
