--!nonstrict
-- The whole network surface. Clients can only ever ask through `Request`
-- (validated and rate limited per action) or stream their cosmetic `Pose`.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Net = {}

local SPEC = {
	Request = "RemoteFunction", -- client -> server: (action, argument) -> ok, result
	Event = "RemoteEvent", -- server -> client: (name, payload)
	Standings = "UnreliableRemoteEvent", -- server -> client: { [userId]: s }
	Pose = "UnreliableRemoteEvent", -- client -> server: packed pose number
}

local folder: Folder
if RunService:IsServer() then
	folder = Instance.new("Folder")
	folder.Name = "Remotes"
	for name, class in SPEC do
		local remote = Instance.new(class :: any) :: Instance
		remote.Name = name
		remote.Parent = folder
	end
	folder.Parent = ReplicatedStorage
else
	folder = ReplicatedStorage:WaitForChild("Remotes") :: Folder
end

Net.Request = folder:WaitForChild("Request") :: RemoteFunction
Net.Event = folder:WaitForChild("Event") :: RemoteEvent
Net.Standings = folder:WaitForChild("Standings") :: UnreliableRemoteEvent
Net.Pose = folder:WaitForChild("Pose") :: UnreliableRemoteEvent

return Net
