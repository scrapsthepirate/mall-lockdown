-- ============================================================
-- MALL HEIST · Polish round: real prop models
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  PropModels
--
-- The look of the mall. Every builder returns a REAL multi-part
-- prop — cabinet, screen, marquee, trim, merch — assembled from
-- primitives, not one flat block with a paint job.
--
-- ANATOMY (the contract BreakableService already understands):
--   * ONE invisible part named "Body" = the hitbox + collision.
--     It envelopes the whole prop, so every swing lands and the
--     auto-chunker fragments its footprint. Its Color/Material
--     become the rubble (chunks, chips, dust) when it dies.
--   * Everything VISIBLE is named "Decoration" — the existing
--     convention: they hide on the killing blow (revealing the
--     chunk burst) and return on respawn. None are solid; the
--     Body is the only collider, so characters never snag trim.
--   * Giants never accepted: bodies stay well under 60 studs
--     or registration refuses them (by design).
--
-- PropModels is now the CENTRAL PROP CATALOG: builders plus every
-- spawn profile/pool live in this one file. VarietyService, WingService,
-- and the gray-box scene only request a catalog ID — no duplicate prop
-- stats or builder references exist outside this module.
-- ============================================================

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local PropModels = {}

local SMOOTH = Enum.SurfaceType.Smooth

local function part(model, name, size, cf, color, material, extra)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.TopSurface = SMOOTH
	p.BottomSurface = SMOOTH
	if extra then
		for key, value in pairs(extra) do
			p[key] = value
		end
	end
	p.Parent = model
	return p
end

-- The invisible envelope: only thing the hammer sees, only
-- thing characters collide with. Rubble color/material live here.
local function body(model, size, cf, color, material)
	local p = part(model, "Body", size, cf, color, material, {
		Transparency = 1,
		CanCollide = true,
		CanQuery = true,
		CanTouch = false,
	})
	model.PrimaryPart = p
	return p
end

-- Visible dressing. BreakableService hides every "Decoration"
-- on kill and restores it (with its original transparency) on
-- respawn. DCollide=false is written so respawn keeps it ghostly.
local function deco(model, size, cf, color, material, extra)
	local p = part(model, "Decoration", size, cf, color, material, extra)
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p:SetAttribute("DCollide", false)
	return p
end

-- Screen/marquee text on a part's front (-Z) face.
local function surfaceText(target, text, color, font)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "FaceText"
	gui.Face = Enum.NormalId.Front
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = font or Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	label.Parent = gui
	gui.Parent = target
end

local UP_90 = CFrame.Angles(0, 0, math.rad(90)) -- cylinders run along X; this stands them up

