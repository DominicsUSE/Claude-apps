--!nonstrict
-- How the road is cut into pieces. The server builds one deck part per span, and a
-- client that replaces decks with smooth mesh has to agree on where they start and end.

local Track = require(script.Parent.Track)

local Road = {}

-- Splits a path into straight-enough spans so long straights cost few parts.
function Road.spans(course: any, path: any): { { number } }
	local out = {}
	local i = path.i0
	while i < path.i1 do
		local j = i + 1
		while j < path.i1 and j - i < 10 do
			local bend = math.acos(math.clamp(path.T[i]:Dot(path.T[j + 1]), -1, 1))
			local twist = math.acos(math.clamp(path.U[i]:Dot(path.U[j + 1]), -1, 1))
			if bend > 0.035 or twist > 0.03 or course.surface[j] ~= course.surface[i] or math.abs(path.half[j + 1] - path.half[i]) > 0.5 then
				break
			end
			if Track.isGap(path, (j - 1) * Track.DS) ~= Track.isGap(path, (i - 1) * Track.DS) then
				break
			end
			j += 1
		end
		table.insert(out, { i, j })
		i = j
	end
	return out
end

-- Is this point on (or right beside) some other piece of road at the same height?
function Road.covered(course: any, path: any, i: number, pos: Vector3, margin: number): boolean
	for _, other in course.paths do
		if other ~= path and i >= other.i0 and i < other.i1 then
			local k, _, lat, h, ok = Track.locate(other, pos, i)
			if ok and math.abs(lat) < other.half[k] + margin and math.abs(h) < 5 then
				return true
			end
		end
	end
	return false
end

-- One name for a span, on every machine.
function Road.key(course: any, path: any, span: number): string
	return `{course.id}:{table.find(course.paths, path)}:{span}`
end

return Road
