--!strict
-- Everything a player can own or work toward: the rider, what they wear, and the board. All of
-- it changes how you look, never how you ride, so every time on a leaderboard was set on equal
-- terms. Anything that costs nothing belongs to everyone.

local rgb = Color3.fromRGB

local Catalog = {}

export type Item = {
	id: string,
	slot: string,
	name: string,
	blurb: string,
	price: number,
	level: number,
	[string]: any,
}

-- The two screens that change them, as tabs. Each tab lists the slots it covers.
Catalog.RiderTabs = {
	{ id = "Head", slots = { "Skin", "Shape", "Hair" } },
	{ id = "Face", slots = { "Face", "Eyewear" } },
	{ id = "Upper body", slots = { "Top" } },
	{ id = "Lower body", slots = { "Bottom" } },
	{ id = "Footwear", slots = { "Shoes" } },
	{ id = "Accessories", slots = { "Headwear", "Pads", "Back" } },
}
Catalog.BoardTabs = {
	{ id = "Deck", slots = { "Board" } },
	{ id = "Graphic", slots = { "Deck" } },
	{ id = "Stickers", slots = { "Sticker" } },
	{ id = "Trucks", slots = { "Trucks" } },
	{ id = "Wheels", slots = { "Wheels" } },
	{ id = "Trail", slots = { "Trail" } },
}
Catalog.SlotNames = { Skin = "Skin", Shape = "Head shape", Hair = "Hair", Face = "Face", Eyewear = "Eyewear", Top = "Top", Bottom = "Bottoms", Shoes = "Shoes", Headwear = "Headwear", Pads = "Pads and gloves", Back = "Bags", Board = "Deck shape", Deck = "Graphic", Sticker = "Stickers", Trucks = "Trucks", Wheels = "Wheels", Trail = "Trail" } :: { [string]: string }

-- Colours a player can put on what they wear, and the slots that take them.
Catalog.Cloth = {
	rgb(28, 30, 34), rgb(58, 62, 69), rgb(98, 108, 120), rgb(160, 166, 172), rgb(224, 218, 204), rgb(242, 242, 238), rgb(198, 228, 42),
	rgb(88, 106, 64), rgb(34, 78, 62), rgb(30, 122, 128), rgb(150, 204, 224), rgb(40, 88, 186), rgb(32, 46, 84), rgb(86, 50, 106),
	rgb(212, 122, 142), rgb(194, 46, 46), rgb(176, 86, 46), rgb(238, 122, 38), rgb(212, 158, 50), rgb(190, 160, 122), rgb(104, 72, 52),
}
Catalog.HairDye = {
	rgb(26, 23, 24), rgb(54, 38, 30), rgb(88, 58, 38), rgb(126, 78, 44), rgb(122, 46, 28), rgb(190, 92, 38), rgb(214, 170, 98),
	rgb(236, 220, 184), rgb(160, 164, 170), rgb(198, 228, 42), rgb(120, 196, 226), rgb(222, 120, 158), rgb(124, 84, 190), rgb(58, 122, 96),
}
Catalog.Dyes = {
	Hair = { colors = Catalog.HairDye, parts = { "Colour" } },
	Top = { colors = Catalog.Cloth, parts = { "Main", "Second" } },
	Bottom = { colors = Catalog.Cloth, parts = { "Main", "Second" } },
	Shoes = { colors = Catalog.Cloth, parts = { "Main", "Second" } },
	Headwear = { colors = Catalog.Cloth, parts = { "Main", "Second" } },
	Eyewear = { colors = Catalog.Cloth, parts = { "Frame", "Lens" } },
	Pads = { colors = Catalog.Cloth, parts = { "Main", "Second" } },
	Back = { colors = Catalog.Cloth, parts = { "Main", "Second" } },
} :: { [string]: { colors: { Color3 }, parts: { string } } }

