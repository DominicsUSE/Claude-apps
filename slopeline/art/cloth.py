"""Cutting and draping clothes.

A garment starts as a clean solid (body plus ease, sleeves, trouser legs, all blended), is cut
open at its hems, then falls onto the body as real cloth. What comes out is folds that gravity
and the pose put there, not noise.
"""
import bpy, bmesh, trimesh
import numpy as np
from scipy.spatial import cKDTree
from skimage import measure
from mathutils import Vector
from mathutils.bvhtree import BVHTree
import human as h
import studio as st

P, R = h.POSE_P, h.POSE_R


class Form:
    """A tailor's dummy: one build of body in the cutting pose, with what we need to know of it."""

    def __init__(self, targets=None, **fit):
        self.all = h.fit(h.sculpt(targets or h.macro(0.7, 0.55, 0.45, 0.6, caucasian=0.4, african=0.3, asian=0.3)), **fit)
        self.v = self.all[:13380]
        self.w = h.bone_weights()[:13380]
        self.f = h.body_faces()
        used = np.zeros(13380, bool)
        used[[i for f in self.f for i in f]] = True
        # Denser points for distances
        o = st.mesh("form", self.v, self.f)
        m = o.modifiers.new("s", "SUBSURF")
        m.levels = 2
        d = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
        n = len(d.vertices)
        self.p = np.empty(n * 3)
        d.vertices.foreach_get("co", self.p)
        self.p = self.p.reshape(-1, 3)
        self.n = np.empty(n * 3)
        d.vertices.foreach_get("normal", self.n)
        self.n = self.n.reshape(-1, 3)
        bpy.data.objects.remove(o)
        tree = cKDTree(self.v[used])
        dist, i = tree.query(self.p, k=3)
        k = 1 / (dist + 1e-6) ** 2
        k /= k.sum(1, keepdims=True)
        self.pw = (self.w[used][i] * k[:, :, None]).sum(1)
        self.tree = cKDTree(self.p)

    def region(self, bones, least=0.35):
        on = self.pw[:, [h.BONES.index(b) for b in bones]].sum(1) > least
        return cKDTree(self.p[on]), self.n[on]

    def weights(self, q, k=12):
        d, i = self.tree.query(q, k=k)
        w = 1 / (d + 0.02)
        w /= w.sum(1, keepdims=True)
        return (self.pw[i] * w[:, :, None]).sum(1)


def gap(q, region):
    tree, n = region
    d, i = tree.query(q)
    s = np.einsum("ij,ij->i", q - tree.data[i], n[i])
    return np.where(s < -0.45 * d, -d, d)  # past an open end counts as outside


def smin(a, b, k):
    t = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b * (1 - t) + a * t - k * t * (1 - t)


def tube(q, pts, radii, flat=1.0):
    """Distance to a chain of rounded cones."""
    out = None
    for a, b, ra, rb in zip(pts[:-1], pts[1:], radii[:-1], radii[1:]):
        a, b = np.asarray(a, float), np.asarray(b, float)
        t = np.clip((q - a) @ (b - a) / ((b - a) @ (b - a)), 0, 1)
        d = np.linalg.norm(q - a - t[:, None] * (b - a), axis=1) - (ra + (rb - ra) * t)
        out = d if out is None else smin(out, d, 0.08)
    return out


def trunk(q, rows, power=2.4):
    """Distance (roughly) to a stack of superellipses: y, half width, half depth, z of the middle."""
    r = np.array(sorted(rows), float)
    y = np.clip(q[:, 1], r[0, 0], r[-1, 0])
    a, b, c = (np.interp(y, r[:, 0], r[:, i]) for i in (1, 2, 3))
    u, w = np.abs(q[:, 0]) / a, np.abs(q[:, 2] - c) / b
    k = (u ** power + w ** power) ** (1 / power)
    side = (k - 1) * np.minimum(a, b)
    over = np.maximum(q[:, 1] - r[-1, 0], r[0, 0] - q[:, 1])
    return np.maximum(side, over)


def solid(field, low, high, step=0.045):
    axes = [np.arange(a, b + step, step) for a, b in zip(low, high)]
    g = np.stack(np.meshgrid(*axes, indexing="ij"), -1)
    d = np.empty(g.shape[:3]).ravel()
    q = g.reshape(-1, 3)
    for k in range(0, len(q), 200000):
        b = q[k:k + 200000]
        edge = np.maximum(np.array(low) - b, b - np.array([a[-1] for a in axes])).max(1) + step * 1.5
        d[k:k + 200000] = np.maximum(field(b), edge)
    v, f, _, _ = measure.marching_cubes(d.reshape(g.shape[:3]), 0, spacing=(step,) * 3)
    v = v + np.array(low)
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    if np.einsum("ij,ij->i", a, np.cross(b, c)).sum() < 0:
        f = f[:, ::-1]
    m = max(trimesh.Trimesh(v, f).split(only_watertight=False), key=lambda m: len(m.vertices))
    return np.array(m.vertices), np.array(m.faces)


