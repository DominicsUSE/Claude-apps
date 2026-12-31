"""A photo studio for looking at the work: Cycles on the CPU, same light every time."""
import bpy, math, os, sys
import numpy as np
from mathutils import Matrix, Vector


def clear():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.gravity = (0, -9.81, 0)
    return s


def mesh(name, v, f, smooth=True):
    m = bpy.data.meshes.new(name)
    m.from_pydata([tuple(map(float, p)) for p in v], [], [tuple(map(int, q)) for q in f])
    m.validate()
    if smooth:
        m.polygons.foreach_set("use_smooth", [True] * len(m.polygons))
    o = bpy.data.objects.new(name, m)
    bpy.context.scene.collection.objects.link(o)
    return o


def paint(o, color, rough=0.8, colors=None, sheen=0.0, metal=0.0, clear=0.0):
    """color in sRGB 0-255. colors: one linear multiplier (or rgb) per vertex."""
    mat = bpy.data.materials.new(o.name)
    try:
        mat.use_nodes = True
    except Exception:
        pass
    b = mat.node_tree.nodes["Principled BSDF"]
    lin = [((c / 255) / 12.92 if c / 255 <= 0.04045 else ((c / 255 + 0.055) / 1.055) ** 2.4) for c in color]
    b.inputs["Base Color"].default_value = (*lin, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    b.inputs["Sheen Weight"].default_value = sheen
    b.inputs["Coat Weight"].default_value = clear
    if colors is not None:
        colors = np.asarray(colors, float)
        if colors.ndim == 1:
            colors = np.repeat(colors[:, None], 3, 1)
        layer = o.data.color_attributes.new("tone", "FLOAT_COLOR", "POINT")
        layer.data.foreach_set("color", np.c_[colors, np.ones(len(colors))].astype(np.float32).ravel())
        n, l = mat.node_tree.nodes, mat.node_tree.links
        at = n.new("ShaderNodeVertexColor")
        at.layer_name = "tone"
        mix = n.new("ShaderNodeVectorMath")
        mix.operation = "MULTIPLY"
        mix.inputs[1].default_value = lin
        l.new(at.outputs[0], mix.inputs[0])
        l.new(mix.outputs[0], b.inputs["Base Color"])
    o.data.materials.clear()
    o.data.materials.append(mat)
    return o


def strands(o, uv):
    """Lays client/PaintHair's map over a painted mesh, the way the game does."""
    at = os.path.join(os.environ["S"], "strands")
    if not os.path.exists(at + "_n.png"):
        from PIL import Image
        rng, N = np.random.default_rng(5), 512

        def noise(cx, cy, octaves):
            out, gain = np.zeros((N, N)), .5
            for _ in range(octaves):
                g = rng.uniform(-1, 1, (cy, cx))
                y, x = np.arange(N) / N * cy, np.arange(N) / N * cx
                j, i = y.astype(int), x.astype(int)
                fy, fx = (y - j)[:, None], (x - i)[None]
                fy, fx = fy * fy * (3 - 2 * fy), fx * fx * (3 - 2 * fx)
                at_ = lambda a, b: g[np.ix_((j + a) % cy, (i + b) % cx)]
                out += gain * ((at_(0, 0) * (1 - fx) + at_(0, 1) * fx) * (1 - fy) + (at_(1, 0) * (1 - fx) + at_(1, 1) * fx) * fy)
                cx, cy, gain = cx * 2, cy * 2, gain * .5
            return out
        smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
        h = noise(12, 2, 2) * .35 + noise(40, 2, 2) * .7 + noise(90, 3, 2) * 1.1
        dark, light = smooth(.25, -1.1, h) * .34, smooth(.25, 1.1, h) * .1
        deep = (dark > light)[..., None]
        rgba = np.concatenate([np.where(deep, [.09, .055, .035], [1, .93, .84]), np.maximum(dark, light)[..., None]], 2)
        Image.fromarray((rgba * 255).astype(np.uint8)).save(at + "_c.png")
        dx, dy = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 2.2, (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 2.2
        n = np.stack([-dx, dy, np.ones_like(h)], -1)
        n /= np.linalg.norm(n, axis=-1, keepdims=True)
        Image.fromarray(((n * .5 + .5) * 255).astype(np.uint8)).save(at + "_n.png")
    layer = o.data.uv_layers.new(name="uv")
    corner = np.empty(len(o.data.loops), int)
    o.data.loops.foreach_get("vertex_index", corner)
    layer.data.foreach_set("uv", (uv[corner] * [1, -1]).astype(np.float32).ravel())
    n, l = o.data.materials[0].node_tree.nodes, o.data.materials[0].node_tree.links
    b = n["Principled BSDF"]
    c, m = n.new("ShaderNodeTexImage"), n.new("ShaderNodeTexImage")
    c.image, m.image = (bpy.data.images.load(at + x, check_existing=True) for x in ("_c.png", "_n.png"))
    m.image.colorspace_settings.name = "Non-Color"
    c.image.alpha_mode = "CHANNEL_PACKED"
    mix = n.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    old = b.inputs["Base Color"].links[0].from_socket
    l.new(c.outputs[1], mix.inputs[0])
    l.new(old, mix.inputs[6])
    l.new(c.outputs[0], mix.inputs[7])
    l.new(mix.outputs[2], b.inputs["Base Color"])
    bump = n.new("ShaderNodeNormalMap")
    bump.inputs["Strength"].default_value = .8
    l.new(m.outputs[0], bump.inputs["Color"])
    l.new(bump.outputs[0], b.inputs["Normal"])


def lights():
    s = bpy.context.scene
    w = bpy.data.worlds.new("w")
    s.world = w
    try:
        w.use_nodes = True
    except Exception:
        pass
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.62, 0.7, 0.82, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.55
    for at, energy, size, col in (((-7, 11, -9), 900, 4, (1, 0.95, 0.88)), ((9, 5, -5), 180, 7, (0.8, 0.9, 1)), ((3, 9, 10), 700, 3, (1, 1, 1))):
        l = bpy.data.lights.new("l", "AREA")
        l.energy, l.size, l.color = energy, size, col
        o = bpy.data.objects.new("l", l)
        s.collection.objects.link(o)
        o.matrix_world = look(Vector(at), Vector((0, 3.5, 0)))
    g = mesh("floor", [(-40, 0, -40), (40, 0, -40), (40, 0, 40), (-40, 0, 40)], [(0, 3, 2, 1)], False)
    paint(g, (120, 124, 130), 0.9)
    return g


def look(eye, to):
    z = (eye - to).normalized()
    x = Vector((0, 1, 0)).cross(z).normalized()
    y = z.cross(x)
    return Matrix(((x.x, y.x, z.x, eye.x), (x.y, y.y, z.y, eye.y), (x.z, y.z, z.z, eye.z), (0, 0, 0, 1)))


def shoot(path, eye, to, w=500, h=700, lens=70, samples=24):
    s = bpy.context.scene
    s.render.engine = "CYCLES"
    s.cycles.samples = samples
    s.cycles.use_denoising = True
    s.cycles.max_bounces = 3
    s.render.threads_mode, s.render.threads = "FIXED", 2
    s.view_settings.view_transform = "AgX" if os.environ.get("AGX") else "Standard"
    s.render.resolution_x, s.render.resolution_y = w, h
    s.render.filepath = path
    if not s.camera:
        c = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
        s.collection.objects.link(c)
        s.camera = c
    s.camera.data.lens = lens
    s.camera.matrix_world = look(Vector(eye), Vector(to))
    out = os.dup(1)
    null = os.open(os.devnull, os.O_WRONLY)
    os.dup2(null, 1)
    try:
        bpy.ops.render.render(write_still=True)
    finally:
        os.dup2(out, 1)
    return path


def sheet(path, shots, w=420, h=620, cols=None, samples=20):
    """shots: list of (eye, to, lens). Pastes them side by side."""
    from PIL import Image
    ims = []
    for k, (eye, to, lens) in enumerate(shots):
        ims.append(Image.open(shoot(f"{path}.{k}.png", eye, to, w, h, lens, samples)).convert("RGB"))
        os.remove(f"{path}.{k}.png")
    cols = cols or len(ims)
    rows = -(-len(ims) // cols)
    out = Image.new("RGB", (cols * w, rows * h))
    for k, im in enumerate(ims):
        out.paste(im, (k % cols * w, k // cols * h))
    out.save(path)


def around(to=(0, 3.2, 0), dist=15, up=0.6, angles=(0, 45, 90, 180), lens=70):
    """0 is the front, 90 the rider's left side."""
    return [((to[0] - math.sin(math.radians(a)) * dist, to[1] + up, to[2] - math.cos(math.radians(a)) * dist), to, lens) for a in angles]
