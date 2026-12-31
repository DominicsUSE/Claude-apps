"""Hair that has grown: Messy to the collar, Waves past the shoulders."""
from copy import copy
import numpy as np
from human import above_hat
from hair import CORE, G, guide, polar, press, scalp, spline
from styles import CAP_GAP, NAPE, links, tucked
from tress import Fit, Style, Volume, combed, lock

SIZE = .013
SOFT = (.55, 1, 1.05, 1, .9, .66, .26)  # a lock that ends blunt enough to read as hair and not as a thorn


def piece(points, wide, thick, seed, parts=3, fan=.55, m=10, tone=1.0, roll=9, bed=.42, taper=SOFT, loose=.012):
    """A strand of hair as it hangs: one broad lock and beside it narrower ones that keep to its path
    and come apart towards the end, each as long as it happens to be."""
    rng = np.random.default_rng(seed)
    g = guide(*points)
    run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(g[:, :3], axis=0), axis=1))]
    u = np.linspace(0, 1, m)
    path = press(spline(g[:, :3], m), np.interp(u, run / run[-1], g[:, 3]))
    t = np.gradient(path, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    n = scalp().gap(path)[1]
    side = np.cross(t, n)
    side /= np.linalg.norm(side, axis=1, keepdims=True)
    tone = tone * rng.uniform(.94, 1.06)
    out = [lock(path, wide, thick, tone=tone, roll=roll * rng.uniform(-1, 1), bed=bed, taper=taper, seed=seed)]
    order = rng.permutation(parts - 1) if parts > 1 else []
    for i in range(parts - 1):
        s = (-1) ** i * (1 - .35 * (i > 1))
        end = [.80, 1.0, .72][order[i] % 3] * rng.uniform(.95, 1.03)
        k = np.linspace(0, min(end, 1) * (m - 1), m)
        at = lambda a: np.stack([np.interp(k, np.arange(m), a[:, c]) for c in range(3)], 1)
        w = k / (m - 1)
        off = s * wide * (.30 + fan * w ** 1.6 * rng.uniform(.6, 1.25)) + np.sin(w * rng.uniform(4, 7) + rng.uniform(0, 6)) * loose * w
        up = thick * (.18 + .25 * rng.uniform(-1, 1) * w)
        q = at(path) + at(side) * off[:, None] + at(n) * up[:, None]
        out.append(lock(q, wide * rng.uniform(.46, .62), thick * rng.uniform(.7, .9), tone=tone * rng.uniform(.95, 1.07), roll=roll * 1.6 * rng.uniform(-1, 1), bed=bed, taper=taper, seed=seed + i + 1))
    return out


def pieces(rows, wide, thick, seed, **kw):
    rng = np.random.default_rng(seed)
    out = []
    for i, r in enumerate(rows):
        out += piece(r, wide * rng.uniform(.85, 1.2), thick * rng.uniform(.88, 1.12), seed * 100 + i * 7, **kw)
    return out


class Under(Style):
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

    def mesh(self, near, far, under=None, soften=1):
        return super().mesh(near, far, self.fit, soften)


class Low(Fit):
    """A fit for headwear that comes a little below the line all hats sit on: a cuff, a brim. Hair may
    only spring back once it is clear of that too."""

    def limit(self, p):
        return self.room(p) + self.spring * np.maximum(-.045 - self.rim(p), 0) ** 1.15


def opening(at, size, visor, room=0.0, brow=.03):
    """Hair shows in the opening of a cap: where it is left standing, and how far it may swell there.
    brow: a fringe keeps this much more of its body as soon as it is clear of the rim. visor: at what
    angle its ends are, where hair has to lie closer."""
    at, size = np.array(at), np.array(size)
    inside = lambda p, k: np.linalg.norm((p - at) / (size * k), axis=1)

    def left(p):
        under, front = np.maximum(-.015 - above_hat(p), 0), np.clip(-p[:, 2] / .15 - 2.3, 0, 1)
        ends = np.clip(2 - np.abs(np.abs(polar(p)[0]) - visor) / 7, 0, 1) * np.clip(4 - under / .06, 0, 1)
        return .02 + room * np.clip(2 - 2 * inside(p, .6), 0, 1) + brow * np.clip((under - .01) / .04, 0, 1) * front - .62 * under ** 1.15 * ends
    return dict(bare=lambda p: inside(p, 1) < 1, room=left)

BEHIND = opening(CAP_GAP, (.33, .19, .3), 57, .03)
BEFORE = opening((0, 5.98, -.62), (.33, .15, .3), 120)  # a cap worn backwards has it over the brow

# ------------------------------------------------------------------ Messy

def messy():
    """Grown out: from a loose part it falls across the brow and over one ear, is pushed back behind the
    other, lies in layers down the back and turns out where it meets the neck."""
    vol = Volume([(0, 90, .09), (0, 70, .09), (0, 40, .055), (50, 50, .065), (-50, 50, .075), (180, 74, .09), (180, 50, .075), (180, 25, .065), (180, 0, .05), (180, -35, .025),
                  (75, 40, .05), (70, 20, .04), (-70, 30, .05), (95, 20, .045), (-95, 15, .05), (125, 20, .055), (-125, 20, .055), (125, -20, .03), (-125, -20, .035), (62, 5, .018), (-62, 5, .018)], soft=.06, seed=6)
    # Underneath: close to the neck, turned out at the ends
    p = pieces([[(110, 24, .05), (116, 0, .06), (122, -22, .05), (129, -36, .05), (139, -45, .08)],
                [(134, 24, .06), (137, -2, .07), (141, -26, .055), (145, -43, .055), (153, -53, .11)],
                [(154, 24, .06), (156, -4, .07), (158, -28, .055), (161, -46, .06), (170, -60, .125)],
                [(172, 24, .06), (173, -4, .07), (174, -27, .055), (177, -42, .055), (185, -52, .10)],
                [(188, 24, .06), (188, -4, .07), (189, -28, .055), (191, -46, .06), (201, -60, .135)],
                [(207, 24, .06), (204, -2, .07), (202, -26, .055), (202, -41, .055), (210, -50, .10)],
                [(224, 24, .06), (219, -2, .07), (215, -27, .055), (213, -44, .06), (219, -57, .125)],
                [(242, 24, .06), (237, 0, .07), (231, -25, .055), (227, -40, .055), (226, -51, .10)],
                [(256, 20, .055), (250, -4, .065), (244, -22, .055), (238, -33, .055), (231, -42, .08)]], .21, .052, 21, tone=.93, parts=3, fan=.24)
    # Pushed back behind the ear, from the part to the neck
    p += pieces([[(26, 40, .045), (46, 32, .055), (64, 18, .05), (84, 8, .045), (104, -3, .06), (115, -22, .06)],
                 [(22, 58, .09), (50, 47, .09), (74, 30, .075), (95, 13, .065), (112, -8, .065), (124, -28, .055)],
                 [(34, 74, .11), (68, 60, .115), (90, 40, .105), (106, 18, .095), (119, -6, .085), (130, -26, .09)]], .18, .055, 22)
    # Over the other ear
    p += pieces([[(-22, 46, .08), (-44, 32, .08), (-56, 14, .055), (-62, -4, .045), (-63, -21, .04)],
                 [(-18, 64, .12), (-50, 48, .115), (-69, 26, .095), (-78, 4, .095), (-80, -14, .105)],
                 [(-40, 76, .125), (-74, 56, .13), (-88, 32, .115), (-96, 8, .11), (-104, -12, .115)],
                 [(-80, 78, .125), (-100, 54, .125), (-108, 28, .115), (-114, 2, .11), (-121, -19, .095)]], .19, .058, 23)
    # Down the back in uneven layers
    p += pieces([[(90, 80, .11), (112, 56, .12), (122, 30, .115), (131, 6, .10), (141, -14, .10)],
                 [(40, 84, .11), (140, 62, .115), (143, 34, .11), (150, 6, .10), (161, -22, .09)],
                 [(0, 84, .11), (168, 64, .12), (166, 38, .12), (170, 12, .11), (180, -9, .11)],
                 [(0, 82, .11), (194, 64, .115), (190, 36, .11), (190, 8, .10), (196, -27, .09)],
                 [(-60, 82, .11), (222, 60, .12), (214, 34, .12), (211, 8, .11), (214, -12, .11)],
                 [(-80, 80, .11), (244, 58, .115), (236, 32, .11), (230, 6, .10), (227, -22, .09)]], .22, .062, 24)
    # Shorter ones on top of those, that lift at the ends
    p += pieces([[(60, 84, .12), (126, 66, .145), (128, 46, .145), (134, 26, .14), (143, 11, .145)],
                 [(-10, 86, .12), (180, 70, .15), (181, 50, .155), (184, 30, .145), (193, 14, .155)],
                 [(20, 84, .12), (156, 66, .145), (156, 44, .145), (152, 22, .135), (145, 4, .145)],
                 [(-70, 82, .12), (236, 64, .145), (228, 44, .145), (223, 24, .135), (220, 5, .145)]], .16, .055, 26, parts=2)
    # Across the brow: close to the forehead, each to its own length
    p += pieces([[(150, 82, .11), (40, 72, .125), (42, 52, .105), (46, 33, .07), (53, 13, .045), (60, -8, .045)],
                 [(150, 84, .11), (24, 70, .135), (28, 50, .12), (34, 33, .08), (42, 17, .05), (51, 3, .045)],
                 [(160, 84, .11), (10, 68, .145), (11, 50, .13), (13, 34, .085), (18, 16, .055), (28, -1, .045)],
                 [(170, 82, .11), (2, 66, .15), (0, 48, .135), (0, 33, .085), (5, 18, .055), (14, 7, .045)],
                 [(-170, 82, .11), (-6, 68, .15), (-10, 50, .135), (-13, 34, .085), (-14, 18, .055), (-9, 5, .045)],
                 [(-165, 82, .11), (-16, 68, .15), (-21, 50, .135), (-27, 33, .085), (-34, 15, .055), (-46, -4, .05)],
                 [(-150, 82, .11), (-28, 70, .14), (-35, 50, .12), (-43, 32, .085), (-50, 13, .055), (-55, -6, .045)]], .18, .046, 25, fan=.36)
    hair = Style(vol, p, size=SIZE, fill=.04)
    return {"open": dict(hair=hair), "cap": dict(hair=Under(hair, Fit(spring=.7, **BEHIND))), "hat": dict(hair=Under(hair, Low(spring=.65, **BEFORE)))}

# ------------------------------------------------------------------ Waves

def swell(path, seed, size=.062, start=5.95):
    """Bends a path into loose waves. Where the crests lie depends on how high one is and on which
    side of the head, so neighbours lie into each other, but no two swing equally far or in step."""
    rng = np.random.default_rng(seed)
    y, a = path[:, 1], np.arctan2(path[:, 0], -(path[:, 2] + .1))
    h = np.linspace(4.0, 6.0, 81)
    long = np.interp(h, [4.1, 4.7, 5.2, 5.7], [.74, .66, .62, .70])  # from crest to crest
    turns = np.r_[0, np.cumsum(np.diff(h) / long[1:])]
    beat = 2 * np.pi * np.interp(y, h, turns) + 1.2 * np.sin(2 * a + .7) + .7 * np.sin(3 * a - 1.1) + rng.uniform(-.45, .45)
    amp = size * rng.uniform(.75, 1.3) * np.interp(y, [4.15, 4.6, 5.3, start - .3, start], [.8, 1.05, 1, .5, 0])
    out = np.stack([path[:, 0], 0 * y, path[:, 2] + .12], 1)
    out /= np.maximum(np.linalg.norm(out, axis=1, keepdims=True), 1e-6)
    side = np.cross(out, [0, 1.0, 0])
    deep = rng.uniform(-.014, .018) * np.interp(y, [4.5, 5.0, start, start + .2], [.3, 1, .8, 0])
    return path + side * (np.sin(beat) * amp)[:, None] + out * (np.cos(beat + .5) * amp * .6 + deep)[:, None], beat


def flowing(rows, count, wide, thick, seed, size=.062, ends=(.88, 1.06), m=26, vary=.18, jitter=.014, tone=1.0, turn=16, taper=(.6, .95, 1, 1.05, 1.05, 1, .8, .28), start=5.95, bed=.4, **kw):
    """`count` waving locks between rows of guide points, side by side."""
    rng = np.random.default_rng(seed)
    g = np.array(rows)
    out = []
    for k in range(count):
        x = np.clip((k + .5 + rng.uniform(-.2, .2)) / count, 0, 1) * (len(g) - 1)
        i = min(int(x), len(g) - 2)
        c = g[i] * (1 - (x - i)) + g[i + 1] * (x - i)
        c[1:, :3] += rng.normal(size=(len(c) - 1, 3)) * jitter * np.linspace(.3, 1.3, len(c) - 1)[:, None]
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(c[:, :3], axis=0), axis=1))]
        u = np.linspace(0, 1, m) * min(rng.uniform(*ends), 1.12)
        p = spline(c[:, :3], 80)
        way = p[-1] - p[-4]
        s = np.linspace(0, 1, 80)
        p = np.stack([np.interp(u, np.r_[s, 1.15], np.r_[p[:, j], p[-1, j] + way[j] * .15 * 79 / 3]) for j in range(3)], 1)
        p = press(p, np.maximum(np.interp(np.minimum(u, 1), run / run[-1], c[:, 3]), .004))
        p, beat = swell(p, seed * 31 + k, size, start)
        w = wide * rng.uniform(1 - vary, 1 + vary)
        out.append(lock(p, w, thick * rng.uniform(.88, 1.12), taper=taper, tone=tone * rng.uniform(.93, 1.07), roll=turn * np.sin(beat + rng.uniform(-.5, .5)) * np.interp(p[:, 1], [5.4, 5.8], [1, 0]), bed=bed, seed=seed + k, **kw))
    return out