-- =========================================================
-- ATM — the jackpot prop. Hood, glowing screen, keypad, slots.
-- =========================================================
function PropModels.AtmMachine(baseCF)
	local model = Instance.new("Model")

	-- Envelope MUST cover every decoration (the marquee sticks out
	-- front) — this is the only hittable thing, so swings at the
	-- hood/screen must still land inside it.
	body(model, Vector3.new(3.9, 7.0, 3.0), baseCF * CFrame.new(0, 3.5, -0.1),
		Color3.fromRGB(48, 58, 74), Enum.Material.Metal)

	local steel = Color3.fromRGB(48, 58, 74)
	local dark = Color3.fromRGB(22, 28, 38)
	local trim = Color3.fromRGB(120, 130, 145)

	deco(model, Vector3.new(3.6, 6.6, 2.4), baseCF * CFrame.new(0, 3.3, 0), steel, Enum.Material.Metal)
	-- side accent strips (proud of the side faces)
	deco(model, Vector3.new(0.08, 5.6, 1.8), baseCF * CFrame.new(1.84, 3.3, 0), trim, Enum.Material.Metal)
	deco(model, Vector3.new(0.08, 5.6, 1.8), baseCF * CFrame.new(-1.84, 3.3, 0), trim, Enum.Material.Metal)
	-- hooded marquee with the name
	local marquee = deco(model, Vector3.new(3.0, 0.9, 0.4), baseCF * CFrame.new(0, 6.35, -1.3),
		Color3.fromRGB(250, 235, 160), Enum.Material.Neon)
	surfaceText(marquee, "BANK", Color3.fromRGB(40, 32, 8))
	-- screen: bezel inset, glowing face slightly proud
	deco(model, Vector3.new(2.7, 2.3, 0.12), baseCF * CFrame.new(0, 4.35, -1.21), dark, Enum.Material.SmoothPlastic)
	local screen = deco(model, Vector3.new(2.3, 1.8, 0.16), baseCF * CFrame.new(0, 4.4, -1.21),
		Color3.fromRGB(150, 210, 235), Enum.Material.Neon)
	surfaceText(screen, "24/7  CASH", Color3.fromRGB(8, 26, 36))
	-- keypad plate + 6 keys
	deco(model, Vector3.new(1.5, 0.8, 0.08), baseCF * CFrame.new(0, 3.3, -1.23), dark, Enum.Material.SmoothPlastic)
	for row = 0, 1 do
		for col = -1, 1 do
			deco(model, Vector3.new(0.26, 0.2, 0.14),
				baseCF * CFrame.new(col * 0.44, 3.42 - row * 0.3, -1.24),
				Color3.fromRGB(150, 158, 168), Enum.Material.SmoothPlastic)
		end
	end
	-- cash + receipt slots
	deco(model, Vector3.new(1.9, 0.24, 0.1), baseCF * CFrame.new(0, 2.35, -1.24), Color3.fromRGB(12, 14, 18), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.7, 0.14, 0.1), baseCF * CFrame.new(0.9, 2.8, -1.24), Color3.fromRGB(12, 14, 18), Enum.Material.SmoothPlastic)
	-- kick plate + card reader nub
	deco(model, Vector3.new(3.6, 0.5, 0.12), baseCF * CFrame.new(0, 0.35, -1.2), Color3.fromRGB(16, 18, 22), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.4, 0.5, 0.14), baseCF * CFrame.new(-1.1, 3.3, -1.24), dark, Enum.Material.SmoothPlastic)

	return model
end

-- =========================================================
-- VENDING MACHINE — lit window with real cans on shelves.
-- =========================================================
function PropModels.VendingMachine(baseCF)
	local model = Instance.new("Model")

	-- Envelope covers the marquee lip and the button column (frontmost parts).
	body(model, Vector3.new(3.9, 7.0, 3.3), baseCF * CFrame.new(0, 3.5, -0.1),
		Color3.fromRGB(158, 44, 48), Enum.Material.Metal)

	local cola = Color3.fromRGB(158, 44, 48)
	local frameDark = Color3.fromRGB(16, 16, 20)

	deco(model, Vector3.new(3.8, 6.6, 3.0), baseCF * CFrame.new(0, 3.3, 0), cola, Enum.Material.Metal)
	-- window: border strips (solid box would hide the glass!)
	deco(model, Vector3.new(2.7, 0.28, 0.14), baseCF * CFrame.new(0, 5.94, -1.52), frameDark, Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(2.7, 0.28, 0.14), baseCF * CFrame.new(0, 1.86, -1.52), frameDark, Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.22, 3.8, 0.14), baseCF * CFrame.new(-1.24, 3.9, -1.52), frameDark, Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.22, 3.8, 0.14), baseCF * CFrame.new(1.24, 3.9, -1.52), frameDark, Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(2.5, 4.0, 0.06), baseCF * CFrame.new(0, 3.9, -1.53),
		Color3.fromRGB(200, 225, 240), Enum.Material.Glass, { Transparency = 0.55 })
	-- shelves + cans behind the glass
	local canColors = {
		Color3.fromRGB(200, 60, 55), Color3.fromRGB(70, 110, 200),
		Color3.fromRGB(220, 170, 60), Color3.fromRGB(80, 170, 90),
	}
	for row, shelfY in ipairs({ 4.35, 2.55 }) do
		deco(model, Vector3.new(2.3, 0.12, 1.4), baseCF * CFrame.new(0, shelfY, -0.9),
			Color3.fromRGB(230, 230, 232), Enum.Material.SmoothPlastic)
		for col = 0, 3 do
			deco(model, Vector3.new(0.44, 0.28, 0.28),
				baseCF * CFrame.new(-0.75 + col * 0.5, shelfY + 0.28, -0.9) * UP_90,
				canColors[(col + row - 1) % 4 + 1], Enum.Material.Metal)
		end
	end
	-- marquee + light strip
	local marquee = deco(model, Vector3.new(3.8, 1.0, 0.3), baseCF * CFrame.new(0, 6.25, -1.45),
		Color3.fromRGB(245, 245, 245), Enum.Material.SmoothPlastic)
	surfaceText(marquee, "SODA", Color3.fromRGB(200, 40, 45), Enum.Font.LuckiestGuy)
	deco(model, Vector3.new(3.8, 0.16, 0.26), baseCF * CFrame.new(0, 5.68, -1.46),
		Color3.fromRGB(255, 240, 220), Enum.Material.Neon)
	-- button column + coin slot + kick plate
	deco(model, Vector3.new(0.45, 3.2, 0.1), baseCF * CFrame.new(1.62, 3.9, -1.51), frameDark, Enum.Material.SmoothPlastic)
	local buttonColors = {
		Color3.fromRGB(255, 110, 180), Color3.fromRGB(110, 220, 255),
		Color3.fromRGB(255, 220, 110), Color3.fromRGB(140, 255, 140),
	}
	for i = 1, 4 do
		deco(model, Vector3.new(0.18, 0.18, 0.18), baseCF * CFrame.new(1.62, 5.1 - i * 0.5, -1.52),
			buttonColors[i], Enum.Material.Neon, { Shape = Enum.PartType.Ball })
	end
	deco(model, Vector3.new(0.3, 0.5, 0.06), baseCF * CFrame.new(1.62, 2.5, -1.53), Color3.fromRGB(10, 10, 12), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(3.8, 0.5, 0.12), baseCF * CFrame.new(0, 0.32, -1.47), frameDark, Enum.Material.SmoothPlastic)

	return model
