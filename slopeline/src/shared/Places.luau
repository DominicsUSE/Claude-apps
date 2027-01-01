--!strict
-- Spots in the hub that both the world and the menus must agree on.
-- All of them are points on the ground; -Z is the way somebody standing there faces.

local HUB = Vector3.new(0, 1800, 9400)

return {
	Hub = HUB,
	-- Where the menu's rider stands. The camera looks at them from the front (their -Z side)
	-- with the mountains behind, so 40 studs behind and 25 in front are kept low.
	Showroom = CFrame.lookAt(HUB + Vector3.new(-80, 0.35, -38.5), HUB + Vector3.new(0, 0.35, 0)),
	-- The summit is a real one in the country of Shared/Realm, high above the pass road. This lays that
	-- country round the hub, turned so that the western range fills the menu's picture, and the gates look
	-- down the valley with the eastern range beside it.
	Land = CFrame.new(HUB) * CFrame.Angles(0, math.rad(20), 0) * CFrame.new(5515, -1662.6, -2530),
}