def lengths(seed=45):
    """The long lengths under the upper hair: one down the back, one in front of each shoulder. They
    begin well inside it and bend but a little, so there is no place where one ends and the other starts."""
    A = lambda x, y, z: ("at", x, y, z)
    made = lambda name, rows, count, wide, thick, seed, chain, budget, **kw: dict(name=name, budget=budget, pivot=np.array(chain[0], float), opts=dict(map="over_strands", chain=links(chain, len(chain)), loose=.35),
        hair=Style(None, flowing(G(*rows), count, wide, thick, seed, taper=(.45, .85, 1, 1.05, 1.05, .96, .7, .2), **kw), size=SIZE, fill=.04))
    back = [(A(-.29, 5.42, .14), A(-.35, 5.14, .28), A(-.40, 4.86, .42), A(-.40, 4.58, .52), A(-.35, 4.36, .565)),
            (A(-.18, 5.42, .22), A(-.21, 5.10, .38), A(-.24, 4.82, .495), A(-.24, 4.52, .575), A(-.21, 4.24, .605)),
            (A(.00, 5.42, .26), A(.00, 5.08, .42), A(.00, 4.80, .535), A(.00, 4.48, .60), A(.01, 4.18, .625)),
            (A(.18, 5.42, .22), A(.21, 5.10, .38), A(.24, 4.82, .495), A(.25, 4.52, .575), A(.22, 4.23, .605)),
            (A(.29, 5.42, .14), A(.35, 5.14, .28), A(.40, 4.86, .42), A(.41, 4.58, .52), A(.36, 4.34, .565))]
    leftward = [(A(-.36, 5.40, -.38), A(-.375, 5.10, -.455), A(-.39, 4.84, -.545), A(-.385, 4.58, -.63), A(-.37, 4.34, -.665)),
                (A(-.42, 5.40, -.28), A(-.46, 5.10, -.37), A(-.48, 4.84, -.49), A(-.47, 4.56, -.60), A(-.45, 4.28, -.645)),
                (A(-.44, 5.40, -.18), A(-.49, 5.12, -.26), A(-.54, 4.86, -.41), A(-.55, 4.60, -.545), A(-.52, 4.36, -.60))]
    rightward = [(A(.37, 5.38, -.36), A(.385, 5.10, -.44), A(.40, 4.84, -.54), A(.40, 4.62, -.62), A(.385, 4.46, -.65)),
                 (A(.43, 5.38, -.24), A(.48, 5.10, -.33), A(.51, 4.84, -.46), A(.51, 4.62, -.56), A(.49, 4.44, -.62))]
    return [made("Tail", back, 9, .23, .072, seed, [(0, 5.36, .30), (0, 5.10, .46), (0, 4.86, .51), (0, 4.6, .56), (0, 4.36, .60), (0, 4.16, .62)], (1150, 260)),
            made("TailL", leftward, 6, .17, .062, seed + 1, [(-.42, 5.34, -.30), (-.45, 5.08, -.38), (-.475, 4.82, -.50), (-.475, 4.56, -.60), (-.45, 4.30, -.64)], (700, 170), ends=(.76, 1.1)),
            made("TailR", rightward, 4, .17, .060, seed + 2, [(.41, 5.32, -.31), (.44, 5.08, -.39), (.465, 4.84, -.50), (.46, 4.62, -.59), (.44, 4.44, -.63)], (560, 140), ends=(.76, 1.12))]


