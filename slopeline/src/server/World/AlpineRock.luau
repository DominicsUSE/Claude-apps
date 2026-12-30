--!nonstrict
-- Bare rock and what falls off it: cliff faces, crags, boulders, scree.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local V = Vector3.new
local M = Enum.Material
local part = Kit.part

return function(ctx: any)
	local course, look, ground = ctx.course, ctx.look, ctx.ground
	local rng = ctx.random("AlpineRock")
	for s = 30, course.length - 30, 34 do
		if Common.finishing(course, s) then
			continue
		end
		for _, side in { -1, 1 } do
			local at, edge = ctx.beside(s + rng:NextNumber(-12, 12), side, rng:NextNumber(12, 70))
			local size = rng:NextNumber(0.4, 1.8)
			if edge > 10 and rng:NextNumber() < 0.5 and ctx.free(at, 4 * size) then
				ctx.claim(at, 4 * size)
				Kit.rock(ctx.bucket("Rock", s), at, size, rng, look.stone, look.stoneMaterial, ctx.snowAt(at.Y))
			end
		end
	end
end
