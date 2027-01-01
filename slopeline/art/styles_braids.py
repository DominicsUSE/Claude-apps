"""Braided hair: one builder for a three-strand weave, and the styles made of it."""
import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
from scipy.spatial import cKDTree
import make as mk
from hair import CORE, LINE, guide, hairline, scalp, smooth, spline
from heads import step
from human import above_hat
from tress import GRAIN, Style, Volume, combed, lock
from styles import CAP_GAP, links, tie
from styles_curly import fronted

FINE = .0105  # studs between two samples along a strand: it winds too tightly for the usual step


def along(path, gap=FINE):
    """A curve through points with evenly spaced samples, and its direction."""
    p = spline(path, max(int(np.linalg.norm(np.diff(spline(path, 60), axis=0), axis=1).sum() / gap), 8))
    t = np.gradient(p, axis=0)
    return p, t / np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)


def weave(path, size, up, pitch=2.5, phase=0.0, tone=1.0, seed=0, fat=1.0, start=1.0):
    """Three strands that pass over and under each other along a path. size: half its width, along
    the path; up: which way its flat face looks, along the path; pitch: length of one full turn in
    widths, so a braid that gets thinner gets finer too. Returns the three locks."""
    rng = np.random.default_rng(seed)
    C, t = along(path)
    m = len(C)
    u = np.linspace(0, 1, m)
    r = np.interp(u, np.linspace(0, 1, np.size(size)), np.atleast_1d(size))
    up = np.atleast_2d(np.asarray(up, float))
    n = np.stack([np.interp(u, np.linspace(0, 1, len(up)), up[:, k]) for k in range(3)], 1)
    n = smooth(n, 6)
    n -= (n * t).sum(1, keepdims=True) * t
    n /= np.linalg.norm(n, axis=1, keepdims=True)
    side = np.cross(t, n)
    ds = np.linalg.norm(np.diff(C, axis=0), axis=1)
    turn = 2 * np.pi * np.r_[0, np.cumsum(ds / (pitch * 2 * (r[1:] + r[:-1]) / 2))] + phase
    out = []
    for k in range(3):
        a = turn + 2 * np.pi * k / 3
        p = C + side * (np.sin(a) * .54 * r)[:, None] + n * (np.sin(2 * a) * .33 * r)[:, None]
        way = np.gradient(p, axis=0)
        way /= np.linalg.norm(way, axis=1, keepdims=True)
        lean = np.radians(48) * np.cos(a)  # the back of a strand turns with it round the edge of the braid
        b = side * np.cos(lean)[:, None] + n * np.sin(lean)[:, None]
        b -= (b * way).sum(1, keepdims=True) * way
        b /= np.linalg.norm(b, axis=1, keepdims=True)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))]
        own = rng.uniform(.95, 1.05)
        out.append(dict(p=p, t=way, n=b, s=np.cross(way, b), a=r * .50 * fat * rng.uniform(.96, 1.04), b=r * .40 * fat, tone=tone * own * (.97 + .07 * np.abs(np.sin(2 * a))), u=run,
                        rib=np.full(m, .10), beat=np.full(m, rng.uniform(1.2, 1.7)), ph=np.full(m, rng.uniform(0, 6.28)), off=np.full(m, rng.uniform(0, 1))))
    return out


def until(strand, P, at, more=0.0, last=True):
    """The part of a strand of a weave along P up to a point of it, or from there on when last is
    false, and how many studs more."""
    i = np.linalg.norm(P - np.asarray(at), axis=1).argmin() + int(round(more / FINE))
    return {k: x[:i] if last else x[i:] for k, x in strand.items()}


def tuft(at, way, up, r, long, seed, count=6, flare=1.25):
    """The loose end below a band: a small brush that opens a little and closes again."""
    rng = np.random.default_rng(seed)
    way = np.array(way) / np.linalg.norm(way)
    a = np.array(up, float) - np.dot(up, way) * way
    a /= np.linalg.norm(a)
    b = np.cross(way, a)
    out = [lock([at - way * .02, at + way * long * .35, at + way * long * .7], r * 1.5, r * 1.3, taper=(.7, 1.1, 1, .5), up=a, tone=.92, rib=0, bed=.5)]
    for k in range(count):
        th = 2 * np.pi * (k + rng.uniform(-.2, .2)) / count
        o = a * np.cos(th) + b * np.sin(th)
        end = long * rng.uniform(.8, 1.08)
        p = [at - way * .02 + o * r * .35, at + way * end * .3 + o * r * .62 * flare, at + way * end * .68 + o * r * .58 * flare, at + way * end + o * r * .16 + b * rng.uniform(-.2, .2) * r]
        out.append(lock(p, r * 1.15, r * .72, taper=(.8, 1, 1.05, .9, .62, .14), up=o, tone=rng.uniform(.96, 1.08), root=.88, bed=.45))
    return out


def even(rows, n=8):
    """Guides with any number of points, each brought to n evenly spaced ones."""
    out = []
    for r in rows:
        g = guide(*r)
        s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(g[:, :3], axis=0), axis=1))]
        out.append(np.c_[spline(g[:, :3], n), np.interp(np.linspace(0, s[-1], n), s, g[:, 3])])
    return out


def dots(lines):
    """Lines on the scalp as a tree of directions seen from the middle of the skull."""
    d = np.concatenate([np.asarray(l, float) for l in lines]) - CORE
    return cKDTree(d / np.linalg.norm(d, axis=1, keepdims=True))


class Parted(Volume):
    """Hair that lies down to the skin at its partings as it does at the hairline."""

    floor = .85

    def __init__(self, points, part, near=.10, deep=1.0, **kw):
        """part: points along the parting; deep: how far down it lies there, along the line: 1 is to the skin, less is a furrow."""
        super().__init__(points, **kw)
        ph, el = np.radians(np.meshgrid(np.arange(-180, 181), np.arange(-90, 91), indexing="ij"))
        d = np.stack([np.sin(ph) * np.cos(el), np.sin(el), -np.cos(ph) * np.cos(el)], -1)
        far, k = dots([part]).query(d.reshape(-1, 3))
        x = np.clip(far.reshape(ph.shape) * .47 / near, 0, 1)
        low = .008 + (self.high - .008) * (1 - np.interp(k / (len(part) - 1), np.linspace(0, 1, np.size(deep)), np.atleast_1d(deep)).reshape(ph.shape))
        self.grid = np.minimum(self.grid, low + (self.high - low) * np.sqrt(1 - (1 - x) ** 2))


def tidied(v, f):
    """A cut mesh without slivers, each drawn together along its shortest side so that no hole is
    left, and without the crumbs that a cut leaves lying."""
    v = v.copy()
    for _ in range(6):
        _, first, key = np.unique(np.round(v * 4000).astype(np.int64), axis=0, return_index=True, return_inverse=True)
        key = key.ravel()
        v = v[first][key]
        k = key[f]
        f = f[(k[:, 0] != k[:, 1]) & (k[:, 1] != k[:, 2]) & (k[:, 2] != k[:, 0])]
        thin = f[np.linalg.norm(np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]]), axis=1) < 1e-6]
        if not len(thin):
            break
        for t in thin:
            i = min(range(3), key=lambda i: np.linalg.norm(v[t[i]] - v[t[i - 1]]))
            v[key == key[t[i]]] = v[t[i - 1]]
    k, m = key[f], len(f)  # what holds on to the rest by a corner only is a crumb too
    side, many = np.unique(np.sort(np.concatenate([k[:, [0, 1]], k[:, [1, 2]], k[:, [2, 0]]]), 1), axis=0, return_inverse=True, return_counts=True)[1:]
    pair = np.argsort(side.ravel(), kind="stable")
    pair = pair[many[side.ravel()[pair]] == 2].reshape(-1, 2) % m
    body = connected_components(coo_matrix((np.ones(len(pair)), pair.T), shape=(m, m)), directed=False)[1]
    return v, f[np.bincount(body)[body] > .02 * m]


