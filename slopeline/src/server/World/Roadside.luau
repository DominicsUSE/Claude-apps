--!nonstrict
-- What stands along the road: houses, trees, rocks, fences and lamps.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Noise = require(Shared.Noise)
local Road = require(Shared.Road)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local DS = Track.DS
local onOtherPath = Road.covered
local facing, finishing, home, inside, plumb, roofed = Common.facing, Common.finishing, Common.home, Common.inside, Common.plumb, Common.roofed

type Look = { [string]: any }

local NEON_WORDS = { "Ramen", "Hotel", "24 hr", "Vinyl", "Arcade", "Noodle", "Taxi", "Laundry", "Records", "Kebab" }

local function building(parent: Instance, cf: CFrame, w: number, h: number, d: number, look: Look, rng: Random, roadY: number)
	local wall = look.walls[rng:NextInteger(1, #look.walls)]
	local top = cf.Position.Y + h / 2
	part(parent, V(w, h, d), cf, wall, look.wallMaterial, { query = true, tag = "Wall" })
	part(parent, V(w + 1.4, 1.6, d + 1.4), cf * CFrame.new(0, h / 2, 0), wall:Lerp(Color3.new(), 0.4), M.Concrete, { shadow = false })
	local tint = ({ rgb(255, 206, 134), rgb(255, 206, 134), rgb(150, 214, 255), rgb(255, 150, 200) })[rng:NextInteger(1, 4)]
	-- Lit window bands around road level, where riders can see them.
	local y = math.max(roadY - 30, top - h + 6)
	while y < math.min(top - 6, roadY + 74) do
		local frac = rng:NextNumber(0.45, 0.94)
		if rng:NextNumber() < 0.8 then
			part(parent, V(w * frac, 3, d + 0.4), CFrame.new(cf.Position.X, y, cf.Position.Z) * cf.Rotation * CFrame.new(w * (0.94 - frac) / 2 * (if rng:NextNumber() < 0.5 then 1 else -1), 0, 0), tint, M.Neon, { shadow = false, alpha = 0.12 })
			part(parent, V(w + 0.4, 3, d * frac), CFrame.new(cf.Position.X, y, cf.Position.Z) * cf.Rotation, tint, M.Neon, { shadow = false, alpha = 0.12 })
		end
		y += 9
	end
end

-- One stretch of one side of a mountain or coast road.
local function roadside(course: any, look: Look, bucket: Instance, ground: any, rng: Random, s: number, side: number, n: number)
	local theme = course.def.theme
	local alpine = theme == "Alpine"
	local half = Track.halfAt(course.main, s)
	local forest, town = inside(course, s, "forest"), inside(course, s, "town", 10)
	local vista, cliff = inside(course, s, "vista"), inside(course, s, "switchback")
	local ends = finishing(course, s)
	local function spot(lat: number, along: number?): (Vector3, number)
		local p = Track.point(course.main, math.clamp(s + (along or 0), 1, course.length - 1), side * (half + lat), 0).Position
		local h, edge = ground(p.X, p.Z)
		return V(p.X, h, p.Z), edge
	end
	local function dry(at: Vector3): boolean
		return at.Y > -1e6 and not (theme == "Coastal" and at.Y < course.bottom - 18)
	end
	local function snowAt(y: number): number
		return if alpine then math.clamp(((y - course.bottom) / (course.top - course.bottom) - 0.12) * 1.7, 0.2, 0.92) else 0
	end

	-- Trees: deep woods in the forest, a few in town, kept low and far back where there is a view.
	local crowd = if ends then 0 elseif town then 1 elseif forest then 5 elseif vista then 1 else rng:NextInteger(1, 3)
	for _ = 1, crowd do
		local near, far = if vista or town then 46 elseif forest then 9 else 12, if forest then 95 else 150
		local at, edge = spot(near + rng:NextNumber() ^ 1.6 * far, rng:NextNumber(-20, 20))
		-- Two spots drawn, the one with more forest noise kept: woods and clearings, not an even sprinkle.
		local other, otherEdge = spot(near + rng:NextNumber() ^ 1.6 * far, rng:NextNumber(-20, 20))
		local wood = Noise.fbm(at.X / 90, at.Z / 90, 61.7, 2)
		local wood2 = Noise.fbm(other.X / 90, other.Z / 90, 61.7, 2)
		if wood2 > wood then
			at, edge, wood = other, otherEdge, wood2
		end
		if edge > (if forest then 8 else 12) and dry(at) and not (forest and wood < -0.42) then
			local lean = math.max(math.abs(ground(at.X + 5, at.Z) - at.Y), math.abs(ground(at.X, at.Z + 5) - at.Y))
			local steep = lean > 7
			if lean > 14 then
				continue -- bare face: nothing would stay on it
			elseif steep or rng:NextNumber() < (if cliff then 0.3 else 0.1) then
				local big = rng:NextNumber(0.6, if cliff then 2.6 else 1.9)
				Kit.rock(bucket, if steep then at - V(0, big * 2, 0) else at, big, rng, look.stone, look.stoneMaterial, snowAt(at.Y))
			elseif alpine then
				-- Old spruce, half-grown ones, and saplings that come up in the gaps.
				local grown = rng:NextNumber()
				Kit.pine(bucket, at, if grown < 0.2 then rng:NextNumber(0.4, 0.7) elseif grown < 0.8 then rng:NextNumber(0.95, 1.6) else rng:NextNumber(1.7, 2.3), rng, snowAt(at.Y))
			else
				Kit.palm(bucket, at, rng:NextNumber(0.7, 1.35), rng)
			end
		end
	end
	if ends then
		return
	end

	-- What the wind, the river of ice and the foresters left behind.
	local pick = rng:NextNumber()
	if not town and not inside(course, s, "tunnel", 20) and not inside(course, s, "boardwalk") then
		local at, edge = spot(rng:NextNumber(11, 24), rng:NextNumber(-10, 10))
		local tilt = math.abs(ground(at.X + 6, at.Z) - at.Y) + math.abs(ground(at.X, at.Z + 6) - at.Y)
		local turn = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
		if edge > 10 and dry(at) and tilt < 6 then
			if forest and alpine and pick < 0.2 then
				Kit.fallen(bucket, turn, rng:NextNumber(0.7, 1.2), rng, true)
			elseif forest and alpine and pick < 0.27 then
				Kit.logs(bucket, CFrame.new(at) * facing(course, s, side * half).Rotation, rng, true)
			elseif pick < (if cliff then 0.6 else 0.36) then
				for k = 1, rng:NextInteger(2, 4) do -- a fall of boulders, one big and the rest small
					local b = spot((at - spot(0)).Magnitude + rng:NextNumber(-5, 7), rng:NextNumber(-9, 9))
					if select(2, ground(b.X, b.Z)) > 8 and math.abs(ground(b.X + 4, b.Z) - b.Y) + math.abs(ground(b.X, b.Z + 4) - b.Y) < 5 then
						Kit.rock(bucket, b, if k == 1 then rng:NextNumber(1, 1.6) else rng:NextNumber(0.3, 0.7), rng, look.stone, look.stoneMaterial, snowAt(b.Y))
					end
				end
			elseif not forest and alpine and pick < 0.62 then
				for k = -1, 1 do
					local b, e = spot(24, k * 15.4)
					if e > 14 and math.abs(b.Y - at.Y) < 9 then
						Kit.fence(bucket, CFrame.new(b) * plumb(course, s, side * half).Rotation * CFrame.Angles(0, math.pi / 2, 0), rgb(128, 92, 62), rng)
					end
				end
			end
		end
	end

	-- Houses: shoulder to shoulder in town, one on its own now and then elsewhere.
	if (town and (s > course.startS + 90 or s < course.startS - 45) and rng:NextNumber() < 0.9) or (not forest and not vista and not cliff and not roofed(course, s, 60) and not inside(course, s, "bridge", 60) and not inside(course, s, "boardwalk", 20) and rng:NextNumber() < 0.07) then
		local w, d = rng:NextNumber(23, 30), rng:NextNumber(19, 26)
		local lat = side * (half + (if town then 14.5 else 24) + d / 2 + rng:NextNumber(0, if town then 3 else 10))
		local cf = facing(course, s, lat)
		local h, edge = ground(cf.X, cf.Z)
		local y = Track.point(course.main, s, side * half, 0).Position.Y - (if town then 0.4 else 1)
		-- Not where the hillside would swallow it.
		if edge > d / 2 + 6 and h < y + 9 then
			cf = CFrame.new(cf.X, y, cf.Z) * cf.Rotation
			Kit.chalet(bucket, cf, w, d, rng:NextInteger(if town then 2 else 1, if town then 3 else 2), home(theme, rng, town and rng:NextNumber() < 0.62), rng)
			-- Footing, so a house on a slope sits on something.
			part(bucket, V(w + 6, 18, d + 8), cf * CFrame.new(0, -9.1, 0), look.stone, M.Cobblestone, { shadow = false })
		end
	end
	if town then
		if n % 2 == 0 then
			Kit.lantern(bucket, facing(course, s + 17, side * (half + 3.6)), look.light, alpine)
		else
			local at = facing(course, s + 17, side * (half + 9.6))
			if n % 4 == 1 then
				Kit.bench(bucket, at * CFrame.new(0, 0.1, 0), rgb(150, 106, 68))
			else
				part(bucket, V(5, 1.8, 2.2), at * CFrame.new(0, 0.9, 0), look.stone, M.Cobblestone, { shadow = false })
				part(bucket, V(4.4, 1.4, 1.7), at * CFrame.new(0, 2.2, 0), if alpine then rgb(48, 84, 62) else rgb(196, 84, 104), M.Grass, { shadow = false })
			end
		end
	end
end

local function scenery(course: any, look: Look, parent: Instance, ground: any, rng: Random)
	local theme = course.def.theme
	local bucket: Model = nil :: any
	local s, n = 30, 0
	while s < course.length - 30 do
		if n % 8 == 0 then
			bucket = Kit.model(parent, "Scenery")
		end
		n += 1
		local tunnelled = inside(course, s, "tunnel", 10)
		for _, side in { -1, 1 } do
			local half = Track.halfAt(course.main, s)
			if theme == "Neon" then
				if not tunnelled then
					local gap = rng:NextNumber(16, 34)
					local w, d = rng:NextNumber(36, 62), rng:NextNumber(36, 60)
					local base = Track.point(course.main, s)
					local at = Track.point(course.main, s, side * (half + gap + w / 2), 0).Position
					local clear = true
					for _, path in course.paths do
						local i = Track.split(path, s)
						if s > path.i0 * DS - 60 and s < path.i1 * DS + 60 then
							for k = -24, 24, 6 do
								local q = path.P[math.clamp(i + k, path.i0, path.i1)]
								if (V(q.X, 0, q.Z) - V(at.X, 0, at.Z)).Magnitude < math.max(w, d) * 0.72 + path.half[math.clamp(i + k, path.i0, path.i1)] + 6 then
									clear = false
								end
							end
						end
					end
					if clear then
						local flat = V(base.LookVector.X, 0, base.LookVector.Z).Unit
						local rise = rng:NextNumber(-34, 120)
						local h = 250 + rise
						local cf = CFrame.lookAt(V(at.X, base.Position.Y - 250 + h / 2, at.Z), V(at.X, base.Position.Y - 250 + h / 2, at.Z) + flat)
						building(bucket, cf, w, h, d, look, rng, base.Position.Y)
						if rise > 24 and rng:NextNumber() < 0.55 then
							local color = ({ rgb(255, 72, 170), rgb(70, 230, 255), rgb(214, 242, 30), rgb(255, 158, 61) })[rng:NextInteger(1, 4)]
							local plate = part(bucket, V(18, 7, 1), CFrame.lookAt(V(at.X, base.Position.Y + rng:NextNumber(14, 24), at.Z), V(at.X, base.Position.Y + 18, at.Z) - flat) * CFrame.new(side * (w / 2 + 6), 0, -d / 2 + 4), rgb(18, 18, 30), M.Metal)
							Kit.text(plate, Enum.NormalId.Front, NEON_WORDS[rng:NextInteger(1, #NEON_WORDS)], color)
							part(bucket, V(18.6, 0.5, 1.2), plate.CFrame * CFrame.new(0, -3.8, 0), color, M.Neon, { shadow = false })
						end
					end
				end
				if n % 2 == 0 and not tunnelled then
					local lamp = Track.point(course.main, s + 20, side * (half + 1.6), 0)
					if not onOtherPath(course, course.main, (Track.split(course.main, s + 20)), lamp.Position, 3) then
						part(bucket, V(0.6, 20, 0.6), lamp * CFrame.new(0, 10, 0), look.rail, M.Metal)
						part(bucket, V(7, 0.5, 1), lamp * CFrame.new(-side * 3, 20, 0), look.rail, M.Metal, { shadow = false })
						part(bucket, V(4, 0.3, 0.8), lamp * CFrame.new(-side * 4.4, 19.6, 0), look.light, M.Neon, { shadow = false, tag = "Lamp" })
					end
				end
			else
				roadside(course, look, bucket, ground, rng, s, side, n)
			end
		end
		s += if theme == "Neon" then 62 else 34
	end
end

return { scenery = scenery }
