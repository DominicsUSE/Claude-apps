--!strict
-- Spots in the hub that both the world and the menus must agree on.
-- All of them are points on the ground; -Z is the way somebody standing there faces.

local HUB = Vector3.new(0, 1800, 9400)

return {
	Hub = HUB,
	-- Where the menu's rider stands. The camera looks at them from the front (their -Z side)
	-- with the mountains behind, so 40 studs behind and 25 in front are kept low.
	Showroom = CFrame.lookAt(HUB + Vector3.new(-80, 0.35, -38.5), HUB + Vector3.new(0, 0.35, 0)),
}