end

-- =========================================================
-- DISPLAY CASE — retail pedestal, glass cube, actual merch.
-- =========================================================
function PropModels.DisplayCase(baseCF)
	local model = Instance.new("Model")

	body(model, Vector3.new(5.3, 3.4, 2.6), baseCF * CFrame.new(0, 1.7, -0.05),
		Color3.fromRGB(150, 180, 205), Enum.Material.Glass)

	local frameDark = Color3.fromRGB(26, 26, 32)

	deco(model, Vector3.new(5.2, 1.0, 2.4), baseCF * CFrame.new(0, 0.5, 0),
		Color3.fromRGB(34, 34, 42), Enum.Material.Granite)
	deco(model, Vector3.new(5.3, 0.16, 2.5), baseCF * CFrame.new(0, 1.08, 0),
		Color3.fromRGB(90, 90, 100), Enum.Material.Metal)
	-- glass cube with corner posts + top rim
	deco(model, Vector3.new(4.9, 2.1, 2.15), baseCF * CFrame.new(0, 2.15, 0),
		Color3.fromRGB(205, 225, 238), Enum.Material.Glass, { Transparency = 0.48 })
	for _, x in ipairs({ -2.38, 2.38 }) do
		for _, z in ipairs({ -1.0, 1.0 }) do
			deco(model, Vector3.new(0.14, 2.1, 0.14), baseCF * CFrame.new(x, 2.15, z), frameDark, Enum.Material.Metal)
		end
	end
	deco(model, Vector3.new(4.9, 0.1, 0.1), baseCF * CFrame.new(0, 3.22, -1.04), frameDark, Enum.Material.Metal)
	deco(model, Vector3.new(4.9, 0.1, 0.1), baseCF * CFrame.new(0, 3.22, 1.04), frameDark, Enum.Material.Metal)
	deco(model, Vector3.new(0.1, 0.1, 2.15), baseCF * CFrame.new(2.45, 3.22, 0), frameDark, Enum.Material.Metal)
	deco(model, Vector3.new(0.1, 0.1, 2.15), baseCF * CFrame.new(-2.45, 3.22, 0), frameDark, Enum.Material.Metal)
	-- merch on the velvet pad
	deco(model, Vector3.new(4.6, 0.16, 1.9), baseCF * CFrame.new(0, 1.18, 0),
		Color3.fromRGB(64, 24, 42), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.9, 0.55, 0.8), baseCF * CFrame.new(-1.4, 1.54, 0),
		Color3.fromRGB(215, 90, 95), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.6, 0.6, 0.6), baseCF * CFrame.new(0.1, 1.56, 0),
		Color3.fromRGB(215, 175, 90), Enum.Material.Metal, { Shape = Enum.PartType.Ball })
	deco(model, Vector3.new(1.0, 0.45, 0.7), baseCF * CFrame.new(1.45, 1.49, 0),
		Color3.fromRGB(70, 170, 170), Enum.Material.SmoothPlastic)

	return model
