"""The mountains round the alpine course, as one piece of country.

The road only shapes the land a couple of hundred studs either side of it (src/shared/Land.luau).
Everything beyond is made here: crests and valleys are laid out by hand so that each part of the
ride has something to look at, water and frost then carve them, and snow, wood and scree settle
where they would. The result is cut into tiles that join without a seam, fine where a rider can
see them close and coarse where nobody can, and packed as src/client/Alps/Massif*.luau. The
plain stand-ins for Low graphics are cut from the same country and written into Horizon.luau.

    python peaks.py [stage]     shape, detail, sight, skin, mesh, sheets: run from that stage on, the ones before from their files
"""
import glob, os, subprocess, sys, time
import numpy as np
from numba import njit, prange
from scipy import ndimage as nd, sparse
from scipy.interpolate import LinearNDInterpolator
from scipy.sparse.linalg import spsolve

HERE = os.path.dirname(os.path.abspath(__file__))
GAME = os.path.normpath(os.path.join(HERE, "../.."))
WORK = os.environ.get("ALPS_WORK", os.path.join("/tmp", "alps_peaks"))
STEP = 12.0  # studs between points of the country
X0, Z0, NX, NZ = -10400.0, -8800.0, 705, 1321
SUN = np.array([.79, .53, -.30])  # morning, from the east and a little ahead of the rider, as client/Mood.luau has it

# x, z, height. The road runs from (-6000, 4200) at 1500 to (-5970, -4400) at 484, towards -Z.
CRESTS = {
    # Pale limestone in a long wall across the valley from the pass village and the high wood.
    "chain": [(-7100, 6700, 1700), (-7900, 5700, 1880), (-8250, 4900, 1980), (-8330, 4350, 1840), (-8420, 3800, 2060), (-8300, 3250, 1890), (-8500, 2700, 2010), (-8430, 2150, 1800), (-8650, 1550, 1720), (-8350, 1000, 1610)],
    # A broad dome under snow over the larch wood.
    "dome": [(-8350, 1000, 1610), (-7980, 620, 1760), (-7700, 330, 1770), (-7820, -120, 1640), (-8250, -650, 1420), (-8700, -1350, 1500)],
    "far west": [(-8700, -1350, 1500), (-8950, -2100, 1640), (-8750, -2800, 1520), (-8800, -3500, 1400), (-8350, -4000, 1380)],
    # The Weisskogel: the landmark. A long shoulder to the south, the summit, a steep north side.
    "white": [(-8350, -4000, 1380), (-7980, -4180, 1500), (-7830, -4480, 1530), (-7860, -4800, 1700), (-7800, -5050, 1800), (-7700, -5330, 1600), (-7560, -5800, 1290), (-7250, -6350, 1130), (-6850, -6900, 1210)],
    "north": [(-6850, -6900, 1210), (-6250, -7300, 1390), (-5700, -7450, 1290), (-5150, -7550, 1450), (-4650, -7250, 1240), (-4100, -6900, 1160), (-3500, -6300, 1210)],
    "east wood": [(-3500, -6300, 1210), (-3350, -5400, 1080), (-3150, -4600, 1190), (-3300, -3800, 1060), (-3150, -3100, 1150)],
    # A dark horn over the gorge, against the morning light.
    "horn": [(-3150, -3100, 1150), (-3420, -2550, 1330), (-3600, -2150, 1720), (-3680, -2000, 1840), (-3640, -1820, 1700), (-3480, -1350, 1400), (-3300, -800, 1290)],
    "east": [(-3300, -800, 1290), (-3380, -200, 1440), (-3700, 350, 1690), (-3620, 850, 1560), (-3860, 1350, 1810), (-4000, 1850, 1640), (-4350, 2350, 1600), (-4600, 2850, 1880), (-4750, 3350, 2010), (-4900, 3900, 1900), (-5050, 4600, 1950), (-5500, 5400, 1830), (-6200, 6200, 1900), (-7100, 6700, 1700)],
    # Arms that come down from the crests towards the valleys.
    "chain arm 1": [(-8420, 3800, 2060), (-8050, 3700, 1560), (-7750, 3780, 1230)],
    "chain arm 2": [(-8500, 2700, 2010), (-8100, 2620, 1520), (-7800, 2450, 1250)],
    "chain arm 3": [(-8250, 4900, 1980), (-7850, 4750, 1500), (-7600, 4800, 1260)],
    "dome east": [(-7700, 330, 1770), (-7250, 420, 1480), (-6900, 560, 1330)],
    "dome south": [(-7820, -120, 1640), (-7400, -420, 1180), (-7050, -560, 900)],
    "white shoulder": [(-7850, -4640, 1600), (-7620, -4490, 1520), (-7380, -4330, 1360), (-7200, -4150, 1080), (-7060, -3960, 700)],
    "white east": [(-7800, -5050, 1800), (-7560, -5110, 1590), (-7360, -5080, 1430), (-7140, -4980, 1080), (-6950, -4880, 680)],
    "white north": [(-7560, -5800, 1290), (-7200, -5780, 980), (-6850, -5850, 720)],
    "horn west": [(-3680, -2000, 1840), (-3930, -1960, 1420), (-4180, -1990, 1130), (-4450, -1900, 900)],
    "horn south": [(-3640, -1820, 1700), (-3860, -1560, 1240), (-4080, -1300, 960)],
    "horn north": [(-3600, -2150, 1720), (-3850, -2500, 1210), (-4080, -2820, 840)],
    "east arm 1": [(-3700, 350, 1690), (-4050, 260, 1280), (-4300, 120, 1010)],
    "east arm 2": [(-3860, 1350, 1810), (-4250, 1150, 1400), (-4500, 1080, 1130)],
    "kettle": [(-4750, 3350, 2010), (-5150, 3250, 1850)],
    "kettle south": [(-4600, 2850, 1880), (-5000, 2550, 1620), (-5450, 2350, 1420)],
    "quarry arm": [(-5400, 100, 1330), (-5200, -330, 1220), (-4990, -720, 1020)],
    "quarry hill": [(-5760, 120, 1330), (-5560, 260, 1370), (-5330, 330, 1250), (-5100, 260, 1060)],
    "bend hill": [(-5880, -2280, 880), (-5980, -2620, 1010), (-6080, -3050, 1110), (-6190, -3500, 1130), (-6320, -3920, 940), (-6450, -4200, 680)],
    "east foot 1": [(-3150, -3100, 1150), (-3700, -3250, 890), (-4300, -3300, 640)],
    "east foot 2": [(-3150, -4600, 1190), (-3800, -4550, 880), (-4500, -4500, 600)],
    "north arm": [(-5150, -7550, 1450), (-5250, -6950, 960), (-5350, -6450, 640)],
    "west foot": [(-8950, -2100, 1640), (-8350, -2150, 1210), (-7850, -2250, 860)],
    "west foot 2": [(-8700, -1350, 1500), (-8150, -1300, 1120), (-7700, -1400, 850)],
}
STREAMS = {
    "west": [(-7450, 1250, 1130), (-7350, 1900, 1000), (-7280, 2700, 930), (-7200, 3600, 870), (-7050, 4500, 800), (-6750, 5600, 700), (-6500, 7000, 600)],
    "kettle": [(-5700, 1650, 1060), (-5250, 1350, 1000), (-4850, 900, 930), (-4720, 300, 875), (-4600, -300, 840), (-4480, -780, 812), (-4540, -1170, 787), (-4770, -1400, 765)],
    "gorge": [(-5520, -1250, 545), (-6000, -1420, 510), (-6500, -1700, 480), (-6880, -2300, 445), (-7000, -3000, 405), (-6880, -3700, 372), (-6780, -4350, 345), (-6600, -5000, 325), (-6350, -5700, 300), (-6000, -6300, 280), (-5400, -6100, 270), (-4600, -5700, 240)],
    "meadow": [(-4750, -2450, 640), (-4780, -2900, 470), (-4900, -3500, 390), (-5150, -4300, 350), (-5400, -5100, 320), (-5750, -5800, 296), (-6000, -6300, 280)],
    "gallery": [(-6750, 100, 900), (-6640, -500, 700), (-6550, -1100, 560), (-6500, -1700, 480)],
    "out west": [(-7700, -900, 900), (-7450, -1400, 640), (-7150, -1950, 490), (-6880, -2300, 445)],
}


def grid():
    return np.meshgrid(X0 + np.arange(NX) * STEP, Z0 + np.arange(NZ) * STEP, indexing="ij")


# Ice: the middle of each glacier, how high its surface stands and how far it reaches to either side.
ICE = {
    "white": [(-7700, -4870, 1500, 110), (-7590, -4810, 1400, 170), (-7450, -4730, 1270, 170), (-7320, -4650, 1110, 120), (-7220, -4580, 950, 80), (-7130, -4520, 820, 45)],
    "dome": [(-7640, 380, 1735, 230), (-7470, 240, 1640, 230), (-7320, 120, 1500, 170), (-7210, 30, 1370, 110), (-7130, -40, 1260, 50)],
    "horn": [(-3790, -2130, 1500, 70), (-3880, -2210, 1390, 95), (-3970, -2280, 1260, 80), (-4040, -2330, 1150, 40)],
}


# ---------------------------------------------------------------- the land by the road

