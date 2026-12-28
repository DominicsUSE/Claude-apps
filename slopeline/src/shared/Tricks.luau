--!strict
-- Trick catalogue and the one scoring formula, shared so the client and the server's official
-- score can never disagree.

local Tricks = {}

export type Trick = { name: string, base: number, time: number, hint: string }

Tricks.List = {
	Kickflip = { name = "Kickflip", base = 120, time = 0.46, hint = "Q" },
	Shove = { name = "Pop shove-it", base = 100, time = 0.42, hint = "E" },
	Grab = { name = "Indy grab", base = 80, time = 0.34, hint = "F" },
	Spin = { name = "Backside 180", base = 140, time = 0.58, hint = "G" },
} :: { [string]: Trick }

-- What a jump is worth when nothing else was done in it, and how long it has to last.
Tricks.Ollie = { name = "Ollie", base = 80, time = 0, hint = "" } :: Trick
Tricks.OllieAir = 0.55

Tricks.MaxAir = 2.5 -- hang time stops paying after this
Tricks.MaxCombo = 4 -- tricks counted per jump
Tricks.Combo = { 1, 2, 3, 4 } -- what two, three or four tricks in one jump multiply by

function Tricks.name(id: string): string
	return if id == "Ollie" then Tricks.Ollie.name elseif Tricks.List[id] then Tricks.List[id].name else id
end

-- `seen` counts how often each trick has already been landed this run. An empty list is an
-- ollie. The second result is what the combo multiplied by.
function Tricks.score(ids: { string }, air: number, clean: boolean, seen: { [string]: number }): (number, number)
	local list = if #ids == 0 then { "Ollie" } else ids
	local total, count = 0, 0
	for k = 1, math.min(#list, Tricks.MaxCombo) do
		local spec = if list[k] == "Ollie" then Tricks.Ollie else Tricks.List[list[k]]
		if spec then
			local times = seen[list[k]] or 0
			total += spec.base * math.max(1 - times * 0.12, 0.3)
			seen[list[k]] = times + 1
			count += 1
		end
	end
	local combo = Tricks.Combo[count] or 1
	total = total * combo + math.clamp(air - 0.6, 0, Tricks.MaxAir) * 60
	return math.floor(total * (if clean then 1.25 else 0.6) + 0.5), combo
end

return Tricks
