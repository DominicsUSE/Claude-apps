--!nonstrict
-- The forest: where trees stand, and what lies under them.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local V = Vector3.new
local M = Enum.Material
local part = Kit.part

return function(ctx: any)
	local course, look, ground = ctx.course, ctx.look, ctx.ground
	local rng = ctx.random("AlpineWoods")
	for s = 30, course.length - 30, 34 do
		if Common.finishing(course, s) then
			continue
		end
		for _, side in { -1, 1 } do
			local forest, town, vista = ctx.inside(s, "forest"), ctx.inside(s, "town", 10), ctx.inside(s, "vista")
			for _ = 1, if town or vista then 1 elseif forest then 5 else 2 do
				local at, edge = ctx.beside(s + rng:NextNumber(-20, 20), side, (if forest then 9 else 40) + rng:NextNumber() ^ 1.6 * (if forest then 95 else 140))
				local size = rng:NextNumber(0.6, 2)
				if edge > 9 and ctx.normal(at).Y > 0.75 and ctx.free(at, 3 * size) then
					ctx.claim(at, 3 * size)
					Kit.pine(ctx.bucket("Woods", s), at, size, rng, ctx.snowAt(at.Y))
				end
			end
		end
	end
end
