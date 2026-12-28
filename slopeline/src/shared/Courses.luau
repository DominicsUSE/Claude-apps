--!strict
-- Course data. A course is a list of road segments laid end to end.
--
--   len     studs of road            turn    degrees, + is right
--   grade   downhill percent         width   road width (default: course width)
--   surface key in Config.Surfaces   zone    set dressing: bridge, gallery, town, open
--   side    which side the zone's drop or wall sits on (+1 right, -1 left)
--   checkpoint / finish  gate at the start of the segment
--   branch  { offset, width, lift, gap, name }  a parallel line that leaves and rejoins
--   ramps / obstacles / boosts / bolts  features; `at` is 0..1 along the segment,
--           `lat` is studs right of centre, `branch = true` puts it on the branch
--
-- `dress` lays more set dressing over the segments, from one distance to another, and changes
-- nothing about the road: tunnel, town, forest, vista (long views), switchback (cliff on the
-- inside of each bend, open air on the outside).
--
-- To add a course: copy one of these, give it a free `origin` at least 3000
-- studs from the others, and add its id to `Order`. Track.validate reports mistakes.

local V = Vector3.new

local Alpine = {
	id = "Alpine",
	name = "Alpine Switchback",
	blurb = "Wide road, clean corners, one big bridge. Start here.",
	difficulty = "Easy",
	level = 1,
	theme = "Alpine",
	origin = V(-6000, 1500, 4200),
	heading = -20,
	width = 46,
	dress = {
		{ kind = "town", from = 0, to = 420 },
		{ kind = "forest", from = 420, to = 1560 },
		{ kind = "tunnel", from = 1690, to = 2170 },
		{ kind = "forest", from = 2230, to = 3180 },
		{ kind = "switchback", from = 3220, to = 4080 },
		{ kind = "vista", from = 5160, to = 7540 },
		{ kind = "switchback", from = 7540, to = 8400 },
	},
	segments = {
		{ len = 260, grade = 5, width = 60 },
		{ len = 520, turn = 38, grade = 10, bolts = { { at = 0.4, lat = 6, count = 6 } } },
		{ len = 300, grade = 11, checkpoint = true },
		{ len = 460, turn = -52, grade = 11, bolts = { { at = 0.3, lat = -8, count = 6 } } },
		{ len = 720, grade = 13, width = 44, bolts = { { at = 0.35, lat = 0, count = 8 } }, boosts = { { at = 0.12, lat = 0 } } },
		{ len = 420, turn = 40, grade = 10, checkpoint = true, obstacles = { { kind = "Cone", at = 0.55, lat = -8 }, { kind = "Cone", at = 0.65, lat = -11 } } },
		{
			len = 560,
			grade = 12,
			width = 50,
			ramps = { { at = 0.25, len = 44, height = 9, width = 30 } },
			bolts = { { at = 0.34, lat = 0, count = 5, gap = 22, arc = 9 } },
		},
		{ len = 380, turn = 58, grade = 9, checkpoint = true, bolts = { { at = 0.3, lat = 9, count = 5 } } },
		{ len = 380, turn = -66, grade = 9, bolts = { { at = 0.3, lat = -9, count = 5 } } },
		{ len = 260, turn = -14, grade = 11, obstacles = { { kind = "Barrier", at = 0.5, lat = 14 }, { kind = "Cone", at = 0.44, lat = 9 } } },
		{
			len = 900,
			turn = 84,
			grade = 10,
			checkpoint = true,
			zone = "gallery",
			side = -1,
			branch = { offset = 78, width = 26, name = "Quarry cut" },
			boosts = { { at = 0.26, branch = true }, { at = 0.74, branch = true } },
			bolts = { { at = 0.3, lat = 0, count = 10, branch = true, gap = 20 } },
			obstacles = {
				{ kind = "Crates", at = 0.48, lat = 6, branch = true },
				{ kind = "Crates", at = 0.62, lat = -6, branch = true },
			},
		},
		{ len = 340, turn = -20, grade = 12 },
		{ len = 980, grade = 10, turn = -34, checkpoint = true, width = 52, zone = "bridge", bolts = { { at = 0.2, lat = -16, count = 12 }, { at = 0.62, lat = 14, count = 8 } }, boosts = { { at = 0.5, lat = 0 } } },
		{ len = 420, turn = -48, grade = 11, obstacles = { { kind = "Tyres", at = 0.5, lat = 10 }, { kind = "Tyres", at = 0.62, lat = -10 } } },
		{
			len = 640,
			grade = 14,
			checkpoint = true,
			ramps = { { at = 0.2, len = 60, height = 3.2, width = 46, kind = "roller" }, { at = 0.55, len = 46, height = 11, width = 28 } },
			bolts = { { at = 0.63, lat = 0, count = 5, gap = 24, arc = 11 } },
		},
		{ len = 440, turn = 56, grade = 10 },
		{ len = 460, turn = -46, grade = 11, checkpoint = true, bolts = { { at = 0.2, lat = -10, count = 6 } } },
		{ len = 760, grade = 13, width = 54, zone = "town", boosts = { { at = 0.1, lat = -9 }, { at = 0.1, lat = 9 } }, bolts = { { at = 0.3, lat = -12, to = 12, count = 10 } } },
		{ len = 520, grade = 3, width = 70, finish = true, zone = "town" },
	},
}

