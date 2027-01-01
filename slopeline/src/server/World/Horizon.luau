--!nonstrict
-- Islands or towers far away.

local Shared = game:GetService("ReplicatedStorage").Shared
local Land = require(Shared.Land)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local clearance = Common.clearance

type Look = { [string]: any }

local function backdrop(course: any, look: Look, parent: Instance, rng: Random)
	local theme = course.def.theme
	if theme == "Alpine" then
		return -- its far land is client/Country's
	end
	-- Big, far, cheap: always loaded so the horizon is never empty.
	local model = Kit.model(parent, "Backdrop", true)
	local mid = course.main.P[math.floor(course.n / 2)]
	if theme == "Coastal" then
		-- Real water is poured near the course (Terrain.flood). This carries on to the horizon,
		-- and near in it is the sea bed.
		local sea = Land.seaLevel(course) - 7
		for a = -3, 3 do
			for b = -4, 4 do
				part(model, V(2040, 4, 2040), CFrame.new(mid.X + a * 2040, sea, mid.Z + b * 2040), rgb(24, 84, 104), M.SmoothPlastic, { shadow = false })
			end
		end
		local seed = #course.id * 31
		for k = 1, 14 do
			local p = course.main.P[math.clamp(math.floor(k / 14 * course.n), 1, course.n)]
			local w = rng:NextNumber(520, 1500)
			local at = V(p.X + (if k % 2 == 0 then 1 else -1) * rng:NextNumber(1300, 2600), sea - 14, p.Z + rng:NextNumber(-300, 300))
			if clearance(course, at) > w * 0.55 then
				local size = V(w, w * rng:NextNumber(0.24, 0.42), w * rng:NextNumber(0.6, 1))
				seed += 1
				Kit.massif(model, CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0), size, seed, rgb(150, 148, 112))
			end
		end
	else
		part(model, V(2040, 4, 2040), CFrame.new(mid.X, course.bottom - 320, mid.Z), rgb(20, 20, 32), M.Concrete, { shadow = false })
		for k = 1, 60 do
			local p = course.main.P[math.clamp(math.floor(k / 60 * course.n), 1, course.n)]
			local side = if k % 2 == 0 then 1 else -1
			local w, h = rng:NextNumber(110, 200), rng:NextNumber(500, 900)
			local at = V(p.X + side * rng:NextNumber(560, 980), p.Y - 330 + h / 2, p.Z + rng:NextNumber(-80, 80))
			-- Seen from the coast, the city stands across the water: every tower goes down to the sea.
			local top, foot = at.Y + h / 2, math.min(at.Y - h / 2, 60)
			part(model, V(w, top - foot, w), CFrame.new(at.X, (top + foot) / 2, at.Z), rgb(34, 34, 54):Lerp(rgb(52, 40, 72), rng:NextNumber()), M.SmoothPlastic, { shadow = false })
			for r = 1, 5 do
				part(model, V(w + 2, 3, w + 2), CFrame.new(at + V(0, h * (0.5 - r * 0.09), 0)), ({ rgb(255, 196, 120), rgb(120, 200, 255), rgb(255, 120, 190) })[rng:NextInteger(1, 3)], M.Neon, { shadow = false, alpha = 0.25 })
			end
		end
	end
end

return { backdrop = backdrop }
