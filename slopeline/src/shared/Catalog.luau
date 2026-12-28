--!strict
-- Everything a player can own or work toward. Boards change how you look, never
-- how you ride, so every time on a leaderboard was set on equal terms.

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

Catalog.Slots = { "Board", "Deck", "Wheels", "Trail" }

local items: { any } = {
	-- Boards: length, width, nose and tail kick in degrees, wheel radius
	{ id = "Starter", slot = "Board", name = "Starter cruiser", blurb = "Round nose, soft wheels, does everything.", price = 0, level = 1, length = 5.6, width = 1.75, nose = 14, tail = 18, wheel = 0.42 },
	{ id = "Longboard", slot = "Board", name = "Alpine longboard", blurb = "Long and flat for big mountain corners.", price = 450, level = 2, length = 7.2, width = 1.8, nose = 4, tail = 5, wheel = 0.5 },
	{ id = "Street", slot = "Board", name = "Street deck", blurb = "Steep kicks at both ends. Built to flip.", price = 600, level = 3, length = 5.3, width = 1.65, nose = 24, tail = 24, wheel = 0.36 },
	{ id = "Pintail", slot = "Board", name = "Coastal pintail", blurb = "Drawn-out tail, straight off a surf rack.", price = 900, level = 5, length = 7, width = 1.9, nose = 3, tail = 9, wheel = 0.48, pin = true },
	{ id = "Carbon", slot = "Board", name = "Carbon downhill", blurb = "Low, stiff, wing on the back.", price = 1800, level = 8, length = 6.6, width = 1.9, nose = 6, tail = 10, wheel = 0.52, wing = true },

	-- Decks: base, ink and pattern
	{ id = "Maple", slot = "Deck", name = "Raw maple", blurb = "Clear coat, no paint.", price = 0, level = 1, base = rgb(203, 152, 96), ink = rgb(120, 78, 42), pattern = "stripe" },
	{ id = "HiVis", slot = "Deck", name = "Hi-vis", blurb = "Roadworks yellow. Nobody misses you.", price = 150, level = 1, base = rgb(214, 242, 30), ink = rgb(23, 25, 28), pattern = "chevron" },
	{ id = "Glacier", slot = "Deck", name = "Glacier", blurb = "Cold blue over white.", price = 200, level = 2, base = rgb(236, 243, 247), ink = rgb(64, 168, 222), pattern = "split" },
	{ id = "Coral", slot = "Deck", name = "Coral", blurb = "Beach paint that never quite dried.", price = 200, level = 2, base = rgb(255, 110, 82), ink = rgb(255, 233, 204), pattern = "dots" },
	{ id = "Checker", slot = "Deck", name = "Finish flag", blurb = "For people who like the end of races.", price = 350, level = 4, base = rgb(240, 240, 236), ink = rgb(24, 25, 28), pattern = "checker" },
	{ id = "Pine", slot = "Deck", name = "Pine", blurb = "Forest green with a cream stripe.", price = 250, level = 3, base = rgb(33, 84, 62), ink = rgb(240, 228, 196), pattern = "stripe" },
	{ id = "Violet", slot = "Deck", name = "Night bus", blurb = "Downtown purple, sodium orange.", price = 400, level = 6, base = rgb(74, 48, 140), ink = rgb(255, 158, 61), pattern = "chevron" },
	{ id = "Blackout", slot = "Deck", name = "Blackout", blurb = "Matte black. The grip tape is the graphic.", price = 700, level = 7, base = rgb(28, 29, 33), ink = rgb(60, 62, 70), pattern = "split" },

	{ id = "Cream", slot = "Wheels", name = "Cream", blurb = "Standard issue.", price = 0, level = 1, color = rgb(238, 226, 200) },
	{ id = "Lime", slot = "Wheels", name = "Lime", blurb = "Sour green urethane.", price = 100, level = 1, color = rgb(178, 226, 40) },
	{ id = "Cherry", slot = "Wheels", name = "Cherry", blurb = "Red and fast-looking.", price = 100, level = 2, color = rgb(222, 48, 58) },
	{ id = "Aqua", slot = "Wheels", name = "Aqua", blurb = "Pool-tile blue.", price = 140, level = 3, color = rgb(52, 190, 214) },
	{ id = "Smoke", slot = "Wheels", name = "Smoke", blurb = "Dark grey with bright hubs.", price = 180, level = 4, color = rgb(62, 65, 72) },
	{ id = "Ember", slot = "Wheels", name = "Ember", blurb = "They glow. That is the feature.", price = 600, level = 7, color = rgb(255, 128, 44), glow = true },

	{ id = "None", slot = "Trail", name = "No trail", blurb = "Clean.", price = 0, level = 1 },
	{ id = "Chalk", slot = "Trail", name = "Chalk line", blurb = "A thin white line behind you.", price = 120, level = 1, from = rgb(255, 255, 255), to = rgb(210, 218, 226) },
	{ id = "Powder", slot = "Trail", name = "Powder", blurb = "Blue-white, like fresh snow.", price = 260, level = 3, from = rgb(190, 230, 255), to = rgb(120, 180, 240) },
	{ id = "Sunset", slot = "Trail", name = "Sunset", blurb = "Orange into pink.", price = 380, level = 4, from = rgb(255, 176, 66), to = rgb(240, 72, 130) },
	{ id = "HiVisTrail", slot = "Trail", name = "Road paint", blurb = "Matches the hi-vis deck.", price = 380, level = 5, from = rgb(214, 242, 30), to = rgb(120, 200, 40) },
	{ id = "Neon", slot = "Trail", name = "City light", blurb = "Cyan into violet.", price = 700, level = 8, from = rgb(70, 230, 255), to = rgb(150, 70, 255) },
}

Catalog.Items = {} :: { [string]: Item }
Catalog.BySlot = {} :: { [string]: { Item } }
for _, item in items do
	Catalog.Items[item.id] = item
	Catalog.BySlot[item.slot] = Catalog.BySlot[item.slot] or {}
	table.insert(Catalog.BySlot[item.slot], item)
end

Catalog.Default = { Board = "Starter", Deck = "Maple", Wheels = "Cream", Trail = "None" } :: { [string]: string }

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