def parted(level, lines, wide=.0065, deep=.05):
    """Partings cut into a finished mesh, exactly along lines on the scalp: a cut made in the solid
    turns ragged when that is thinned out. The two edges are turned down into the skin. lines: points
    on the scalp, or (points, half its width from end to end)."""
    v, f, n, tone, uv = level
    lev = (v, f, n, tone[:, None], uv)
    for line in lines:
        P, w = line if isinstance(line, tuple) else (line, wide)
        P = spline(P, max(int(np.linalg.norm(np.diff(P, axis=0), axis=1).sum() / .01), 6))
        w = np.interp(np.linspace(0, 1, len(P)), np.linspace(0, 1, np.size(w)), np.atleast_1d(w))
        T = np.gradient(P, axis=0)
        T /= np.linalg.norm(T, axis=1, keepdims=True)
        side = np.cross(T, scalp().near_gap(P)[1])
        side /= np.linalg.norm(side, axis=1, keepdims=True)
        tree = cKDTree(P)

        def off(q):
            """How far to the side of the line, and how wide the cut is there: less than nothing past
            its ends, and deep in the skin, where the roots hold both sides together. By as little as it
            is wide, or it would close high up on a face that goes down to the roots."""
            k = tree.query(q)[1]
            d = q - P[k]
            past = np.maximum(np.where(k == 0, -(d * T[0]).sum(1), 0), np.where(k == len(P) - 1, (d * T[-1]).sum(1), 0))
            return np.stack([(d * side[k]).sum(1), w[k] * (1 - 2 * np.clip(past / .01, 0, 1)) - 2 * np.maximum(w[k], .004) * np.clip(-3 - scalp().near_gap(q)[0] / .015, 0, 1)], 1)
        near = tree.query(lev[0])[0] < .16
        some = near[lev[1]].any(1)
        rest, part = mk.pick(lev, ~some), mk.pick(lev, some)
        # Both numbers are read once, at the corners, and go along as two more tones: worked out anew
        # for the points of the first cut they would not fit the second, and leave nicks and thorns
        part = (*part[:3], np.c_[part[3], off(part[0])], part[4])
        for sign in (1, -1):
            part = mk.isocut(part, part[3][:, -2] * sign - part[3][:, -1])[0]
        x, h = part[3][part[1]].mean(1)[:, -2:].T
        part = mk.pick(part, np.abs(x) > h)
        lev = mk.join([rest, (*part[:3], part[3][:, :-2], part[4])])
    v, f, n, tone, uv = lev
    _, ids, inv = np.unique(np.round(np.c_[v, n, tone, uv] * 5000).astype(np.int64), axis=0, return_index=True, return_inverse=True)
    v, n, tone, uv = v[ids], n[ids], tone[ids, 0], uv[ids]
    f = inv.ravel()[f]
    v, f = tidied(v, f)
    # Every edge the cuts have left goes down into the skin
    key = np.unique(np.round(v * 5000).astype(np.int64), axis=0, return_inverse=True)[1].ravel()[f]
    e, o = np.concatenate([key[:, [0, 1]], key[:, [1, 2]], key[:, [2, 0]]]), np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]])
    _, back, many = np.unique(np.sort(e, 1), axis=0, return_inverse=True, return_counts=True)
    g, m = scalp().near_gap(v)
    rim = o[(many[back.ravel()] == 1)]
    rim = rim[g[rim].max(1) > -.03]
    ids, inv = np.unique(rim.ravel(), return_inverse=True)
    i, j = inv.reshape(-1, 2).T
    k = len(ids)
    # The walls have corners of their own that face where they face: the game turns a triangle round that
    # looks away from its normals, and with those of the scalp chance would decide it: a dark nick
    down = v[ids] - m[ids] * (np.maximum(g[ids], 0) + deep)[:, None]
    face = np.cross(v[rim[:, 0]] - v[rim[:, 1]], down[i] - v[rim[:, 1]])
    out = np.zeros((k, 3))
    np.add.at(out, i, face)
    np.add.at(out, j, face)
    out = out / np.maximum(np.linalg.norm(out, axis=1, keepdims=True), 1e-12) + .35 * n[ids]
    out /= np.linalg.norm(out, axis=1, keepdims=True)
    top, low = len(v) + np.array([i, j]), len(v) + k + np.array([i, j])
    f = np.concatenate([f, np.c_[top[1], top[0], low[0]], np.c_[top[1], low[0], low[1]]])
    # and strands that run on down them, for a map without any length there has no direction either
    on = np.c_[np.zeros(k), np.linalg.norm(down - v[ids], axis=1) / GRAIN[1]]
    return np.r_[v, v[ids], down], f, np.r_[n, out, out], np.r_[tone, tone[ids], tone[ids] * .6], np.r_[uv, uv[ids], uv[ids] + on]


class Combed(Style):
    """A Style with partings."""

    def __init__(self, *a, lines=(), wide=.0065, afar=False, **kw):
        super().__init__(*a, **kw)
        self.lines, self.wide, self.afar = lines, wide, afar

    def mesh(self, near, far, under=None, **kw):
        a, b = super().mesh(int(near * (.735 if under and self.lines else .93)), int(far * (.99 if under else .87 if self.afar else 1)), fronted(under), **kw)  # a cut adds some
        return [parted(a, self.lines, self.wide), parted(b, self.lines, self.wide) if self.afar and under is None else b]


