--!nonstrict
--!optimize 2
-- The map of hair strands. It is laid along each lock of a sculpted hairstyle: across the map runs
-- a hand's width of strands, down it a length of them. The dye shows through; the map only darkens
-- what lies between them, so it works for every colour. It has one colour all over and only its
-- alpha varies: then it averages to the same shade from afar as from close by, at any scale.

return function(blocks: any, RECIPES: any)
	function RECIPES.over_strands(size, rng, pause)
		-- Clumps, strands and single hairs, each nearly straight down the map
		local clump = blocks.noise(size, 5, 1, 2, rng, pause)
		local strand = blocks.noise(size, 26, 2, 2, rng, pause)
		local fine = blocks.noise(size, 80, 2, 2, rng, pause)
		local height = blocks.each(size, pause, function()
			return 0
		end)
		local readf, writef = buffer.readf32, buffer.writef32
		local color = blocks.each(size, pause, function(at)
			local soft, h = readf(clump, at), readf(strand, at) * 0.45 + readf(fine, at) * 0.75
			writef(height, at, h)
			return blocks.pack(0.1, 0.06, 0.04, 0.1 - soft * 0.1 - h * 0.13)
		end)
		local rough = blocks.each(size, pause, function(at)
			return blocks.grey(0.6 - readf(clump, at) * 0.1 - readf(height, at) * 0.08)
		end)
		return { ColorMap = color, NormalMap = blocks.normals(height, size, 1.1, pause), RoughnessMap = rough }
	end

	-- Clipped hair is seen end on: specks, short along the way it grows, with the scalp light between them.
	-- Down the map its first quarter goes from bare skin to full: that lies along the hairline.
	function RECIPES.over_stubble(size, rng, pause)
		local hair = blocks.noise(size, 230, 150, 1, rng, pause)
		local fine = blocks.noise(size, 340, 250, 1, rng, pause)
		local patch = blocks.noise(size, 26, 22, 2, rng, pause)
		local height = blocks.each(size, pause, function()
			return 0
		end)
		local readf, writef, smooth = buffer.readf32, buffer.writef32, blocks.smooth
		local color = blocks.each(size, pause, function(at, _, y)
			local v = y / size
			local bare = 1 - smooth(0.01, 0.2, v) * smooth(1, 0.97, v)
			local h = readf(hair, at) + readf(fine, at) * 0.6 + readf(patch, at) * 0.25 - bare * 0.55
			writef(height, at, h * (1 - bare))
			return blocks.pack(0.1, 0.06, 0.045, smooth(-0.25, 0.45, h) * 0.34)
		end)
		local rough = blocks.each(size, pause, function()
			return blocks.grey(0.96)
		end)
		return { ColorMap = color, NormalMap = blocks.normals(height, size, 0.7, pause), RoughnessMap = rough }
	end
end