local items: { any } = {
	-- Boards: length, width, nose and tail kick in degrees, wheel radius
	{ id = "Starter", slot = "Board", name = "Starter cruiser", blurb = "Round nose, soft wheels, does everything.", price = 0, level = 1, length = 4.3, width = 1.42, nose = 14, tail = 18, wheel = 0.25 },
	{ id = "Longboard", slot = "Board", name = "Alpine longboard", blurb = "Long and flat for big mountain corners.", price = 450, level = 2, length = 5.3, width = 1.46, nose = 4, tail = 5, wheel = 0.28 },
	{ id = "Street", slot = "Board", name = "Street deck", blurb = "Steep kicks at both ends. Built to flip.", price = 600, level = 3, length = 4.05, width = 1.34, nose = 24, tail = 24, wheel = 0.22 },
	{ id = "Pintail", slot = "Board", name = "Coastal pintail", blurb = "Drawn-out tail, straight off a surf rack.", price = 900, level = 5, length = 5.2, width = 1.52, nose = 3, tail = 9, wheel = 0.27, pin = true },
	{ id = "Carbon", slot = "Board", name = "Carbon downhill", blurb = "Low, stiff, wing on the back.", price = 1800, level = 8, length = 5, width = 1.5, nose = 6, tail = 10, wheel = 0.29, wing = true },

	-- Decks: base, ink and pattern
	{ id = "Maple", slot = "Deck", name = "Raw maple", blurb = "Clear coat, no paint.", price = 0, level = 1, base = rgb(203, 152, 96), ink = rgb(120, 78, 42), pattern = "stripe" },
	{ id = "HiVis", slot = "Deck", name = "Hi-vis", blurb = "Roadworks yellow. Nobody misses you.", price = 150, level = 1, base = rgb(214, 242, 30), ink = rgb(23, 25, 28), pattern = "chevron" },
	{ id = "Glacier", slot = "Deck", name = "Glacier", blurb = "Cold blue over white.", price = 200, level = 2, base = rgb(236, 243, 247), ink = rgb(64, 168, 222), pattern = "split" },
	{ id = "Coral", slot = "Deck", name = "Coral", blurb = "Beach paint that never quite dried.", price = 200, level = 2, base = rgb(255, 110, 82), ink = rgb(255, 233, 204), pattern = "dots" },
	{ id = "Checker", slot = "Deck", name = "Finish flag", blurb = "For people who like the end of races.", price = 350, level = 4, base = rgb(240, 240, 236), ink = rgb(24, 25, 28), pattern = "checker" },
	{ id = "Pine", slot = "Deck", name = "Pine", blurb = "Forest green with a cream stripe.", price = 250, level = 3, base = rgb(33, 84, 62), ink = rgb(240, 228, 196), pattern = "stripe" },
	{ id = "Violet", slot = "Deck", name = "Night bus", blurb = "Downtown purple, sodium orange.", price = 400, level = 6, base = rgb(74, 48, 140), ink = rgb(255, 158, 61), pattern = "chevron" },
	{ id = "Blackout", slot = "Deck", name = "Blackout", blurb = "Matte black. The grip tape is the graphic.", price = 700, level = 7, base = rgb(28, 29, 33), ink = rgb(60, 62, 70), pattern = "split" },

	{ id = "Skyline", slot = "Deck", name = "Skyline", blurb = "The ridge you came down, cut in two colours.", price = 450, level = 4, base = rgb(38, 50, 78), ink = rgb(238, 240, 240), pattern = "skyline" },
	{ id = "Contour", slot = "Deck", name = "Contour", blurb = "Map lines. Somewhere on it is a shortcut.", price = 550, level = 5, base = rgb(226, 220, 204), ink = rgb(176, 86, 46), pattern = "contour" },
	{ id = "Bolt", slot = "Deck", name = "High voltage", blurb = "One bolt, nose to tail.", price = 500, level = 6, base = rgb(24, 26, 30), ink = rgb(214, 242, 30), pattern = "bolt" },
	{ id = "Rays", slot = "Deck", name = "First light", blurb = "Sun coming up over the back trucks.", price = 650, level = 7, base = rgb(196, 58, 44), ink = rgb(246, 196, 92), pattern = "rays" },

	{ id = "Cream", slot = "Wheels", name = "Cream", blurb = "Standard issue.", price = 0, level = 1, color = rgb(238, 226, 200) },
	{ id = "Lime", slot = "Wheels", name = "Lime", blurb = "Sour green urethane.", price = 100, level = 1, color = rgb(178, 226, 40) },
	{ id = "Cherry", slot = "Wheels", name = "Cherry", blurb = "Red and fast-looking.", price = 100, level = 2, color = rgb(222, 48, 58) },
	{ id = "Aqua", slot = "Wheels", name = "Aqua", blurb = "Pool-tile blue.", price = 140, level = 3, color = rgb(52, 190, 214) },
	{ id = "Smoke", slot = "Wheels", name = "Smoke", blurb = "Dark grey with bright hubs.", price = 180, level = 4, color = rgb(62, 65, 72) },
	{ id = "Ember", slot = "Wheels", name = "Ember", blurb = "They glow. That is the feature.", price = 600, level = 7, color = rgb(255, 128, 44), glow = true },

	{ id = "Steel", slot = "Trucks", name = "Raw steel", blurb = "Cast, brushed, left alone.", price = 0, level = 1, color = rgb(182, 188, 196) },
	{ id = "BlackTruck", slot = "Trucks", name = "Black", blurb = "Powder coat over steel.", price = 0, level = 1, color = rgb(40, 42, 47) },
	{ id = "Gold", slot = "Trucks", name = "Brass", blurb = "Looks heavy. Is not.", price = 220, level = 3, color = rgb(214, 170, 76) },
	{ id = "RedTruck", slot = "Trucks", name = "Signal red", blurb = "Easy to spot upside down.", price = 180, level = 2, color = rgb(200, 48, 44) },
	{ id = "BlueTruck", slot = "Trucks", name = "Anodised blue", blurb = "Bike-shop blue.", price = 180, level = 3, color = rgb(52, 110, 210) },
	{ id = "LimeTruck", slot = "Trucks", name = "Lime", blurb = "Matches almost nothing.", price = 260, level = 5, color = rgb(198, 228, 42) },

	{ id = "NoSticker", slot = "Sticker", name = "Clean", blurb = "Nothing stuck on.", price = 0, level = 1 },
	{ id = "RaceNumber", slot = "Sticker", name = "Race number", blurb = "A plate on the nose. You are number 7.", price = 0, level = 1, stick = "number" },
	{ id = "Peaks", slot = "Sticker", name = "Peak club", blurb = "Three summits on a round badge.", price = 120, level = 2, stick = "peaks" },
	{ id = "Hazard", slot = "Sticker", name = "Hazard tape", blurb = "Stripes round the tail.", price = 140, level = 2, stick = "hazard" },
	{ id = "Nut", slot = "Sticker", name = "Loose bolts", blurb = "Three hex nuts. Check yours.", price = 160, level = 3, stick = "nuts" },
	{ id = "Collage", slot = "Sticker", name = "Whole sheet", blurb = "Used every sticker at once.", price = 380, level = 5, stick = "collage" },

	{ id = "None", slot = "Trail", name = "No trail", blurb = "Clean.", price = 0, level = 1 },
	{ id = "Chalk", slot = "Trail", name = "Chalk line", blurb = "A thin white line behind you.", price = 120, level = 1, from = rgb(255, 255, 255), to = rgb(210, 218, 226) },
	{ id = "Powder", slot = "Trail", name = "Powder", blurb = "Blue-white, like fresh snow.", price = 260, level = 3, from = rgb(190, 230, 255), to = rgb(120, 180, 240) },
	{ id = "Sunset", slot = "Trail", name = "Sunset", blurb = "Orange into pink.", price = 380, level = 4, from = rgb(255, 176, 66), to = rgb(240, 72, 130) },
	{ id = "HiVisTrail", slot = "Trail", name = "Road paint", blurb = "Matches the hi-vis deck.", price = 380, level = 5, from = rgb(214, 242, 30), to = rgb(120, 200, 40) },
	{ id = "Neon", slot = "Trail", name = "City light", blurb = "Cyan into violet.", price = 700, level = 8, from = rgb(70, 230, 255), to = rgb(150, 70, 255) },

	---- the rider. `dye` is what a piece comes in: two places in the colour list.
	{ id = "Skin1", slot = "Skin", name = "Porcelain", blurb = "", price = 0, level = 1, color = rgb(244, 212, 190) },
	{ id = "Skin2", slot = "Skin", name = "Fair", blurb = "", price = 0, level = 1, color = rgb(232, 190, 160) },
	{ id = "Skin3", slot = "Skin", name = "Honey", blurb = "", price = 0, level = 1, color = rgb(214, 164, 124) },
	{ id = "Skin4", slot = "Skin", name = "Olive", blurb = "", price = 0, level = 1, color = rgb(188, 140, 100) },
	{ id = "Skin5", slot = "Skin", name = "Tan", blurb = "", price = 0, level = 1, color = rgb(164, 112, 76) },
	{ id = "Skin6", slot = "Skin", name = "Umber", blurb = "", price = 0, level = 1, color = rgb(132, 86, 58) },
	{ id = "Skin7", slot = "Skin", name = "Deep", blurb = "", price = 0, level = 1, color = rgb(100, 64, 46) },
	{ id = "Skin8", slot = "Skin", name = "Ebony", blurb = "", price = 0, level = 1, color = rgb(70, 46, 36) },

	{ id = "Oval", slot = "Shape", name = "Oval", blurb = "Even all round.", price = 0, level = 1, wide = 1, tall = 1, jaw = 1 },
	{ id = "Square", slot = "Shape", name = "Square", blurb = "Strong jaw.", price = 0, level = 1, wide = 1.02, tall = 1, jaw = 1.2 },
	{ id = "Round", slot = "Shape", name = "Round", blurb = "Full cheeks.", price = 0, level = 1, wide = 1.05, tall = 0.96, jaw = 1.1 },
	{ id = "Long", slot = "Shape", name = "Long", blurb = "Narrow, with a long chin.", price = 0, level = 1, wide = 0.95, tall = 1.05, jaw = 0.92 },

	{ id = "Calm", slot = "Face", name = "Calm", blurb = "Brown eyes, level brow.", price = 0, level = 1, eye = rgb(92, 60, 38), brow = 0, mouth = 0 },
	{ id = "Grin", slot = "Face", name = "Grin", blurb = "Green eyes. Always about to laugh.", price = 0, level = 1, eye = rgb(74, 122, 74), brow = 0.35, mouth = 1 },
	{ id = "Sharp", slot = "Face", name = "Sharp", blurb = "Grey eyes, heavy brow.", price = 0, level = 1, eye = rgb(112, 128, 144), brow = -0.5, mouth = -0.4, heavy = true },
	{ id = "Freckles", slot = "Face", name = "Freckles", blurb = "Blue eyes and a summer outdoors.", price = 0, level = 1, eye = rgb(66, 124, 180), brow = 0.2, mouth = 0.5, freckles = true },
	{ id = "Stubble", slot = "Face", name = "Beard", blurb = "Trimmed close, matches your hair.", price = 0, level = 1, eye = rgb(84, 62, 44), brow = 0.1, mouth = 0.5, beard = true, heavy = true },
	{ id = "Plaster", slot = "Face", name = "Plaster", blurb = "Hazel eyes and a strip across the nose.", price = 80, level = 1, eye = rgb(140, 104, 50), brow = -0.2, mouth = 0.6, plaster = true },

	{ id = "Crop", slot = "Hair", name = "Textured crop", blurb = "Short sides, rough on top.", price = 0, level = 1, dye = { 2 } },
	{ id = "Buzz", slot = "Hair", name = "Buzz cut", blurb = "Nothing to get in your eyes.", price = 0, level = 1, dye = { 1 } },
	{ id = "Messy", slot = "Hair", name = "Windswept", blurb = "Looks like you already finished.", price = 0, level = 1, dye = { 4 } },
	{ id = "Bob", slot = "Hair", name = "Bob", blurb = "Jaw length with a fringe.", price = 0, level = 1, dye = { 1 } },
	{ id = "Ponytail", slot = "Hair", name = "Ponytail", blurb = "Tied high. Shows how fast you are going.", price = 0, level = 1, dye = { 7 } },
	{ id = "Curls", slot = "Hair", name = "Curls", blurb = "Big, round and entirely itself.", price = 0, level = 1, dye = { 1 } },
	{ id = "Flow", slot = "Hair", name = "Long and loose", blurb = "Past the shoulders.", price = 150, level = 2, dye = { 3 } },
	{ id = "Braids", slot = "Hair", name = "Twin braids", blurb = "Two, tight, down the front.", price = 180, level = 3, dye = { 5 } },
	{ id = "Mohawk", slot = "Hair", name = "Fin", blurb = "For stability at speed.", price = 260, level = 4, dye = { 10 } },
	{ id = "Bald", slot = "Hair", name = "Shaved", blurb = "Aerodynamic.", price = 0, level = 1, dye = { 1 } },

	{ id = "Hoodie", slot = "Top", name = "Oversized hoodie", blurb = "Heavy cotton, front pocket, hood down.", price = 0, level = 1, dye = { 2, 7 } },
	{ id = "Tee", slot = "Top", name = "Graphic tee", blurb = "Boxy cut with a printed chest.", price = 0, level = 1, dye = { 6, 1 } },
	{ id = "Sweat", slot = "Top", name = "Crew sweatshirt", blurb = "Ribbed cuffs, raglan sleeves.", price = 0, level = 1, dye = { 9, 5 } },
	{ id = "SkateJacket", slot = "Top", name = "Skate jacket", blurb = "Snap front, contrast sleeves.", price = 280, level = 2, dye = { 13, 5 } },
	{ id = "Wind", slot = "Top", name = "Windproof", blurb = "Light shell in two colours, collar up.", price = 320, level = 3, dye = { 10, 6 } },
	{ id = "Shell", slot = "Top", name = "Downhill jacket", blurb = "Taped seams, storm collar, reflective chest.", price = 620, level = 5, dye = { 7, 1 } },
	{ id = "Armour", slot = "Top", name = "Protective jacket", blurb = "Hard shoulders, chest and spine.", price = 900, level = 7, dye = { 1, 18 } },

	{ id = "Loose", slot = "Bottom", name = "Loose trousers", blurb = "Wide leg, stacked over the shoe.", price = 0, level = 1, dye = { 20, 1 } },
	{ id = "Jeans", slot = "Bottom", name = "Jeans", blurb = "Dark denim, turned-up hems.", price = 0, level = 1, dye = { 13, 20 } },
	{ id = "Shorts", slot = "Bottom", name = "Shorts", blurb = "To the knee, with long socks.", price = 0, level = 1, dye = { 2, 6 } },
	{ id = "Track", slot = "Bottom", name = "Track trousers", blurb = "Tapered, striped down the side.", price = 160, level = 2, dye = { 1, 7 } },
	{ id = "Cargo", slot = "Bottom", name = "Cargo trousers", blurb = "Four pockets. All of them bolts.", price = 260, level = 3, dye = { 8, 2 } },
	{ id = "Guard", slot = "Bottom", name = "Race trousers", blurb = "Hard knees, stretch panels, zipped ankles.", price = 640, level = 6, dye = { 1, 7 } },

	{ id = "Canvas", slot = "Shoes", name = "Canvas lows", blurb = "Flat sole, white foxing.", price = 0, level = 1, dye = { 1, 6 } },
	{ id = "Puffy", slot = "Shoes", name = "Skate shoes", blurb = "Padded tongue, thick laces, gum sole.", price = 0, level = 1, dye = { 5, 1 } },
	{ id = "High", slot = "Shoes", name = "High tops", blurb = "Laced over the ankle.", price = 220, level = 2, dye = { 16, 6 } },
	{ id = "TrailShoe", slot = "Shoes", name = "Trail runners", blurb = "Lugged sole, heel pull, wave midsole.", price = 340, level = 4, dye = { 3, 7 } },

	{ id = "BareHead", slot = "Headwear", name = "Nothing", blurb = "Let them see the hair.", price = 0, level = 1 },
	{ id = "Beanie", slot = "Headwear", name = "Beanie", blurb = "Ribbed wool, cuff turned up.", price = 0, level = 1, dye = { 17, 5 } },
	{ id = "Cap", slot = "Headwear", name = "Cap", blurb = "Curved peak, worn forward.", price = 0, level = 1, dye = { 2, 7 } },
	{ id = "Bucket", slot = "Headwear", name = "Skate helmet", blurb = "Round shell, eleven vents, chin strap.", price = 0, level = 1, dye = { 1, 6 } },
	{ id = "Cans", slot = "Headwear", name = "Headphones", blurb = "Over the ear. Nothing is playing.", price = 200, level = 2, dye = { 1, 7 } },
	{ id = "Full", slot = "Headwear", name = "Full-face helmet", blurb = "Chin bar, peak and a tinted visor.", price = 700, level = 5, dye = { 6, 1 } },
	{ id = "Aero", slot = "Headwear", name = "Aero helmet", blurb = "The long tail of somebody serious.", price = 1200, level = 8, dye = { 7, 1 } },

	{ id = "BareEyes", slot = "Eyewear", name = "Nothing", blurb = "Clear view.", price = 0, level = 1 },
	{ id = "Shades", slot = "Eyewear", name = "Sunglasses", blurb = "Square frames.", price = 0, level = 1, dye = { 1, 2 } },
	{ id = "Wrap", slot = "Eyewear", name = "Sports wrap", blurb = "One lens, ear to ear.", price = 180, level = 2, dye = { 6, 18 } },
	{ id = "Goggles", slot = "Eyewear", name = "Goggles", blurb = "Foam, wide strap, mirrored.", price = 320, level = 4, dye = { 1, 11 } },

	{ id = "NoPads", slot = "Pads", name = "Nothing", blurb = "Confident.", price = 0, level = 1 },
	{ id = "Gloves", slot = "Pads", name = "Slide gloves", blurb = "Palm pucks for getting low.", price = 0, level = 1, dye = { 1, 7 } },
	{ id = "Knees", slot = "Pads", name = "Knee and elbow pads", blurb = "Hard caps on thick straps.", price = 140, level = 1, dye = { 1, 5 } },
	{ id = "FullSet", slot = "Pads", name = "Full set", blurb = "Knees, elbows, wrist guards and gloves.", price = 420, level = 4, dye = { 1, 18 } },

	{ id = "NoBag", slot = "Back", name = "Nothing", blurb = "Travelling light.", price = 0, level = 1 },
	{ id = "HipBag", slot = "Back", name = "Hip bag", blurb = "Worn across the back.", price = 120, level = 2, dye = { 1, 7 } },
	{ id = "Pack", slot = "Back", name = "Day pack", blurb = "Roll top, two straps, one bottle.", price = 300, level = 3, dye = { 9, 20 } },
	{ id = "Bib", slot = "Back", name = "Race bib", blurb = "Number seven, pinned front and back.", price = 240, level = 4, dye = { 6, 16 } },
}