def twinbraids():
    """Parted down the middle from the forehead to the nape. Each half is combed down behind the ear
    and plaited tight from there, over the shoulder and down the chest."""
    back = np.arange(24, 232, 1.0)  # degrees round the middle of the head; nobody parts hair with a ruler
    b = np.radians(back)
    slip = (.0035 * np.sin(b * 3.1) + .0022 * np.sin(b * 11 + 1)) * np.interp(back, [26, 40, 190, 225], [.4, 1, 1, .3])
    middle = np.array([scalp().at(np.degrees(np.arctan2(x, np.cos(q))), np.degrees(np.arcsin(np.sin(q) / np.hypot(1, x)))) for x, q in zip(slip, b)])
    fine = .0046 * (1 + .22 * np.sin(b * 9 + 2)) * np.interp(back, [24, 30, 100, 140, 231], [1.2, 1, 1, .75, .75])
    # The hair before the ear is short and ends soon: what is long there is combed back over the ear
    line = LINE.copy()
    line[7:12, 1] = np.maximum(line[7:12, 1], (-11.5, -13.5, -14, -12, -9))
    vol = Parted([(0, 90, .05), (0, 40, .036), (30, 60, .062), (-30, 60, .06), (70, 45, .062), (-70, 45, .06), (90, 15, .045), (-90, 15, .045), (180, 60, .055), (180, 15, .05), (180, -35, .013),
                  (125, 25, .066), (-125, 25, .064), (125, -10, .055), (-125, -10, .055), (118, -28, .05), (-118, -28, .05), (62, 0, .017), (-62, 0, .017), (69, -12, .010), (-69, -12, .010)], middle, near=.085, deep=np.interp(back, [24, 135, 175, 231], [1, 1, .6, .4]), wave=.35, soft=.13, line=line, seed=12)

    def plaited(lid):
        """Hair combed to both sides, and the two plaits. Under a helmet they are woven from behind
        the ear and hang from the neck below the ear: what lies above that moves with the head."""
        locks, worn, tails = [], [], []
        for s in (1, -1):
            T = scalp().at(s * 118, -33, .052) if not lid else np.array([s * .335, 5.445, .085])
            k = (1 if s > 0 else .96) * (.7 if lid else 1)
            foot = [T + [0, .02, -.004], T + [s * .03, -.055, -.004]] if not lid else [T + [0, .02, 0], T + [-s * .004, -.075, -.008]]
            q = lambda *r: [(s * a, e, u * k) for a, e, u in r] + [("at", *p) for p in foot]
            rows = [q((1.4, 31.8, .003), (20, 32, .012), (38, 29.3, .016), (51, 18, .02), (62, 11, .028), (80, 9, .038), (98, 4, .045), (110, -12, .05)),
                    q((1.4, 40, .004), (28, 41, .04), (52, 31, .05), (74, 20, .055), (95, 10, .06), (109, -8, .06)),
                    q((1.6, 56, .005), (38, 53, .055), (70, 38, .062), (94, 20, .066), (109, -2, .066)),
                    q((3, 78, .006), (62, 67, .06), (91, 42, .066), (106, 15, .07)),
                    q((175, 80, .006), (122, 66, .06), (113, 38, .068), (114, 9, .07)),
                    q((178.3, 58, .006), (146, 50, .055), (128, 28, .064), (120, 2, .068)),
                    q((178.4, 30, .006), (152, 25, .05), (135, 9, .06), (123, -9, .064)),
                    q((178.4, 5, .006), (156, 1, .042), (139, -10, .050), (126, -22, .06)),
                    q((178.4, -18, .005), (158, -20, .028), (141, -26, .038), (128, -30, .05)),
                    q((179, -36, .004), (160, -35, .010), (144, -35, .020), (129, -34, .042)),
                    q((178, -46, .000), (161, -43.5, .002), (146, -40.5, .008), (131, -37, .030))]
            locks += combed(even(rows), 24, .115, np.array([.014, .028, .036, .036, .034, .03]), 90 + s, jitter=.007, length=(1, 1), vary=.13, m=12, taper=(.6, .95, 1.05, 1, .85, .62, .5, .3), bed=.5, root=.9, tip=.9)
            # From the edge of the temple back over the ear, so that nothing ends in a step above the sideburn
            side = [q((49, 20, .003), (57, 14, .014), (68, 9.5, .024), (82, 7, .034), (98, 1, .042), (111, -14, .046)),
                    q((55, 6, .002), (62, 5, .012), (70, 5, .022), (82, 5, .030), (97, -1, .038), (111, -16, .042)),
                    q((60, -6, .002), (66, -3, .010), (74, 1, .017), (84, 3, .026), (97, -3, .034), (110, -18, .038))]
            locks += combed(even(side), 6, .075, np.array([.010, .020, .028, .032, .032, .03]), 190 + s, jitter=.004, length=(1, 1), vary=.13, m=12, taper=(.45, .9, 1.05, 1, .85, .62, .5, .3), bed=.5, root=.92, tip=.9)
            end_ = [(s * .465, 4.735, -.545), (s * .437, 4.51, -.655), (s * .41, 4.31, -.715)]
            if lid:
                body = [T + [-s * .012, .055, .012], T, (s * .322, 5.33, .070), (s * .316, 5.20, .050), (s * .352, 5.075, .005), (s * .432, 4.988, -.080), (s * .512, 4.930, -.220), (s * .532, 4.840, -.405), (s * .500, 4.675, -.560), (s * .465, 4.50, -.665), (s * .425, 4.32, -.745)]
                size = (.050, .068, .080, .086, .090, .092, .092, .090, .084, .076, .064)
            else:
                body = [T + [-s * .045, .05, .01], T + [s * .012, -.045, -.004], (s * .435, 5.24, -.055), (s * .472, 5.095, -.18), (s * .487, 4.935, -.36), *end_]
                size = (.068, .086, .092, .093, .090, .084, .076, .064)
            face = [(s * 1, .1, .35)] * 2 * lid + [(s * .8, .2, .6), (s * .9, 0, .5), (s * 1, .1, 0), (s * .9, .2, -.5), (s * .5, .3, -.9), (s * .25, 0, -1), (s * .2, 0, -1)]
            three = weave(body, size, face, pitch=2.15, phase=.4 * s, seed=5 + s)
            P, t = along(body)
            end, way = P[-1], t[-1]
            brush = tuft(end + way * .012, way, (s * .2, 0, -1), .058, .20, 95 + s)
            hang = 4 if lid else 0  # the point of the way from which it swings
            if lid:
                worn += [until(w, P, body[4], .05) for w in three]
                three = [until(w, P, body[4], -.015, last=False) for w in three]
            top = links(body[hang:-1] + [end - way * .06], 6)[:5]
            bones = [*top, *links([end - way * .10, end + way * .2], 2)]
            name = "Left" if s < 0 else "Right"
            at = body[hang]  # where the neck of a head decides how far it moves in
            tails += [dict(name="Tail" + name, hair=Style(None, three + brush, size=.010, fill=.012), budget=(1050 if lid else 1290, 235 if lid else 290), pivot=at, opts=dict(map="over_strands", chain=bones, loose=.6, thick=.07 if lid else .125)),
                      dict(name="Tie" + name, role="tie", hair=tie(end, way, .053, .05), budget=(200, 50), pivot=at, opts=dict(color="C9574A", chain=bones, link=len(bones) - 1, thick=.07 if lid else .125))]
        return locks, worn, tails

    def made(lid=False):
        locks, worn, tails = plaited(lid)
        return dict(hair=Combed(vol, locks, lines=[(middle, fine)], afar=True, fill=0, trim=True, apart=worn), wisps=True, tails=tails, **(dict(budget=(2350, 520)) if lid else {}))
    return {"open": made(), "lid": made(True)}


# ------------------------------------------------------------------ thin braids

def link_faces(loop, p, q, d=1):
    """A plump link over its rim of six points, from the outer edge of the braid to the middle: its
    back runs from p to q, so that from the side it is round and not a spike."""
    a, b, c, e, f, g = loop
    return [t[::d] for t in ((a, b, p), (b, c, q), (b, q, p), (c, e, q), (e, f, q), (f, g, p), (f, p, q), (g, a, p))]