local Coastal = {
	id = "Coastal",
	name = "Coastal Drop",
	blurb = "Long banked sweepers above the sea, and one jump over it.",
	difficulty = "Medium",
	level = 3,
	theme = "Coastal",
	origin = V(0, 1120, 4200),
	heading = 25,
	width = 46,
	dress = {
		{ kind = "town", from = 0, to = 420 },
		{ kind = "vista", from = 800, to = 1560 },
		{ kind = "tunnel", from = 1600, to = 1930 },
		{ kind = "forest", from = 1960, to = 2600 },
		{ kind = "vista", from = 3760, to = 4560 },
		{ kind = "switchback", from = 5680, to = 6080 },
		{ kind = "switchback", from = 6800, to = 7340 },
		{ kind = "vista", from = 7340, to = 8560 },
	},
	segments = {
		{ len = 260, grade = 5, width = 60 },
		{ len = 560, grade = 14, bolts = { { at = 0.3, lat = 0, count = 8 } } },
		{ len = 760, turn = -72, grade = 11, checkpoint = true, side = 1, bolts = { { at = 0.3, lat = -11, count = 8 } } },
		{ len = 360, grade = 12, boosts = { { at = 0.2, lat = 0 } } },
		{ len = 680, turn = 78, grade = 10, checkpoint = true, bolts = { { at = 0.35, lat = 11, count = 8 } }, obstacles = { { kind = "Cone", at = 0.62, lat = -6 }, { kind = "Cone", at = 0.7, lat = -10 } } },
		{ len = 620, grade = 8, turn = -14, surface = "Wood", zone = "boardwalk", obstacles = { { kind = "Buoy", at = 0.35, lat = -9 }, { kind = "Buoy", at = 0.58, lat = 10 } }, bolts = { { at = 0.3, lat = 8, to = -8, count = 7 } } },
		{ len = 520, turn = -52, grade = 11, checkpoint = true, zone = "gallery", side = 1 },
		{ len = 820, grade = 10, zone = "bridge", width = 50, boosts = { { at = 0.15, lat = 0 } }, ramps = { { at = 0.6, len = 60, height = 3.4, width = 50, kind = "roller" } }, bolts = { { at = 0.25, lat = 15, count = 10 } } },
		{
			len = 1080,
			turn = 112,
			grade = 11,
			checkpoint = true,
			branch = { offset = 92, width = 28, gap = { 0.53, 0.58 }, name = "Pier jump" },
			boosts = { { at = 0.16, branch = true }, { at = 0.34, branch = true }, { at = 0.72, branch = true } },
			ramps = { { at = 0.475, len = 44, height = 9, width = 28, branch = true } },
			bolts = { { at = 0.5, lat = 0, count = 6, gap = 18, arc = 10, branch = true }, { at = 0.4, lat = -10, count = 6 } },
		},
		{ len = 420, turn = -58, grade = 12 },
		{
			len = 700,
			grade = 9,
			turn = -30,
			surface = "Wood",
			checkpoint = true,
			zone = "boardwalk",
			width = 48,
			obstacles = {
				{ kind = "Gate", at = 0.38, lat = 0, sway = 13, period = 7 },
				{ kind = "Crates", at = 0.62, lat = 14 },
				{ kind = "Crates", at = 0.78, lat = -14 },
			},
			bolts = { { at = 0.45, lat = -6, to = 6, count = 7 } },
		},
		{ len = 560, turn = -70, grade = 11 },
		{ len = 620, grade = 14, checkpoint = true, ramps = { { at = 0.45, len = 48, height = 12, width = 28 } }, bolts = { { at = 0.52, lat = 0, count = 6, gap = 26, arc = 13 } } },
		{ len = 620, turn = 74, grade = 10, bolts = { { at = 0.3, lat = 12, count = 6 } } },
		{ len = 700, grade = 12, width = 54, checkpoint = true, zone = "town", boosts = { { at = 0.12, lat = 0 } }, bolts = { { at = 0.3, lat = 12, to = -12, count = 9 } } },
		{ len = 520, grade = 2.5, width = 72, finish = true, zone = "town" },
	},
}