SAMPLE = """
local fs, process = require("@lune/fs"), require("@lune/process")
local L = require("%s/tests/loader")
local a = process.args
local course = L.require(a[1] .. "/src/shared/Courses").get("Alpine")
local Land = L.require(a[1] .. "/src/shared/Land")
local ground = Land.forCourse(course, Land.Styles.Alpine)
local x0, z0, nx, nz, step = tonumber(a[3]), tonumber(a[4]), tonumber(a[5]), tonumber(a[6]), tonumber(a[7])
local b = buffer.create(nx * nz * 8)
for i = 0, nx - 1 do
	for j = 0, nz - 1 do
		local h, edge = ground(x0 + i * step, z0 + j * step)
		buffer.writef32(b, (i * nz + j) * 8, math.max(h, -1e5))
		buffer.writef32(b, (i * nz + j) * 8 + 4, math.min(edge, 1e5))
	end
end
fs.writeFile(a[2], b)
local road = {}
for i = 1, course.n, 5 do
	local p = course.main.P[i]
	table.insert(road, string.format("%%.1f %%.1f %%.1f", p.X, p.Y, p.Z))
end
fs.writeFile(a[2] .. ".road", table.concat(road, "\\n"))
"""


def land():
    """Height of the game's own land on our grid, how far that is from the road, and the road."""
    script, out = os.path.join(WORK, "sample.luau"), os.path.join(WORK, "land.bin")
    with open(script, "w") as f:
        f.write(SAMPLE % os.path.relpath(GAME, WORK))
    subprocess.run(["lune", "run", script, GAME, out, str(X0), str(Z0), str(NX), str(NZ), str(STEP)], check=True)
    b = np.fromfile(out, "<f4").reshape(NX, NZ, 2)
    return b[..., 0].astype(float), b[..., 1].astype(float), np.loadtxt(out + ".road")


# ---------------------------------------------------------------- noise

@njit(cache=True)
def _grad(i, j, seed):
    h = (i * 374761393 + j * 668265263 + seed * 974711) & 0x7fffffff
    h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
    a = (h ^ (h >> 16)) % 4096 / 4096 * 6.283185307
    return np.cos(a), np.sin(a)


@njit(parallel=True, cache=True)
def perlin(x, z, seed):
    """Smooth noise, about -1 to 1, at arrays of places."""
    out = np.empty_like(x)
    fx, fz, fo = x.ravel(), z.ravel(), out.ravel()
    for k in prange(len(fx)):
        i, j = int(np.floor(fx[k])), int(np.floor(fz[k]))
        a, b = fx[k] - i, fz[k] - j
        u, v = a * a * a * (a * (a * 6 - 15) + 10), b * b * b * (b * (b * 6 - 15) + 10)
        g = _grad(i, j, seed); p = g[0] * a + g[1] * b
        g = _grad(i + 1, j, seed); q = g[0] * (a - 1) + g[1] * b
        g = _grad(i, j + 1, seed); r = g[0] * a + g[1] * (b - 1)
        g = _grad(i + 1, j + 1, seed); s = g[0] * (a - 1) + g[1] * (b - 1)
        fo[k] = ((p + (q - p) * u) * (1 - v) + (r + (s - r) * u) * v) * 1.5
    return out


def fbm(x, z, size, seed, octaves=4, gain=.5):
    out, high, total = 0, 1, 0
    for k in range(octaves):
        f = 2.03 ** k / size
        out = out + perlin(x * f + k * 17.7, z * f - k * 9.2, seed + k) * high
        total += high
        high *= gain
    return out / total


def ridged(x, z, size, seed, octaves=5, gain=.5):
    """Sharp crests that carry their detail on top and leave the hollows calm, 0 to 1."""
    out, high, total, weight = 0, 1, 0, 1
    for k in range(octaves):
        f = 2.07 ** k / size
        fold = (1 - np.minimum(np.abs(perlin(x * f + k * 13.1, z * f - k * 5.3, seed + k)) * 1.7, 1)) ** 2 * weight
        out = out + fold * high
        total += high
        weight = np.minimum(fold * 2, 1)
        high *= gain
    return out / total


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- laying it out

def trace(lines, step):
    """Points every few studs along polylines: x, z, height, and which line."""
    out = []
    for k, line in enumerate(lines):
        p = np.array(line, float)
        for a, b in zip(p[:-1], p[1:]):
            n = max(int(np.hypot(*(b - a)[:2]) / step), 1)
            out.append(np.c_[a + (b - a) * np.linspace(0, 1, n, endpoint=False)[:, None], np.full(n, k)])
        out.append(np.r_[p[-1], k][None])
    return np.concatenate(out)


def envelope(near, edge):
    """A skin stretched over the crests, down into the valleys and onto the land by the road."""
    m = 4
    nx, nz = (NX - 1) // m + 1, (NZ - 1) // m + 1
    s = STEP * m
    fixed = np.full((nx, nz), np.nan)

    def pin(points, wander):
        x, z = points[:, 0], points[:, 1]
        x = x + fbm(x, z, 420, 71, 2) * wander
        z = z + fbm(x, z, 420, 83, 2) * wander
        i, j = np.round((x - X0) / s).astype(int), np.round((z - Z0) / s).astype(int)
        ok = (i >= 0) & (j >= 0) & (i < nx) & (j < nz)
        return i[ok], j[ok], points[ok, 2]
    for lines, wander in ((STREAMS, 90), (CRESTS, 70)):
        i, j, h = pin(trace(lines.values(), s * .6), wander)
        fixed[i, j] = h
    e, h = edge[::m, ::m], near[::m, ::m]
    by = (e < 226) & (h > -9e4)
    fixed[by] = h[by]
    clear = (e >= 226) & (e < 226 + s * 1.5)  # nothing pinned right against the road's land
    fixed[clear] = np.nan
    fixed[0], fixed[-1] = 900, 700
    fixed[:, 0], fixed[:, -1] = 500, 1100
    ids = np.arange(nx * nz).reshape(nx, nz)
    known = ~np.isnan(fixed)
    rows, cols, vals, rhs = [], [], [], np.where(known, fixed, 0).ravel()
    rows.append(ids[known]), cols.append(ids[known]), vals.append(np.ones(known.sum()))
    free = ~known
    count = np.zeros(free.sum())
    for a, b in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        i, j = np.nonzero(free)
        rows.append(ids[free]), cols.append(ids[i + a, j + b]), vals.append(np.full(len(i), -1.0))
        count += 1
    rows.append(ids[free]), cols.append(ids[free]), vals.append(count)
    A = sparse.csr_matrix((np.concatenate(vals), (np.concatenate(rows), np.concatenate(cols))), shape=(nx * nz,) * 2)
    out = spsolve(A.tocsc(), rhs).reshape(nx, nz)
    return np.clip(nd.zoom(out, (NX / nx, NZ / nz), order=1, grid_mode=False)[:NX, :NZ], 150, 2400)


# ---------------------------------------------------------------- water and frost

@njit(cache=True)
def drain(h, fixed, eps, seed):
    """Order in which water would fill the country from its outlets, and where each cell drains.
    A little chance in which way it takes keeps streams from running along the grid."""
    np.random.seed(seed)
    nx, nz = h.shape
    n = nx * nz
    H = h.ravel().copy()
    seen = np.zeros(n, np.uint8)
    rec = np.arange(n)
    order = np.empty(n, np.int64)
    heap_h, heap_i = np.empty(n + 1), np.empty(n + 1, np.int64)
    size = 0
    count = 0
    DI, DJ = (1, 1, 0, -1, -1, -1, 0, 1), (0, 1, 1, 1, 0, -1, -1, -1)
    for i in range(nx):
        for j in range(nz):
            if fixed[i, j] or i == 0 or j == 0 or i == nx - 1 or j == nz - 1:
                k = i * nz + j
                seen[k] = 1
                size += 1
                c = size
                while c > 1 and heap_h[c >> 1] > H[k]:
                    heap_h[c], heap_i[c] = heap_h[c >> 1], heap_i[c >> 1]
                    c >>= 1
                heap_h[c], heap_i[c] = H[k], k
    while size > 0:
        top, k = heap_h[1], heap_i[1]
        lh, li = heap_h[size], heap_i[size]
        size -= 1
        c = 1
        while True:
            d = c * 2
            if d > size:
                break
            if d < size and heap_h[d + 1] < heap_h[d]:
                d += 1
            if heap_h[d] >= lh:
                break
            heap_h[c], heap_i[c] = heap_h[d], heap_i[d]
            c = d
        heap_h[c], heap_i[c] = lh, li
        order[count] = k
        count += 1
        i, j = k // nz, k % nz
        for q in range(8):
            a, b = i + DI[q], j + DJ[q]
            if a < 0 or b < 0 or a >= nx or b >= nz:
                continue
            m = a * nz + b
            if seen[m]:
                continue
            seen[m] = 1
            rec[m] = k
            if H[m] <= top:
                H[m] = top + eps
            size += 1
            c = size
            while c > 1 and heap_h[c >> 1] > H[m]:
                heap_h[c], heap_i[c] = heap_h[c >> 1], heap_i[c >> 1]
                c >>= 1
            heap_h[c], heap_i[c] = H[m], m
    # Where the land really slopes, water takes the steepest way.
    for i in range(1, nx - 1):
        for j in range(1, nz - 1):
            k = i * nz + j
            if rec[k] == k:
                continue
            best, to = 0.0, rec[k]
            for q in range(8):
                m = (i + DI[q]) * nz + j + DJ[q]
                s = (H[k] - H[m]) * (0.70710678 if q % 2 else 1.0) * (0.55 + 0.9 * np.random.random())
                if s > best:
                    best, to = s, m
            rec[k] = to
    return order, rec, H.reshape(nx, nz)