class Plaits:
    """Thin braids, dozens to a head: a weave this fine is lost when a solid is thinned out to a few
    thousand triangles, so its links are laid out one by one. The face of a braid is two columns of
    plump links that lean in to the middle and tuck under each other, the way three strands show;
    its back is plain. Takes the place of a Style in a tail."""

    def __init__(self, rows, link=3.25, deep=.8, lying=False):
        """rows: dicts of path, r (half the width, along the path), up (which way the face looks,
        along the path; away from the head when left out), tone, seed, plain: its back is flat, since others
        hang before it there. link: length of one link in
        half widths; lying: they lie on the head, so their backs are flat and their ends hidden."""
        self.rows, self.link, self.deep, self.lying = rows, link, deep, lying

    def _frame(self, row):
        C, t = along(row["path"], .012)
        u = np.linspace(0, 1, len(C))
        up = np.asarray(row["up"], float) if row.get("up") is not None else outward(C)
        n = smooth(np.stack([np.interp(u, np.linspace(0, 1, len(up)), up[:, k]) for k in range(3)], 1), 8)
        n -= (n * t).sum(1, keepdims=True) * t
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(C, axis=0), axis=1))]
        w = np.interp(u, np.linspace(0, 1, np.size(row["r"])), np.atleast_1d(row["r"]))

        def put(at, x, z):
            """at: studs along; x, z: across and out of the face, in half widths and depths."""
            g = lambda a: np.stack([np.interp(at, s, a[:, k]) for k in range(3)], -1)
            r = np.interp(at, s, w)[..., None]
            m, k = g(n), g(np.cross(t, n))
            over = np.maximum(at - s[-1], 0)[..., None] * t[-1] + np.minimum(at, 0)[..., None] * t[0]
            return g(C) + over + k * np.asarray(x)[..., None] * r + m * np.asarray(z)[..., None] * r * self.deep, m, g(t)
        return put, s[-1], w

    def _near(self, row):
        put, S, w = self._frame(row)
        pressed = self.lying and not row.get("free")
        plain = pressed or row.get("plain")
        rng = np.random.default_rng(row.get("seed", 0))
        lean, plump, top = .55, *((.94, .74) if pressed else (1.0, .92))
        J = max(int(round(S / (self.link * np.median(w)) - .5 - lean)), 2)
        L = S / (J + .5 + lean)
        j = np.arange(J + 1)
        vary = lambda k: rng.uniform(-.05, .05, k)
        # Where links meet at the left and right edge, their bulges, the middle line, their crests, the spine of the back
        rows = [put(j * L, -.84 + vary(J + 1), np.full(J + 1, -.34)), put((j + .5) * L, .84 + vary(J + 1), np.full(J + 1, -.34)),
                put((j[:-1] + .5) * L, -plump + vary(J), np.full(J, -.02)), put((j[:-1] + 1) * L, plump + vary(J), np.full(J, -.02)),
                put((np.arange(2 * J + 2) / 2 + lean) * L, np.tile([-.15, .15], J + 1), np.full(2 * J + 2, .42)),
                *(put((np.arange(J) + s) * L, x + vary(J), top + vary(J)) for s, x in ((.49, -.58), (1.06, -.36), (.99, .58), (1.56, .36))),
                put((j + .25) * L, np.zeros(J + 1), np.full(J + 1, -.80))]
        P = np.concatenate([q[0] for q in rows])
        N = np.concatenate([q[1] for q in rows])
        T = np.concatenate([q[2] for q in rows])
        o = np.cumsum([0] + [len(q[0]) for q in rows])
        OL, OR, EL, ER, M, PL, QL, PR, QR, B = [(lambda k: (lambda i: int(o[k] + i)))(k) for k in range(10)]
        shade_ = np.concatenate([np.full(J + 1, .62), np.full(J + 1, .62), np.full(J, .86), np.full(J, .86), np.full(2 * J + 2, .55), np.full(4 * J, 1.1), np.where(j % 2, .95, .75)])
        out = []  # corners, axis of the hair, group
        g = 0
        for i in range(J):
            for loop, top, d in (([OL(i), EL(i), OL(i + 1), M(2 * i + 2), M(2 * i + 1), M(2 * i)], (PL(i), QL(i)), 1), ([OR(i), ER(i), OR(i + 1), M(2 * i + 3), M(2 * i + 2), M(2 * i + 1)], (PR(i), QR(i)), -1)):
                a = P[loop[3]] - P[loop[0]]
                out += [(t, a, g) for t in link_faces(loop, *top, d)]
                g += 1
        flat = g
        rims = [x for i in range(J) for x in (OL(i), EL(i))] + [OL(J)], [x for i in range(J) for x in (OR(i), ER(i))] + [OR(J)]
        for i in range(J):
            a, m, b = rims[0][2 * i:2 * i + 3]
            c, k, d = rims[1][2 * i:2 * i + 3]
            if plain:
                back = [(a, c, m), (c, k, m), (m, k, b), (k, d, b)]
            else:
                p, q = B(i), B(i + 1)
                back = [(a, p, m), (m, p, b), (b, p, q), (c, k, p), (k, q, p), (k, d, q)]
            out += [(t, T[a], flat + (0 if plain or n < 3 else 1)) for n, t in enumerate(back)]
        g += 1
        f = np.array([x[0] for x in out])
        # The two ends: what is still open there is closed on one point, or on a short brush
        e = {}
        for t in f:
            for a, b in zip(t, np.roll(t, -1)):
                e[(a, b)] = 1
        rest = dict((b, a) for a, b in e if (b, a) not in e)
        P, N, T, shade_ = list(P), list(N), list(T), list(shade_)
        while rest:
            ring = [next(iter(rest))]
            while ring[-1] in rest:
                ring.append(rest.pop(ring[-1]))
            ring = ring[:-1]
            mid = np.mean([P[k] for k in ring], 0)
            last = np.linalg.norm(mid - P[M(2 * J + 1)]) < np.linalg.norm(mid - P[M(0)])
            way = T[M(2 * J + 1)] if last else -T[M(0)]
            g += 1
            r = w[-1] if last else w[0]
            if last and not self.lying:  # bound with thread, and a blunt little brush below that
                e1 = P[ring[0]] - mid
                e1 -= (e1 @ way) * way
                e1 /= max(np.linalg.norm(e1), 1e-9)
                e2 = np.cross(way, e1)
                e2 *= np.sign(sum(np.cross(P[a] - mid, P[b] - mid) @ way for a, b in zip(ring, ring[1:] + ring[:1])))
                low = max((P[k] - mid) @ way for k in ring)  # below the last crossing, or that sticks out as a thorn
                for wide, on, dark in ((.62, low / r + .1, .42), (.80, low / r + 1.0, 1.05)):
                    new = []
                    for i, k in enumerate(ring):
                        a = 2 * np.pi * i / len(ring)
                        P.append(mid + (e1 * np.cos(a) + e2 * np.sin(a)) * r * wide + way * r * on)
                        N.append(N[k]), T.append(way), shade_.append(dark)
                        new.append(len(P) - 1)
                    m = len(ring)
                    for k in range(m):
                        a, b, c, d = ring[k], ring[(k + 1) % m], new[k], new[(k + 1) % m]
                        out += [((a, b, d), way, g), ((a, d, c), way, g)]
                    ring = new
                    g += 1
                mid = mid + way * (low + r)
            P.append(mid + way * r * (.18 if last else .5))
            N.append(way), T.append(way), shade_.append(.8 if last else .6)
            out += [((ring[k], ring[(k + 1) % len(ring)], len(P) - 1), way, g) for k in range(len(ring))]
        return self._finish(row, np.array(P), np.array(N), np.array(shade_), out, rng)

    def _finish(self, row, P, N, shade_, out, rng, open_=False):
        f = np.array([x[0] for x in out])
        axis, group = np.array([x[1] for x in out]), np.array([x[2] for x in out])
        if open_:  # no inside to go by: every face looks away from the head
            back = (np.cross(P[f[:, 1]] - P[f[:, 0]], P[f[:, 2]] - P[f[:, 0]]) * N[f].sum(1)).sum(1) < 0
            f[back] = f[back, ::-1]
        elif np.einsum("ij,ij->i", P[f[:, 0]], np.cross(P[f[:, 1]], P[f[:, 2]])).sum() < 0:
            f = f[:, ::-1]
        corner = np.stack([f.ravel(), np.repeat(group, 3)], 1)
        ids, first, inv = np.unique(corner, axis=0, return_index=True, return_inverse=True)
        v, tri = P[ids[:, 0]], inv.reshape(-1, 3)
        fn = np.cross(v[tri[:, 1]] - v[tri[:, 0]], v[tri[:, 2]] - v[tri[:, 0]])
        n = np.zeros_like(v)
        mid = np.zeros_like(v)
        many = np.zeros(len(v))
        for k in range(3):
            np.add.at(n, tri[:, k], fn)
            np.add.at(mid, tri[:, k], v[tri].mean(1))
            np.add.at(many, tri[:, k], 1)
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
        mid = v - mid / many[:, None]
        n += .55 * mid / np.maximum(np.linalg.norm(mid, axis=1, keepdims=True), 1e-9) * (many < 5)[:, None]  # links are round to the edge
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        a = axis[np.repeat(np.arange(len(f)), 3)[first]]
        a = a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-9)
        b = np.cross(N[ids[:, 0]], a)
        off = rng.uniform(0, 1, (group.max() + 1, 2))[ids[:, 1]]
        uv = np.c_[(v * b).sum(1) / GRAIN[0], (v * a).sum(1) / GRAIN[1]] + off
        return v, tri, n, shade_[ids[:, 0]] * row.get("tone", 1.0) * rng.uniform(.95, 1.05, group.max() + 1)[ids[:, 1]], uv

    def _far(self, row):
        """From afar: a three-sided rope that still wavers."""
        put, S, w = self._frame(row)
        rng = np.random.default_rng(row.get("seed", 0))
        m = max(int(S / (np.median(w) * (7.5 if self.lying else 4.6))), 1 if row.get("free") else 2) + 1
        at = np.linspace(0, S, m)
        way = np.where(np.arange(m) % 2, .22, -.22)
        P = np.concatenate([put(at, x + way, np.full(m, z))[0] for x, z in ((-.95, -.2), (0, .9), (.95, -.2))])
        N = np.concatenate([put(at, x + way, np.full(m, z))[1] for x, z in ((-.95, -.2), (0, .9), (.95, -.2))])
        T = put(at, 0 * at, 0 * at)[2]
        out = []
        for k in range(m - 1):
            for a, b in ((0, 1), (1, 2), (2, 0)):
                out += [((a * m + k, b * m + k, b * m + k + 1), T[k], 0), ((a * m + k, b * m + k + 1, a * m + k + 1), T[k], 0)]
        out += [((0, 2 * m, m), T[0], 0), ((m - 1, 2 * m - 1, 3 * m - 1), T[-1], 0)]
        return self._finish(row, P, N, np.tile(np.where(np.arange(m) % 2, .92, .8), 3), out, rng)

    def mesh(self, near=None, far=None, under=None):
        done = []
        for make in (self._near, self._far):
            v, f, n, tone, uv, base = [], [], [], [], [], 0
            for row in self.rows:
                a, b, c, d, e = make(row)
                v.append(a), f.append(b + base), n.append(c), tone.append(d), uv.append(e)
                base += len(a)
            v, f, n, tone, uv = (np.concatenate(x) for x in (v, f, n, tone, uv))
            sky = mk.shade(v, n, [(v, f), (scalp().v, scalp().f)], rays=26, reach=.36, deep=.36, lift=.006)
            done.append((v, f, n, tone * sky, uv))
        return done


