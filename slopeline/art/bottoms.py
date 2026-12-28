"""Trousers and shorts."""
import bpy
import numpy as np
import cloth as c
import make as mk
from garments import *
from garments import NECK, SIDES, P, R


def rise(v, F, ease=.12, still=1.4):
    """Draped cloth hangs far below the crotch, which makes legs look short. Takes it up.
    still: the height under which nothing moves."""
    def low(p):
        return p[(np.abs(p[:, 0]) < .04) & (p[:, 1] > 1.5), 1].min()
    up, y = max(low(F.v) - ease - low(v), 0), v[:, 1]
    fade = lambda t: np.clip(t, 0, 1) ** 2 * (3 - 2 * np.clip(t, 0, 1))
    v = v.copy()
    k = np.exp(-(v[:, 0] / .2) ** 2) * fade((3.05 - y) / .8) * fade((y - still) / .5)
    v[:, 1] += up * k
    return v + (between(v, F, HIPS, least=lambda p: .03) - v) * fade(k * 2)[:, None]


def legs(F, widths, cut=1.93, tilt=-.45, by=.22, length=1.34, shoes=True, hold=True, ankle=None, ease=.06, out=.05, back=.02, reach=.7, still=1.4, **kw):
    """Draped trousers and the planes of their hems."""
    ends_ = leg_cut(cut, tilt, reach)
    o = dict(step=.058, frames=24, bend=5, stiff=25, mass=.5)
    o.update(kw)
    feet = shoe_dummies() if shoes else []
    pins = lambda q: np.maximum(waist_pin(q), hem_pin(q, ends_)) if hold else waist_pin(q)
    v, f, _ = cloth(slack(widths, F, out=out, back=back, ease=ease), (-1.3, .05, -1.4), (1.3, 3.5, .7), [((0, 3.2, 0), (0, 1, 0)), *ends_], F, pins,
                    extra=dict(legs=length, wide=1.0), colliders=feet, **o)
    for x in feet:
        bpy.data.objects.remove(x)
    v = tucked(rise(lower(v, by) if by else v, F, still=still), F)
    return v, f, leg_cut(cut, tilt, reach + .1, by)


def sew_legs(g, ends_, role="main", mat="Fabric", tone=.76, inside=True, hem=.012, to=1.95):
    g.seam([limb_line(g.tree, "Leg", s, 4, .05, to) for s, _ in SIDES], .034, .011, role, mat, tone=tone)
    if inside:
        lines = [(limb_line(g.tree, "Leg", s, 176, .42, to, 13), k) for s, k in SIDES]
        g.seam([q[q[:, 0] * k > .1] for q, k in lines], .03, .01, mat=mat, tone=tone)  # not across the gap between the legs
    if hem:
        g.seam([slice_ring(*g.parts[0][0].ready, at, n, r, .07) for at, n, r in ends_], hem, .011, mat=mat, tone=tone)


def mouths(g, role="main", mat="Fabric", tone=.66):
    g.seam([[(k * .2, 3.12, -.6), (k * .34, 2.98, -.65), (k * .46, 2.72, -.6)] for _, k in SIDES], .022, .015, role, mat, tone=tone)


def Chinos():
    """Heavy twill, wide in the thigh, with welt pockets behind and what is left of a crease."""
    F = form()
    v, f, ends_ = legs(F, [(.12, .33), (.5, .37), (1, .33), (1.5, .31), (2.15, .32)], length=1.24, bend=8, stiff=30, mass=.55)
    tone = np.full(len(v), .95)
    for s, _ in SIDES:
        for b in ("UpperLeg", "LowerLeg"):
            q = (v - P[s + b]) @ R[s + b]
            on = np.exp(-(q[:, 0] / .025) ** 2) * (q[:, 2] < 0) * (q[:, 1] < 0) * (q[:, 1] > -1.35) * (np.linalg.norm(q[:, [0, 2]], axis=1) < .6)
            tone = np.maximum(tone, .95 + .07 * on)
    g = Garment(v, f, F, near=3200, far=560, hem={"where": lambda p: p[1] < 1.0}, soft=8, tone=tone)
    sew_legs(g, ends_)
    mouths(g)
    for _, k in SIDES:
        g.seam([[(k * .16, 2.9, .9), (k * .4, 2.9, .9)]], .035, .013, tone=.66)
    return g.parts, F


def bellows(g, at, right, size=(.17, .21), depth=.09, role="main", tone=.95):
    """A pocket with a gusset, and the flap that closes it."""
    a, b = size
    g.patch([(-a, -b), (a, -b), (a, b * .8), (-a, b * .8)], at, right, role=role, lift=depth, tuck=.0, step=.08, tone=tone, far=24)
    at = np.array(at, float)
    g.patch([(-a - .015, -.04), (0, -.075), (a + .015, -.04), (a + .015, .06), (-a - .015, .06)], at + (0, b * .74, 0), right, role=role, lift=depth + .03, tuck=.01, step=.07, tone=tone * .93, far=12)
    r = np.array(right, float)
    for x in (-.11, .11):
        g.patch([(x + p, -.005 + q) for p, q in ((-.02, -.02), (.02, -.02), (.02, .02), (-.02, .02))], at + (0, b * .74, 0), right, mat="Metal", color="8f8a7c", lift=depth + .045, step=.03)