@njit(cache=True)
def carve(h, target, hard, fixed, order, rec, step, K, m, hold):
    """One age of rivers: every cell cuts down towards the one it drains to, the more the more
    water passes, while the rock rises back towards its crest."""
    nx, nz = h.shape
    n = nx * nz
    H, T, R, F = h.ravel(), target.ravel(), hard.ravel(), fixed.ravel()
    A = np.ones(n)
    for c in range(n - 1, -1, -1):
        k = order[c]
        if rec[k] != k and not F[k]:
            A[rec[k]] += A[k]
    for c in range(n):
        k = order[c]
        r = rec[k]
        if r == k or F[k]:
            continue
        up = H[k] + (T[k] - H[k]) * hold
        far = step * (1.41421356 if (k // nz != r // nz and k % nz != r % nz) else 1.0)
        f = K * R[k] * (A[k] * step * step) ** m / far
        H[k] = (up + f * H[r]) / (1 + f) if up > H[r] else up
    return A.reshape(nx, nz)


@njit(cache=True)
def slump(h, limit, fixed, step, turns):
    """Anything steeper than its rock can stand comes down and lies at the foot."""
    nx, nz = h.shape
    moved = np.zeros((nx, nz))
    for t in range(turns):
        for ii in range(1, nx - 1):
            i = ii if t % 2 else nx - 1 - ii
            for jj in range(1, nz - 1):
                j = jj if (t // 2) % 2 else nz - 1 - jj
                worst, a, b = 0.0, 0, 0
                for di in (-1, 0, 1):
                    for dj in (-1, 0, 1):
                        if di or dj:
                            far = step * (1.41421356 if di and dj else 1.0)
                            over = h[i, j] - h[i + di, j + dj] - limit[i, j] * far
                            if over > worst:
                                worst, a, b = over, di, dj
                if worst > 0:
                    give = worst * 0.3
                    if not fixed[i, j]:
                        h[i, j] -= give
                        moved[i, j] -= give
                    if not fixed[i + a, j + b]:
                        h[i + a, j + b] += give
                        moved[i + a, j + b] += give
    return moved


def slope_of(h, step=STEP):
    gx, gz = np.gradient(h, step)
    return gx, gz, np.hypot(gx, gz)


def beds(h, x, z, n):
    """How strong the rock is at a height, 0 to 1: beds tens of studs thick, dipping to the east."""
    dip = h + x * .12 - z * .08 + n * 70
    return smooth(.5 + 1.1 * perlin(dip / 74, np.full_like(dip, 3.3), 7) + .35 * perlin(dip / 27, np.full_like(dip, 8.1), 9))


def ages(h, target, hard, rocky, fixed, x, z, n, step, turns, K, m, hold):
    """Rivers and rockfall by turns. Strong beds stand as cliffs, weak ones lie back as ledges."""
    for t in range(turns):
        order, rec, _ = drain(h, fixed, step * 1e-3, t + 1)
        area = carve(h, target, hard, fixed, order, rec, step, K, m, hold)
        soft = nd.gaussian_filter(h, 1.0)
        h += np.where(fixed, 0, (soft - h) * (1 - rocky) * .35)
        limit = mix1(.62 + .16 * hard, 1.1 + 1.5 * beds(h, x, z, n), rocky)
        slump(h, limit, fixed, step, 2)
    return area


def mix1(a, b, t):
    return a + (b - a) * t


def shape():
    near, edge, road = land()
    x, z = grid()
    fixed = (edge < 224) & (near > -9e4)
    target = envelope(near, edge)
    away = smooth((edge - 226) / 260)  # so that nothing here disagrees with the land by the road
    _, _, lean = slope_of(nd.gaussian_filter(target, 6))
    rough = ridged(x + fbm(x, z, 500, 5, 2) * 160, z + fbm(x, z, 500, 9, 2) * 160, 760, 21, 5) - .3
    target = target + rough * 330 * smooth(lean / .7) * away + fbm(x, z, 260, 33, 4) * 45 * away
    target = np.maximum(target, spurs(np.where(fixed, near, -1e4), .4 + fbm(x, z, 180, 19, 2) * .25))
    target[fixed] = near[fixed]
    hard = np.exp(fbm(x, z, 300, 55, 3) * .8)  # some rock gives way sooner
    target = glaciers(target, x, z, False)[0]
    n = fbm(x, z, 420, 61, 2)

    # Bare rock from halfway up what stands high over its valley; soil and wood on the rest.
    wide = target[::8, ::8]
    lo, hi = (nd.gaussian_filter(f(wide, 17), 5) for f in (nd.minimum_filter, nd.maximum_filter))
    lo, hi = (nd.zoom(a, (NX / a.shape[0], NZ / a.shape[1]), order=1, grid_mode=False)[:NX, :NZ] for a in (lo, hi))
    chain, horn = regions(x, z)
    rocky = smooth(((target - lo) / np.maximum(hi - lo, 1) - .5 + n * .25 + .22 * chain + .2 * horn) / .26) * smooth((hi - lo - 330) / 330)

    m = 2
    c = lambda a: a[::m, ::m].copy()
    h, F = c(target), c(fixed)
    t0 = time.time()
    ages(h, c(target), c(hard), c(rocky), F, c(x), c(z), c(n), STEP * m, 80, .0125, .46, .02)
    print("coarse", round(time.time() - t0, 1), flush=True)
    fine = nd.zoom(h, (NX / h.shape[0], NZ / h.shape[1]), order=1, grid_mode=False)[:NX, :NZ]
    h = np.where(fixed, near, fine + fbm(x, z, 60, 77, 3) * 9 * away)
    area = ages(h, np.maximum(target, h), hard, rocky, fixed, x, z, n, STEP, 14, .0125, .46, .02)
    # Last, runnels: short, sharp and in the weak seams only.
    seams = np.exp(2.2 * fbm(x, z, 44, 191, 2)) * rocky
    for t in range(5):
        order, rec, _ = drain(h, fixed, STEP * 1e-3, 100 + t)
        carve(h, h, seams, fixed, order, rec, STEP, .05, .36, 0)
    h += ridged(x, z, 62, 211, 3) * 13 * rocky * away
    slump(h, mix1(np.full(h.shape, .8), 1.5 + 1.6 * beds(h, x, z, n), rocky), fixed, STEP, 2)
    h, ice = glaciers(h, x, z, True)
    print("fine", round(time.time() - t0, 1), flush=True)
    np.savez(os.path.join(WORK, "shape.npz"), fixed=fixed, h=h, near=near, edge=edge, road=road, target=target, area=area, rocky=rocky, n=n, ice=ice)


def spurs(rim, fall):
    """Lets the hills by the road run on behind the last of the road's own land and come down
    slowly there. Without this their tops stand cut off, as thin teeth against the sky."""
    known = rim > -9e3
    calm = nd.gaussian_filter(np.where(known, rim, 0), 1.5) / np.maximum(nd.gaussian_filter(known.astype(float), 1.5), 1e-6)
    out = np.where(known, calm, -1e4)
    for t in range(24):
        drop = fall * STEP * (1 + t / 6)  # round on top, steeper lower down
        out = np.maximum(out, nd.grey_dilation(out, footprint=[[0, 1, 0], [1, 1, 1], [0, 1, 0]]) - drop)
        out = np.maximum(out, nd.grey_dilation(out, footprint=[[1, 0, 1], [0, 1, 0], [1, 0, 1]]) - drop * 2 ** .5)
    return out


def glaciers(h, x, z, settle):
    """Digs the troughs glaciers lie in, steep at the head and the sides, and fills them with ice.
    `settle`: lets the ice down to where the ground has got to since."""
    ice = np.zeros_like(h)
    for line in ICE.values():
        p = np.array(line, float)
        if settle:
            low = [np.percentile(h[np.hypot(x - a[0], z - a[1]) < a[3]], 30) + 14 for a in p]
            p[:, 2] = np.minimum.accumulate(np.minimum(low, p[:, 2] + 40))
        best, top, wide = np.full(h.shape, 1e9), np.zeros(h.shape), np.zeros(h.shape)
        for a, b in zip(p[:-1], p[1:]):
            dx, dz = b[:2] - a[:2]
            t = np.clip(((x - a[0]) * dx + (z - a[1]) * dz) / (dx * dx + dz * dz), 0, 1)
            d = np.hypot(x - a[0] - dx * t, z - a[1] - dz * t)
            on = d < best
            best = np.where(on, d, best)
            top, wide = np.where(on, a[2] + (b[2] - a[2]) * t, top), np.where(on, a[3] + (b[3] - a[3]) * t, wide)
        wide = wide * (1 + fbm(x, z, 170, 131, 3) * .5)
        out = np.maximum(best - wide, 0)
        h = np.minimum(h, np.maximum(top - 30 + out * 1.5, h - smooth(1 - out / 260) * 400))
        full = top + 20 * (1 - np.minimum(best / np.maximum(wide, 1), 1.6) ** 2)
        # It breaks into steps where its bed is steep.
        full = full + fbm(x, z, 46, 141, 3) * 11
        here = (full > h) & (best < wide * 1.25)
        h = np.where(here, full, h)
        ice = np.maximum(ice, here * smooth((full - h + 1) / 1))
    return h, nd.gaussian_filter(ice, .6)


def regions(x, z):
    """Where the pale wall over the high valley and the dark horn over the gorge are, 0 to 1."""
    return smooth((-7000 - x) / 400) * smooth((z - 900) / 500), smooth((x + 4500) / 300) * smooth((-300 - z) / 500) * smooth((z + 3400) / 500)


# ---------------------------------------------------------------- what lies on it

def rgb(h):
    return np.array([int(h[k:k + 2], 16) / 255 for k in (0, 2, 4)])


def mix(a, b, t):
    t = np.asarray(t)[..., None]
    return a + (b - a) * t


TOP, BOTTOM = 1500.0, 484.4


def crisp(a, by=.5):
    """Draws a soft edge together."""
    return smooth((a - .5) / by + .5)


@njit(cache=True)
def tumble(h, order, source, step, low, high, keep):
    """Lets what `source` holds run downhill, fanning out over all lower neighbours. Below a slope of
    `high` it starts to stay behind, below `low` a share of `1 - keep` stays with every step.
    Gives how much passes each point and how much stays."""
    nx, nz = h.shape
    H, passing, rest = h.ravel(), source.ravel().copy(), np.zeros(h.size)
    share, to = np.zeros(8), np.zeros(8, np.int64)
    for c in range(len(order)):
        k = order[c]
        i, j = k // nz, k % nz
        if passing[k] <= 0 or i == 0 or j == 0 or i == nx - 1 or j == nz - 1:
            continue
        total, worst, n = 0.0, 0.0, 0
        for di in (-1, 0, 1):
            for dj in (-1, 0, 1):
                m = k + di * nz + dj
                if H[m] < H[k]:
                    s = (H[k] - H[m]) / (step * (1.41421356 if di and dj else 1.0))
                    worst = max(worst, s)
                    share[n], to[n] = s ** 1.6, m
                    total += share[n]
                    n += 1
        t = min(max((worst - low) / (high - low), 0.0), 1.0)
        go = passing[k] * (keep + (1 - keep) * t * t * (3 - 2 * t))
        if n == 0:
            go = 0.0
        rest[k] = passing[k] - go
        for q in range(n):
            passing[to[q]] += go * share[q] / total
    return passing.reshape(nx, nz), rest.reshape(nx, nz)


HALF = STEP / 2  # studs between points of what the maps are painted from


def finer(a, order=1):
    """Something on the grid of the country, drawn twice as fine."""
    return nd.zoom(a, ((2 * NX - 1) / NX, (2 * NZ - 1) / NZ), order=order, grid_mode=False)


def detail():
    """The same country twice as fine, for the maps only: runnels between ribs, broken ledges, and
    where stones and snow come down."""
    d = np.load(os.path.join(WORK, "shape.npz"))
    fixed, rocky = finer(d["fixed"].astype(float)) > .5, np.clip(finer(d["rocky"]), 0, 1)
    x, z = np.meshgrid(X0 + np.arange(2 * NX - 1) * HALF, Z0 + np.arange(2 * NZ - 1) * HALF, indexing="ij")
    was, n = finer(d["h"], 3), finer(d["n"])
    away = smooth((finer(d["edge"]) - 226) / 120)
    h = was + (ridged(x, z, 34, 231, 3) - .35) * 10 * rocky * away + fbm(x, z, 24, 241, 2) * 2.5 * away
    seams = np.exp(1.7 * fbm(x, z, 26, 251, 2)) * (.25 + .75 * rocky)
    for t in range(6):
        order, rec, _ = drain(h, fixed, HALF * 1e-3, 200 + t)
        carve(h, h, seams, fixed, order, rec, HALF, .06, .4, 0)
        h = np.maximum(h, was - 18)
        slump(h, mix1(np.full(h.shape, .8), 1.6 + 1.8 * beds(h, x, z, n), rocky), fixed, HALF, 2)
    _, _, s = slope_of(nd.gaussian_filter(h, 1), HALF)
    order = np.argsort(-h, axis=None)
    high = smooth((h - 700) / 700)
    snow, lies = tumble(h, order, high * smooth((s - .7) / .4), HALF, .35, .75, .93)
    stones, scree = tumble(h, order, rocky * smooth((s - 1.0) / .4), HALF, .5, .95, .86)
    np.savez(os.path.join(WORK, "detail.npz"), h=h.astype("f4"), snow=snow.astype("f4"), lies=lies.astype("f4"), stones=stones.astype("f4"), scree=scree.astype("f4"))


def skin():
    d, e, seen = np.load(os.path.join(WORK, "shape.npz")), np.load(os.path.join(WORK, "detail.npz")), np.load(os.path.join(WORK, "sight.npz"))
    h = e["h"].astype(float)
    edge, area, rocky, ice, strata = (finer(d[k]) for k in ("edge", "area", "rocky", "ice", "n"))
    x, z = np.meshgrid(X0 + np.arange(2 * NX - 1) * HALF, Z0 + np.arange(2 * NZ - 1) * HALF, indexing="ij")
    calm = nd.gaussian_filter(h, 1)
    gx, gz, s = slope_of(calm, HALF)
    wide = [nd.gaussian_filter(h, r) for r in (2, 5, 12, 30)]
    big = [a - h for a in wide]  # how far below its surroundings, near and wide
    ax, az, lean = slope_of(wide[2], HALF)  # how the mountainside as a whole lies
    sunny = -(ax * .94 + az * .34) / np.sqrt(1 + lean * lean)
    high = (h - BOTTOM) / (TOP - BOTTOM)
    n0, n1, n2, n3 = fbm(x, z, 640, 91, 3), fbm(x, z, 300, 101, 4), fbm(x, z, 70, 111, 3), fbm(x, z, 26, 121, 2)
    chain, horn = regions(x, z)

    # Rock: beds of a lighter and a darker stone, dipping; pale over the high valley, dark in the horn.
    bed = beds(h + n3 * 8, x, z, strata)
    layer = np.clip(.5 + (bed - .5) * 1.1 + n2 * .5 + n3 * .25, 0, 1)
    rock = mix(rgb("565A61"), rgb("83868A"), layer)
    rock = mix(rock, mix(rgb("6B6A67"), rgb("A19E94"), layer), chain * .9)
    rock = mix(rock, mix(rgb("3F434A"), rgb("696D72"), layer), horn * .9)
    rock = mix(rock, rgb("8B8672"), np.clip(n1 * .9 + n2 * .4 - .05 - high * .3, 0, .45))
    # Stones come down the gullies and lie in fans at the foot of the faces, paler than the rock.
    scree = smooth((np.log1p(nd.gaussian_filter(e["scree"], 1.2) * 60) - .5 + n3 * .5) / 1.0) * (1 - smooth((s - .95) / .25))
    col = mix(rock, mix(rgb("7F7C75"), rgb("98948A"), np.clip(.5 + n2 * .5 + n3 * .7, 0, 1)), scree * .85)

    # Turf wherever soil can lie: spring green low down, straw-coloured higher up.
    green = np.clip(.5 + n2 * .8 + n1 * .5, 0, 1)
    turf = mix(mix(rgb("5C6D42"), rgb("78844F"), green), rgb("8C855E"), smooth((high - .2 + n2 * .1) / .45))
    turf = mix(turf, rgb("5C5545"), np.clip(n3 * 1.3 - .25, 0, .4))
    soil = crisp((1 - smooth((s - .86 - n2 * .25 - n3 * .25 + rocky * .25) / .3)) * (1 - scree))
    col = mix(col, turf, soil)

    # Spruce up to the tree line. It thins out over a couple of hundred studs, climbs highest on ribs
    # and sunny sides, and leaves out steep rock, fans of stones and the runs of the avalanches.
    line = 1020 + 330 * smooth((z + 1500) / 3300) * smooth((x + 7150) / 350) + n0 * 140 + n1 * 80 + sunny * 60 - np.clip(big[3], -60, 60) * 1.1
    snowy = np.log1p(e["snow"])
    runs = smooth((np.log1p(nd.gaussian_filter(e["snow"], 3)) - 1.1 - n1 * 1.3) / .8) * smooth((lean - .25) / .15)
    wood = smooth((line - h) / 260 + .5) * (1 - smooth((s - 1.18 - n3 * .5 - n2 * .3) / .4)) * (1 - runs) * (1 - scree * .85)
    # Flat ground is meadow and field, and on the slopes there are clearings.
    glade = smooth((n0 * .9 + n1 * .8 + n2 * .35 + .30 + lean * .55) / .3)
    wood = np.clip(wood * smooth((lean - .10 + n2 * .05) / .14) * glade * 1.15, 0, 1)
    leaf = mix(rgb("243228"), rgb("3E4D3A"), np.clip(.45 + n1 * .7 + n2 * .5, 0, 1))
    leaf = mix(leaf, rgb("6E7C4E"), smooth((n1 * .7 + n2 * .6 - .15) / .2) * (1 - smooth((high - .7) / .2)) * .6)  # larch

    # Snow, as Land.snow has it: gone from sunny slopes first, kept by hollows, shed by steep rock.
    season = high + n1 * .08 + n2 * .07 + n3 * .05 - sunny * .15 + np.clip(big[0] * .03 + big[1] * .012 + big[2] * .004, -.12, .16) * (.35 + .65 * smooth((high - .4) / .2))
    steep = .92 + np.clip(high - .8, 0, 1) * .2 + np.clip(big[0] * .10 + big[1] * .03, -.35, .55) + n3 * .3
    # High up it also lies along the ledges that the weak beds make across a face.
    steep = steep + .5 * smooth((.45 - bed) / .3) * rocky * smooth((high - .6 + n2 * .15) / .15)
    snow = smooth((season - .37) / .16) * (1 - smooth((s - steep) / .3))
    # It lies long in the couloirs, where avalanches have packed it between the ribs, and at their foot.
    packed = smooth((snowy - 2.6 + np.clip(big[1] * .12, -.8, .8)) / .8) * smooth((high - .52 + n2 * .1) / .16) * rocky * (1 - smooth((s - 2.4) / .5))
    cone = smooth((np.log1p(nd.gaussian_filter(e["lies"], 1.5) * 20) - 1.2) / 1.0) * smooth((high - .42) / .14)
    snow = np.maximum(np.maximum(snow, packed), np.maximum(cone * .9, runs * smooth((high - .36 + n2 * .1) / .1) * (1 - smooth((s - .85) / .3)) * .95))
    # Wind strips the crests: rock shows along them, and draws them against the sky.
    crest = smooth((-big[1] - 6) / 9) * smooth((s - .45) / .3) * smooth(.55 + n2 * 1.2)
    snow = np.clip(snow * (1 - crest * .8), 0, 1) * (1 - ice)

    # Ice shows blue-grey where a glacier is steep enough to break up, and is snowed over elsewhere.
    bare = np.clip((lean - .45) * 1.6 + n2 * .9 + (.95 - high) * 1.2, 0, 1)
    split = smooth(.5 + 2.2 * perlin(h / 21 + n2 * 1.5, x / 260, 171))  # crevasses run across the fall of the ice
    col = mix(col, mix(rgb("E3EAF0"), mix(rgb("7F99A7"), rgb("C3D3DB"), split), crisp(bare)), ice)
    leaf = mix(leaf, rgb("AEB9BF"), smooth((high - .62 + n2 * .2 - sunny * .1) / .5) * .5)  # snow in the crowns
    wood = wood * (1 - ice)

    # What the sun does to forms too fine for the mesh, hollows, and the shadows of other mountains.
    face = lambda a, b: np.maximum((SUN[1] - a * SUN[0] - b * SUN[2]) / np.sqrt(1 + a * a + b * b), 0)
    relief = np.clip((face(gx, gz) + .5) / (face(*slope_of(wide[1], HALF)[:2]) + .5), .6, 1.35)
    fold = np.clip(big[0] * .03 + big[1] * .014 + big[2] * .004 + big[3] * .0008, -.14, .42)
    whole = np.maximum(snow, ice)
    light = (1 + (relief - 1) * (.95 - .45 * whole)) * (1 - fold * (1 - whole * .45)) * (1 + (face(ax, az) - .5) * .16)
    # Woods hide the small forms. What is left are the ribs, bright, and the gullies between them.
    light = light * (1 + wood * np.clip(-big[2] * .012 - big[3] * .004, -.3, .35))
    light = light * (1 - finer(seen["shade"]) * smooth((edge - 230) / 300) * .36)
    # Far off, air takes most of the contrast away. Some of it is given back.
    far = smooth((finer(np.minimum(nd.gaussian_filter(np.minimum(seen["seen"], 5000), 6), 5000)) - 500) / 2000)
    light = np.clip(light, .3, 1.4) ** (1 + far * .6) * (1 - far * (.06 + .3 * np.maximum(wood, rocky * .8) * (1 - snow)))
    # The sun is strong: rock and stones have to be darker than they look, or they burn out beside snow.
    light = light * (1 - .17 * (1 - whole) * (1 - wood))
    save = dict(col=np.clip(col, 0, 1), leaf=np.clip(leaf, 0, 1), light=light, snow=snow, wood=wood)
    np.savez(os.path.join(WORK, "skin.npz"), **{k: v.astype("f4") for k, v in save.items()})


# ---------------------------------------------------------------- who sees what

@njit(parallel=True, cache=True)
def nearest_view(h, eyes, step, lift):
    """How far away the nearest eye is that sees each point; 1e9 where none does."""
    nx, nz = h.shape
    out = np.full((nx, nz), 1e9)
    for i in prange(nx):
        for j in range(nz):
            top = h[i, j] + lift
            for e in range(len(eyes)):
                dx, dy, dz = eyes[e, 0] - i, eyes[e, 1] - top, eyes[e, 2] - j
                far = (dx * dx + dz * dz) ** .5
                d = ((far * step) ** 2 + dy * dy) ** .5
                if d >= out[i, j]:
                    continue
                n = max(int(far), 1)
                clear = True
                for k in range(1, n):
                    t = k / n
                    x, z = i + dx * t, j + dz * t
                    a, b = int(x), int(z)
                    u, v = x - a, z - b
                    g = (h[a, b] * (1 - u) + h[a + 1, b] * u) * (1 - v) + (h[a, b + 1] * (1 - u) + h[a + 1, b + 1] * u) * v
                    if g > top + dy * t:
                        clear = False
                        break
                if clear:
                    out[i, j] = d
    return out


@njit(parallel=True, cache=True)
def shade(h, step, sx, sy, sz):
    """How much of each point another mountain keeps the morning sun from, 0 to 1."""
    nx, nz = h.shape
    out = np.zeros((nx, nz))
    flat = (sx * sx + sz * sz) ** .5
    for i in prange(nx):
        for j in range(nz):
            deep = -1e9
            for k in range(3, 400):
                x, z = i + sx / flat * k, j + sz / flat * k
                if x < 0 or z < 0 or x >= nx - 1 or z >= nz - 1:
                    break
                deep = max(deep, (h[int(x), int(z)] - h[i, j] - sy / flat * k * step) / (30 + k * step * .05))
            out[i, j] = min(max(deep + .5, 0), 1)
    return out


def sight():
    d = np.load(os.path.join(WORK, "shape.npz"))
    h, road = d["h"], d["road"]
    m = 2
    eyes = road[::11] + [0, 9, 0]
    eyes = np.c_[(eyes[:, 0] - X0) / STEP / m, eyes[:, 1], (eyes[:, 2] - Z0) / STEP / m]
    seen = nearest_view(h[::m, ::m].copy(), eyes, STEP * m, 14.0)
    seen = nd.minimum_filter(seen, 5)  # what is only just hidden may show from the next bend
    x, z = np.minimum(np.arange(NX) // m, seen.shape[0] - 1), np.minimum(np.arange(NZ) // m, seen.shape[1] - 1)
    np.savez(os.path.join(WORK, "sight.npz"), seen=seen[np.ix_(x, z)], shade=nd.gaussian_filter(shade(h, STEP, *SUN), 1.2))


# ---------------------------------------------------------------- cutting it up

def cuts(n, count):
    """Grid lines where tiles meet."""
    return np.round(np.linspace(0, n - 1, count + 1)).astype(int)


def surface():
    """The surface the meshes follow: under the game's own land near the road, over it from where that ends."""
    d = np.load(os.path.join(WORK, "shape.npz"))
    h, near, edge, road = d["h"], d["near"], d["edge"], d["road"]
    x, z = grid()
    low = np.where(near > -9e4, near, h)
    # Close to the road nothing may stand higher than the road, so that no tunnel or cutting is blocked.
    i, j = np.nonzero(edge < 90)
    gap = (x[i, j][:, None] - road[:, 0]) ** 2 + (z[i, j][:, None] - road[:, 2]) ** 2
    level = np.full(h.shape, 1e9)
    level[i, j] = road[np.argmin(gap, 1), 1]
    low = np.where(edge < 45, np.minimum(low, level - 3), low)
    floor = nd.minimum_filter(low, 3)  # cliffs drop a long way between two points of the grid
    under = np.where(edge < 150, nd.minimum_filter(low, 5), floor) - 5
    t = smooth((edge - 203) / 18)
    top = np.where(edge < 224, under + (h + 1.5 - under) * t, h + 1.5 * (1 - smooth((edge - 240) / 60)))
    roof = np.where(edge < 205, np.where(edge < 195, floor, low) - 1.5, 1e9)
    return top, roof, edge


# A triangulation being built: points px, pz; triangles tv; tn[t, k] is the triangle across the
# edge opposite corner k, or -1; err and spot say how far off each triangle is and where; count
# holds the number of points and of triangles.

@njit(cache=True)
def _turn(px, pz, a, b, c):
    return (px[b] - px[a]) * (pz[c] - pz[a]) - (pz[b] - pz[a]) * (px[c] - px[a])


@njit(cache=True)
def _cost(px, pz, a, b, c, value, tall, room):
    """The worst error in a triangle, where it is, and the sum of the squares over it."""
    area = _turn(px, pz, a, b, c)
    worst, wi, wj, total = 0.0, -1, -1, 0.0
    if area <= 0:
        return 1e18, -1, -1, 1e18
    for i in range(min(px[a], px[b], px[c]), max(px[a], px[b], px[c]) + 1):
        for j in range(min(pz[a], pz[b], pz[c]), max(pz[a], pz[b], pz[c]) + 1):
            u = (px[b] - i) * (pz[c] - j) - (pz[b] - j) * (px[c] - i)
            v = (px[c] - i) * (pz[a] - j) - (pz[c] - j) * (px[a] - i)
            w = area - u - v
            if u < 0 or v < 0 or w < 0:
                continue
            o = (u * value[px[a], pz[a]] + v * value[px[b], pz[b]] + w * value[px[c], pz[c]]) / area - value[i, j]
            e = max(abs(o) / tall[i, j], (o - room[i, j]) * 2 + 1)
            total += e * e
            if e > worst and u < area and v < area and w < area:
                worst, wi, wj = e, i, j
    return worst, wi, wj, total


@njit(cache=True)
def _link(tn, t, old, new):
    if t >= 0:
        for k in range(3):
            if tn[t, k] == old:
                tn[t, k] = new
                return


@njit(cache=True)
def _across(tn, t, k):
    """The triangle beyond the edge opposite corner k, and which of its corners lies opposite."""
    o = tn[t, k]
    if o >= 0:
        for q in range(3):
            if tn[o, q] == t:
                return o, q
    return -1, 0


@njit(cache=True)
def _swap(tv, tn, t, k):
    """Turns the edge opposite corner k of a triangle to join k with the point beyond."""
    o, q = _across(tn, t, k)
    a, b, c, e = tv[t, k], tv[t, (k + 1) % 3], tv[t, (k + 2) % 3], tv[o, q]
    ca, ab, eb, ce = tn[t, (k + 1) % 3], tn[t, (k + 2) % 3], tn[o, (q + 1) % 3], tn[o, (q + 2) % 3]
    tv[t], tn[t] = (a, b, e), (eb, o, ab)
    tv[o], tn[o] = (a, e, c), (ce, ca, t)
    _link(tn, eb, o, t)
    _link(tn, ca, t, o)
    return o


@njit(cache=True)
def _add(px, pz, tv, tn, err, spot, count, i, j, value, tall, room):
    """Puts a point in, keeping triangles as round as can be (Delaunay)."""
    t = count[1] - 1
    walking = True
    while walking:
        walking = False
        for k in range(3):
            a, b = tv[t, (k + 1) % 3], tv[t, (k + 2) % 3]
            if (px[b] - px[a]) * (j - pz[a]) - (pz[b] - pz[a]) * (i - px[a]) < 0:
                t = tn[t, k]
                walking = True
                break
    p = count[0]
    px[p], pz[p] = i, j
    count[0] += 1
    on = -1
    for k in range(3):
        if _turn(px, pz, tv[t, (k + 1) % 3], tv[t, (k + 2) % 3], p) == 0:
            on = k
    stack, dirty = np.empty(512, np.int64), np.empty(2048, np.int64)
    m, n, new = 0, 0, count[1]
    if on < 0:
        a, b, c = tv[t]
        A, B, C = tn[t]
        count[1] += 2
        tv[t], tn[t] = (p, b, c), (A, new, new + 1)
        tv[new], tn[new] = (p, c, a), (B, new + 1, t)
        tv[new + 1], tn[new + 1] = (p, a, b), (C, t, new)
        _link(tn, B, t, new)
        _link(tn, C, t, new + 1)
        stack[0], stack[1], stack[2] = t, new, new + 1
        m = 3
    else:
        o, q = _across(tn, t, on)
        a, b, c = tv[t, on], tv[t, (on + 1) % 3], tv[t, (on + 2) % 3]
        ca, ab = tn[t, (on + 1) % 3], tn[t, (on + 2) % 3]
        other = -1
        count[1] += 1
        if o >= 0:
            e, eb, ce = tv[o, q], tn[o, (q + 1) % 3], tn[o, (q + 2) % 3]
            other = new + 1
            count[1] += 1
            tv[o], tn[o] = (p, e, c), (ce, new, other)
            tv[other], tn[other] = (p, b, e), (eb, o, t)
            _link(tn, eb, o, other)
            stack[0], stack[1] = o, other
            m = 2
        tv[t], tn[t] = (p, a, b), (ab, other, new)
        tv[new], tn[new] = (p, c, a), (ca, t, o)
        _link(tn, ca, t, new)
        stack[m], stack[m + 1] = t, new
        m += 2
    while m > 0:
        m -= 1
        t = stack[m]
        dirty[n] = t
        n += 1
        o, q = _across(tn, t, 0)
        if o < 0:
            continue
        a, b, c, d = tv[t, 0], tv[t, 1], tv[t, 2], tv[o, q]
        ax, az, bx, bz, cx, cz = px[a] - px[d], pz[a] - pz[d], px[b] - px[d], pz[b] - pz[d], px[c] - px[d], pz[c] - pz[d]
        if (ax * ax + az * az) * (bx * cz - bz * cx) - (bx * bx + bz * bz) * (ax * cz - az * cx) + (cx * cx + cz * cz) * (ax * bz - az * bx) > 0:
            stack[m], stack[m + 1] = t, _swap(tv, tn, t, 0)
            m += 2
    for k in range(n):
        t = dirty[k]
        err[t], spot[t, 0], spot[t, 1], _ = _cost(px, pz, tv[t, 0], tv[t, 1], tv[t, 2], value, tall, room)


@njit(cache=True)
def follow(value, tall, room, rim, most):
    """Triangles over the grid that stay within the errors allowed: the worst point is added again
    and again (Garland and Heckbert), then edges are turned to lie along ridges. tall: how far off
    each point may be. room: how far up there is before something is hit. rim: border points that
    must be in it."""
    ni, nj = value.shape
    cap = most + len(rim) * 2 + 64
    tv, tn = np.full((cap, 3), -1, np.int64), np.full((cap, 3), -1, np.int64)
    err, spot = np.zeros(cap), np.zeros((cap, 2), np.int64)
    px, pz = np.empty(cap, np.int64), np.empty(cap, np.int64)
    count = np.array([4, 2])
    px[0], px[1], px[2], px[3] = 0, ni - 1, ni - 1, 0
    pz[0], pz[1], pz[2], pz[3] = 0, 0, nj - 1, nj - 1
    tv[0], tn[0] = (0, 1, 2), (-1, 1, -1)
    tv[1], tn[1] = (0, 2, 3), (-1, -1, 0)
    for r in range(len(rim)):
        _add(px, pz, tv, tn, err, spot, count, rim[r, 0], rim[r, 1], value, tall, room)
    for t in range(count[1]):
        err[t], spot[t, 0], spot[t, 1], _ = _cost(px, pz, tv[t, 0], tv[t, 1], tv[t, 2], value, tall, room)
    while count[1] < most:
        t = np.argmax(err[:count[1]])
        if err[t] <= 1 or spot[t, 0] < 0:
            break
        _add(px, pz, tv, tn, err, spot, count, spot[t, 0], spot[t, 1], value, tall, room)
    for _ in range(4):
        turned = 0
        for t in range(count[1]):
            for k in range(3):
                o, q = _across(tn, t, k)
                if o < t:
                    continue
                a, b, c, e = tv[t, k], tv[t, (k + 1) % 3], tv[t, (k + 2) % 3], tv[o, q]
                thin = min(_turn(px, pz, a, b, e), _turn(px, pz, a, e, c)) * 6
                if thin <= 0 or thin < (px[a] - px[e]) ** 2 + (pz[a] - pz[e]) ** 2:
                    continue
                now = _cost(px, pz, a, b, c, value, tall, room)[3] + _cost(px, pz, e, c, b, value, tall, room)[3]
                if _cost(px, pz, a, b, e, value, tall, room)[3] + _cost(px, pz, a, e, c, value, tall, room)[3] < now * .93:
                    _swap(tv, tn, t, k)
                    turned += 1
                    break
        if turned == 0:
            break
    return np.stack((px[:count[0]], pz[:count[0]]), 1), tv[:count[1]].copy()


def rimmed(value, tall, room):
    """Which points of a border line to keep: the same for both tiles it belongs to."""
    n = len(value)
    keep = [0, n - 1]
    while True:
        keep.sort()
        off = np.interp(np.arange(n), keep, value[keep]) - value
        off = np.maximum(np.abs(off) / tall, (off - room) * 2 + 1)
        add = []
        for a, b in zip(keep[:-1], keep[1:]):
            if b - a > 1:
                k = a + 1 + int(np.argmax(off[a + 1:b]))
                if off[k] > 1:
                    add.append(k)
        if not add:
            return keep
        keep += add


MOST = 9000  # triangles in one tile
REACH = (1500, 3300)  # how far away the first two levels are used
TILES = (12, 22)  # what can only be seen from beyond the first level is cut into pieces of two by two
TALL = (.0045, .0070, .0105)  # how far off, as a share of the distance, the ground may be, level by level
BLUR = (.6, 1.1, 1.9)  # cells its slopes are averaged over
CANOPY = 34.0  # how high the woods stand
SHEET, PAD = 256, 4  # points across a sheet of maps, and round each tile's part of it
PARTS = (248, 120, 76, 56, 40)  # how many points across a tile may get, so that its share fills a sheet
FINEST = .005  # studs between points of a map, as a share of the distance it is seen from
DEEP = (.25, 1.45)  # the range of light that the maps hold


def lit(col, light):
    """A colour in more or less light. Shade is cooler than sun."""
    dim = 1 - light
    return np.clip(col * np.stack([light - .08 * dim, light, light + .11 * dim], -1), 0, 1)


def mesh():
    from pack import tris
    top, roof, edge = surface()
    seen, s = np.load(os.path.join(WORK, "sight.npz"))["seen"], np.load(os.path.join(WORK, "skin.npz"))
    x, z = grid()
    wood = nd.gaussian_filter(s["wood"], 1.6)[::2, ::2]
    crowns = .85 + .25 * perlin(x / 31, z / 31, 301) + .2 * perlin(x / 90, z / 90, 302)
    top = top + CANOPY * smooth((edge - 240) / 90) * smooth((wood - .25) / .5) * crowns
    # Without its map a tile still has the colours of the country, one to a point.
    white = mix(s["col"], rgb("EDF3F7"), s["snow"])
    whole = nd.gaussian_filter(lit(mix(white, s["leaf"], s["wood"]), s["light"]), (1, 1, 0))[::2, ::2]
    keen = 1 - .6 * smooth((top - nd.gaussian_filter(top, 4) - 4) / 22)  # crests are what stands against the sky
    slopes = [slope_of(nd.gaussian_filter(top, r))[:2] for r in BLUR]
    X, Z = cuts(NX, TILES[0]), cuts(NZ, TILES[1])
    boxes = []
    for a in range(0, TILES[0], 2):
        for b in range(0, TILES[1], 2):
            four = [(X[a + q], X[a + q + 1], Z[b + r], Z[b + r + 1]) for q in (0, 1) for r in (0, 1)]
            near = [seen[i0:i1 + 1, j0:j1 + 1].min() for i0, i1, j0, j1 in four]
            if min(near) > REACH[0]:
                four, near = [(X[a], X[a + 2], Z[b], Z[b + 2])], [min(near)]
            boxes += [([int(q) for q in box], far) for box, far in zip(four, near) if far < 1e8]
    tiles, total = [], np.zeros(3, int)
    for box, closest in boxes:
        i0, i1, j0, j1 = box
        cell = (slice(i0, i1 + 1), slice(j0, j1 + 1))
        first = sum(closest > r for r in REACH)
        levels, limits = [], []
        for k in range(first, 3):
            view = np.maximum(np.where(seen > 1e8, 9000, seen), REACH[k - 1] if k else 260)[cell]
            # Under the game's own land only height matters, and further off it may lie deeper.
            sink = (0, 14, 30)[k] * smooth((203 - edge[cell]) / 40)
            tall = np.where(edge[cell] < 203, 9 + sink, np.where(edge[cell] < 250, np.minimum(view * TALL[k], 3), view * TALL[k] * keen[cell]))
            value, room = top[cell] - sink, roof[cell] - top[cell] + sink
            rim = set()
            for lo, hi in halves(X, i0, i1):
                for j in (0, j1 - j0):
                    rim |= {(lo + q, j) for q in rimmed(value[lo:hi + 1, j], tall[lo:hi + 1, j], room[lo:hi + 1, j])}
            for lo, hi in halves(Z, j0, j1):
                for i in (0, i1 - i0):
                    rim |= {(i, lo + q) for q in rimmed(value[i, lo:hi + 1], tall[i, lo:hi + 1], room[i, lo:hi + 1])}
            rim -= {(p, q) for p in (0, i1 - i0) for q in (0, j1 - j0)}
            pts, f = follow(value, tall, room, np.array(sorted(rim)).reshape(-1, 2), MOST)
            levels.append([shell(pts + [i0, j0], value[pts[:, 0], pts[:, 1]], f, box, slopes[k], whole)])
            total[k] += len(f)
        tiles.append(dict(box=box, first=first, levels=levels))
        print(box, int(closest), [tris(q) for q in levels], flush=True)
    print("triangles per level", total, len(tiles), "tiles")
    np.save(os.path.join(WORK, "tiles.npy"), np.array([tiles], dtype=object), allow_pickle=True)


def halves(lines, lo, hi):
    """The parts of a border between the grid lines where tiles may meet, counted from its start."""
    on = [int(q) for q in lines if lo <= q <= hi]
    return [(a - lo, b - lo) for a, b in zip(on[:-1], on[1:])]


def shell(at, high, f, box, slope, colour):
    """The mesh of one tile at one level. at: grid places."""
    from pack import piece
    a, b, c = at[f[:, 0]], at[f[:, 1]], at[f[:, 2]]
    down = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0]) > 0
    f = np.where(down[:, None], f[:, ::-1], f)
    i, j = at.T
    v = np.c_[X0 + i * STEP, high, Z0 + j * STEP]
    n = np.c_[-slope[0][i, j], np.ones(len(at)), -slope[1][i, j]]
    n /= np.linalg.norm(n, axis=1, keepdims=True)
    uv = np.c_[(i - box[0]) / (box[1] - box[0]), (j - box[2]) / (box[3] - box[2])]
    tone = colour[i, j]
    # A hem hangs from the border, so that no gap shows beside a tile of another level.
    e = np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]])
    _, inv, count = np.unique(np.sort(e, 1), axis=0, return_inverse=True, return_counts=True)
    e = e[count[inv.ravel()] == 1]
    u, q = np.unique(e.ravel(), return_inverse=True)
    q = q.reshape(-1, 2) + len(v)
    f = np.r_[f, np.c_[e[:, 1], e[:, 0], q[:, 0]], np.c_[e[:, 1], q[:, 0], q[:, 1]]]
    return piece(np.r_[v, v[u] - [0, 45, 0]], f, np.r_[n, n[u]], np.r_[tone, tone[u]], "FFFFFF", "Snow", uv=np.r_[uv, uv[u]], skin="map")


