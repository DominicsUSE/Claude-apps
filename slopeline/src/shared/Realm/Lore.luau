--!strict
-- What the Alpine country is called, and what is told about it. `at` is x and z in the world.
-- turn: how far the name leans on the map, in degrees. above: written over the drawing. size: 3 for lands, 2 for ranges, 1 for the rest.
export type Name = { name: string, kind: string, at: { number }, turn: number?, size: number, above: boolean?, tale: string }

return {
	{ name = "The Orrin Highlands", kind = "land", at = { -8750, 2900 }, turn = -4, size = 3, tale = "Older than any road. Shepherds still count the peaks aloud before crossing." },
	{ name = "The Saintback", kind = "range", at = { -2950, 2300 }, turn = 5, size = 2, tale = "Seen from the lake it looks like someone asleep under a white blanket." },
	{ name = "The Greycrowns", kind = "range", at = { -9000, -900 }, turn = 3, size = 2, tale = "Nine summits. Nobody has stood on all nine in one summer." },
	{ name = "Hoarfell", kind = "range", at = { -6500, 5250 }, turn = 82, size = 2, tale = "Snow here is said to be a hundred years deep. The road starts at its foot." },
	{ name = "The Merrow Marches", kind = "land", at = { -4150, -3900 }, turn = -6, size = 2, tale = "Good grass, bad fences. Three villages have argued over it since before the walls were built." },
	{ name = "Merrowmere", kind = "water", at = { -6550, -6500 }, turn = 90, size = 3, tale = "The great lake. Fishermen leave the first catch of spring for whatever lives below." },
	{ name = "Hollowmere", kind = "water", at = { -5870, -1330 }, turn = 0, size = 1, tale = "It lies under the big bridge and never freezes." },
	{ name = "Lantern Tarn", kind = "water", at = { -7560, 3260 }, turn = 0, size = 1, tale = "On still nights the stars in it do not match the stars above." },
	{ name = "River Orrin", kind = "river", at = { -7450, 500 }, turn = 4, size = 1, tale = "It comes down from Hoarfell in one long night." },
	{ name = "River Selke", kind = "river", at = { -4620, -1000 }, turn = -8, size = 1, tale = "Named for a girl who followed it to the lake and came back with a boat." },
	{ name = "Merrowgate", kind = "town", at = { -5330, -5200 }, size = 1, tale = "The walled city on the lake. Sixteen towers, one cathedral, and the best bakers in the valley." },
	{ name = "Thornby", kind = "village", at = { -4640, -4420 }, size = 1, tale = "Every house has a rose hedge. It started as a dare." },
	{ name = "Underfell", kind = "village", at = { -6070, -2130 }, size = 1, tale = "Built below the castle, from the castle." },
	{ name = "Kestrel Green", kind = "village", at = { -6900, 1500 }, size = 1, above = true, tale = "The highest village. Its bell is rung when the road is clear of ice." },
	{ name = "Castle Dunmarrow", kind = "castle", at = { -6024, -2712 }, size = 1, above = true, tale = "It stood three sieges and fell to one winter. You ride past it before the seventh gate." },
	{ name = "The Last Gate", kind = "castle", at = { -6632, -1272 }, size = 1, tale = "A fortress nobody has held for two hundred years. The banners were never taken down." },
	{ name = "The Perch", kind = "church", at = { -4440, 888 }, size = 1, tale = "Monks live here with forty goats and no path." },
	{ name = "Temple of the Quiet Sun", kind = "temple", at = { -7010, 2060 }, size = 1, tale = "Half its columns have fallen. On one morning a year the light falls through all that are left." },
	{ name = "Selkie Light", kind = "light", at = { -5560, -5700 }, size = 1, above = true, tale = "The keeper has not missed a night in thirty-one years." },
	{ name = "Hollow Watch", kind = "tower", at = { -5112, 408 }, size = 1, tale = "The first of three beacons. One fire here was seen in Merrowgate in ten breaths." },
	{ name = "Lantern Rock", kind = "tower", at = { -4104, -3096 }, size = 1, tale = "The third beacon, still lit on feast days." },
	{ name = "Old Watch", kind = "tower", at = { -7192, -584 }, size = 1, tale = "The second beacon. Owls keep it now." },
	{ name = "Hammerfall", kind = "falls", at = { -3822, -3752 }, size = 1, tale = "A hundred and seventy studs in one drop. You hear it before you see it." },
} :: { Name }
