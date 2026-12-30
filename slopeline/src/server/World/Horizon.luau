--!nonstrict
-- Mountains, islands or towers far away.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Land = require(Shared.Land)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local DS = Track.DS
local clearance = Common.clearance

type Look = { [string]: any }

local function backdrop(course: any, look: Look, parent: Instance, rng: Random)
	-- Big, far, cheap: always loaded so the horizon is never empty.
	local model = Kit.model(parent, "Backdrop", true)
	local theme = course.def.theme
	local mid = course.main.P[math.floor(course.n / 2)]
	local seed = #course.id * 31
	local function place(at: Vector3, size: Vector3, kind: string)
		seed += 1
		local turn = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
		local rock = if kind == "Coast" then rgb(150, 148, 112) else rgb(96, 108, 126):Lerp(rgb(128, 138, 152), rng:NextNumber())
		Kit.massif(model, turn, V(math.min(size.X, 2040), size.Y, math.min(size.Z, 2040)), kind, seed, rock, if kind == "Coast" then nil else rgb(238, 243, 248))
	end
	if theme == "Alpine" then
		-- Three ranges, one behind another, each higher and paler than the last.
		for _, range in { { 11, 760, 1000, 620, 900, 0.32, 250, "Foothill" }, { 12, 1450, 1900, 1100, 1500, 0.56, 420, "Alp" }, { 9, 2500, 3100, 1700, 2040, 0.68, 560, "Alp" } } do
			for k = 1, range[1] do
				local s = (k - rng:NextNumber(0.2, 0.8)) / range[1] * course.length
				local p = course.main.P[math.clamp(math.floor(s / DS), 1, course.n)]
				local size = rng:NextNumber(range[4], range[5])
				for _, side in { -1, 1 } do
					local at = V(p.X + side * rng:NextNumber(range[2], range[3]), p.Y - range[7], p.Z + rng:NextNumber(-150, 150))
					-- Ground may cross the road's line further down, so keep the foot off it.
					if clearance(course, at) > size * 0.52 then
						place(at, V(size, size * range[6] * rng:NextNumber(0.85, 1.2), size * rng:NextNumber(0.8, 1.15)), range[8])
					end
				end
			end
		end
		-- Where the road opens out there is always something to look at: a great wall of peaks
		-- across the valley on both sides, and one standing where the road points.
		local function grand(at: Vector3, way: Vector3, from: number, w: number, h: number)
			for out = from, from + 1500, 150 do
				local foot = V(at.X + way.X * out, at.Y - 480, at.Z + way.Z * out)
				if clearance(course, foot) > w * 0.56 then
					place(foot, V(w, h, w * 0.92), "Alp")
					return
				end
			end
		end
		for _, zone in course.zones do
			if zone.kind == "vista" then
				for s = zone.s0 + 100, zone.s1, 620 do
					local here, i = Track.point(course.main, s, 0), math.clamp(math.floor(s / DS), 1, course.n)
					local ahead, right = course.main.T[i], course.main.R[i]
					for _, side in { -1, 1 } do
						local way = V(ahead.X, 0, ahead.Z) * 0.55 + V(right.X, 0, right.Z) * side
						grand(here.Position, way.Unit, rng:NextNumber(1150, 1500), rng:NextNumber(1150, 1500), rng:NextNumber(1150, 1500))
					end
				end
				local s = zone.s0 + 200
				local ahead = course.main.T[math.clamp(math.floor(s / DS), 1, course.n)]
				grand(Track.point(course.main, s, 0).Position, V(ahead.X, 0, ahead.Z).Unit, 1900, 1900, 1500)
			end
		end
		-- The valley floor under it all, tipped the way the whole mountain falls.
		for k = 0, 8 do
			local p = course.main.P[math.clamp(math.floor((k + 0.5) / 9 * course.n), 1, course.n)]
			local q, o = course.main.P[math.min(math.floor((k + 1) / 9 * course.n), course.n)], course.main.P[math.max(math.floor(k / 9 * course.n), 1)]
			for _, side in { -1, 1 } do
				local at = V(p.X + side * 760, p.Y - 400, p.Z)
				seed += 1
				Kit.massif(model, CFrame.lookAt(at, at + (q - o).Unit), V(1500, 210, 1650), "Valley", seed, rgb(150, 164, 170), Kit.Snow)
			end
		end
		-- And one at each end, square across the view.
		local first, last = course.main.P[1], course.main.P[course.n]
		place(last + course.main.T[course.n] * 1500 - V(0, 460, 0), V(2000, 1250, 1300), "Alp")
		place(first - course.main.T[1] * 1300 - V(0, 200, 0), V(1800, 1100, 1300), "Alp")
	elseif theme == "Coastal" then
		-- Real water is poured near the course (Terrain.flood). This carries on to the horizon,
		-- and near in it is the sea bed.
		local sea = Land.seaLevel(course) - 7
		for a = -3, 3 do
			for b = -4, 4 do
				part(model, V(2040, 4, 2040), CFrame.new(mid.X + a * 2040, sea, mid.Z + b * 2040), rgb(24, 84, 104), M.SmoothPlastic, { shadow = false })
			end
		end
		for k = 1, 14 do
			local p = course.main.P[math.clamp(math.floor(k / 14 * course.n), 1, course.n)]
			local w = rng:NextNumber(520, 1500)
			local at = V(p.X + (if k % 2 == 0 then 1 else -1) * rng:NextNumber(1300, 2600), sea - 14, p.Z + rng:NextNumber(-300, 300))
			if clearance(course, at) > w * 0.55 then
				place(at, V(w, w * rng:NextNumber(0.24, 0.42), w * rng:NextNumber(0.6, 1)), "Coast")
			end
		end
	else
		part(model, V(2040, 4, 2040), CFrame.new(mid.X, course.bottom - 320, mid.Z), rgb(20, 20, 32), M.Concrete, { shadow = false })
		for k = 1, 60 do
			local p = course.main.P[math.clamp(math.floor(k / 60 * course.n), 1, course.n)]
			local side = if k % 2 == 0 then 1 else -1
			local w, h = rng:NextNumber(110, 200), rng:NextNumber(500, 900)
			local at = V(p.X + side * rng:NextNumber(560, 980), p.Y - 330 + h / 2, p.Z + rng:NextNumber(-80, 80))
			part(model, V(w, h, w), CFrame.new(at), rgb(34, 34, 54):Lerp(rgb(52, 40, 72), rng:NextNumber()), M.SmoothPlastic, { shadow = false })
			for r = 1, 5 do
				part(model, V(w + 2, 3, w + 2), CFrame.new(at + V(0, h * (0.5 - r * 0.09), 0)), ({ rgb(255, 196, 120), rgb(120, 200, 255), rgb(255, 120, 190) })[rng:NextInteger(1, 3)], M.Neon, { shadow = false, alpha = 0.25 })
			end
		end
	end
end

return { backdrop = backdrop }