def sheets():
    """Puts the maps of all tiles together on sheets, fills modules with tiles and sheets, and packs them."""
    from pack import pack
    tiles = np.load(os.path.join(WORK, "tiles.npy"), allow_pickle=True)[0]
    s = {k: v.astype(float) for k, v in np.load(os.path.join(WORK, "skin.npz")).items()}
    rise = np.load(os.path.join(WORK, "detail.npz"))["h"].astype(float)
    top, roof, edge = surface()
    seen = np.load(os.path.join(WORK, "sight.npz"))["seen"]
    # Whoever looks at a mountain sees its slopes, not its ground plan: steep country gets more points.
    want = np.where((seen < 1e8) & (edge > 200), np.sqrt(1 + slope_of(top)[2] ** 2) * (STEP / FINEST / np.maximum(seen, 600)) ** 2, 0)
    for tile in tiles:
        i0, i1, j0, j1 = tile["box"]
        need = max(want[i0:i1, j0:j1].sum() ** .5, 1)
        tile["across"] = min(PARTS, key=lambda n: abs(np.log(n / need)))
    # What the land by the road covers or nobody sees is only washed in.
    shown = nd.gaussian_filter(finer(nd.maximum_filter((seen < 1e8) & (edge > 196), 3).astype(float)), 2)
    for key, a in s.items():
        rough = nd.zoom(nd.gaussian_filter(a, (16, 16) + (0,) * (a.ndim - 2))[::8, ::8], [n / len(range(0, n, 8)) for n in a.shape[:2]] + [1] * (a.ndim - 2), order=1)
        s[key] = rough + (a - rough) * (shown if a.ndim == 2 else shown[..., None])
    near = nd.gaussian_filter(np.where((seen < 1e8) & (edge > 196), np.clip(seen, 700, 4000), 8000), 2)
    form = nd.gaussian_filter(np.where(edge > 196, top, roof), 1.5)
    books = []
    for tile in sorted(tiles, key=lambda q: (-q["across"], q["box"])):
        size, (i0, i1, j0, j1) = tile["across"] + 2 * PAD, tile["box"]
        for number, book in enumerate(books, 1):
            spot = place(book["taken"], size)
            if spot:
                break
        else:
            points = SHEET // (2 if size == SHEET else 1)
            book = dict(taken=np.zeros((SHEET // PAD,) * 2, bool), rows=[], planes={k: np.zeros((points, points) + v.shape[2:]) for k, v in dict(s, place=s["col"]).items()})
            spot, number = (0, 0), len(books) + 1
            books.append(book)
        u, v = spot
        book["taken"][u // PAD:(u + size) // PAD, v // PAD:(v + size) // PAD] = True
        m = SHEET // len(book["planes"]["light"])
        cell, across = (slice(i0, i1 + 1), slice(j0, j1 + 1)), tile["across"]
        uv = unfold(form[cell], near[cell])
        i, j = (np.array([[i0], [j0]]) + folded(uv, across // m, PAD // m).reshape(-1, 2).T).reshape(2, across // m + 2 * PAD // m, -1) * 2
        wide, deep = (i1 - i0) * STEP, (j1 - j0) * STEP
        step = (wide * deep) ** .5 / across
        here = (slice(v // m, (v + size) // m), slice(u // m, (u + size) // m))
        for key, a in s.items():
            book["planes"][key][here] = part(a, i, j, step * m / HALF)
        tall = part(rise, i, j, step * m / HALF)
        low, high = np.floor(tall.min()), np.ceil(tall.max()) + 1
        book["planes"]["place"][here] = np.stack([(i.T / 2 - i0) / (i1 - i0), (tall - low) / (high - low), (j.T / 2 - j0) / (j1 - j0)], -1)
        book["rows"].append([u, v, size, round(step, 3), *(int(q) for q in (X0 + i0 * STEP, low, Z0 + j0 * STEP, wide, high - low, deep))])
        for p in [p for level in tile["levels"] for p in level]:
            a, b = np.round(p["uv"] * [i1 - i0, j1 - j0]).astype(int).T
            p["uv"] = (uv[a, b] * across + PAD + [u, v]) / SHEET
            p["meta"]["skin"] = f"over_country{number}"
        tile["weight"] = sum(len(p["v"]) * 23 for level in tile["levels"] for p in level)
    maps = {f"over_country{k}": dict(size=len(book["planes"]["light"]), parts=book["rows"], data=paint(book["planes"])) for k, book in enumerate(books, 1)}
    # Tiles first, leaving room for a sheet; then each sheet goes where the most room is.
    modules = []
    for tile in sorted(tiles, key=lambda q: -q["weight"]):
        home = next((m for m in modules if m["first"] == tile["first"] and m["weight"] + tile["weight"] < ROOM - 56000), None)
        if not home:
            home = dict(first=tile["first"], weight=0, tiles=[], maps={})
            modules.append(home)
        home["tiles"].append(tile)
        home["weight"] += tile["weight"]
    for key, sheet in sorted(maps.items(), key=lambda q: -len(q[1]["data"])):
        home = min(modules, key=lambda m: m["weight"])
        home["maps"][key] = sheet
        home["weight"] += len(sheet["data"]) * 1.03
    for old in glob.glob(os.path.join(GAME, "src/client/Alps/Massif*.luau")):
        os.remove(old)
    places = []
    for number, home in enumerate(sorted(modules, key=lambda m: m["first"]), 1):
        name, variants = f"Massif{number}", []
        for tile in home["tiles"]:
            points = np.concatenate([p["v"] for p in tile["levels"][0]])
            low, high = points.min(0), points.max(0)
            mid = np.round([(low[0] + high[0]) / 2, low[1], (low[2] + high[2]) / 2])
            variants.append([[{**p, "v": p["v"] - mid} for p in level] for level in tile["levels"]])
            places.append((name, len(variants), mid, np.ceil(high - low)))
        pack(name, variants, reach=(*REACH, 9000)[home["first"]:], maps=home["maps"])
    print(len(books), "sheets,", len(places), "tiles", sum(len(m["data"]) for m in maps.values()) // 1024, "KB of maps")
    whole = lit(mix(mix(s["col"], rgb("EDF3F7"), s["snow"]), s["leaf"], s["wood"]), s["light"])[::2, ::2]
    plain(places, top, roof, whole, s["snow"][::2, ::2], s["wood"][::2, ::2], seen)


def place(taken, size):
    """The first free square of a sheet, or nothing."""
    n = size // PAD
    for b in range(0, taken.shape[1] - n + 1):
        for a in range(0, taken.shape[0] - n + 1):
            if not taken[a:a + n, b:b + n].any():
                return a * PAD, b * PAD


def unfold(h, near):
    """Where the points of a tile lie on its map, 0 to 1 both ways. A map laid straight down on the
    country would be pulled long on every cliff. This one is spread over the surface itself, as evenly
    as a square allows, with more room for cliffs and for what is seen from close by."""
    n, m = h.shape
    p = np.stack([np.arange(n)[:, None] * STEP + 0 * h, h, np.arange(m)[None] * STEP + 0 * h], -1).reshape(-1, 3)
    at = np.arange(n * m).reshape(n, m)
    a, b, c, d = at[:-1, :-1].ravel(), at[1:, :-1].ravel(), at[:-1, 1:].ravel(), at[1:, 1:].ravel()
    f = np.r_[np.c_[a, b, c], np.c_[d, c, b]]
    steep = np.linalg.norm(np.cross(p[f[:, 1]] - p[f[:, 0]], p[f[:, 2]] - p[f[:, 0]]), axis=1) / STEP ** 2
    pull = (near.ravel()[f].mean(1) / near.min()) ** .8 / steep ** .7
    ends, hold = [], []
    for k in range(3):
        o, q, r = f[:, k], f[:, (k + 1) % 3], f[:, (k + 2) % 3]
        x, y = p[q] - p[o], p[r] - p[o]
        cot = (x * y).sum(1) / np.linalg.norm(np.cross(x, y), axis=1)
        ends.append(np.c_[q, r])
        hold.append(np.maximum(cot, .05) * pull)
    (q, r), hold = np.concatenate(ends).T, np.concatenate(hold)
    A = sparse.csr_matrix((np.r_[hold, hold], (np.r_[q, r], np.r_[r, q])), shape=(n * m,) * 2)
    A = sparse.diags(np.asarray(A.sum(1)).ravel()) - A
    uv, rim = np.zeros((n * m, 2)), np.zeros(n * m, bool)
    for line, along, other in ((at[:, 0], 0, 0), (at[:, -1], 0, 1), (at[0], 1, 0), (at[-1], 1, 1)):
        long = np.linalg.norm(np.diff(p[line], axis=0), axis=1) / (near.ravel()[line][1:] + near.ravel()[line][:-1]) ** .5
        uv[line, along] = np.r_[0, np.cumsum(long)] / long.sum()
        uv[line, 1 - along] = other
        rim[line] = True
    B = A[~rim]
    uv[~rim] = spsolve(B[:, ~rim].tocsc(), -(B[:, rim] @ uv[rim]))
    return uv.reshape(n, m, 2)


def folded(uv, across, pad):
    """The other way round: which place of the tile each point of its map shows."""
    n, m = uv.shape[:2]
    spots = np.stack(np.meshgrid(np.arange(n), np.arange(m), indexing="ij"), -1).reshape(-1, 2).astype(float)
    p = np.clip((np.arange(-pad, across + pad) + .5) / across, 1e-4, 1 - 1e-4)
    return LinearNDInterpolator(uv.reshape(-1, 2), spots)(np.stack(np.meshgrid(p, p, indexing="ij"), -1))


def part(a, i, j, step):
    """What a map shows at places i, j that are about `step` apart, rows running along x."""
    lo = np.maximum([i.min() - 3 * step - 2, j.min() - 3 * step - 2], 0).astype(int)
    hi = np.array([i.max() + 3 * step + 3, j.max() + 3 * step + 3]).astype(int)
    near, soft = a[lo[0]:hi[0], lo[1]:hi[1]], max(step * .42 - .3, 0)
    read = lambda q: nd.map_coordinates(nd.gaussian_filter(q, soft), (i - lo[0], j - lo[1]), order=1, mode="nearest").T
    return read(near) if a.ndim == 2 else np.stack([read(near[..., k]) for k in range(a.shape[2])], -1)


def paint(planes):
    """Maps as text: how light it is, how much snow and wood, then the ground's colours half as fine,
    the woods' and the places themselves a quarter. Of each number only how far it is from what its neighbours suggest."""
    import base64, zstandard
    coarse = lambda a, m: a.reshape(len(a) // m, m, len(a) // m, m, -1).mean((1, 3))
    rows = [(planes["light"] - DEEP[0]) / (DEEP[1] - DEEP[0]) * 40, planes["snow"] * 9, planes["wood"] * 9]
    rows += [coarse(planes[key], m)[..., k] * 31 for key, m in (("col", 2), ("leaf", 4)) for k in range(3)]
    rows += [coarse(planes["place"], 4)[..., k] * 255 for k in range(3)]
    blob = b""
    for a in rows:
        q = np.pad(np.round(np.maximum(a, 0)).astype(int), ((1, 0), (1, 0)))
        left, up, both = q[1:, :-1], q[:-1, 1:], q[:-1, :-1]
        guess = np.clip(left + up - both, np.minimum(left, up), np.maximum(left, up))
        blob += ((q[1:, 1:] - guess) & 255).astype(np.uint8).tobytes()
    return base64.b64encode(zstandard.ZstdCompressor(level=19).compress(blob)).decode()


def plain(places, top, roof, col, white, wood, seen):
    """The same country in a few hundred big triangles, for where meshes are not allowed. Goes into Horizon.luau."""
    m = 8
    at = (np.arange(NX)[::m], np.arange(NZ)[::m])
    pick = lambda a, f=None: (a if f is None else f(a, m))[np.ix_(*at)]
    h = pick(nd.minimum_filter(top, 5)) * .35 + pick(top) * .65
    room = pick(roof, nd.minimum_filter)
    h = np.minimum(h, room - 6)
    view = np.clip(pick(seen, nd.minimum_filter), 700, 6000)
    crest = smooth((h - nd.gaussian_filter(h, 5)) / 130)  # what stands against the sky counts most
    tall = view * .05 * (1.5 - 1.15 * crest)
    pts, f = follow(h, tall, np.where(room < 1e8, room - h, 1e6), np.zeros((0, 2), np.int64), PLAIN)
    x, z, y = X0 + pts[:, 0] * m * STEP, Z0 + pts[:, 1] * m * STEP, h[pts[:, 0], pts[:, 1]]
    looks, rows = [], []
    for a, b, c in f:
        # What most of the ground under it is: snow, wood, or whatever colour it has.
        w = np.random.default_rng(1).dirichlet((1, 1, 1), 60)
        q = (w @ pts[[a, b, c]] * m).round().astype(int)
        q = np.minimum(q, [NX - 1, NZ - 1])
        if (seen[q[:, 0], q[:, 1]] > 1e8).all():
            continue
        cx, cz = q.mean(0)
        home = next((k for k, place in enumerate(places) if within(place, X0 + cx * STEP, Z0 + cz * STEP)), None)
        if home is None:
            continue
        kind = 1 if white[q[:, 0], q[:, 1]].mean() > .55 else 2 if wood[q[:, 0], q[:, 1]].mean() > .5 else 3
        tone = "".join(f"{int(v * 255):02X}" for v in np.clip(col[q[:, 0], q[:, 1]].mean(0), 0, 1))
        rows.append(f"{home + 1} {a + 1} {b + 1} {c + 1} {kind} {tone}")
    tiles = ",".join(f"{name} {variant} " + " ".join(str(int(v)) for v in (*mid, *size)) for name, variant, mid, size in places)
    data = f'local COUNTRY = {{\n\ttiles = "{tiles}",\n\tpoints = "' + ",".join(f"{int(a)} {int(b)} {int(c)}" for a, b, c in zip(x, y, z)) + f'",\n\tfaces = "{",".join(rows)}",\n}}\n'
    path = os.path.join(GAME, "src/server/World/Horizon.luau")
    text = open(path).read()
    a = text.index("local COUNTRY = {")
    b = text.index("\n}\n", a) + 3
    with open(path, "w") as out:
        out.write(text[:a] + data + text[b:])
    print(len(rows), "plain triangles", len(data) // 1024, "KB")


def within(place, x, z):
    _, _, mid, size = place
    return abs(x - mid[0]) <= size[0] / 2 + 1 and abs(z - mid[2]) <= size[2] / 2 + 1


PLAIN = 720  # triangles in the plain version of it all
ROOM = 178000  # characters that go into one module


if __name__ == "__main__":
    os.makedirs(WORK, exist_ok=True)
    stages = [shape, detail, sight, skin, mesh, sheets]
    first = sys.argv[1] if len(sys.argv) > 1 else "shape"
    for stage in stages[[q.__name__ for q in stages].index(first):]:
        t = time.time()
        stage()
        print(stage.__name__, round(time.time() - t, 1), "s", flush=True)