end

-- =========================================================
-- JEWELRY CASE — marble, gold foil trim, neon gems on velvet.
-- =========================================================
function PropModels.JewelryCase(baseCF)
	local model = Instance.new("Model")

	body(model, Vector3.new(4.0, 3.3, 2.4), baseCF * CFrame.new(0, 1.65, -0.05),
		Color3.fromRGB(238, 236, 232), Enum.Material.Marble)

	local gold = Color3.fromRGB(215, 178, 105)

	deco(model, Vector3.new(3.8, 1.7, 2.2), baseCF * CFrame.new(0, 0.85, 0),
		Color3.fromRGB(238, 236, 232), Enum.Material.Marble)
	deco(model, Vector3.new(3.86, 0.14, 2.26), baseCF * CFrame.new(0, 1.72, 0), gold, Enum.Material.Foil)
	-- glass dome top + gold corner posts
	deco(model, Vector3.new(3.4, 1.4, 1.9), baseCF * CFrame.new(0, 2.45, 0),
		Color3.fromRGB(215, 235, 245), Enum.Material.Glass, { Transparency = 0.45 })
	for _, x in ipairs({ -1.62, 1.62 }) do
		for _, z in ipairs({ -0.87, 0.87 }) do
			deco(model, Vector3.new(0.12, 1.4, 0.12), baseCF * CFrame.new(x, 2.45, z), gold, Enum.Material.Foil)
		end
	end
	-- velvet pad + gems
	deco(model, Vector3.new(3.0, 0.14, 1.5), baseCF * CFrame.new(0, 1.82, 0),
		Color3.fromRGB(38, 32, 60), Enum.Material.SmoothPlastic)
	local gems = {
		{ Color3.fromRGB(255, 105, 180), -1.05, -0.4 },
		{ Color3.fromRGB(80, 220, 255), -0.35, 0.35 },
		{ Color3.fromRGB(140, 255, 140), 0.35, -0.35 },
		{ Color3.fromRGB(255, 190, 90), 1.0, 0.35 },
		{ Color3.fromRGB(180, 110, 255), 0.05, 0.05 },
	}
	for _, gem in ipairs(gems) do
		deco(model, Vector3.new(0.28, 0.28, 0.28), baseCF * CFrame.new(gem[2], 2.03, gem[3]),
			gem[1], Enum.Material.Neon, { Shape = Enum.PartType.Ball })
	end

	return model
end

-- =========================================================
-- CRATE STACK — three plank crates with straps, stacked askew.
-- =========================================================
function PropModels.CrateStack(baseCF)
	local model = Instance.new("Model")

	body(model, Vector3.new(4.4, 4.8, 4.6), baseCF * CFrame.new(0, 2.4, 0),
		Color3.fromRGB(150, 110, 60), Enum.Material.WoodPlanks)

	local plank = Color3.fromRGB(158, 118, 68)
	local strap = Color3.fromRGB(108, 80, 44)

	local function crate(size, cf)
		deco(model, Vector3.new(size, size, size), cf, plank, Enum.Material.WoodPlanks)
		deco(model, Vector3.new(size + 0.04, 0.1, 0.45), cf * CFrame.new(0, size / 2 + 0.04, 0), strap, Enum.Material.Wood)
		deco(model, Vector3.new(0.45, 0.1, size + 0.04), cf * CFrame.new(0, size / 2 + 0.04, 0), strap, Enum.Material.Wood)
	end

	crate(2.6, baseCF * CFrame.new(-0.5, 1.3, 0.2))
	crate(2.0, baseCF * CFrame.new(0.7, 2.6 + 1.0, -0.3) * CFrame.Angles(0, math.rad(8), 0))
	crate(1.4, baseCF * CFrame.new(-1.3, 0.7, 1.5) * CFrame.Angles(0, math.rad(-14), 0))

	return model
end