def Cargos():
    """Ripstop: a pocket on each thigh and a second layer over the knee."""
    F = form()
    v, f, ends_ = legs(F, [(.12, .36), (.5, .41), (1, .37), (1.5, .35), (2.15, .34)], length=1.32, bend=4, mass=.45)
    g = Garment(v, f, F, near=3300, far=560, hem={"where": lambda p: p[1] < 1.0}, soft=8)
    sew_legs(g, ends_)
    mouths(g)
    for s, k in SIDES:
        q = limb_point("Leg", s, .62, 0, g.tree, 0)
        side = R[s + "UpperLeg"] @ np.array([0, 0, -1.0])  # front of the thigh, seen from the side
        bellows(g, q, side)
        knee = [limb_point("Leg", s, t, a, g.tree, 0) for t, a in ((.72, 60), (.72, 118), (1.0, 118), (1.3, 112), (1.3, 66), (1.0, 60), (.72, 60))]
        g.seam([knee], .02, .014, tone=.72)
        g.patch([(-.14, -.13), (.14, -.13), (.14, .11), (-.14, .11)], (k * .28, 2.82, .8), (1, 0, 0), lift=.018, tone=.92, step=.09)
        g.patch([(-.15, -.03), (.15, -.03), (.15, .04), (-.15, .04)], (k * .28, 2.94, .8), (1, 0, 0), lift=.034, tone=.84, step=.09)
    return g.parts, F


def Shorts():
    """Wide, to the knee."""
    F = form()
    v, f, ends_ = legs(F, [(.1, .33), (.5, .36), (1.0, .37), (1.2, .37)], cut=.98, tilt=0, by=0, length=1.02, shoes=False, hold=False, bend=5, mass=.4, reach=.75, out=.1, still=2.05)
    g = Garment(v, f, F, near=2400, far=420, hem={"where": lambda p: p[1] < 2.6}, soft=8)
    sew_legs(g, leg_cut(.92, 0, .66), to=.96, inside=False)
    mouths(g)
    for _, k in SIDES:
        g.patch([(-.14, -.14), (.14, -.14), (.14, .13), (-.14, .13)], (k * .28, 2.8, .8), (1, 0, 0), lift=.018, tone=.9, step=.09)
    return g.parts, F


def Track():
    """Piped down the side and gathered at the ankle."""
    F = form()
    v, f, ends_ = legs(F, [(.12, .33), (.5, .37), (1, .34), (1.5, .32), (1.84, .27), (2.15, .2)], cut=1.86, tilt=-.1, by=.02, length=1.3, shoes=False, bend=1.5, mass=.35, reach=.6)
    g = Garment(v, f, F, near=3200, far=560, hem={"where": lambda p: p[1] < 1.0}, soft=8, mat="SmoothPlastic")
    for a, w in ((-7, .05), (3, .05), (13, .05)):
        g.seam([limb_line(g.tree, "Leg", s, a, .06, 1.84) for s, _ in SIDES], w, .012, "second", "SmoothPlastic", tone=1, far=36 if a == 3 else 0)
    mouths(g, mat="SmoothPlastic")
    for s, k in SIDES:
        b = s + "LowerLeg"
        q = slice_ring(*g.parts[0][0].ready, along(b, 0, -1.3 * .82 - .02, 0), down(b), .5, .02)
        rows = [q + (q - q.mean(0)) * [.02, 0, .02] - R[b] @ np.array([0, y, 0]) * -1 for y in (0,)]
        g.seam([q], .1, .02, tone=.8, mat="Fabric")
    return g.parts, F


def Race():
    """Cut close, with stretch ribs over the knee and a zip at each ankle."""
    F = form()
    v, f, ends_ = legs(F, [(.12, .3), (.5, .32), (1, .265), (1.5, .24), (2.15, .19)], cut=1.9, tilt=-.15, by=.03, length=1.1, shoes=False, bend=9, stiff=35, mass=.6, reach=.55, out=.02)
    n = mk.normals(v, f)
    up = np.zeros(len(v))
    for s, _ in SIDES:
        q = (v - P[s + "LowerLeg"]) @ R[s + "LowerLeg"]
        on = np.clip(1.2 - np.linalg.norm((q - (0, -.02, -.22)) / (.2, .34, .2), axis=1), 0, .3) / .3
        up = np.maximum(up, on)
    v = v + n * (.035 * up)[:, None]
    g = Garment(v, f, F, near=3400, far=560, hem={"where": lambda p: p[1] < 1.0}, soft=8, mat="Leather")

    def flank(p):  # the outside of the thigh, narrowing to the knee
        out = np.full(len(p), 1.0)
        for s, k in SIDES:
            l = (p - P[s + "UpperLeg"]) @ R[s + "UpperLeg"]
            t = -l[:, 1] / 1.3
            a = np.abs(np.arctan2(l[:, 2], l[:, 0] * k))
            on = (p[:, 0] * k > .0) & (t > .02) & (t < .98)
            out = np.where(on, np.minimum(out, a - .62 * (1 - .75 * t)), out)
        return out
    g.block((flank, "second", None))
    for s, _ in SIDES:
        rows = [[limb_point("Leg", s, t, a, g.tree, 0) for a in (56, 72, 90, 108, 124)] for t in (.8, .85, .9, .95, 1.06, 1.11, 1.16, 1.21)]
        g.seam(rows, .026, .016, mat="Fabric", color="2b2c2f", tone=1)
        g.seam([[limb_point("Leg", s, t, 196, g.tree, 0) for t in np.linspace(1.6, 1.88, 5)]], .02, .02, mat="Metal", color="8d9094", tone=1)
    sew_legs(g, ends_, mat="Leather", tone=.62, hem=.03, to=1.88)
    return g.parts, F
