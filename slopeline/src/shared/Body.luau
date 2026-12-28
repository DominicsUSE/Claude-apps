--!strict
-- The skeleton every rider shares. Fifteen joints under Roblox's own R15 names, with our own
-- proportions, so clothes can be cut once and fit everybody, and every pose lands its feet.
--
-- All numbers are studs in "body space": the soles are at y = 0, -Z is where the chest points,
-- the left side is -X, and the arms hang straight down.

local Body = {}

local V = Vector3.new

Body.RootY = 3.6 -- centre of HumanoidRootPart above the soles
Body.Leg = 1.3 -- hip to knee, and knee to ankle
Body.Arm = 0.96 -- shoulder to elbow
Body.Fore = 0.9 -- elbow to wrist

-- Joint, the part it hangs from, the part it moves, where it is.
Body.Joints = {
	{ "Root", "HumanoidRootPart", "LowerTorso", V(0, 3.12, 0) },
	{ "Waist", "LowerTorso", "UpperTorso", V(0, 3.42, 0) },
	{ "Neck", "UpperTorso", "Head", V(0, 4.9, 0.02) },
	{ "LeftShoulder", "UpperTorso", "LeftUpperArm", V(-0.7, 4.6, 0) },
	{ "RightShoulder", "UpperTorso", "RightUpperArm", V(0.7, 4.6, 0) },
	{ "LeftElbow", "LeftUpperArm", "LeftLowerArm", V(-0.7, 3.64, 0) },
	{ "RightElbow", "RightUpperArm", "RightLowerArm", V(0.7, 3.64, 0) },
	{ "LeftWrist", "LeftLowerArm", "LeftHand", V(-0.7, 2.74, 0) },
	{ "RightWrist", "RightLowerArm", "RightHand", V(0.7, 2.74, 0) },
	{ "LeftHip", "LowerTorso", "LeftUpperLeg", V(-0.3, 2.98, 0) },
	{ "RightHip", "LowerTorso", "RightUpperLeg", V(0.3, 2.98, 0) },
	{ "LeftKnee", "LeftUpperLeg", "LeftLowerLeg", V(-0.3, 1.68, 0) },
	{ "RightKnee", "RightUpperLeg", "RightLowerLeg", V(0.3, 1.68, 0) },
	{ "LeftAnkle", "LeftLowerLeg", "LeftFoot", V(-0.3, 0.38, 0) },
	{ "RightAnkle", "RightLowerLeg", "RightFoot", V(0.3, 0.38, 0) },
} :: { { any } }

-- Where each limb's part sits at rest, and how large it is.
Body.Limbs = {
	HumanoidRootPart = { V(0, 3.6, 0), V(2, 2, 1) },
	LowerTorso = { V(0, 3.12, 0), V(0.9, 0.6, 0.6) },
	UpperTorso = { V(0, 4.12, 0), V(1.2, 1.4, 0.7) },
	Head = { V(0, 5.5, 0), V(0.95, 1.1, 1) },
	LeftUpperArm = { V(-0.7, 4.14, 0), V(0.4, 1, 0.4) },
	RightUpperArm = { V(0.7, 4.14, 0), V(0.4, 1, 0.4) },
	LeftLowerArm = { V(-0.7, 3.2, 0), V(0.34, 0.9, 0.34) },
	RightLowerArm = { V(0.7, 3.2, 0), V(0.34, 0.9, 0.34) },
	LeftHand = { V(-0.7, 2.58, 0), V(0.2, 0.36, 0.3) },
	RightHand = { V(0.7, 2.58, 0), V(0.2, 0.36, 0.3) },
	LeftUpperLeg = { V(-0.3, 2.33, 0), V(0.5, 1.3, 0.5) },
	RightUpperLeg = { V(0.3, 2.33, 0), V(0.5, 1.3, 0.5) },
	LeftLowerLeg = { V(-0.3, 1.03, 0), V(0.42, 1.3, 0.42) },
	RightLowerLeg = { V(0.3, 1.03, 0), V(0.42, 1.3, 0.42) },
	LeftFoot = { V(-0.3, 0.2, -0.16), V(0.42, 0.4, 1) },
	RightFoot = { V(0.3, 0.2, -0.16), V(0.42, 0.4, 1) },
} :: { [string]: { Vector3 } }

Body.At = {} :: { [string]: Vector3 } -- each joint's place, by name
for _, j in Body.Joints do
	Body.At[j[1]] = j[4]
end

-- The bare rig. The server uses it as everyone's character; the client uses it for the menu's
-- rider and the ghost. It is drawn as plain limbs until the client has dressed it.
function Body.rig(): Model
	local model = Instance.new("Model")
	model.Name = "StarterCharacter"
	local parts: { [string]: Part } = {}
	for name, limb in Body.Limbs do
		local p = Instance.new("Part")
		p.Name = name
		p.Size = limb[2]
		p.CFrame = CFrame.new(limb[1])
		p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		p.Color = Color3.fromRGB(196, 160, 134)
		p.Material = Enum.Material.SmoothPlastic
		p.CanCollide = name == "HumanoidRootPart" or name == "UpperTorso" or name == "Head"
		p.Massless = name ~= "HumanoidRootPart"
		p.Transparency = if name == "HumanoidRootPart" then 1 else 0
		p.Parent = model
		parts[name] = p
	end
	for _, j in Body.Joints do
		local from, to = parts[j[2]], parts[j[3]]
		local m = Instance.new("Motor6D")
		m.Name = j[1]
		m.Part0, m.Part1 = from, to
		m.C0, m.C1 = CFrame.new(j[4] - from.Position), CFrame.new(j[4] - to.Position)
		m.Parent = to
	end
	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.AutomaticScalingEnabled = false
	humanoid.HipHeight = Body.RootY - 1
	humanoid.WalkSpeed = 18
	humanoid.Parent = model
	Instance.new("Animator").Parent = humanoid
	model.PrimaryPart = parts.HumanoidRootPart
	return model
end

return Body