-- =========================================================
-- ARCADE CABINET — neon side art, marquee, tilted controls.
-- =========================================================
function PropModels.ArcadeCabinet(baseCF)
	local model = Instance.new("Model")

	body(model, Vector3.new(3.5, 6.6, 3.6), baseCF * CFrame.new(0, 3.3, -0.2),
		Color3.fromRGB(40, 36, 70), Enum.Material.SmoothPlastic)

	local cabinet = Color3.fromRGB(40, 36, 70)
	local dark = Color3.fromRGB(14, 14, 18)

	deco(model, Vector3.new(3.3, 0.5, 2.6), baseCF * CFrame.new(0, 0.25, 0), Color3.fromRGB(20, 20, 26), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(3.3, 6.0, 2.5), baseCF * CFrame.new(0, 3.25, 0), cabinet, Enum.Material.SmoothPlastic)
	-- glowing side art
	deco(model, Vector3.new(0.08, 4.4, 1.7), baseCF * CFrame.new(1.69, 3.5, 0.15),
		Color3.fromRGB(255, 90, 180), Enum.Material.Neon)
	deco(model, Vector3.new(0.08, 4.4, 1.7), baseCF * CFrame.new(-1.69, 3.5, 0.15),
		Color3.fromRGB(80, 200, 255), Enum.Material.Neon)
	-- marquee
	local marquee = deco(model, Vector3.new(3.3, 0.95, 0.3), baseCF * CFrame.new(0, 5.5, -1.4),
		Color3.fromRGB(250, 250, 250), Enum.Material.SmoothPlastic)
	surfaceText(marquee, "PIXEL PANIC", Color3.fromRGB(70, 40, 140), Enum.Font.LuckiestGuy)
	-- screen, tilted back a touch
	local screenCF = baseCF * CFrame.new(0, 4.15, -1.31) * CFrame.Angles(math.rad(-8), 0, 0)
	deco(model, Vector3.new(2.65, 2.05, 0.12), screenCF, dark, Enum.Material.SmoothPlastic)
	local screen = deco(model, Vector3.new(2.35, 1.75, 0.14), screenCF,
		Color3.fromRGB(60, 230, 130), Enum.Material.Neon)
	surfaceText(screen, "INSERT COIN", Color3.fromRGB(6, 40, 22))
	-- control deck, tilted toward the player
	local deckCF = baseCF * CFrame.new(0, 2.95, -1.3) * CFrame.Angles(math.rad(-18), 0, 0)
	deco(model, Vector3.new(3.3, 0.32, 1.2), deckCF, Color3.fromRGB(24, 24, 32), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.24, 0.24, 0.24), deckCF * CFrame.new(-0.45, 0.26, -0.15),
		Color3.fromRGB(255, 70, 70), Enum.Material.Neon, { Shape = Enum.PartType.Ball })
	deco(model, Vector3.new(0.24, 0.24, 0.24), deckCF * CFrame.new(-0.05, 0.26, -0.15),
		Color3.fromRGB(255, 220, 90), Enum.Material.Neon, { Shape = Enum.PartType.Ball })
	deco(model, Vector3.new(0.5, 0.12, 0.12), deckCF * CFrame.new(0.65, 0.3, 0) * UP_90,
		Color3.fromRGB(46, 46, 54), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.26, 0.26, 0.26), deckCF * CFrame.new(0.65, 0.58, 0),
		Color3.fromRGB(255, 70, 70), Enum.Material.Neon, { Shape = Enum.PartType.Ball })
	-- coin door
	deco(model, Vector3.new(1.4, 1.0, 0.1), baseCF * CFrame.new(0, 1.35, -1.28), dark, Enum.Material.Metal)
	deco(model, Vector3.new(0.4, 0.08, 0.05), baseCF * CFrame.new(-0.35, 1.55, -1.34), Color3.fromRGB(5, 5, 8), Enum.Material.SmoothPlastic)
	deco(model, Vector3.new(0.4, 0.08, 0.05), baseCF * CFrame.new(0.35, 1.55, -1.34), Color3.fromRGB(5, 5, 8), Enum.Material.SmoothPlastic)

	return model
end

