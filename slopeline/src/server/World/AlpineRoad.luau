--!nonstrict
-- What a mountain road needs: drains, walls that hold the slope, snowbanks, posts, poles, repairs.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local V = Vector3.new
local M = Enum.Material
local part = Kit.part

return function(ctx: any)
	local course, look, ground = ctx.course, ctx.look, ctx.ground
	local rng = ctx.random("AlpineRoad")

end