local Neon = {
	id = "Neon",
	name = "Neon Downtown",
	blurb = "Rooftop start, tight elevated bends, traffic at the bottom.",
	difficulty = "Hard",
	level = 5,
	theme = "Neon",
	origin = V(6000, 1080, 4200),
	heading = -15,
	width = 42,
	segments = {
		{ len = 250, grade = 5, width = 58 },
		{ len = 420, turn = 48, grade = 13, bolts = { { at = 0.3, lat = 9, count = 6 } } },
		{ len = 340, grade = 14, boosts = { { at = 0.3, lat = 0 } } },
		{ len = 420, turn = -84, grade = 10, checkpoint = true, bolts = { { at = 0.3, lat = -9, count = 6 } } },
		{ len = 300, grade = 12, obstacles = { { kind = "Barrier", at = 0.45, lat = -11 }, { kind = "Barrier", at = 0.8, lat = 11 } } },
		{ len = 420, turn = 82, grade = 10 },
		{ len = 760, grade = 11, checkpoint = true, zone = "tunnel", bolts = { { at = 0.2, lat = 10, to = -10, count = 10 } }, obstacles = { { kind = "Van", at = 0.42, lat = 9 }, { kind = "Van", at = 0.74, lat = -9 } } },
		{
			len = 520,
			turn = -30,
			grade = 9,
			width = 66,
			checkpoint = true,
			ramps = { { at = 0.18, len = 42, height = 8, width = 22, lat = -14 }, { at = 0.18, len = 42, height = 8, width = 22, lat = 14 }, { at = 0.7, len = 46, height = 10, width = 28 } },
			bolts = { { at = 0.28, lat = 14, count = 5, arc = 10, gap = 20 }, { at = 0.28, lat = -14, count = 5, arc = 10, gap = 20 } },
		},
		{
			len = 860,
			turn = -86,
			grade = 11,
			checkpoint = true,
			branch = { offset = -74, width = 24, name = "Car park" },
			boosts = { { at = 0.26, branch = true }, { at = 0.74, branch = true } },
			surface = "Asphalt",
			obstacles = {
				{ kind = "Crates", at = 0.42, lat = -5, branch = true },
				{ kind = "Crates", at = 0.52, lat = 5, branch = true },
				{ kind = "Crates", at = 0.62, lat = -5, branch = true },
				{ kind = "Tyres", at = 0.5, lat = 8 },
			},
			bolts = { { at = 0.32, lat = 4, to = -4, count = 10, gap = 18, branch = true } },
		},
		{ len = 360, grade = 13, boosts = { { at = 0.25, lat = 0 } } },
		{ len = 460, turn = 88, grade = 9, checkpoint = true, surface = "Metal", zone = "bridge" },
		{ len = 420, grade = 12, surface = "Metal", zone = "bridge", obstacles = { { kind = "Gate", at = 0.6, lat = 0, sway = 12, period = 6 } } },
		{ len = 440, turn = -62, grade = 10, checkpoint = true, bolts = { { at = 0.3, lat = -8, count = 6 } } },
		{ len = 440, turn = 62, grade = 11, bolts = { { at = 0.3, lat = 8, count = 6 } } },
		{ len = 720, grade = 13, checkpoint = true, ramps = { { at = 0.3, len = 60, height = 3.4, width = 42, kind = "roller" }, { at = 0.6, len = 48, height = 12, width = 28 } }, bolts = { { at = 0.67, lat = 0, count = 6, gap = 26, arc = 13 } } },
		{ len = 520, turn = -56, grade = 10, obstacles = { { kind = "Van", at = 0.6, lat = 12 } } },
		{ len = 680, grade = 12, width = 52, checkpoint = true, zone = "town", boosts = { { at = 0.12, lat = 0 } }, bolts = { { at = 0.3, lat = -12, to = 12, count = 9 } } },
		{ len = 500, grade = 2.5, width = 70, finish = true, zone = "town" },
	},
}

local Courses = {
	Order = { "Alpine", "Coastal", "Neon" },
	ById = { Alpine = Alpine, Coastal = Coastal, Neon = Neon } :: { [string]: any },
}

-- Built once per machine, on first use.
local built: { [string]: any } = {}
function Courses.get(id: string): any
	if not built[id] then
		local def = Courses.ById[id]
		local course = require(script.Parent.Track).build(def)
		for _, z in def.dress or {} do
			table.insert(course.zones, { kind = z.kind, s0 = z.from, s1 = z.to, side = z.side or 1 })
		end
		built[id] = course
	end
	return built[id]
end

return Courses