-- =========================================================
-- MALL BENCH — steel legs, wooden slats. Cheap smashy filler.
-- =========================================================
function PropModels.MallBench(baseCF)
	local model = Instance.new("Model")

	body(model, Vector3.new(6.0, 3.3, 2.3), baseCF * CFrame.new(0, 1.65, 0),
		Color3.fromRGB(168, 122, 76), Enum.Material.WoodPlanks)

	local steel = Color3.fromRGB(52, 54, 60)
	local wood = Color3.fromRGB(168, 122, 76)

	deco(model, Vector3.new(0.3, 1.1, 1.9), baseCF * CFrame.new(2.5, 0.55, 0), steel, Enum.Material.Metal)
	deco(model, Vector3.new(0.3, 1.1, 1.9), baseCF * CFrame.new(-2.5, 0.55, 0), steel, Enum.Material.Metal)
	for _, z in ipairs({ -0.62, 0, 0.62 }) do
		deco(model, Vector3.new(5.8, 0.14, 0.55), baseCF * CFrame.new(0, 1.12, z), wood, Enum.Material.WoodPlanks)
	end
	deco(model, Vector3.new(0.18, 2.0, 0.18), baseCF * CFrame.new(2.5, 1.9, 0.85), steel, Enum.Material.Metal)
	deco(model, Vector3.new(0.18, 2.0, 0.18), baseCF * CFrame.new(-2.5, 1.9, 0.85), steel, Enum.Material.Metal)
	for _, y in ipairs({ 1.75, 2.35, 2.95 }) do
		deco(model, Vector3.new(5.8, 0.5, 0.12), baseCF * CFrame.new(0, y, 0.9), wood, Enum.Material.WoodPlanks)
	end

	return model
end

-- =========================================================
-- MALL PLANT — pure scenery (never tagged, never breaks).
-- =========================================================
function PropModels.MallPlant(baseCF)
	local model = Instance.new("Model")
	model.Name = "Mall Plant"

	local planter = part(model, "Planter", Vector3.new(2.0, 1.5, 2.0), baseCF * CFrame.new(0, 0.75, 0),
		Color3.fromRGB(78, 80, 86), Enum.Material.Marble)
	planter.CanCollide = true
	planter.CanQuery = false
	planter.CanTouch = false

	local function foliage(name, size, cf, color, material, extra)
		local p = part(model, name, size, cf, color, material, extra)
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		return p
	end

	foliage("Soil", Vector3.new(1.7, 0.14, 1.7), baseCF * CFrame.new(0, 1.53, 0),
		Color3.fromRGB(48, 34, 26), Enum.Material.Slate)
	foliage("Trunk", Vector3.new(1.8, 0.3, 0.3), baseCF * CFrame.new(0, 2.4, 0) * UP_90,
		Color3.fromRGB(110, 82, 52), Enum.Material.Wood, { Shape = Enum.PartType.Cylinder })
	foliage("LeafLow", Vector3.new(2.3, 2.3, 2.3), baseCF * CFrame.new(0, 3.7, 0),
		Color3.fromRGB(56, 112, 52), Enum.Material.Grass, { Shape = Enum.PartType.Ball })
	foliage("LeafSide", Vector3.new(1.5, 1.5, 1.5), baseCF * CFrame.new(-0.8, 4.2, -0.3),
		Color3.fromRGB(70, 132, 62), Enum.Material.Grass, { Shape = Enum.PartType.Ball })
	foliage("LeafTop", Vector3.new(1.7, 1.7, 1.7), baseCF * CFrame.new(0.5, 4.7, 0.25),
		Color3.fromRGB(88, 150, 70), Enum.Material.Grass, { Shape = Enum.PartType.Ball })

	return model
end

-- =========================================================
-- CENTRAL PROP CATALOG
-- =========================================================
-- THIS is the single source of truth for every code-spawned prop:
-- its builder, name, loot, HP, alarm, hub odds, wing-theme membership,
-- and jackpot role. VarietyService/WingService must never copy this data.
--
-- Add a code prop in one place:
--   1) write its builder above,
--   2) add one Definition below,
--   3) add its Id to HubPool/WingPools as appropriate.
-- =========================================================

