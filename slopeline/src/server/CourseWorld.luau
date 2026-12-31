--!nonstrict
-- Turns course data into a place. Each kind of thing is built by its own module in World.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Land = require(Shared.Land)
local Terrain = require(script.Parent.Terrain)
local Alpine = require(script.Parent.World.Alpine)
local Arena = require(script.Parent.World.Arena)
local Common = require(script.Parent.World.Common)
local Horizon = require(script.Parent.World.Horizon)
local Landmarks = require(script.Parent.World.Landmarks)
local Roadside = require(script.Parent.World.Roadside)
local Roadway = require(script.Parent.World.Roadway)
local Structures = require(script.Parent.World.Structures)

local arena, spectators, startArea = Arena.arena, Arena.spectators, Arena.startArea
local Looks, inside = Common.Looks, Common.inside
local backdrop = Horizon.backdrop
local landmarks, lookout, utilities = Landmarks.landmarks, Landmarks.lookout, Landmarks.utilities
local scenery = Roadside.scenery
local buildGates, buildPaint, buildRamps, buildRoad, buildSigns = Roadway.buildGates, Roadway.buildPaint, Roadway.buildRamps, Roadway.buildRoad, Roadway.buildSigns
local buildSupports, buildZones = Structures.buildSupports, Structures.buildZones

local CourseWorld = {}

-- What of the pass is to be seen from far off is always loaded, but only for those who are riding
-- there. The summit looks out over the same land, laid anew, where all this would hang in the air.
local sights: { Model } = {}

function CourseWorld.visit(player: Player, id: string?)
	for _, m in sights do
		if id == "Alpine" then
			m:AddPersistentPlayer(player)
		else
			m:RemovePersistentPlayer(player)
		end
	end
end

CourseWorld.home = Common.home
CourseWorld.truss = Arena.truss
CourseWorld.cableway = Landmarks.cableway

function CourseWorld.build(course: any, parent: Instance)
	local look = Looks[course.def.theme]
	local folder = Instance.new("Folder")
	folder.Name = course.id
	folder.Parent = parent
	local rng = Random.new(#course.id * 101 + 7)

	local ground: any = nil
	local style = Land.Styles[course.def.theme]
	if style then
		local chunks
		ground, chunks = Land.forCourse(course, style)
		local sea = if style.sea then Land.seaLevel(course) else nil
		if sea then
			Terrain.flood(course.main.P, sea)
		end
		Terrain.fill(chunks, ground, Land.painter(course.def.theme, course.top, course.bottom), style.reach, sea)
	end
	-- Everything below is built on the land as it will lie: past the roadside that is the high
	-- country, which Highlands lays last of all.
	local roadside = ground
	if course.def.theme == "Alpine" and Shared:FindFirstChild("Realm") then
		local Realm = require(Shared.Realm)
		Realm.load()
		ground = function(x: number, z: number): (number, number, any, any)
			local h, edge, under, loose = roadside(x, z)
			return Realm.join(x, z, h, edge), edge, under, loose
		end
	end
	for _, job in {
		function() buildRoad(course, look, folder) end,
		function() buildRamps(course, look, folder) end,
		function() buildGates(course, look, folder) end,
		function() buildSigns(course, look, folder) end,
		function() buildZones(course, look, folder) end,
		function() buildSupports(course, look, folder, ground) end,
		function()
			if course.def.theme == "Alpine" then
				Alpine.build(course, look, folder, ground)
			else
				scenery(course, look, folder, ground, rng)
			end
		end,
		function() landmarks(course, look, folder, ground) end,
		function() backdrop(course, look, folder, rng) end,
		function() buildPaint(course, look, folder) end,
		function() startArea(course, look, folder, rng) end,
		function() arena(course, look, folder, rng) end,
		function() spectators(course, folder, course.finishS - 74, course.finishS + 56, 48, rng) end,
		function()
			if not ground then
				return
			end
			utilities(course, look, folder, ground)
			for _, zone in course.zones do
				if zone.kind == "vista" and course.def.theme ~= "Alpine" then
					for s = zone.s0 + 170, zone.s1 - 60, 620 do
						local l, r = Track.point(course.main, s, -70, 0).Position, Track.point(course.main, s, 70, 0).Position
						if not inside(course, s, "bridge", 30) and not inside(course, s, "boardwalk", 30) then
							lookout(course, look, folder, ground, s, if ground(l.X, l.Z) < ground(r.X, r.Z) then -1 else 1, rng)
						end
					end
				end
			end
		end,
	} do
		job()
		task.wait()
	end
	if course.def.theme == "Alpine" then
		for _, m in folder:GetDescendants() do
			if m:IsA("Model") and m.ModelStreamingMode == Enum.ModelStreamingMode.Persistent then
				m.ModelStreamingMode = Enum.ModelStreamingMode.PersistentPerPlayer
				table.insert(sights, m)
			end
		end
	end
	return folder, roadside
end

return CourseWorld