class Beads:
    """Smooth beads on the ends of braids: (place, direction, half width) for each."""

    def __init__(self, rows, long=2.2, sides=6):
        self.rows, self.long, self.sides = rows, long, sides

    def mesh(self, near=None, far=None, under=None):
        done = []
        for sides, turn in ((self.sides, (( -1, .74), (-.45, 1.0), (.45, 1.0), (1, .74))), (4, ((-1, .85), (1, .85)))):
            v, f, n, base = [], [], [], 0
            for at, way, r in self.rows:
                way = np.asarray(way, float) / np.linalg.norm(way)
                a = np.cross(way, [.3, .1, 1.0])
                a /= np.linalg.norm(a)
                b = np.cross(way, a)
                th = 2 * np.pi * np.arange(sides) / sides
                d = np.outer(np.cos(th), a) + np.outer(np.sin(th), b)
                for h, k in turn:
                    v.append(np.asarray(at) + way * h * r * self.long / 2 + d * r * k)
                    n.append(d + way * h * .8)
                v.append(np.asarray(at) + np.outer([-1, 1], way) * r * self.long / 2)
                n.append(np.outer([-1, 1], way))
                q = np.arange(sides)
                p = (q + 1) % sides
                for i in range(len(turn) - 1):
                    f += [np.c_[q + i * sides, p + i * sides, p + (i + 1) * sides] + base, np.c_[q + i * sides, p + (i + 1) * sides, q + (i + 1) * sides] + base]
                e = len(turn) * sides
                f += [np.c_[p, q, np.full(sides, e)] + base, np.c_[q + e - sides, p + e - sides, np.full(sides, e + 1)] + base]
                base += e + 2
            v, f, n = np.concatenate(v), np.concatenate(f), np.concatenate(n)
            if np.einsum("ij,ij->i", v[f[:, 0]], np.cross(v[f[:, 1]], v[f[:, 2]])).sum() < 0:
                f = f[:, ::-1]
            done.append((v, f, n / np.linalg.norm(n, axis=1, keepdims=True), np.ones(len(v))))
        return done


# ------------------------------------------------------------------ box braids

ROW = .084  # studs from one row of the upper half to the next, at the hairline
BACK = 8  # rows of the lower half on either side; a helmet leaves room for one less
UNDER = 6.5  # degrees that those begin under the last row of the upper half
TIE = (180, 30)  # where the upper half is gathered
PART = .002  # half as wide as the skin that shows in a parting


def hair_edge(phi):
    return float(hairline(np.array([phi]))[0])


def outward(path):
    """Away from the skull, or from the spine further down."""
    p = np.asarray(path, float)
    n = scalp().gap(p)[1]
    away = p * [1, 0, 1] + [0, 0, .02]
    away /= np.maximum(np.linalg.norm(away, axis=1, keepdims=True), 1e-6)
    k = step((5.42 - p[:, 1:2]) * 1.0, 0, .12)
    return n * (1 - k) + away * k


def angles(d):
    return np.degrees(np.arctan2(d[..., 0], -d[..., 2])), np.degrees(np.arcsin(np.clip(d[..., 1] / np.linalg.norm(d, axis=-1), -1, 1)))


def spoke(turn, aim, first=9.0):
    """From the hairline to a tie, the shortest way over the skull but for a slight bow: phi, el and
    how far it still is to the tie, in degrees. turn: the hour on the clock round the tie, nought for
    the middle of the forehead."""
    u = np.radians(np.arange(first, 140, .5))
    a = np.radians(turn) * (1 + .07 * np.sin(np.pi * np.clip((u - .3) / 1.6, 0, 1)))
    d = np.outer(np.cos(u), aim) + np.sin(u)[:, None] * (np.outer(np.cos(a), [0, aim[2], -aim[1]]) + np.outer(np.sin(a), [1, 0, 0]))
    phi, el = angles(d)
    out = np.flatnonzero(el < hairline(phi))
    out = out[0] if len(out) else len(u)
    return phi[:out][::-1], el[:out][::-1], np.degrees(u[:out])[::-1]


def hours(aim):
    """Where the rows of the upper half stand on that clock, as far apart at the hairline as each
    other, and the hour of the parting between them and the hair that hangs, which starts at the temple."""
    t = np.arange(0, 121, 1.0)
    ways = [spoke(x, aim) for x in t]
    last = next(i for i, w in enumerate(ways) if abs(w[0][0]) > 51.5)
    far = np.sin([np.radians(w[2][0]) for w in ways[:last + 1]]) * np.radians(1) * .5 / ROW
    c = np.r_[0, np.cumsum((far[1:] + far[:-1]) / 2)]
    c *= (np.floor(c[-1]) + .44) / c[-1]  # a parting, not a braid, comes last
    at = np.interp(np.arange(int(c[-1]) + 1), c, t[:last + 1])
    return np.r_[-at[:0:-1], at], t[last]