PropModels.Definitions = {
	Empty = { Id = "Empty", Empty = true },
	Plant = {
		Id = "Plant", Name = "Mall Plant", Scenery = true,
		Build = PropModels.MallPlant,
	},
	MallBench = {
		Id = "MallBench", Name = "Mall Bench", Build = PropModels.MallBench,
		Profiles = {
			Hub = { LootId = "drywall_junk", HP = 2, Alarm = 4 },
			Wing = { LootId = "large_crate", HP = 3, Alarm = 0.5 },
		},
	},
	CrateStack = {
		Id = "CrateStack", Name = "Crate Stack", Build = PropModels.CrateStack,
		Profiles = {
			Hub = { LootId = "drywall_scrap", HP = 2, Alarm = 6 },
			Wing = { LootId = "large_crate", HP = 3, Alarm = 0.5 },
		},
	},
	VendingMachine = {
		Id = "VendingMachine", Name = "Vending Machine", Build = PropModels.VendingMachine,
		Profiles = {
			Hub = { LootId = "food_court", HP = 4, Alarm = 8 },
			Wing = { LootId = "food_court", HP = 4, Alarm = 0.7 },
		},
	},
	ArcadeCabinet = {
		Id = "ArcadeCabinet", Name = "Arcade Cabinet", Build = PropModels.ArcadeCabinet,
		Profiles = {
			Hub = { LootId = "electronics_store", HP = 4, Alarm = 14 },
			Wing = { LootId = "electronics_store", HP = 6, Alarm = 0.9 },
		},
	},
	DisplayCase = {
		Id = "DisplayCase", Name = "Display Case", Build = PropModels.DisplayCase,
		Profiles = {
			Hub = { LootId = "display_case", HP = 3, Alarm = 18 },
			Wing = { LootId = "display_case", HP = 4, Alarm = 0.9 },
		},
	},
	JewelryCase = {
		Id = "JewelryCase", Name = "Jewelry Case", Build = PropModels.JewelryCase,
		Profiles = {
			Hub = { LootId = "jewelry_store", HP = 4, Alarm = 26 },
			Wing = { LootId = "jewelry_store", HP = 8, Alarm = 1 },
		},
	},
	AtmMachine = {
		Id = "AtmMachine", Name = "ATM", Build = PropModels.AtmMachine,
		Profiles = {
			Hub = { LootId = "atm", HP = 6, Alarm = 30 },
			Wing = { LootId = "atm", HP = 12, Alarm = 2 },
		},
	},
}

-- Hub rolls contain weights. Wing pools use IDs and are selected uniformly:
-- wing variety is controlled by authored TEMPLATE weights, not hidden prop
-- weights spread across multiple services.
PropModels.HubPool = {
	{ Id = "Empty", Weight = 1.5 },
	{ Id = "Plant", Weight = 1.5 },
	{ Id = "MallBench", Weight = 2 },
	{ Id = "CrateStack", Weight = 2.5 },
	{ Id = "VendingMachine", Weight = 2.5 },
	{ Id = "ArcadeCabinet", Weight = 2 },
	{ Id = "DisplayCase", Weight = 2.2 },
	{ Id = "JewelryCase", Weight = 1.2 },
	{ Id = "AtmMachine", Weight = 1.1 },
}

PropModels.WingPools = {
	Low = { "CrateStack", "MallBench", "VendingMachine" },
	Mid = { "VendingMachine", "ArcadeCabinet", "DisplayCase" },
	High = { "ArcadeCabinet", "DisplayCase", "JewelryCase", "AtmMachine" },
	Food = { "CrateStack", "MallBench", "VendingMachine" },
	Electronics = { "VendingMachine", "ArcadeCabinet", "DisplayCase" },
	Luxury = { "DisplayCase", "JewelryCase", "AtmMachine" },
}
PropModels.JackpotId = "AtmMachine"

function PropModels.GetDefinition(id)
	return PropModels.Definitions[id]
end