def gathered(seed):
    """Every lock drawn back flat over the ears and down to the nape."""
    at, out = NAPE + [0, 0, .015], []
    rows = [[(6, 34), (62, 46), (112, 30), (146, -4)], [(24, 29), (62, 36), (106, 20), (141, -12)], [(40, 25), (68, 27), (102, 12), (136, -19)], [(51, 13), (70, 18), (100, 6), (131, -25)],
            [(60, 0), (75, 10), (99, 1), (127, -30)], [(108, -12), (118, -20), (134, -31), (150, -37)], [(120, -33), (130, -37), (143, -40), (158, -42)], [(152, -45), (158, -45), (164, -45), (170, -44)]]
    for s in (-1, 1):
        g = G(*[((s * a[0], a[1], .004), (s * b[0], b[1], .02), (s * c[0], c[1], .026), (s * d[0], d[1], .03), ("at", *(at + [s * .012, 0, 0]))) for a, b, c, d in rows])
        out += combed(g, 17, .10, .026, seed + s, jitter=.006, length=(1, 1), vary=.12, m=11, taper=(.5, 1, 1.05, 1, .8, .6, .45), bed=.5, root=.88, tip=.85)
    return out


def waves():
    """Long and loose, from a soft part a little off the middle. The upper hair reaches the shoulders;
    longer lengths come out from under it, down the back and in front of both shoulders, and swing."""
    A = lambda x, y, z: ("at", x, y, z)
    vol = Volume([(0, 90, .09), (0, 60, .06), (12, 40, .03), (12, 62, .05), (45, 45, .055), (-30, 45, .06), (-55, 40, .065), (180, 60, .085), (180, 25, .08), (180, -10, .075), (180, -40, .055),
                  (80, 40, .065), (-80, 40, .065), (80, 20, .07), (-80, 20, .07), (90, 0, .08), (-90, 0, .08), (125, 10, .08), (-125, 10, .08), (125, -25, .06), (-125, -25, .06), (62, 0, .02), (-62, 0, .02)], soft=.07, seed=8)
    # Each row runs from the part down to where the upper hair ends
    right = G(((11, 37, .006), (28, 45, .04), (49, 37, .055), (63, 13, .07), A(.39, 5.40, -.39), A(.405, 5.12, -.47), A(.42, 4.88, -.53)),
              ((12, 45, .012), (42, 51, .07), (66, 33, .08), (77, 4, .10), A(.46, 5.36, -.31), A(.49, 5.08, -.38), A(.50, 4.86, -.46)),
              ((14, 53, .014), (60, 53, .08), (83, 30, .09), (89, 2, .11), A(.50, 5.36, -.20), A(.53, 5.12, -.28), A(.53, 4.88, -.43)),
              ((16, 64, .018), (82, 56, .09), (100, 30, .10), (103, 0, .115), A(.495, 5.34, -.06), A(.53, 5.10, -.13), A(.545, 4.90, -.32)))
    left = G(((8, 37, .006), (-12, 45, .045), (-38, 40, .06), (-58, 18, .075), A(-.38, 5.44, -.41), A(-.405, 5.16, -.48), A(-.42, 4.88, -.55)),
             ((9, 45, .012), (-24, 53, .08), (-56, 38, .09), (-74, 9, .10), A(-.455, 5.40, -.32), A(-.49, 5.12, -.38), A(-.50, 4.84, -.48)),
             ((11, 53, .014), (-46, 57, .095), (-76, 37, .10), (-87, 8, .11), A(-.50, 5.38, -.18), A(-.53, 5.10, -.21), A(-.55, 4.90, -.27)),
             ((14, 64, .018), (-74, 61, .095), (-98, 35, .10), (-103, 3, .115), A(-.49, 5.34, -.02), A(-.52, 5.08, .05), A(-.535, 4.91, .13)))
    back = G(((16, 66, .02), (92, 60, .095), (110, 31, .105), (113, 1, .115), A(.47, 5.32, .06), A(.505, 5.08, .13), A(.505, 4.86, .30)),
             ((20, 74, .03), (120, 64, .11), (131, 33, .11), (133, 0, .115), A(.35, 5.30, .26), A(.36, 5.02, .375), A(.37, 4.70, .48)),
             ((60, 82, .05), (152, 66, .115), (155, 35, .115), (156, 2, .12), A(.18, 5.28, .37), A(.18, 5.00, .465), A(.17, 4.76, .525)),
             ((170, 86, .06), (180, 66, .12), (180, 35, .12), (180, 2, .12), A(.0, 5.28, .40), A(.0, 5.00, .50), A(.0, 4.68, .565)),
             ((-80, 82, .05), (-154, 66, .115), (-156, 35, .115), (-157, 2, .12), A(-.18, 5.28, .37), A(-.18, 5.00, .465), A(-.17, 4.72, .54)),
             ((-20, 74, .03), (-122, 64, .11), (-132, 33, .11), (-134, 0, .115), A(-.35, 5.30, .26), A(-.36, 5.02, .375), A(-.37, 4.76, .455)),
             ((14, 66, .02), (-90, 63, .10), (-110, 33, .105), (-113, 1, .115), A(-.46, 5.32, .08), A(-.49, 5.06, .17), A(-.50, 4.86, .27)))
    # Behind the visible locks a plain layer, so that one never looks through to the neck
    low = [((s * a, 14, .05), (s * a, -12, .055), A(s * x, 5.30, z), A(s * x * 1.05, 5.12, z * 1.06), A(s * x * 1.09, y, z * 1.14)) for s, a, x, z, y in
           [(1, 72, .40, -.33, 5.02), (1, 90, .44, -.18, 4.91), (1, 106, .445, -.02, 4.89), (1, 118, .42, .10, 4.90), (1, 138, .28, .25, 4.93), (1, 160, .13, .33, 4.9), (1, 180, 0, .35, 4.9),
            (-1, 160, .13, .33, 4.9), (-1, 138, .28, .25, 4.93), (-1, 118, .40, .10, 4.93), (-1, 106, .435, -.02, 4.92), (-1, 90, .44, -.18, 4.94), (-1, 72, .40, -.33, 5.02)]]
    p = flowing(G(*low), 17, .27, .055, 41, size=.02, ends=(.95, 1.02), tone=.88, taper=(.7, 1, 1, 1, 1, 1, .7), m=14)
    p += flowing(right, 8, .20, .066, 42, ends=(.88, 1.04))
    p += flowing(left, 8, .20, .066, 43, ends=(.84, 1.1))
    p += flowing(back, 12, .23, .070, 44, ends=(.82, 1.1))
    # A thin strand on either side that has come loose by the face
    p += flowing(G(((9, 47, .02), (-26, 47, .10), (-47, 27, .105), (-57, 3, .085), A(-.365, 5.36, -.47), A(-.36, 5.14, -.545), A(-.395, 4.98, -.575)),
                   ((9, 50, .02), (-28, 50, .10), (-50, 30, .105), (-60, 5, .09), A(-.38, 5.36, -.455), A(-.385, 5.12, -.53), A(-.42, 4.92, -.57))), 2, .085, .045, 45, size=.05)
    strand = guide((11, 48, .02), (38, 46, .085), (58, 24, .09), (64, 0, .085), A(.385, 5.32, -.44), A(.38, 5.10, -.52), A(.405, 4.95, -.56))
    p += flowing([strand, strand], 1, .09, .045, 46, size=.055)
    top = Style(vol, p, size=SIZE, fill=.04)
    # Under a helmet it is gathered low, folded up and pinned, so that nothing hangs out
    flat = Volume([(0, 90, .03), (12, 50, .012), (0, 35, .018), (180, 60, .035), (180, 20, .035), (180, -35, .016), (90, 40, .03), (-90, 40, .03), (110, 0, .024), (-110, 0, .024)], soft=.09, seed=9)
    return {"open": dict(hair=top, tails=lengths(), budget=(2700, 600)),
            "cap": dict(hair=Under(top, Fit(spring=.8, **BEHIND)), tails=lengths(), budget=(2300, 500)),
            "hat": dict(hair=Under(top, Low(spring=.9, **BEFORE)), tails=lengths(), budget=(2300, 500)),
            "lid": dict(hair=Style(flat, gathered(47) + tucked(NAPE + [0, 0, .015], 48), size=SIZE))}