class Cornrows(Plaits):
    """Braids plaited along the scalp, links laid out one by one. Each grows out of a flat fan of
    hair combed from the edge of its own box, and all their edges go down into the skin: between two
    of them lies skin, and nowhere a gap. Every point is on the head, so it can be moved in to each neck."""

    def __init__(self, rows, link=3.1):
        """rows: as for Plaits, and fan: lines to the left, in the middle and to the right of the row,
        points (phi, el) from the hairline or a parting on, how far down the middle one, in studs,
        the row begins, and, at a parting, how much of its width the hair there takes up, or it grows
        out of one point; left out for a row that comes out from under something. half: how far its
        box reaches to the left and to the right, along the path; the links then go down to its edges, and
        what shows between two rows is one narrow, even parting. link: as above, for this row alone. free: a whole braid that has left the scalp, closed all round."""
        super().__init__(rows, link, lying=True)

    def _deep(self, q, box=False):
        """How far a foot goes under the skin: deeper at the nape, where heads differ. box: it lies at
        a parting, and the steeper it goes in there the straighter that is; the skulls are all the same."""
        return np.interp(above_hat(q), [-.24, -.10], [.046, .024]) if box else np.interp(q[:, 1], [5.42, 5.52], [.046, .030])

    def _root(self, q, box=False):
        """Puts points under the skin."""
        d, n = scalp().near_gap(q)
        return q - n * (d + self._deep(q, box))[:, None]

    def _foot(self, row, frame, at, x, crest=(.52, .67)):
        """How far to the side a link goes into the skin, in half widths: x, or, where the box of the
        row is known, so far that its slope down from a crest there meets the skin at the parting."""
        if row.get("half") is None:
            return np.full(len(at), x)
        put, S, w = frame
        u = np.asarray(at) / S
        r = np.interp(u, np.linspace(0, 1, len(w)), w)
        half = np.interp(u, np.linspace(0, 1, len(row["half"])), np.asarray(row["half"])[:, int(x > 0)]) - PART
        c, _, _ = put(at, 0 * u, 0 * u)
        top = np.maximum(crest[1] * r + scalp().near_gap(c)[0], .008)
        return np.sign(x) * np.maximum(crest[0] * r + np.maximum(half - crest[0] * r, 0) * np.minimum(1 + self._deep(c, True) / top, 2.6), .9 * r) / r

    def _link(self, row):
        """How long one link of a row is, so that a whole number of them fits."""
        S, w = self._frame(row)[1:]
        return S / (max(int(round(S / (row.get("link", self.link) * w.mean()) - 1.05)), 2) + 1.05)

    def _near(self, row):
        rng = np.random.default_rng(row.get("seed", 0))
        if row.get("free"):
            return super()._near(row)
        put, S, w = self._frame(row)
        lean = .55
        L = self._link(row)
        J = int(round(S / L - .5 - lean))
        j = np.arange(J + 1)
        vary = lambda k: rng.uniform(-.04, .04, k)
        at_parting = len(row.get("fan") or ()) == 3  # there both sides start at once, or a corner of its box is bare
        foot = lambda at, x, *crest: put(at, self._foot(row, (put, S, w), at, x, *crest), np.full(len(at), -.5))
        rows = [foot(j * L, -.98, (.34, .52)), foot((j + .5) * L * (j > 0 if at_parting else 1), .98, (.34, .52)), foot((j[:-1] + .5) * L, -1.22), foot((j[:-1] + 1) * L, 1.22),
                put((np.arange(2 * J + 2) / 2 + lean) * L, np.tile([-.13, .13], J + 1), np.full(2 * J + 2, .40)),
                *(put((j[:-1] + s) * L, x + vary(J), .84 + vary(J)) for s, x in ((.49, -.64), (1.06, -.40), (.99, .64), (1.56, .40))),
                put(np.array([-.3 * L, S + .3 * L]), np.zeros(2), np.full(2, -.5))]
        P, N, T = (np.concatenate([q[k] for q in rows]) for k in range(3))
        o = np.cumsum([0] + [len(q[0]) for q in rows])
        OL, OR, EL, ER, M, PL, QL, PR, QR, Z = [(lambda k: (lambda i: int(o[k] + i)))(k) for k in range(10)]
        low = np.r_[0:o[4], o[9]:o[10]]
        P[low] = self._root(P[low], row.get("half") is not None)
        shade_ = np.concatenate([np.full(J + 1, .58), np.full(J + 1, .58), np.full(J, .70), np.full(J, .70), np.full(2 * J + 2, .58), np.full(4 * J, 1.12), np.full(2, .5)])
        out, g = [], 0
        for i in range(J):
            for loop, top in (([OL(i), EL(i), OL(i + 1), M(2 * i + 2), M(2 * i + 1), M(2 * i)], (PL(i), QL(i))), ([OR(i), ER(i), OR(i + 1), M(2 * i + 3), M(2 * i + 2), M(2 * i + 1)], (PR(i), QR(i)))):
                a = P[loop[3]] - P[loop[0]]
                out += [(t, a, g) for t in link_faces(loop, *top)]
                g += 1
        for z, a, b, c, d in ((Z(0), OL(0), M(0), M(1), OR(0)), (Z(1), OL(J), M(2 * J), M(2 * J + 1), OR(J))):
            out += [((a, b, z), T[a], g), ((b, c, z), T[a], g), ((c, d, z), T[a], g)]
            g += 1
        done = self._finish(row, P, N, shade_, out, rng, True)
        if row.get("fan") is None:
            return done
        # A thin point at the hairline, flat on the skin, that widens and rises to the first crossing and goes in under it
        if at_parting:
            more = self._fan(row, rng, [0, .26, .62, 1.1], [-.003, .018, .028, -.02], [row["fan"][2], .97, .96, .92], ((-1.12, 0, .52), (-.52, .92, 1.02), (.52, .92, 1.02), (1.12, 0, .52)))
        else:
            more = self._fan(row, rng, [0, .26, .62, 1.1], [-.003, .010, .027, -.02], [.02, .30, .78, .72])
        return tuple(np.concatenate([a, b + len(done[0])] if k == 1 else [a, b]) for k, (a, b) in enumerate(zip(done, more)))

    def _fan(self, row, rng, at, high, narrow, over=((-1.12, 0, .52), (-.62, .82, .95), (0, 1, 1.06), (.62, .82, .95), (1.12, 0, .52))):
        """The hair in front of the first link: combed flat, thin where it grows out of the skin. over: what it
        looks like across: how far to the side, how high there, and how light."""
        lines, begin = row["fan"][:2]
        l, c, r = (np.array([scalp().at(*q) for q in line]) for line in lines)
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(c, axis=0), axis=1))]
        far = begin + (.72 if len(row["fan"]) < 3 else 1.05) * self._link(row)
        l, c, r = (np.stack([np.interp(np.array(at) * far, run, x[:, k]) for k in range(3)], 1) for x in (l, c, r))
        l, r = (c + (x - c) * np.array(narrow)[:, None] for x in (l, r))
        m = len(c)
        x, rise, light = np.array(over).T
        w = len(x)
        P = np.stack([c + (np.maximum(a, 0) * (r - c) + np.maximum(-a, 0) * (l - c)) for a in x], 1)  # ring, column
        if len(row["fan"]) < 3:
            P[0] += np.outer(1 - x ** 2 * .8, (c[0] - c[1]) * .35)  # the front edge is round, not cut off
        q = P.reshape(-1, 3)
        d, n = scalp().near_gap(q)
        want = (np.array(high)[:, None] * rise).ravel()
        q = np.where((want <= .001)[:, None], self._root(q), q + n * (want - d)[:, None])
        f = []
        for i in range(m - 1):
            for k in range(w - 1):
                a, b, e, g = i * w + k, i * w + k + 1, i * w + w + k, i * w + w + 1 + k
                f += [(a, b, g), (a, g, e)] if k >= (w - 1) / 2 else [(a, b, e), (b, g, e)]
        f = np.array(f)
        if (np.cross(q[f[:, 1]] - q[f[:, 0]], q[f[:, 2]] - q[f[:, 0]]) * n[f[:, 0]]).sum() < 0:
            f = f[:, ::-1]
        run = np.r_[0, np.cumsum(np.linalg.norm(np.diff(c, axis=0), axis=1))]
        wide = np.linalg.norm(r - l, axis=1) / 2
        uv = np.stack([(wide[:, None] * .6 + .4 * wide[0]) * x / GRAIN[0], np.repeat(run[:, None], w, 1) / GRAIN[1]], -1).reshape(-1, 2) + rng.uniform(0, 1, 2)
        tone = np.outer(np.interp(np.linspace(0, 1, m), [0, .35, 1], [.80, 1.02, .95]), light).ravel() * row.get("tone", 1.0)
        return q, f, mk.normals(q, f), tone, uv

    def _far(self, row):
        """From afar: a ridge with two sides that wavers, dark at its feet."""
        rng = np.random.default_rng(row.get("seed", 0))
        if row.get("free"):
            return super()._far(row)
        put, S, w = self._frame(row)
        m = max(int(round(S / .19)), 1) + 1
        at = np.linspace(0, S, m)
        way = np.where(np.arange(m) % 2, .24, -.24)
        q = [put(at, self._foot(row, (put, S, w), at, x, (0, .8)) if x else way, np.full(m, z)) for x, z in ((-1.3, -.5), (0, 1.0), (1.3, -.5))]
        P, N, T = (np.concatenate([x[k] for x in q]) for k in range(3))
        if row.get("fan") is not None:  # begins at the edge of its box, in a point
            l, c, r = (scalp().at(*line[0]) for line in row["fan"][0])
            k = (*row["fan"], .2)[2]
            P[0], P[m], P[2 * m] = c + (l - c) * k, c, c + (r - c) * k
            P[m] = self._root(P[m:m + 1])[0]
        P[:m], P[2 * m:] = (self._root(P[k], row.get("half") is not None) for k in (slice(0, m), slice(2 * m, None)))
        out = []
        for k in range(m - 1):
            for a, b in ((0, 1), (1, 2)):
                out += [((a * m + k, b * m + k, b * m + k + 1), T[k], a), ((a * m + k, b * m + k + 1, a * m + k + 1), T[k], a)]
        return self._finish(row, P, N, np.r_[np.full(m, .55), np.where(np.arange(m) % 2, 1.05, .92), np.full(m, .55)], out, rng, True)


SLIM = np.array([.72, .96, 1.0, 1.04, 1.02, .98, .93, .87, .80])  # a braid from its root to its end