Catalog.Items = {} :: { [string]: Item }
Catalog.BySlot = {} :: { [string]: { Item } }
for _, item in items do
	assert(not Catalog.Items[item.id], item.id)
	Catalog.Items[item.id] = item
	Catalog.BySlot[item.slot] = Catalog.BySlot[item.slot] or {}
	table.insert(Catalog.BySlot[item.slot], item)
end

Catalog.Default = {
	Board = "Starter", Deck = "Maple", Sticker = "NoSticker", Trucks = "Steel", Wheels = "Cream", Trail = "None",
	Skin = "Skin3", Shape = "Oval", Face = "Calm", Hair = "Crop", Top = "Hoodie", Bottom = "Loose", Shoes = "Canvas", Headwear = "BareHead", Eyewear = "BareEyes", Pads = "NoPads", Back = "NoBag",
} :: { [string]: string }

-- A first look for a new player, so a full grid of newcomers is not a row of twins.
function Catalog.starter(seed: number): { [string]: string }
	local rng = Random.new(seed)
	local wear = table.clone(Catalog.Default)
	for _, slot in { "Skin", "Shape", "Face", "Hair", "Top", "Bottom", "Shoes" } do
		local free = {}
		for _, item in Catalog.BySlot[slot] do
			if item.price == 0 and item.id ~= "Bald" then
				table.insert(free, item.id)
			end
		end
		wear[slot] = free[rng:NextInteger(1, #free)]
	end
	return wear
end

-- What is worn, falling back to the default for a slot that is empty or wrong.
function Catalog.worn(equipped: { [string]: any }, slot: string): Item
	local item = Catalog.Items[equipped[slot] or ""]
	return if item and item.slot == slot then item else Catalog.Items[Catalog.Default[slot]]
end

-- The two colours of a worn piece. `dyes` holds { main, second } for each item somebody has dyed.
function Catalog.colors(item: any, dyes: { [string]: { number } }?): (Color3, Color3)
	local spec = Catalog.Dyes[item.slot]
	if not spec then
		return item.color or Color3.new(1, 1, 1), Color3.new(0, 0, 0)
	end
	local pick = dyes and dyes[item.id] or nil
	local own = item.dye or { 1, 1 }
	local a, b = (pick and pick[1]) or own[1], (pick and pick[2]) or own[2] or own[1]
	return spec.colors[a] or spec.colors[1], spec.colors[b] or spec.colors[1]
end

-- One look as one string, to hang on a character where every client can read it.
function Catalog.pack(equipped: { [string]: string }, dyes: { [string]: { number } }): string
	local out = {}
	for slot in Catalog.Default do
		local item = Catalog.worn(equipped, slot)
		local dye = Catalog.Dyes[slot] and dyes[item.id]
		table.insert(out, if dye then `{item.id}.{dye[1]}.{dye[2] or dye[1]}` else item.id)
	end
	table.sort(out)
	return table.concat(out, " ")
end

function Catalog.unpack(text: string): ({ [string]: string }, { [string]: { number } })
	local equipped, dyes = {}, {}
	for word in text:gmatch("%S+") do
		local id, a, b = word:match("^(%w+)%.?(%d*)%.?(%d*)$")
		local item = Catalog.Items[id or ""]
		if item then
			equipped[item.slot] = item.id
			if a ~= "" then
				dyes[item.id] = { tonumber(a) or 1, tonumber(b) or 1 }
			end
		end
	end
	return equipped, dyes
end

-- Daily goals. `stat` names a number the server counts by itself.
Catalog.Goals = {
	{ id = "Finish2", text = "Finish 2 runs", stat = "finishes", target = 2, reward = 60 },
	{ id = "Clean1", text = "Finish a run without falling", stat = "cleanRuns", target = 1, reward = 80 },
	{ id = "Bolts40", text = "Collect 40 bolts on the road", stat = "pickups", target = 40, reward = 70 },
	{ id = "Tricks8", text = "Land 8 tricks", stat = "tricks", target = 8, reward = 70 },
	{ id = "Style1500", text = "Score 1,500 trick points", stat = "trickScore", target = 1500, reward = 80 },
	{ id = "Cut2", text = "Take 2 shortcuts", stat = "shortcuts", target = 2, reward = 70 },
	{ id = "Courses2", text = "Finish on 2 different courses", stat = "coursesToday", target = 2, reward = 90 },
	{ id = "Pb1", text = "Beat one of your best times", stat = "bests", target = 1, reward = 90 },
} :: { { id: string, text: string, stat: string, target: number, reward: number } }

-- The same three goals for everyone on a given UTC day.
function Catalog.goalsForDay(day: number): { { id: string, text: string, stat: string, target: number, reward: number } }
	local rng = Random.new(day * 7919)
	local pool = table.clone(Catalog.Goals)
	local out = {}
	for _ = 1, 3 do
		table.insert(out, table.remove(pool, rng:NextInteger(1, #pool)) :: any)
	end
	return out
end

return Catalog
