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
	{ id = "Body", slots = { "Build", "Skin", "Stance" } },
	{ id = "Head", slots = { "Hair", "Headwear" } },
	{ id = "Face", slots = { "Face", "Beard", "Eyewear" } },
	{ id = "Upper body", slots = { "Top" } },
	{ id = "Lower body", slots = { "Bottom" } },
	{ id = "Footwear", slots = { "Shoes" } },
	{ id = "Accessories", slots = { "Hands", "Pads", "Back" } },
}
Catalog.BoardTabs = {
	{ id = "Deck", slots = { "Board" } },
	{ id = "Graphic", slots = { "Deck" } },
	{ id = "Stickers", slots = { "Sticker" } },
	{ id = "Trucks", slots = { "Trucks" } },
	{ id = "Wheels", slots = { "Wheels" } },
	{ id = "Trail", slots = { "Trail" } },
}
Catalog.SlotNames = {
	Skin = "Skin", Build = "Build", Stance = "Riding style", Hair = "Hair", Face = "Face", Beard = "Facial hair", Eyewear = "Eyewear", Top = "Top", Bottom = "Bottoms", Shoes = "Shoes",
	Headwear = "Headwear", Hands = "Gloves", Pads = "Pads", Back = "Bag", Board = "Shape", Deck = "Graphic", Sticker = "Stickers", Trucks = "Trucks", Wheels = "Wheels", Trail = "Trail",
} :: { [string]: string }

