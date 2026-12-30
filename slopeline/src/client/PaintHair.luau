--!nonstrict
--!optimize 2
-- The map of hair strands. It is laid along each lock of a sculpted hairstyle: across the map runs
-- a hand's width of strands, down it a length of them. The dye shows through; the map only darkens
-- the gaps and lights some strands, so it works for every colour.

return function(blocks: any, RECIPES: any)
	function RECIPES.over_strands(size, rng, pause)
		-- Clumps, strands and single hairs, each nearly straight down the map
		local clump = blocks.noise(size, 12, 2, 2, rng, pause)
		local strand = blocks.noise(size, 40, 2, 2, rng, pause)
		local fine = blocks.noise(size, 96, 4, 1, rng, pause)
		local height = blocks.each(size, pause, function()
			return 0
		end)
		local readf, writef = buffer.readf32, buffer.writef32
		local color = blocks.each(size, pause, function(at)
			local h = readf(clump, at) * 0.6 + readf(strand, at) * 0.9 + readf(fine, at) * 0.5
			writef(height, at, h)
			local dark = blocks.smooth(0.02, -0.55, h) * 0.45
			local light = blocks.smooth(0.15, 0.7, h) * 0.03
			if dark > light then
				return blocks.pack(0.03, 0.024, 0.02, dark)
			end
			return blocks.pack(1, 0.93, 0.84, light)
		end)
		local rough = blocks.each(size, pause, function(at)
			return blocks.grey(0.66 - readf(height, at) * 0.14)
		end)
		return { ColorMap = color, NormalMap = blocks.normals(height, size, 2.2, pause), RoughnessMap = rough }
	end
end