function PropModels.PickHubId(random)
	local total = 0
	for _, entry in ipairs(PropModels.HubPool) do total += entry.Weight end
	local pick = (random or Random.new()):NextNumber() * total
	for _, entry in ipairs(PropModels.HubPool) do
		pick -= entry.Weight
		if pick <= 0 then return entry.Id end
	end
	return PropModels.HubPool[#PropModels.HubPool].Id
end

function PropModels.PickWingId(theme, depth, random)
	local key = nil
	theme = string.lower(tostring(theme or "concourse"))
	if theme == "food" or theme == "foodcourt" then
		key = "Food"
	elseif theme == "electronics" or theme == "arcade" then
		key = "Electronics"
	elseif theme == "luxury" or theme == "jewelry" then
		key = "Luxury"
	elseif depth >= 7 then
		key = "High"
	elseif depth >= 3 then
		key = "Mid"
	else
		key = "Low"
	end
	local pool = PropModels.WingPools[key]
	return pool[(random or Random.new()):NextInteger(1, #pool)]
end

-- Build + tag a breakable with all attributes owned by the catalog.
-- Callers may pass only CONTEXTUAL overrides (depth/multiplier/respawn),
-- never a second copy of LootId/HP/Alarm elsewhere in the codebase.
function PropModels.SpawnBreakable(id, baseCF, profileName, parent, overrides)
	local definition = PropModels.GetDefinition(id)
	if not definition or not definition.Build or definition.Scenery or definition.Empty then
		warn(("[MallHeist] PropCatalog cannot spawn breakable '%s'."):format(tostring(id)))
		return nil
	end
	local profile = definition.Profiles and definition.Profiles[profileName]
	if not profile then
		warn(("[MallHeist] PropCatalog '%s' has no '%s' profile."):format(id, tostring(profileName)))
		return nil
	end
	overrides = overrides or {}
	local model = definition.Build(baseCF)
	model.Name = definition.Name
	model:SetAttribute("MaxHealth", overrides.MaxHealth or profile.HP)
	model:SetAttribute("RespawnTime", overrides.RespawnTime ~= nil and overrides.RespawnTime or 0)
	model:SetAttribute("LootId", profile.LootId)
	model:SetAttribute("AlarmValue", overrides.AlarmValue or profile.Alarm)
	model:SetAttribute("LootMultiplier", overrides.LootMultiplier or 1)
	model:SetAttribute("DynamicProp", overrides.DynamicProp == true)
	if overrides.WingDepth then model:SetAttribute("WingDepth", overrides.WingDepth) end
	if overrides.ExtraAttributes then
		for key, value in pairs(overrides.ExtraAttributes) do model:SetAttribute(key, value) end
	end
	model.Parent = parent
	CollectionService:AddTag(model, "BreakableWall")
	return model
end

function PropModels.SpawnWingProp(id, baseCF, parent, depth)
	local definition = PropModels.GetDefinition(id)
	local profile = definition and definition.Profiles and definition.Profiles.Wing
	if not profile then
		warn(("[MallHeist] PropCatalog '%s' has no Wing profile."):format(tostring(id)))
		return nil
	end
	local lootMultiplier = 1 + math.max(0, depth - 1) * Config.DEPTH_LOOT_MULT_PER_ROOM
	local alarmMultiplier = 1 + math.max(0, depth - 1) * Config.DEPTH_ALARM_MULT_PER_ROOM
	return PropModels.SpawnBreakable(id, baseCF, "Wing", parent, {
		MaxHealth = profile.HP + math.floor(math.max(0, depth - 1) / 4),
		-- BUGFIX: this was math.max(1, math.floor(alarm * mult + 0.5)),
		-- which rounded EVERY wing prop up to at least 1 alarm. Authored
		-- values of 0.5 (crates/benches), 0.7 (vending) and 0.9 (arcade,
		-- display) were all silently flattened to the same 1, so cheap
		-- props cost as much noise as a jewelry case and the prop tiering
		-- did nothing in the wings. Fractional alarm is valid — the meter
		-- is a float and passive alarm already adds 0.4/sec.
		AlarmValue = profile.Alarm * alarmMultiplier,
		LootMultiplier = lootMultiplier,
		WingDepth = depth,
		DynamicProp = true,
	})
end

function PropModels.SpawnHubProp(id, baseCF, parent)
	local definition = PropModels.GetDefinition(id)
	if not definition then return nil end
	if definition.Empty then return nil end
	if definition.Scenery then
		local model = definition.Build(baseCF)
		model.Name = definition.Name
		model.Parent = parent
		return model
	end
	return PropModels.SpawnBreakable(id, baseCF, "Hub", parent, {
		DynamicProp = true,
		RespawnTime = 0,
	})
end

return PropModels