-- Colours a player can put on what they wear, and the slots that take them.
Catalog.Cloth = {
	rgb(34, 35, 38), rgb(66, 69, 74), rgb(112, 117, 122), rgb(168, 170, 168), rgb(222, 213, 194), rgb(240, 238, 230), rgb(206, 214, 88),
	rgb(98, 106, 76), rgb(52, 80, 66), rgb(44, 112, 118), rgb(150, 188, 204), rgb(78, 94, 120), rgb(44, 52, 72), rgb(92, 64, 104),
	rgb(206, 138, 146), rgb(168, 52, 48), rgb(164, 88, 56), rgb(224, 120, 58), rgb(206, 156, 66), rgb(188, 162, 126), rgb(104, 78, 60),
}
Catalog.HairDye = {
	rgb(30, 26, 26), rgb(56, 41, 34), rgb(86, 60, 43), rgb(122, 82, 54), rgb(116, 54, 38), rgb(176, 96, 54), rgb(198, 158, 100),
	rgb(226, 208, 170), rgb(158, 158, 156), rgb(188, 206, 92), rgb(120, 178, 200), rgb(208, 128, 154), rgb(120, 92, 168), rgb(66, 116, 96),
}
Catalog.EyeDye = { rgb(70, 46, 32), rgb(110, 74, 44), rgb(134, 108, 58), rgb(92, 116, 78), rgb(92, 132, 158), rgb(122, 134, 144) }
Catalog.Dyes = {
	Hair = { colors = Catalog.HairDye, parts = { "Colour" } },
	Face = { colors = Catalog.EyeDye, parts = { "Eyes" } },
	Hands = { colors = Catalog.Cloth, parts = { "Main", "Second" } },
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

	---- the rider. `dye` is what a piece comes in: two places in the colour list. `stock` is the
	---- sculpted item behind it, when that is not called the same.
	{ id = "Skin1", slot = "Skin", name = "Porcelain", blurb = "", price = 0, level = 1, color = rgb(240, 206, 184) },
	{ id = "Skin2", slot = "Skin", name = "Fair", blurb = "", price = 0, level = 1, color = rgb(230, 186, 158) },
	{ id = "Skin3", slot = "Skin", name = "Honey", blurb = "", price = 0, level = 1, color = rgb(212, 162, 126) },
	{ id = "Skin4", slot = "Skin", name = "Olive", blurb = "", price = 0, level = 1, color = rgb(190, 142, 104) },
	{ id = "Skin5", slot = "Skin", name = "Tan", blurb = "", price = 0, level = 1, color = rgb(166, 114, 80) },
	{ id = "Skin6", slot = "Skin", name = "Umber", blurb = "", price = 0, level = 1, color = rgb(136, 90, 63) },
	{ id = "Skin7", slot = "Skin", name = "Deep", blurb = "", price = 0, level = 1, color = rgb(106, 69, 51) },
	{ id = "Skin8", slot = "Skin", name = "Ebony", blurb = "", price = 0, level = 1, color = rgb(78, 52, 41) },

	{ id = "Average", slot = "Build", name = "Average", blurb = "Even shoulders and hips.", price = 0, level = 1 },
	{ id = "Lean", slot = "Build", name = "Lean", blurb = "Narrow all the way down.", price = 0, level = 1, shape = "Lean" },
	{ id = "Strong", slot = "Build", name = "Strong", blurb = "Broad across the shoulders.", price = 0, level = 1, shape = "Strong" },
	{ id = "Solid", slot = "Build", name = "Solid", blurb = "Heavy, low and hard to knock over.", price = 0, level = 1, shape = "Solid" },
	{ id = "Slight", slot = "Build", name = "Slight", blurb = "Light on the board.", price = 0, level = 1, shape = "Slight" },
	{ id = "Curvy", slot = "Build", name = "Curvy", blurb = "Narrow waist, strong hips.", price = 0, level = 1, shape = "Curvy" },

	{ id = "Easy", slot = "Stance", name = "Easy", blurb = "Tall, arms low, knees doing the work.", price = 0, level = 1, style = "Easy" },
	{ id = "Low", slot = "Stance", name = "Low", blurb = "Crouched, hands in, eyes on the exit.", price = 0, level = 1, style = "Low" },
	{ id = "Surf", slot = "Stance", name = "Surf", blurb = "Wide open arms, all of it in the hips.", price = 0, level = 1, style = "Surf" },
	{ id = "Square", slot = "Stance", name = "Square", blurb = "Chest to the road, weight in the middle.", price = 0, level = 1, style = "Square" },

	{ id = "Face1", slot = "Face", name = "One", blurb = "", price = 0, level = 1, dye = { 1 } },
	{ id = "Face2", slot = "Face", name = "Two", blurb = "", price = 0, level = 1, dye = { 1 } },
	{ id = "Face3", slot = "Face", name = "Three", blurb = "", price = 0, level = 1, dye = { 1 } },
	{ id = "Face4", slot = "Face", name = "Four", blurb = "", price = 0, level = 1, dye = { 1 } },
	{ id = "Face5", slot = "Face", name = "Five", blurb = "", price = 0, level = 1, dye = { 1 } },
	{ id = "Face6", slot = "Face", name = "Six", blurb = "", price = 0, level = 1, dye = { 1 } },
	{ id = "Face7", slot = "Face", name = "Seven", blurb = "", price = 0, level = 1, dye = { 1 } },
	{ id = "Face8", slot = "Face", name = "Eight", blurb = "", price = 0, level = 1, dye = { 1 } },

	{ id = "NoBeard", slot = "Beard", name = "Clean shaven", blurb = "", price = 0, level = 1 },
	{ id = "Moustache", slot = "Beard", name = "Moustache", blurb = "Committed.", price = 0, level = 1 },
	{ id = "Beard", slot = "Beard", name = "Full beard", blurb = "Short, kept in shape.", price = 0, level = 1 },

	{ id = "Crop", slot = "Hair", name = "Textured crop", blurb = "Short sides, rough on top.", price = 0, level = 1, dye = { 2 } },
	{ id = "SidePart", slot = "Hair", name = "Side part", blurb = "Combed once, this morning.", price = 0, level = 1, dye = { 3 } },
	{ id = "Messy", slot = "Hair", name = "Grown out", blurb = "Over the brow and behind the ears.", price = 0, level = 1, dye = { 4 } },
	{ id = "Curls", slot = "Hair", name = "Curls", blurb = "Loose rings that bounce on landings.", price = 0, level = 1, dye = { 1 } },
	{ id = "Afro", slot = "Hair", name = "Afro", blurb = "Full, round, picked out.", price = 0, level = 1, dye = { 1 } },
	{ id = "Buzz", slot = "Hair", name = "Buzz cut", blurb = "Nothing to get in your eyes.", price = 0, level = 1, dye = { 1 } },
	{ id = "Undercut", slot = "Hair", name = "Undercut", blurb = "Shaved sides, long on top, swept over.", price = 0, level = 1, dye = { 7 } },
	{ id = "Ponytail", slot = "Hair", name = "Ponytail", blurb = "Tied loose. Shows how fast you are going.", price = 0, level = 1, dye = { 6 } },
	{ id = "Bun", slot = "Hair", name = "Top knot", blurb = "Up and out of the way, mostly.", price = 0, level = 1, dye = { 2 } },
	{ id = "Waves", slot = "Hair", name = "Long waves", blurb = "Past the shoulders.", price = 150, level = 2, dye = { 3 } },
	{ id = "BoxBraids", slot = "Hair", name = "Box braids", blurb = "To the shoulder, half tied back.", price = 180, level = 2, dye = { 1 } },
	{ id = "TwinBraids", slot = "Hair", name = "Two plaits", blurb = "Three strands each, tight.", price = 180, level = 3, dye = { 5 } },
	{ id = "Shaved", slot = "Hair", name = "Shaved", blurb = "Aerodynamic.", price = 0, level = 1, dye = { 1 } },

	{ id = "Hoodie", slot = "Top", name = "Heavy hoodie", blurb = "Dropped shoulders, sleeves that stack, hood down.", price = 0, level = 1, dye = { 9, 9 }, third = rgb(226, 218, 200) },
	{ id = "Tee", slot = "Top", name = "Printed tee", blurb = "Two sizes up. Screen print front and back.", price = 0, level = 1, dye = { 6, 17 }, short = true },
	{ id = "Sweat", slot = "Top", name = "Raglan crew", blurb = "Loopback cotton with contrast sleeves.", price = 0, level = 1, dye = { 5, 13 } },
	{ id = "Flannel", slot = "Top", name = "Checked overshirt", blurb = "Brushed cotton, worn open over a tee.", price = 0, level = 1, dye = { 16, 1 }, third = rgb(232, 228, 218) },
	{ id = "Coach", slot = "Top", name = "Coach jacket", blurb = "Nylon, press studs, collar, print on the back.", price = 280, level = 2, dye = { 13, 19 } },
	{ id = "Denim", slot = "Top", name = "Denim jacket", blurb = "Pointed yoke, two chest pockets, worn in.", price = 300, level = 2, dye = { 12, 19 } },
	{ id = "Wind", slot = "Top", name = "Half-zip windbreaker", blurb = "Light shell with a front pouch and elastic cuffs.", price = 320, level = 3, dye = { 10, 5 }, third = rgb(224, 120, 58) },
	{ id = "Fleece", slot = "Top", name = "Pile fleece", blurb = "Warm, with a nylon chest pocket.", price = 360, level = 3, dye = { 20, 9 } },
	{ id = "Gilet", slot = "Top", name = "Padded vest", blurb = "Down baffles over a heavy sweatshirt.", price = 480, level = 4, dye = { 17, 2 } },
	{ id = "Shell", slot = "Top", name = "Downhill jacket", blurb = "Cut close, stretch side panels, storm collar.", price = 620, level = 5, dye = { 2, 18 } },
	{ id = "Leathers", slot = "Top", name = "Race leathers", blurb = "Hide, padded at the shoulder, elbow and spine.", price = 900, level = 7, dye = { 1, 6 } },

	{ id = "Jeans", slot = "Bottom", name = "Baggy jeans", blurb = "Wide leg, worn pale at the knee, stacked on the shoe.", price = 0, level = 1, dye = { 12, 19 } },
	{ id = "Chinos", slot = "Bottom", name = "Loose chinos", blurb = "Heavy twill with a crease that gave up.", price = 0, level = 1, dye = { 20, 21 } },
	{ id = "Shorts", slot = "Bottom", name = "Wide shorts", blurb = "To the knee, with proper socks.", price = 0, level = 1, dye = { 2, 1 }, short = true },
	{ id = "Track", slot = "Bottom", name = "Track trousers", blurb = "Piped down the side, gathered at the ankle.", price = 160, level = 2, dye = { 1, 6 } },
	{ id = "Cargos", slot = "Bottom", name = "Cargo trousers", blurb = "Ripstop, two bellows pockets, a double knee.", price = 260, level = 3, dye = { 8, 8 } },
	{ id = "Race", slot = "Bottom", name = "Race trousers", blurb = "Tapered, ribbed knee panels, zips at the ankle.", price = 640, level = 6, dye = { 1, 18 }, stock = "RaceLegs" },

	{ id = "Vulc", slot = "Shoes", name = "Suede lows", blurb = "Vulcanised sole, stitched toe cap.", price = 0, level = 1, dye = { 1, 6 } },
	{ id = "Cup", slot = "Shoes", name = "Cupsoles", blurb = "Nineties bulk. Fat tongue, thick laces.", price = 0, level = 1, dye = { 5, 17 } },
	{ id = "Slip", slot = "Shoes", name = "Slip-ons", blurb = "No laces, no problem.", price = 0, level = 1, dye = { 13, 6 } },
	{ id = "Mid", slot = "Shoes", name = "Trail mids", blurb = "Padded ankle and a lugged sole.", price = 220, level = 2, dye = { 21, 19 } },
	{ id = "RaceShoe", slot = "Shoes", name = "Race shoes", blurb = "Stiff upper and a brake sole that wears out first.", price = 340, level = 4, dye = { 2, 18 }, stock = "Race" },

	{ id = "BareHead", slot = "Headwear", name = "Nothing", blurb = "Let them see the hair.", price = 0, level = 1 },
	{ id = "Beanie", slot = "Headwear", name = "Beanie", blurb = "Chunky rib, cuff turned up.", price = 0, level = 1, dye = { 17, 5 } },
	{ id = "Cap", slot = "Headwear", name = "Cap", blurb = "Six panels, curved peak.", price = 0, level = 1, dye = { 13, 5 } },
	{ id = "CapBack", slot = "Headwear", name = "Cap, backwards", blurb = "The same cap, the other way.", price = 0, level = 1, dye = { 9, 5 } },
	{ id = "Bucket", slot = "Headwear", name = "Bucket hat", blurb = "Stitched brim, gone soft.", price = 160, level = 2, dye = { 5, 9 } },
	{ id = "SkateLid", slot = "Headwear", name = "Skate helmet", blurb = "Round shell, foam liner, chin strap.", price = 0, level = 1, dye = { 6, 1 }, hard = true },
	{ id = "FullFace", slot = "Headwear", name = "Full-face helmet", blurb = "Vented chin bar and a tinted visor.", price = 700, level = 5, dye = { 6, 18 }, hard = true, mask = true },
	{ id = "Aero", slot = "Headwear", name = "Aero helmet", blurb = "Open face, short wrap visor, for somebody serious.", price = 1200, level = 8, dye = { 18, 1 }, hard = true, mask = true },

	{ id = "BareEyes", slot = "Eyewear", name = "Nothing", blurb = "Clear view.", price = 0, level = 1 },
	{ id = "Shades", slot = "Eyewear", name = "Sunglasses", blurb = "Square acetate frames.", price = 0, level = 1, dye = { 1, 2 } },
	{ id = "Sport", slot = "Eyewear", name = "Sports glasses", blurb = "One lens, ear to ear.", price = 180, level = 2, dye = { 1, 18 } },
	{ id = "Goggles", slot = "Eyewear", name = "Goggles", blurb = "Foam, a wide strap and a mirrored lens.", price = 320, level = 4, dye = { 1, 11 } },

	{ id = "BareHands", slot = "Hands", name = "Nothing", blurb = "Mind the road.", price = 0, level = 1 },
	{ id = "Slide", slot = "Hands", name = "Slide gloves", blurb = "Leather, with pucks to lean on.", price = 0, level = 1, dye = { 1, 6 } },
	{ id = "Work", slot = "Hands", name = "Work gloves", blurb = "Hide palms from the hardware shop.", price = 80, level = 1, dye = { 20, 21 } },
	{ id = "Knit", slot = "Hands", name = "Fingerless knits", blurb = "Warm hands, free fingers.", price = 80, level = 1, dye = { 2, 2 }, fingers = true },

	{ id = "NoPads", slot = "Pads", name = "Nothing", blurb = "Confident.", price = 0, level = 1 },
	{ id = "Knees", slot = "Pads", name = "Knee sleeves", blurb = "Soft foam, low profile.", price = 140, level = 1, dye = { 1, 2 }, over = { "Knee" } },
	{ id = "FullSet", slot = "Pads", name = "Full pads", blurb = "Capped knees, elbows and wrist guards.", price = 420, level = 4, dye = { 1, 5 }, stock = "Full", over = { "Knee", "Elbow" } },

	{ id = "NoBag", slot = "Back", name = "Nothing", blurb = "Travelling light.", price = 0, level = 1 },
	{ id = "HipBag", slot = "Back", name = "Hip bag", blurb = "Worn across the back.", price = 120, level = 2, dye = { 1, 5 } },
	{ id = "Sling", slot = "Back", name = "Sling", blurb = "One strap, over the shoulder.", price = 160, level = 2, dye = { 13, 5 } },
	{ id = "Daypack", slot = "Back", name = "Day pack", blurb = "Soft canvas, front pocket, padded straps.", price = 300, level = 3, dye = { 8, 21 } },
}

