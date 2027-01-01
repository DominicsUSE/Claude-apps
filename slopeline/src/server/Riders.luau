--!strict
-- Puts characters on boards and takes them off again.

local PhysicsService = game:GetService("PhysicsService")
local StarterPlayer = game:GetService("StarterPlayer")

local Shared = game:GetService("ReplicatedStorage").Shared
local Board = require(Shared.Board)
local Body = require(Shared.Body)
local Catalog = require(Shared.Catalog)

local Riders = {}

function Riders.setup()
	PhysicsService:RegisterCollisionGroup("Riders") -- on a course: touches nothing
	PhysicsService:RegisterCollisionGroup("Walkers") -- in the hub: touches the world, not each other
	PhysicsService:CollisionGroupSetCollidable("Riders", "Default", false)
	PhysicsService:CollisionGroupSetCollidable("Riders", "Riders", false)
	PhysicsService:CollisionGroupSetCollidable("Riders", "Walkers", false)
	PhysicsService:CollisionGroupSetCollidable("Walkers", "Walkers", false)
	-- Everybody spawns as this rig. Before anyone loads, so nobody gets the other kind.
	local rig = Body.rig()
	rig.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	rig.Parent = StarterPlayer
end

-- Says what somebody is wearing. Clients cut the clothes themselves; the bare limbs are given
-- the right colours for the moment before that.
function Riders.dress(player: Player, equipped: { [string]: string }, dyes: { [string]: { number } })
	local character = player.Character
	if not character then
		return
	end
	character:SetAttribute("Wear", Catalog.pack(equipped, dyes))
	local top = Catalog.colors(Catalog.worn(equipped, "Top"), dyes)
	local legs = Catalog.colors(Catalog.worn(equipped, "Bottom"), dyes)
	local shoes = Catalog.colors(Catalog.worn(equipped, "Shoes"), dyes)
	local skin = Catalog.colors(Catalog.worn(equipped, "Skin"), dyes)
	for name in Body.Limbs do
		local p = character:FindFirstChild(name) :: BasePart?
		if p then
			p.Color = if name:find("Foot") then shoes elseif name:find("Leg") or name == "LowerTorso" then legs elseif name:find("Torso") or name:find("Arm") then top else skin
		end
	end
end

function Riders.root(player: Player): BasePart?
	local character = player.Character
	return if character then character:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
end

-- Height of the root part above the road when standing on the deck.
function Riders.standing(character: Model): number
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	return (if humanoid then humanoid.HipHeight else 2) + (if root then root.Size.Y / 2 else 1) + Board.DeckHeight
end

local function group(character: Model, name: string)
	if not character:GetAttribute("Group") then
		-- Avatars finish loading after they spawn and swap parts in; those have to follow.
		character.DescendantAdded:Connect(function(d)
			if d:IsA("BasePart") then
				d.CollisionGroup = character:GetAttribute("Group")
			end
		end)
	end
	character:SetAttribute("Group", name)
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = name
		end
	end
end

local function clear(character: Model)
	local old = character:FindFirstChild("Board")
	if old then
		old:Destroy()
	end
end

-- Under the feet, ready to ride.
function Riders.mount(player: Player, equipped: { [string]: string })
	local character = player.Character
	local root = Riders.root(player)
	if not character or not root then
		return
	end
	clear(character)
	local board = Board.build(equipped)
	local base = board.PrimaryPart :: BasePart
	local weld = Instance.new("Weld")
	weld.Name = "Mount"
	weld.Part0, weld.Part1 = root, base
	-- The rider stands side-on: root = board * up(standing) * turn(-90)
	weld.C0 = CFrame.Angles(0, math.pi / 2, 0) * CFrame.new(0, -Riders.standing(character), 0)
	weld.Parent = base
	board.Parent = character
	group(character, "Riders")
	character:SetAttribute("Riding", true)
	player:SetAttribute("Riding", true)
	character:SetAttribute("Pose", 0)
end

-- On the back, for walking round the summit.
function Riders.carry(player: Player, equipped: { [string]: string })
	local character = player.Character
	if not character then
		return
	end
	clear(character)
	character:SetAttribute("Riding", nil)
	player:SetAttribute("Riding", nil)
	character:SetAttribute("Pose", nil)
	local torso = (character:FindFirstChild("UpperTorso") or character:FindFirstChild("HumanoidRootPart")) :: BasePart?
	if torso then
		local board = Board.build(equipped)
		local base = board.PrimaryPart :: BasePart
		board:ScaleTo(0.62)
		local weld = Instance.new("Weld")
		weld.Name = "Mount"
		weld.Part0, weld.Part1 = torso, base
		-- Slung diagonally, graphic facing out, clear of a hood or a pack
		weld.C0 = CFrame.new(0, 0.05, if equipped.Back == "Daypack" then 1.62 else 1.28) * CFrame.Angles(0, 0, math.rad(-32)) * CFrame.Angles(math.rad(-90), 0, 0)
		weld.Parent = base
		board.Parent = character
	end
	group(character, "Walkers")
end

function Riders.move(player: Player, cf: CFrame, hold: boolean)
	local root = Riders.root(player)
	if root then
		root.Anchored = hold
		root.CFrame = cf
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end
end

function Riders.letGo(player: Player)
	local root = Riders.root(player)
	if root then
		root.Anchored = false
		pcall(function()
			root:SetNetworkOwner(player)
		end)
	end
end

return Riders
