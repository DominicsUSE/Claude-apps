--!strict
-- Trick catalogue and the one scoring formula, shared so the HUD preview and
-- the server's official score can never disagree.

local Tricks = {}

export type Trick = { name: string, base: number, time: number, hint: string }

Tricks.List = {
	Kickflip = { name = "Kickflip", base = 120, time = 0.46, hint = "Q" },
	Shove = { name = "Pop shove-it", base = 100, time = 0.42, hint = "E" },
	Grab = { name = "Indy grab", base = 80, time = 0.34, hint = "F" },
	Spin = { name = "Backside 180", base = 140, time = 0.58, hint = "G" },
} :: { [string]: Trick }

Tricks.MaxAir = 2.5 -- hang time stops paying after this
Tricks.MaxCombo = 4 -- tricks counted per jump

-- `seen` counts how often each trick has already been landed this run.
function Tricks.score(ids: { string }, air: number, clean: boolean, seen: { [string]: number }): number
	local total = 0
	for k = 1, math.min(#ids, Tricks.MaxCombo) do
		local spec = Tricks.List[ids[k]]
		if spec then
			local times = seen[ids[k]] or 0
			total += spec.base * math.max(1 - times * 0.12, 0.3) * (1 + (k - 1) * 0.35)
			seen[ids[k]] = times + 1
		end
	end
	total += math.clamp(air - 0.6, 0, Tricks.MaxAir) * 60
	return math.floor(total * (if clean then 1.25 else 0.6) + 0.5)
end

return Tricks