-- What earlier items became, so that nobody loses one they paid for.
Catalog.Renamed = {
	Calm = "Face1", Grin = "Face2", Sharp = "Face3", Freckles = "Face4", Stubble = "Face5", Plaster = "Face6", Bob = "Messy", Flow = "Waves", Braids = "TwinBraids", Mohawk = "Undercut", Bald = "Shaved",
	SkateJacket = "Coach", Armour = "Leathers", Loose = "Chinos", Cargo = "Cargos", Guard = "Race", Canvas = "Vulc", Puffy = "Cup", High = "Mid", TrailShoe = "RaceShoe",
	Cans = "CapBack", Full = "FullFace", Wrap = "Sport", Gloves = "Slide", Pack = "Daypack", Bib = "Sling",
} :: { [string]: string }

Catalog.Items = {} :: { [string]: Item }
Catalog.BySlot = {} :: { [string]: { Item } }
for _, item in items do
	assert(not Catalog.Items[item.id], item.id)
	Catalog.Items[item.id] = item
	Catalog.BySlot[item.slot] = Catalog.BySlot[item.slot] or {}
	table.insert(Catalog.BySlot[item.slot], item)
end

-- The item a saved name stands for today, if any.
function Catalog.current(id: any): string?
	local now = if Catalog.Items[id] then id else Catalog.Renamed[id]
	return if Catalog.Items[now or ""] then now else nil