def sheaf(mid, r, n, ring, seed, long=(.84, 1.0), flat=.86, turn=.06):
    """Braids that hang side by side from one tie, round a middle line: rows for Plaits."""
    rng = np.random.default_rng(seed)
    C = spline(mid, 9)
    t = np.gradient(C, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    o = np.cross(np.cross(t, [0, .3, 1.0]), t)
    o /= np.linalg.norm(o, axis=1, keepdims=True)
    x = np.cross(t, o)
    out = []
    for k in range(n):
        th = 2 * np.pi * (k + turn + rng.uniform(-.13, .13)) / n + rng.uniform(-.25, .25) * np.linspace(0, 1, 9)
        g = ring * rng.uniform(.92, 1.08)
        P = C + x * (np.sin(th) * g)[:, None] + o * (np.cos(th) * g * flat)[:, None]
        P = spline(spline(P, 80)[:int(80 * rng.uniform(*long))], 9)
        out.append(dict(path=P, r=r * rng.uniform(.9, 1.1) * np.maximum(SLIM, .84), up=x * np.sin(th)[:, None] + o * np.cos(th)[:, None], tone=rng.uniform(.94, 1.06), seed=seed * 50 + k, plain=True))
    return out


def ends(rows, which):
    """Beads on a few of the braids: (which one, how far down, how big)."""
    out = []
    for k, down, big in which:
        p, t = along(rows[k]["path"])
        i = int((len(p) - 1) * down)
        out.append((p[i], t[i], rows[k]["r"][-1] * 1.2 * big))
    return Beads(out)


def wrapped(at, way, r, thick=.036):
    """A strip of cloth wound twice round a bundle."""
    two = [tie(np.asarray(at) + way * d, way + np.array([t, 0, 0]), r, thick).locks[0] for d, t in ((-.014, .16), (.014, -.12))]
    return Style(None, two, size=.009, fill=0)


GOLD, CLOTH = "D8A24A", "7A3B2E"


def hanging(name, rows, chain, which, budget, loose=.5, pivot=None, bones=6, thick=.025):
    """A bundle of braids and its beads on one chain. pivot: the place on the head whose way in to a
    slimmer neck they follow, where they hang from when left out. bones: how many links the chain is
    drawn out to; None: it is taken as it is."""
    pivot = np.array(chain[0] if pivot is None else pivot, float)
    chain = links(chain, bones) if bones else [tuple(float(x) for x in p) for p in chain]
    return [dict(name="Tail" + name, hair=Plaits(rows, 3.6), budget=budget, pivot=pivot, opts=dict(map="over_strands", chain=chain, loose=loose, thick=thick)),
            dict(name="Tie" + name, role="tie", hair=ends(rows, which), pivot=pivot, opts=dict(color=GOLD, chain=chain, link=len(chain) - 1, thick=thick))]


def boxbraids():
    """The upper half is braided close to the head, in rows from the hairline over the crown to a tie
    behind it; the lower half in rows from the parting below that down to the hairline, and there every
    row hangs on as a braid to the shoulders. Two more on each side come from the temple. Under a cap
    the upper half goes out through the opening; under other hats it stays up and the rest hangs."""
    r = .042
    unit = lambda *v: np.array(v) / np.linalg.norm(v)
    aim = scalp().at(*TIE) - CORE
    aim /= np.linalg.norm(aim)
    turns, part = hours(aim)
    split = spoke(part, aim)[:2]  # the parting between the halves, from the temple to the tie

    def below(phi, helmet=False):
        """How high the lower half reaches: to that parting, and round the tie from below."""
        phi = np.abs(phi)
        return np.minimum(np.interp(phi, split[0], split[1]), np.interp(phi, [160, 170, 180], [60, 27, 22] if helmet else [60, 30, 25]))

    def evenly(line, share):
        """Places on a line over the skull at shares of its length."""
        p = np.array([scalp().at(*q) for q in line])
        s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))]
        return [np.interp(np.asarray(share) * s[-1], s, np.array(line)[:, k]) for k in (0, 1)]

    def upper(thin=1.0, sink=0.0, keep=None):
        """The rows of the upper half. The nearer to the tie the thinner they get; there every other
        one lies on top of its neighbours."""
        T, way = scalp().at(*TIE, .085), unit(0, .42, 1.0)
        at, out, rng = round_tie(T, way), [], np.random.default_rng(32)
        for i, turn in enumerate(turns):
            gap = np.interp(turn, turns, np.gradient(turns))
            phi, el, u = spoke(turn, aim)
            if keep is not None and not keep(phi[0]):
                continue
            wide = gap * np.radians(1) * .5 * np.sin(np.radians(u))
            end = np.argmax(u < 16) - 1
            first = int(rng.integers(0, 8))  # nobody's hairline is ruled
            k = np.r_[first + 4, first + 12, (np.array([.2, .36, .52, .68, .84, 1]) * end).astype(int)]
            near = step(52 - u[k], 0, 36)
            over = near * (.034 if i % 2 else .012) + near ** 3 * .02
            w = np.clip(wide[k] * .58, .021, .054) * thin * rng.uniform(.97, 1.03) * np.r_[.45, .88, np.ones(6)]
            P = [scalp().at(a, e, h) for a, e, h in zip(phi[k], el[k], .008 - sink + over - np.r_[.020, .003, np.zeros(6)])]
            tip = at(P[0], .044)
            sides = [spoke(turn + c * .43 * gap, aim) for c in (-1, 0, 1)]
            fan = [np.stack(x[:2], 1)[first:60] for x in sides], np.linalg.norm(P[0] - scalp().at(phi[first], el[first]))
            row = dict(path=np.array(P + [tip - way * .055, tip - way * .005]), r=np.r_[w, w[-1], w[-1]], tone=rng.uniform(.94, 1.06), seed=100 + i, fan=fan)
            out.append(row)
        return out

    def flow(s, k, helmet=False):
        """Row k of the lower half, on the side s: its middle and its two edges, points (phi, el) from
        under the last row of the upper half to the hairline, combed down and back behind the ear."""
        top = [(p, below(p, helmet) + (9 if helmet else UNDER)) for p in np.linspace(80, 180, 53)]
        foot = [(p, hair_edge(p) + 1.0) for p in np.linspace(124 if helmet else 110, 180, 53)]
        many, u, out = BACK - helmet, np.linspace(0, 1, 25), []

        def plain(x):
            (p0, e0), (p1, e1) = evenly(top, x), evenly(foot, x)
            return np.stack([p0 + (p1 - p0) * (1 - (1 - u) ** (1.9 - .7 * x)), e0 + (e1 - e0) * u], 1)
        # The first one lies along the hairline over the ear and behind it, and the next ones go over to the way straight down
        ear = smooth(np.stack(evenly([(78.5, top[0][1]), (77.5, 27), (77, 12), (80.5, 0), (90, -5), (99, -6.5), (105.5, -12), foot[0]], u), 1), 2)
        aside = np.gradient(ear, axis=0) @ [[0, 1], [-1, 0]]
        aside = smooth(aside / np.linalg.norm(aside, axis=1, keepdims=True), 3)
        for c in (-.46, 0, .46):
            x = (k + .5 + c) / many
            q = plain(x)
            if not helmet:
                over = ear + aside * x * np.interp(u, [0, .5, 1], [100, 92, 70])[:, None]
                q = q + (over - q) * (1 - step(x, 0, .34))
            if k == 0 and not helmet:  # it ends under its neighbour
                q = q + (plain((1.5 + c * .5) / many) - plain(x)) * step(u, .74, 1)[:, None]
            out.append([(s * p, e) for p, e in q])
        return out

    def temple(s, k):
        """The two rows at the temple, in front of the ear, down to the sideburn: the same for them."""
        edge = (((54, below(54) + UNDER), (57, 5), (61.5, -9)), ((66.5, below(66.5) + UNDER), (67, 6), (68.5, -10)), ((79.5, below(79.5) + UNDER), (79, 10), (76, -11)))
        a, b = np.array(edge[k]), np.array(edge[k + 1])
        lines = [a * .96 + b * .04, (a + b) / 2, a * .04 + b * .96]
        return [[(s * p, e) for p, e in np.stack([np.interp(np.linspace(0, 1, 25), [0, .55, 1], l[:, i]) for i in (0, 1)], 1)] for l in lines]

    def scalped(lines, seed, under=None, wide=1.0):
        """A row along the scalp for Cornrows, as wide as its box. It starts thin and flat under the row
        above. Under a hat it lies flatter where the edge presses it, and what the hat hides is left out."""
        g = np.random.default_rng(seed)
        path = np.array([scalp().at(p, e, .010) for p, e in lines[1]])
        way = np.gradient(path, axis=0)
        way /= np.linalg.norm(way, axis=1, keepdims=True)
        across = np.cross(way, scalp().near_gap(path)[1])
        ends_ = np.sort([((np.array([scalp().at(*q) for q in lines[i]]) - path) * across).sum(1) / .92 for i in (0, 2)], 0)
        half = np.abs(ends_).T
        thick = np.clip(half.mean(1) * .68, .030, .060) * wide * g.uniform(.97, 1.03)
        thick = thick + (r * wide - thick) * step(np.linspace(0, 1, 25), .6, 1)
        far = np.r_[0, np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))]
        first, more = 0, {}
        if under is None:  # combed flat from the whole width of its parting, and the braid begins in that
            first, more = .055, dict(fan=([np.array(l) for l in lines], .055, .94))
            path = path + scalp().near_gap(path)[1] * np.interp(far, [.055, .13], [-.016, 0])[:, None]
            thick = thick * np.interp(far, [.055, .15], [.6, 1])
        else:
            over = above_hat(path)
            first = far[max(np.argmax(over < .06), 0)]
            path = path - scalp().near_gap(path)[1] * (.018 * step(over, -.075, -.02))[:, None]
        at = np.linspace(first, far[-1], 17)
        even_ = np.stack([np.interp(at, far, x) for x in (*path.T, thick, *half.T)], 1)
        return dict(path=even_[:, :3], r=even_[:, 3], half=even_[:, 4:], link=4.1, tone=g.uniform(.94, 1.06), seed=seed, **more)

    # Where the braids go once they have left the head: down the neck, over the collar, onto the shirt.
    # From behind the ear to the middle of the back; a braid goes between them, straight down from
    # where its row ends.
    FALL = np.array([[(.438, 5.30, .010), (.466, 5.15, .015), (.486, 5.02, .05), (.492, 4.90, .13)],
                     [(.375, 5.23, .120), (.408, 5.10, .150), (.432, 4.97, .24), (.440, 4.83, .38)],
                     [(.250, 5.20, .215), (.283, 5.06, .275), (.300, 4.90, .40), (.305, 4.73, .54)],
                     [(.060, 5.20, .245), (.066, 5.06, .305), (.070, 4.88, .445), (.070, 4.68, .580)]])
    SIDE = (((.425, 5.40, -.452), (.440, 5.20, -.472), (.434, 4.98, -.50), (.422, 4.76, -.545)), ((.452, 5.42, -.372), (.474, 5.22, -.378), (.480, 5.04, -.388), (.474, 4.88, -.41)))

    def hangs(lines, free, s, seed, long=(.92, 1.0), under=None, close=False):
        """The braid that a row goes on as: from under its last link, off the head and down. close:
        flat along the neck until it is out of the helmet, and in two, the part that moves with the
        head and the one that swings."""
        g = np.random.default_rng(seed + 7)
        a = 15 if under is None else int(np.clip(np.argmax(above_hat(np.array([scalp().at(*q) for q in lines[1]])) < -.045), 15, 21))  # below the edge of a hat
        root = [scalp().at(*lines[1][m], h) for m, h in ((a, -.034 if under is None else -.020), ((a + 23) // 2, -.006 if under is None else .008), (24, .014))]
        p = spline([*root, *(np.array(free) * [s, 1, 1] + np.outer([0, 0, .06, .10], [0, 0, close]))], 120)
        p = p[:int(120 * g.uniform(*long))]
        if close:
            d, n = scalp().near_gap(p)
            p = smooth(p + n * (np.minimum(d, np.interp(p[:, 1], [4.84, 5.0, 5.12, 5.22, 5.32], [.50, .25, .128, .072, .040])) - d)[:, None], 60)
        w = r * g.uniform(.94, 1.07) * np.interp(np.linspace(0, 1, 120), np.linspace(0, 1, 9), SLIM)
        if not close:
            w = w * np.interp(np.arange(120) * 9 / (24 - a), [0, 5, 14], [.35 if under is None else .10, .80, 1])  # it begins inside the last link of the row, or its strands stand out there like horns
        one = lambda a, b, m: dict(path=spline(p[a:b], m), r=w[np.linspace(a, min(b, len(p)) - 1, 9).astype(int)], tone=tone, seed=seed)
        tone = g.uniform(.94, 1.06)
        if not close:
            return one(0, len(p), 13)
        out = np.argmax(p[:, 1] < 5.12)
        rest = one(out - 5, len(p), 13)
        rest["r"] = rest["r"] * np.interp(np.arange(9), [0, 1.5], [.72, 1])  # its beginning is inside the other part
        return dict(one(0, out + 7, 7), free=True), rest

    def lower(kind, helmet=False):
        """The lower half: what lies on the head, and what hangs."""
        rows, tails = [], []
        under = None if kind == "open" else kind
        for s, name in ((1, "Right"), (-1, "Left")):
            seed = 40 if s > 0 else 60
            if not helmet:
                two = [temple(s, k) for k in (0, 1)]
                rows += [scalped(l, seed + k, under) for k, l in enumerate(two)]
                hang = [hangs(l, SIDE[k], s, seed + k, under=under) for k, l in enumerate(two)]
                tails += hanging(name, hang, [(s * .43, 5.52, -.42), (s * .50, 5.36, -.42), (s * .52, 5.20, -.43), (s * .51, 5.04, -.45), (s * .49, 4.90, -.48), (s * .47, 4.74, -.54)], ((0, .98, 1.0),) if s > 0 else ((1, .98, 1.0),), (260, 60), pivot=scalp().at(s * 66, -8))
            back = [flow(s, k, helmet) for k in range(BACK - helmet)]
            rows += [scalped(l, seed + 5 + k, under) for k, l in enumerate(back)]
            back = back[not helmet:]  # the one that comes over the ear is plaited into the next
            foot = [abs(scalp().at(*l[1][-1])[0]) + .015 for l in back]
            which = ((1, .98, 1.0), (5, .98, 1.0)) if s > 0 else ((3, .98, 1.05),)
            long = ((.76, .85), (.92, .94)) if helmet else ((.70, .80), (.87, .90))  # short enough to stay off the shirt
            hang = [hangs(l, [[np.interp(-foot[k], -FALL[:, 1, 0], FALL[:, i, j]) for j in range(3)] for i in range(4)], s, seed + 5 + k, long[any(k == w[0] for w in which)], under=under, close=helmet) for k, l in enumerate(back)]
            for h in hang[1:] if not helmet else ():  # seen from the side only the first one shows how thick it is
                h["plain"] = True
            if helmet:
                rows += [h[0] for h in hang]
                hang = [h[1] for h in hang]
                start = np.mean([h["path"][0] for h in hang], 0)
                own = dict(pivot=start, bones=None, thick=.10)
                line = [start, (s * .245, 5.0, .495), (s * .275, 4.90, .595), (s * .295, 4.80, .655)]
            else:
                own = dict(pivot=scalp().at(s * 150, -42), bones=None, thick=.17, loose=.45)
                line = [(s * .235, 5.39, .11), (s * .30, 5.30, .40), (s * .305, 5.15, .465), (s * .305, 5.03, .50), (s * .298, 4.92, .55), (s * .29, 4.825, .605)]
            # They swing on a line that begins at their roots, or those would come off the head; then it
            # keeps clear of the neck, outside of them, by as much as a slim neck takes them in
            tails += hanging("Back" + name, hang, line, which, (760, 170), **own)
        return rows, tails

    def round_tie(T, way):
        """Where a braid that comes from a place on the head lies in the bundle."""
        over = np.cross([1.0, 0, 0], way)
        over = over * np.sign(over[1])

        def at(p, hold):
            d = p - T
            th = np.arctan2(d[0], d @ over)
            return T + (np.array([1.0, 0, 0]) * np.sin(th) + over * np.cos(th)) * hold
        return at

    ring = np.array([.036, .046, .060, .070, .077, .083, .089, .095, .100])

    def tied(T, way, mid, seed, n=5, size=.050, band=.066, narrow=1.0):
        s = sheaf([T - way * .075, T + way * .03, *mid], size, n, ring * np.interp(np.arange(9), [0, 3], [narrow, 1]), seed)
        one = hanging("Top", s, [T, *mid], ((0, .985, 1.05),), (1000, 230), thick=.07)
        return one + [dict(name="TieBand", role="tie", hair=wrapped(T + way * .015, way, band), budget=(150, 50), pivot=T, opts=dict(color=CLOTH, chain=one[0]["opts"]["chain"], link=1))]

    T, way = scalp().at(*TIE, .085), unit(0, .42, 1.0)
    rows, tails = lower("open")
    bare = dict(hair=Cornrows(upper() + rows), tails=tied(T, way, [T + way * .09 + [0, .012, 0], (.01, 5.99, .57), (.018, 5.77, .625), (.012, 5.47, .63), (-.01, 5.16, .615), (-.02, 4.88, .61)], 5) + tails)

    # Through the opening of a cap. The rows come from under its edge all round and leave the head together
    rows, tails = lower("cap")
    T, way = CAP_GAP + [0, .004, .035], unit(0, .08, 1)
    at, gather, g = round_tie(T, way), [], np.random.default_rng(9)
    to = (T - CORE) / np.linalg.norm(T - CORE)
    for i, (turn, far) in enumerate([(0, 36), (27, 36), (-27, 36), (54, 36), (-54, 36), (80, 34), (-80, 34), (106, 28), (-106, 28), (134, 21), (-134, 21)]):
        phi, el, u = spoke(turn, to, 2.0)
        P = [scalp().at(np.interp(-f, -u, phi), np.interp(-f, -u, el), h) for f, h in ((far, -.014), (far * .72, -.012), (far * .47, -.014), (far * .27, (.006 if abs(turn) < 40 else .026) + .010 * (i % 2)))]
        tip = at(P[0], .036)
        gather.append(dict(path=np.array(P + [tip * .45 + P[-1] * .55 + way * .012, tip - way * .05, tip + way * .03]), r=np.array([.036, .038, .036, .032, .027, .023, .022]) * g.uniform(.95, 1.05), tone=g.uniform(.94, 1.06), seed=300 + i, link=3.5))
    cap = dict(hair=Cornrows(rows + gather), tails=tied(T, way, [(.012, 5.60, .60), (.025, 5.45, .69), (.025, 5.17, .70), (0, 4.86, .66)], 9, narrow=.6, band=.056) + tails)
    # In the opening of a cap worn backwards one sees where the rows of the upper half begin
    rows, tails = lower("hat")
    first = [dict(w, path=w["path"][:4] - np.outer([0, 0, .5, 1], scalp().near_gap(w["path"][3:4])[1][0]) * .03, r=w["r"][:4], link=4.4) for w in upper(.85, .006, lambda phi: abs(phi) < 33)]
    hat = dict(hair=Cornrows(rows + first), tails=tails)
    rows, tails = lower("lid", True)
    lid = dict(hair=Cornrows(rows, 3.4), tails=tails)
    return {"open": bare, "cap": cap, "hat": hat, "lid": lid}
