--!nonstrict
-- Water that runs off the mountain: the fall across the gorge, cascades down the cliffs beside the
-- road (frozen at the pass), and the tarn on the alm with its brook. The shapes are fitted to
-- the land in art/alps/water.py, so each belongs to one place.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)

local V, C = Vector3.new, Color3.fromRGB
local M = Enum.Material
local part = Kit.part

local FOAM, ICE, STILL, WET = C(224, 233, 233), C(196, 214, 222), C(70, 86, 78), C(104, 114, 118)

-- Down the cliffs: { along, side, how high, how far behind the road's edge from the foot up }.
-- The water reaches a stone channel at the edge of the road and goes on below it.
local FROZEN = { { 3500, 1, 46, 6.4, 26.1 }, { 3864, -1, 60, 5.8, 18.7 } }
local RUNNING = { { 8092, -1, 112, 6.6, 21.6, 45.4 }, { 8236, -1, 92, 6.4, 23.5, 46.9 } }
-- The fall across the gorge comes down in three steps: { along, out, foot, lip }
local STEPS = { { 6130, 138.5, 94, 172 }, { 6126, 84.9, 12, 84 }, { 6130, 33.0, -56, 1 } }
-- The brook, as art/alps/water.py prints it: { along, side, out }
local BROOK = { { 6848, -1, 114 }, { 6888, -1, 95 }, { 6928, -1, 82 }, { 6968, -1, 73 }, { 7000, -1, 52 }, { 7032, -1, 29 }, { 7064, -1, 13 }, { 7104, -1, 4 } }
local BELOW = { { 7104, 1, 4 }, { 7136, 1, 15 }, { 7168, 1, 28 }, { 7196, 1, 46 }, { 7224, 1, 71 }, { 7244, 1, 98 }, { 7256, 1, 130 } }

return function(ctx: any)
	local course, ground = ctx.course, ctx.ground

	local function at(s: number, side: number, out: number, up: number): Vector3
		return Track.point(course.main, s, side * (Track.halfAt(course.main, s) + out)).Position + V(0, up, 0)
	end

	local function put(name: string, s: number, side: number, out: number, up: number, variant: number): Model
		local p = at(s, side, out, up)
		return Kit.model_of(ctx.bucket("Water", s), name, CFrame.new(p), 1, ctx.snowAt(p.Y), variant)
	end

	-- A plain sheet of water between two heights of a face.
	local function sheet(m: Model, s: number, side: number, foot: Vector2, lip: Vector2, wide: number, color: Color3, material: Enum.Material?)
		local a, b = at(s, side, foot.X, foot.Y), at(s, side, lip.X, lip.Y)
		local out = Track.point(course.main, s).RightVector * side
		part(m, V(wide, (b - a).Magnitude, 1), CFrame.lookAt(a:Lerp(b, 0.5), a:Lerp(b, 0.5) + out, b - a), color, material, { shadow = false })
	end

	-- Tells riders' own machines where drops run down and spray hangs at the foot; see Life.
	local function spray(s: number, side: number, out: number, foot: number, lip: number, wide: number)
		local p = at(s, side, out - 1.5, (foot + lip) / 2)
		local away = Track.point(course.main, s).RightVector * side
		part(ctx.bucket("Water", s), V(wide, lip - foot, 1), CFrame.lookAt(p, p + away), FOAM, nil, { name = "Falls", alpha = 1, shadow = false, tag = "Falls" })
	end

	local function channel(s: number, side: number)
		for _, out in { 5, 14 } do
			ctx.claim(at(s, side, out, 0), 8)
		end
	end

	for k, f in FROZEN do
		local s, side, high = f[1], f[2], f[3]
		local m = put("IceFall", s, side, 14, 24, k)
		sheet(m, s, side, Vector2.new(f[4], 0), Vector2.new(f[5], high), 9, ICE, M.Ice)
		channel(s, side)
	end
	for k, f in RUNNING do
		local s, side, high = f[1], f[2], f[3]
		local m = put("Cascade", s, side, 14, 24, k)
		sheet(m, s, side, Vector2.new(f[4], 0), Vector2.new(f[5], high / 2), 1.6, WET)
		sheet(m, s, side, Vector2.new(f[5], high / 2), Vector2.new(f[6], high), 1.6, WET)
		channel(s, side)
		spray(s, side, f[4] + 0.6, 1, 14, 1.6)
	end

	local fall = put("GorgeFall", 6132, 1, 110, 20, 1)
	for _, f in STEPS do
		local s, out, foot, lip = f[1], f[2], f[3], f[4]
		sheet(fall, s, 1, Vector2.new(out, foot), Vector2.new(out + 3, lip), 20, FOAM)
		spray(s, 1, out, foot, lip, 18)
		ctx.claim(at(s, 1, out, 0), 40)
	end
	for _, out in { 150, 190, 230 } do -- the wall it falls down
		for along = -120, 120, 20 do
			ctx.claim((ctx.beside(6126 + along, 1, out)), 26)
		end
	end
	local pool = put("GorgePool", 6130, 1, 34, -84, 1)
	part(pool, V(0.6, 20, 20), CFrame.new(at(6130, 1, 32, -84)) * CFrame.Angles(0, 0, math.pi / 2), STILL, M.Glass, { shape = "Cylinder", shadow = false })

	local tarn = put("Tarn", 6844, -1, 108, 0, 1)
	part(tarn, V(0.6, 32, 32), CFrame.new(at(6844, -1, 108, -9.5)) * CFrame.Angles(0, 0, math.pi / 2), STILL, M.Glass, { shape = "Cylinder", shadow = false })
	ctx.claim(at(6848, -1, 114, 0), 30)

	local function brook(m: Model, line: { { number } })
		local last: Vector3?
		for _, q in line do
			local p = at(q[1], q[2], q[3], 0)
			p = V(p.X, ground(p.X, p.Z) + 0.3, p.Z)
			if last then
				part(m, V(3.6, 0.7, (p - last).Magnitude), CFrame.lookAt(last:Lerp(p, 0.5), p), STILL, M.Glass, { shadow = false })
				for t = 0, 1, 0.25 do
					ctx.claim(last:Lerp(p, t), 7)
				end
			end
			last = p
		end
	end
	brook(put("Brook", 6990, -1, 40, 0, 1), BROOK)
	brook(put("BrookBelow", 7180, 1, 40, 0, 1), BELOW)
end