end

Catalog.Default = {
	Board = "Starter", Deck = "Maple", Sticker = "NoSticker", Trucks = "Steel", Wheels = "Cream", Trail = "None",
	Skin = "Skin3", Build = "Average", Stance = "Easy", Face = "Face1", Beard = "NoBeard", Hair = "Crop", Top = "Hoodie", Bottom = "Jeans", Shoes = "Vulc",
	Headwear = "BareHead", Eyewear = "BareEyes", Hands = "BareHands", Pads = "NoPads", Back = "NoBag",
} :: { [string]: string }

-- A first look for a new player, so a full grid of newcomers is not a row of twins.
function Catalog.starter(seed: number): { [string]: string }
	local rng = Random.new(seed)
	local wear = table.clone(Catalog.Default)
	for _, slot in { "Skin", "Build", "Stance", "Face", "Hair", "Top", "Bottom", "Shoes" } do
		local free = {}
		for _, item in Catalog.BySlot[slot] do
			if item.price == 0 and item.id ~= "Shaved" then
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

-- Whole riders to pick from: a place to start, all of it free to change afterwards. Wearing one
-- needs what it wears, so each says which of its things have to be earned.
Catalog.Riders = {
	{ id = "Rio", name = "Rio", blurb = "Kerbs, stairs, car parks. Came down the mountain for a dare.", wear = "Skin5 Lean Easy Face6.1 NoBeard Curls.1 Tee.6.17 Jeans.12.19 Cup.5.17 BareHead BareEyes BareHands NoPads NoBag" },
	{ id = "Maren", name = "Maren", blurb = "Third-generation racer. Walks every corner first.", wear = "Skin2 Slight Low Face2.5 NoBeard Ponytail.7 Shell.10.18 Race.1.18 RaceShoe.2.18 BareHead BareEyes Slide.1.18 NoPads NoBag" },
	{ id = "Tomas", name = "Tomas", blurb = "Guides hikers up. Skates home.", wear = "Skin3 Strong Square Face3.4 Beard Crop.3 Fleece.20.9 Cargos.8.8 Mid.21.19 Beanie.17.5 BareEyes Knit.2.2 NoPads Daypack.9.21" },
	{ id = "Juno", name = "Juno", blurb = "Built the first ramp in town out of a barn door.", wear = "Skin7 Curvy Surf Face5.1 NoBeard BoxBraids.1 Flannel.16.1 Chinos.20.21 Vulc.1.6 BareHead BareEyes BareHands NoPads NoBag" },
	{ id = "Kit", name = "Kit", blurb = "Collects windbreakers older than they are.", wear = "Skin4 Slight Surf Face4.1 NoBeard Undercut.1 Wind.10.5 Shorts.13.1 Vulc.18.6 BareHead BareEyes BareHands NoPads Sling.13.5" },
	{ id = "Ade", name = "Ade", blurb = "Never hurries. Never brakes either.", wear = "Skin8 Lean Easy Face1.1 NoBeard Afro.1 Coach.13.19 Track.1.6 Slip.6.6 BareHead Shades.1.2 BareHands NoPads NoBag" },
	{ id = "Wren", name = "Wren", blurb = "Eighteen, and already knows where every patch of gravel is.", wear = "Skin1 Average Square Face8.6 NoBeard Bun.6 Denim.12.19 Chinos.5.21 Cup.9.5 BareHead BareEyes Work.20.21 NoPads NoBag" },
	{ id = "Bo", name = "Bo", blurb = "Loud, heavy, and lighter on the brakes than you.", wear = "Skin5 Solid Low Face7.2 NoBeard TwinBraids.1 Sweat.5.14 Shorts.8.1 Vulc.14.6 CapBack.14.5 BareEyes BareHands Knees.1.2 NoBag" },
} :: { { id: string, name: string, blurb: string, wear: string } }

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
