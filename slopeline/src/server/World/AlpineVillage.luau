--!nonstrict
-- Where people live: houses, streets, farms and what stands about them.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local V = Vector3.new
local M = Enum.Material
local part = Kit.part

return function(ctx: any)
	local course, look, ground = ctx.course, ctx.look, ctx.ground
	local rng = ctx.random("AlpineVillage")
	for s = 30, course.length - 30, 34 do
		if Common.finishing(course, s) then
			continue
		end
		for _, side in { -1, 1 } do
			if ctx.inside(s, "town", 10) and (s > course.startS + 90 or s < course.startS - 45) and rng:NextNumber() < 0.9 then
				local w, d = rng:NextNumber(23, 30), rng:NextNumber(19, 26)
				local half = Track.halfAt(course.main, s)
				local cf = Common.facing(course, s, side * (half + 14.5 + d / 2 + rng:NextNumber(0, 3)))
				local h, edge = ground(cf.X, cf.Z)
				local y = Track.point(course.main, s, side * half, 0).Position.Y - 0.4
				if edge > d / 2 + 6 and h < y + 9 and ctx.free(cf.Position, d / 2) then
					ctx.claim(cf.Position, w / 2 + 3)
					cf = CFrame.new(cf.X, y, cf.Z) * cf.Rotation
					Kit.chalet(ctx.bucket("Village", s), cf, w, d, rng:NextInteger(2, 3), Common.home("Alpine", rng, rng:NextNumber() < 0.62), rng)
					part(ctx.bucket("Village", s), V(w + 6, 18, d + 8), cf * CFrame.new(0, -9.1, 0), look.stone, M.Cobblestone, { shadow = false })
				end
			end
		end
	end
end