def tidy(v, f, rounds=3, size=None):
    """Even triangles out of marching cubes ones."""
    o = st.mesh("t", v, f)
    m = o.modifiers.new("r", "REMESH")
    m.mode, m.voxel_size = "VOXEL", size or 0.05
    s = o.modifiers.new("s", "SMOOTH")
    s.iterations, s.factor = rounds, 0.5
    return apply(o)


def apply(o):
    d = o.evaluated_get(bpy.context.evaluated_depsgraph_get())
    m = bpy.data.meshes.new_from_object(d)
    o.modifiers.clear()
    o.data = m
    return o


def cut(o, planes):
    """Throws away what lies beyond each plane (point, normal), optionally only near a point."""
    bm = bmesh.new()
    bm.from_mesh(o.data)
    for pl in planes:
        at, n = Vector(pl[0]), Vector(pl[1])
        reach = pl[2] if len(pl) > 2 else 1e9
        faces = [f for f in bm.faces if (f.calc_center_median() - at).length < reach]
        geom = faces + list({e for f in faces for e in f.edges}) + list({v for f in faces for v in f.verts})
        bmesh.ops.bisect_plane(bm, geom=geom, plane_co=at, plane_no=n, dist=1e-4)
        gone = [f for f in bm.faces if (f.calc_center_median() - at).length < reach and (f.calc_center_median() - at).dot(n) > 0]
        bmesh.ops.delete(bm, geom=gone, context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    # Keep the largest piece
    seen, best = set(), []
    for v in bm.verts:
        if v in seen:
            continue
        stack, part = [v], []
        seen.add(v)
        while stack:
            a = stack.pop()
            part.append(a)
            for e in a.link_edges:
                b = e.other_vert(a)
                if b not in seen:
                    seen.add(b)
                    stack.append(b)
        if len(part) > len(best):
            best = part
    best = set(best)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v not in best], context="VERTS")
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(o.data)
    bm.free()
    return o


def coords(o):
    a = np.empty(len(o.data.vertices) * 3)
    o.data.vertices.foreach_get("co", a)
    return a.reshape(-1, 3)


def faces(o):
    return np.array([p.vertices[:] for p in o.data.polygons])


def drape(o, form, frames=30, pin=None, grow=0.06, stiff=15, bend=0.5, mass=0.3, gravity=1.0, gap_=0.02, colliders=(), selfhit=False, air=1.0, press=0.0, rest=None, quality=6):
    """Lets the garment fall. pin: weight per vertex. grow: how much more cloth than form."""
    s = bpy.context.scene
    s.frame_start, s.frame_end = 1, frames
    s.gravity = (0, -9.81 * gravity, 0)
    body = st.mesh("body", form.v, form.f)
    sm = body.modifiers.new("s", "SUBSURF")
    sm.levels = 1
    hits = [body, *colliders]
    for b in hits:
        b.modifiers.new("c", "COLLISION")
        b.collision.thickness_outer = gap_
        b.collision.cloth_friction = 12
    c = o.modifiers.new("cloth", "CLOTH")
    q = c.settings
    q.quality, q.mass, q.air_damping = quality, mass, air
    if rest is not None:  # the cloth as it was cut, before it was bunched up to fit
        o.shape_key_add(name="Basis")
        key = o.shape_key_add(name="rest")
        key.data.foreach_set("co", np.asarray(rest, float).ravel())
        key.value = 0
        q.rest_shape_key = key
    q.tension_stiffness = q.compression_stiffness = stiff
    q.shear_stiffness = stiff * 0.4
    q.bending_stiffness = bend
    q.tension_damping = q.compression_damping = 5
    q.shrink_min = -grow
    if press:
        q.use_pressure, q.uniform_pressure_force = True, press
    if pin is not None:
        g = o.vertex_groups.new(name="pin")
        for i in np.nonzero(pin > 0.001)[0]:
            g.add([int(i)], float(pin[i]), "REPLACE")
        q.vertex_group_mass = "pin"
        q.pin_stiffness = 3
    k = c.collision_settings
    k.distance_min, k.collision_quality = gap_, 3
    k.use_self_collision = selfhit
    k.self_distance_min = gap_
    c.point_cache.frame_end = frames
    for f in range(1, frames + 1):
        s.frame_set(f)
    apply(o)
    for b in [body]:
        bpy.data.objects.remove(b)
    return o


def relax(o, n=2, factor=0.5, keep_rim=True):
    m = o.modifiers.new("s", "SMOOTH")
    m.iterations, m.factor = n, factor
    return apply(o)
