--!nonstrict
-- A dressed rider with a board and no player behind it: the menu's rider, the ghost of a
-- time trial, the winner on the podium and the crowd. Same skeleton, clothes and poses as
-- everybody else, so what the shop shows is what goes down the hill.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Board = require(Shared.Board)
local Body = require(Shared.Body)
local Catalog = require(Shared.Catalog)
local Poser = require(script.Parent.Poser)
local Wardrobe = require(script.Parent.Wardrobe)

local Dummy = {}
Dummy.__index = Dummy

local LIFT = Body.RootY + Board.DeckHeight

-- `opts` go to Wardrobe. `opts.board == false` leaves the board out.
function Dummy.new(equipped: { [string]: string }, dyes: any, opts: any?): any
	local model = Body.rig()
	model.Name = "Dummy"
	local self = setmetatable({ model = model, root = model.PrimaryPart, opts = opts or {}, t = math.random() * 60, looks = "" }, Dummy)
	self.root.Anchored = true
	for _, p in model:GetDescendants() do
		if p:IsA("BasePart") then
			p.CanCollide, p.CanTouch, p.CanQuery = false, false, false
		end
	end
	model.Parent = self.opts.parent or workspace
	self:dress(equipped, dyes)
	return self
end

-- Only what differs from last time is rebuilt.
function Dummy:dress(equipped: { [string]: string }, dyes: any)
	local wear = Catalog.pack(equipped, dyes)
	self.model:SetAttribute("Wear", wear) -- Poser takes the riding style from it
	Wardrobe.wear(self.model, wear, self.opts)
	if self.opts.board == false then
		self.rig = self.rig or Poser.rig(self.model)
		return
	end
	local board = Board.build(equipped)
	local looks = board:GetAttribute("Look")
	if looks == self.looks then
		board:Destroy()
		return
	end
	if self.board then
		Wardrobe.drop(self.board)
		self.board:Destroy()
	end
	self.looks, self.board = looks, board
	board:RemoveTag("Board") -- dressed here, with our own options
	local mount = Instance.new("Weld")
	mount.Name = "Mount"
	mount.Part0, mount.Part1 = self.root, board.PrimaryPart
	mount.C0 = CFrame.Angles(0, math.pi / 2, 0) * CFrame.new(0, -LIFT, 0)
	mount.Parent = board.PrimaryPart
	for _, p in board:GetDescendants() do
		if p:IsA("BasePart") then
			p.Anchored = false
			p.CanCollide, p.CanTouch, p.CanQuery = false, false, false
		end
	end
	board.Parent = self.model
	Wardrobe.board(board, self.opts)
	local old = self.rig
	self.rig = Poser.rig(self.model, board)
	if old and self.rig then
		self.rig.hold, self.rig.mood = old.hold, old.mood
	end
end

-- `ground` is a point on the floor, facing the way the rider faces (their chest, not the nose).
function Dummy:place(ground: CFrame)
	self.root.CFrame = ground * CFrame.new(0, LIFT, 0)
end

-- `deck` is a board's place on the road, nose first, as Ride keeps it.
function Dummy:ride(deck: CFrame)
	self.root.CFrame = deck * CFrame.new(0, LIFT, 0) * CFrame.Angles(0, -math.pi / 2, 0)
end

function Dummy:pose(stance: string, steer: number, speed: number, dt: number, trick: string?, x: number?, rise: number?)
	self.t += dt
	if self.rig then
		Poser.pose(self.rig, stance, steer, trick, x or 0, speed, dt, self.t, rise or 0)
	end
end

function Dummy:destroy()
	Wardrobe.drop(self.model)
	if self.board then
		Wardrobe.drop(self.board)
	end
	self.model:Destroy()
end

return Dummy
