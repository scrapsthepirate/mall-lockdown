-- ============================================================
-- MALL LOCKDOWN · Wing template builder
--
-- NOT a game script — do NOT put this in ServerScriptService.
--
-- HOW TO USE: in Roblox Studio EDIT mode (not Play), open
-- View -> Command Bar, paste this ENTIRE file, press Enter.
--
-- It creates ServerStorage > WingRoomTemplates and fills it with seven
-- authored rooms, correctly marked up for WingService:
--
--   Concourse_A      normal   MinDepth 1   Weight 3.0
--   FoodCourt_B      normal   MinDepth 1   Weight 2.5
--   Electronics_C    normal   MinDepth 2   Weight 2.0
--   LuxuryRow_D      normal   MinDepth 4   Weight 1.5
--   SecurityOffice   SETPIECE ForcedDepth 3
--   JackpotVault     SETPIECE ForcedDepth 5
--   GrandAtrium      SETPIECE ForcedDepth 8
--
-- Safe to run more than once: it clears and rebuilds the folder.
-- Everything is ordinary anchored Parts, so edit/replace any of it
-- afterwards like any other model. The ONLY things WingService needs you
-- to preserve are the marker parts and the model attributes.
--
-- MARKER CONTRACT (why the rooms line up):
--   WingEntrance — BasePart at the near doorway, at FLOOR height,
--                  LookVector pointing INTO the room.
--   WingExit     — BasePart at the far doorway, at FLOOR height,
--                  LookVector pointing OUT of the room.
--   WingService aligns each new room's WingEntrance onto the previous
--   room's WingExit, so both markers must sit at the same height
--   relative to their room's floor. They're invisible at runtime.
--   WingPropSlot — optional thin plates on the floor. Runtime spawns a
--   real breakable prop on top of each. Every room needs at least one
--   or jackpot floors (every 5th depth) can't place their guaranteed ATM.
-- ============================================================

local ServerStorage = game:GetService("ServerStorage")

local FOLDER_NAME = "WingRoomTemplates"
local SMOOTH = Enum.SurfaceType.Smooth

-- ── helpers ────────────────────────────────────────────────
local function part(parent, name, size, cf, color, material, extra)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = true
	p.TopSurface = SMOOTH
	p.BottomSurface = SMOOTH
	if extra then
		for k, v in pairs(extra) do p[k] = v end
	end
	p.Parent = parent
	return p
end

local function decor(parent, name, size, cf, color, material)
	return part(parent, name, size, cf, color, material, { CanCollide = false, CanQuery = false })
end

-- Marker parts are contracts, not geometry. Invisible, non-solid,
-- and never queried by the hammer or pathfinding.
local function marker(parent, name, cf)
	return part(parent, name, Vector3.new(8, 1, 1), cf, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, {
		Transparency = 1, CanCollide = false, CanQuery = false, CanTouch = false,
	})
end

local function propSlot(parent, cf)
	return part(parent, "WingPropSlot", Vector3.new(4, 0.2, 4), cf,
		Color3.fromRGB(255, 210, 90), Enum.Material.SmoothPlastic, {
			Transparency = 1, CanCollide = false, CanQuery = false, CanTouch = false,
		})
end

local function signText(host, text, color, face)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face or Enum.NormalId.Front
	gui.Parent = host
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.Text = text
	label.TextColor3 = color
	label.Parent = gui
	return label
end

-- End wall with a doorway gap in the middle.
local function endWall(model, z, width, height, doorWidth, color)
	local side = (width - doorWidth) / 2
	for _, dir in ipairs({ -1, 1 }) do
		part(model, "EndWall", Vector3.new(side, height, 1.5),
			CFrame.new(dir * (doorWidth / 2 + side / 2), height / 2, z), color, Enum.Material.Concrete)
	end
	part(model, "DoorHeader", Vector3.new(doorWidth, height - 10, 1.5),
		CFrame.new(0, height - (height - 10) / 2, z), color, Enum.Material.Concrete)
end

-- A storefront: recessed bay, glass, neon trim, shop sign.
local function storefront(model, cf, width, height, accent, name)
	part(model, "BayBack", Vector3.new(width, height, 1),
		cf * CFrame.new(0, height / 2, -0.5), Color3.fromRGB(38, 38, 46), Enum.Material.Concrete)
	decor(model, "Glass", Vector3.new(width - 2, height - 3, 0.3),
		cf * CFrame.new(0, (height - 3) / 2 + 0.5, 0.4), Color3.fromRGB(160, 210, 225), Enum.Material.Glass).Transparency = 0.65
	decor(model, "NeonTrim", Vector3.new(width, 0.35, 0.5),
		cf * CFrame.new(0, height - 2.2, 0.5), accent, Enum.Material.Neon)
	local board = part(model, "ShopSign", Vector3.new(width - 3, 2, 0.3),
		cf * CFrame.new(0, height - 1, 0.6), Color3.fromRGB(24, 24, 30), Enum.Material.SmoothPlastic,
		{ CanCollide = false, CanQuery = false })
	signText(board, name, accent)
end

local function ceilingStrip(model, cf, length)
	decor(model, "CeilingLight", Vector3.new(1.2, 0.2, length), cf,
		Color3.fromRGB(240, 245, 255), Enum.Material.Neon)
end

local function pillar(model, x, z, height, color)
	part(model, "Pillar", Vector3.new(2.2, height, 2.2), CFrame.new(x, height / 2, z), color, Enum.Material.Concrete)
end

-- ── shared room shell ──────────────────────────────────────
-- Built in LOCAL space: entrance at origin facing -Z, room extending
-- toward -Z, exit at the far end also facing -Z (direction of travel).
local function newRoom(name, cfg)
	local model = Instance.new("Model")
	model.Name = name

	local W, L, H = cfg.Width, cfg.Length, cfg.Height
	local door = cfg.DoorWidth or 12

	part(model, "Floor", Vector3.new(W, 2, L), CFrame.new(0, -1, -L / 2),
		cfg.Floor, cfg.FloorMaterial or Enum.Material.Concrete)
	part(model, "Ceiling", Vector3.new(W, 1, L), CFrame.new(0, H, -L / 2),
		Color3.fromRGB(22, 22, 28), Enum.Material.SmoothPlastic)
	for _, dir in ipairs({ -1, 1 }) do
		part(model, "SideWall", Vector3.new(1.5, H, L), CFrame.new(dir * W / 2, H / 2, -L / 2),
			cfg.Wall, Enum.Material.Concrete)
	end

	endWall(model, 0, W, H, door, cfg.Wall)          -- near wall (entrance)
	endWall(model, -L, W, H, door, cfg.Wall)         -- far wall (exit)

	for i = 1, 3 do
		ceilingStrip(model, CFrame.new(0, H - 0.7, -L * i / 4), L / 5)
	end

	-- Markers: floor height, both facing -Z (direction of travel).
	marker(model, "WingEntrance", CFrame.new(0, 0, 0))
	marker(model, "WingExit", CFrame.new(0, 0, -L))

	return model, W, L, H
end

-- ── build ──────────────────────────────────────────────────
local old = ServerStorage:FindFirstChild(FOLDER_NAME)
if old then old:Destroy() end
local folder = Instance.new("Folder")
folder.Name = FOLDER_NAME
folder.Parent = ServerStorage

local built = {}

-- 1. CONCOURSE — the bread-and-butter mall corridor.
do
	local m, W, L, H = newRoom("Concourse_A", {
		Width = 34, Length = 48, Height = 14,
		Floor = Color3.fromRGB(96, 94, 90), Wall = Color3.fromRGB(58, 58, 66),
	})
	local accent = Color3.fromRGB(120, 190, 255)
	storefront(m, CFrame.new(-W / 2 + 1.2, 0, -14) * CFrame.Angles(0, math.rad(-90), 0), 14, 9, accent, "OUTFITTERS")
	storefront(m, CFrame.new(W / 2 - 1.2, 0, -30) * CFrame.Angles(0, math.rad(90), 0), 14, 9,
		Color3.fromRGB(255, 160, 90), "SNEAKER CO")
	for _, z in ipairs({ -12, -36 }) do
		pillar(m, -8, z, H, Color3.fromRGB(72, 72, 80))
		pillar(m, 8, z, H, Color3.fromRGB(72, 72, 80))
	end
	propSlot(m, CFrame.new(-10, 0.1, -20))
	propSlot(m, CFrame.new(10, 0.1, -20))
	propSlot(m, CFrame.new(-10, 0.1, -40))
	propSlot(m, CFrame.new(10, 0.1, -40))
	m:SetAttribute("RoomTheme", "Concourse")
	m:SetAttribute("MinDepth", 1)
	m:SetAttribute("Weight", 3.0)
	m.Parent = folder
	table.insert(built, m)
end

-- 2. FOOD COURT — wider, warmer, seating clutter.
do
	local m, W, L, H = newRoom("FoodCourt_B", {
		Width = 40, Length = 46, Height = 15,
		Floor = Color3.fromRGB(120, 104, 84), Wall = Color3.fromRGB(74, 56, 48),
	})
	local accent = Color3.fromRGB(255, 174, 80)
	for i, nm in ipairs({ "NOODLE BAR", "BURGER PIT", "SWEET STOP" }) do
		storefront(m, CFrame.new(-W / 2 + 1.2, 0, -8 - (i - 1) * 13) * CFrame.Angles(0, math.rad(-90), 0),
			11, 8.5, accent, nm)
	end
	-- Seating: purely scenery, breakables come from the slots.
	for _, z in ipairs({ -16, -30 }) do
		for _, x in ipairs({ 6, 14 }) do
			decor(m, "TableTop", Vector3.new(4, 0.3, 4), CFrame.new(x, 3, z),
				Color3.fromRGB(150, 130, 105), Enum.Material.Wood)
			decor(m, "TableLeg", Vector3.new(0.5, 3, 0.5), CFrame.new(x, 1.5, z),
				Color3.fromRGB(70, 70, 76), Enum.Material.Metal)
		end
	end
	propSlot(m, CFrame.new(-12, 0.1, -24))
	propSlot(m, CFrame.new(0, 0.1, -12))
	propSlot(m, CFrame.new(0, 0.1, -38))
	propSlot(m, CFrame.new(14, 0.1, -40))
	m:SetAttribute("RoomTheme", "Food")
	m:SetAttribute("MinDepth", 1)
	m:SetAttribute("Weight", 2.5)
	m.Parent = folder
	table.insert(built, m)
end

-- 3. ELECTRONICS — darker, screen glow, tech aisles.
do
	local m, W, L, H = newRoom("Electronics_C", {
		Width = 34, Length = 50, Height = 14,
		Floor = Color3.fromRGB(52, 52, 62), Wall = Color3.fromRGB(40, 38, 54),
	})
	local accent = Color3.fromRGB(210, 110, 255)
	storefront(m, CFrame.new(-W / 2 + 1.2, 0, -20) * CFrame.Angles(0, math.rad(-90), 0), 16, 9, accent, "VOLTCORE")
	storefront(m, CFrame.new(W / 2 - 1.2, 0, -20) * CFrame.Angles(0, math.rad(90), 0), 16, 9,
		Color3.fromRGB(110, 205, 255), "PIXEL PLAY")
	-- Screen wall glow
	for _, z in ipairs({ -34, -40 }) do
		decor(m, "ScreenGlow", Vector3.new(10, 5, 0.2), CFrame.new(0, 7, z),
			Color3.fromRGB(90, 200, 255), Enum.Material.Neon).Transparency = 0.45
	end
	propSlot(m, CFrame.new(-9, 0.1, -14))
	propSlot(m, CFrame.new(9, 0.1, -14))
	propSlot(m, CFrame.new(-9, 0.1, -30))
	propSlot(m, CFrame.new(9, 0.1, -30))
	propSlot(m, CFrame.new(0, 0.1, -44))
	m:SetAttribute("RoomTheme", "Electronics")
	m:SetAttribute("MinDepth", 2)
	m:SetAttribute("Weight", 2.0)
	m.Parent = folder
	table.insert(built, m)
end

-- 4. LUXURY ROW — narrower, marble, gold. Deep-run reward flavor.
do
	local m, W, L, H = newRoom("LuxuryRow_D", {
		Width = 30, Length = 44, Height = 16,
		Floor = Color3.fromRGB(210, 205, 195), FloorMaterial = Enum.Material.Marble,
		Wall = Color3.fromRGB(64, 58, 48),
	})
	local gold = Color3.fromRGB(240, 200, 105)
	storefront(m, CFrame.new(-W / 2 + 1.2, 0, -13) * CFrame.Angles(0, math.rad(-90), 0), 12, 10, gold, "AURELIA")
	storefront(m, CFrame.new(W / 2 - 1.2, 0, -13) * CFrame.Angles(0, math.rad(90), 0), 12, 10, gold, "MERIDIAN")
	storefront(m, CFrame.new(-W / 2 + 1.2, 0, -31) * CFrame.Angles(0, math.rad(-90), 0), 12, 10, gold, "VAULT & CO")
	for _, z in ipairs({ -8, -22, -36 }) do
		decor(m, "GoldTrim", Vector3.new(W - 3, 0.3, 0.4), CFrame.new(0, 11, z), gold, Enum.Material.Neon)
	end
	propSlot(m, CFrame.new(0, 0.1, -10))
	propSlot(m, CFrame.new(-8, 0.1, -24))
	propSlot(m, CFrame.new(8, 0.1, -24))
	propSlot(m, CFrame.new(0, 0.1, -38))
	m:SetAttribute("RoomTheme", "Luxury")
	m:SetAttribute("MinDepth", 4)
	m:SetAttribute("Weight", 1.5)
	m.Parent = folder
	table.insert(built, m)
end

-- ── SETPIECES ──────────────────────────────────────────────
-- 5. SECURITY OFFICE (depth 3) — the "you're being watched" beat.
do
	local m, W, L, H = newRoom("SecurityOffice_C", {
		Width = 32, Length = 42, Height = 13,
		Floor = Color3.fromRGB(46, 48, 54), Wall = Color3.fromRGB(38, 42, 50),
	})
	local blue = Color3.fromRGB(120, 190, 255)

	-- Monitor wall
	part(m, "MonitorBank", Vector3.new(18, 8, 1.2), CFrame.new(0, 5, -39),
		Color3.fromRGB(26, 28, 34), Enum.Material.Metal)
	for row = 0, 2 do
		for col = -2, 2 do
			decor(m, "Monitor", Vector3.new(3, 2, 0.3),
				CFrame.new(col * 3.4, 3 + row * 2.4, -38.3),
				Color3.fromRGB(70, 150, 210), Enum.Material.Neon).Transparency = 0.25
		end
	end
	local banner = part(m, "OfficeSign", Vector3.new(14, 2.2, 0.3), CFrame.new(0, 10.5, -38.2),
		Color3.fromRGB(20, 22, 28), Enum.Material.SmoothPlastic, { CanCollide = false, CanQuery = false })
	signText(banner, "SECURITY", blue)

	-- Desk + server racks
	part(m, "Desk", Vector3.new(16, 3, 3), CFrame.new(0, 1.5, -33), Color3.fromRGB(58, 60, 68), Enum.Material.Metal)
	for _, x in ipairs({ -12, 12 }) do
		part(m, "ServerRack", Vector3.new(3, 8, 3), CFrame.new(x, 4, -24),
			Color3.fromRGB(30, 32, 40), Enum.Material.DiamondPlate)
		for i = 0, 5 do
			decor(m, "RackLED", Vector3.new(0.3, 0.3, 0.3), CFrame.new(x + 1.4, 1.5 + i * 1.2, -22.6),
				i % 2 == 0 and Color3.fromRGB(120, 255, 140) or blue, Enum.Material.Neon)
		end
	end
	-- Caged evidence area
	for _, x in ipairs({ -9, 9 }) do
		decor(m, "CageBar", Vector3.new(0.3, H - 2, 0.3), CFrame.new(x, (H - 2) / 2, -14),
			Color3.fromRGB(90, 92, 100), Enum.Material.Metal)
	end
	decor(m, "WarningStripe", Vector3.new(W - 4, 0.3, 0.4), CFrame.new(0, 9, -8),
		Color3.fromRGB(255, 190, 90), Enum.Material.Neon)

	propSlot(m, CFrame.new(-10, 0.1, -30))
	propSlot(m, CFrame.new(10, 0.1, -30))
	propSlot(m, CFrame.new(0, 0.1, -18))
	propSlot(m, CFrame.new(-10, 0.1, -10))
	m:SetAttribute("RoomTheme", "Electronics")
	m:SetAttribute("SetpieceId", "SecurityOffice")
	m:SetAttribute("ForcedDepth", 3)
	m.Parent = folder
	table.insert(built, m)
end

-- 6. JACKPOT VAULT (depth 5) — the payday room.
do
	local m, W, L, H = newRoom("JackpotVault_D", {
		Width = 36, Length = 40, Height = 16,
		Floor = Color3.fromRGB(196, 190, 178), FloorMaterial = Enum.Material.Marble,
		Wall = Color3.fromRGB(52, 48, 42),
	})
	local gold = Color3.fromRGB(240, 200, 105)

	-- Vault door on the far wall
	part(m, "VaultFrame", Vector3.new(20, 14, 1.5), CFrame.new(0, 7, -37.5),
		Color3.fromRGB(58, 54, 48), Enum.Material.Metal)
	local door = part(m, "VaultDoor", Vector3.new(13, 13, 1.6), CFrame.new(0, 6.6, -36.6),
		Color3.fromRGB(120, 116, 108), Enum.Material.Metal)
	decor(m, "VaultWheel", Vector3.new(4.5, 4.5, 0.8), CFrame.new(0, 6.6, -35.6), gold, Enum.Material.Metal)
	for i = 0, 7 do
		local a = i * math.pi / 4
		decor(m, "WheelSpoke", Vector3.new(0.5, 5.5, 0.5),
			CFrame.new(0, 6.6, -35.4) * CFrame.Angles(0, 0, a), gold, Enum.Material.Metal)
	end
	signText(part(m, "VaultSign", Vector3.new(14, 2, 0.3), CFrame.new(0, 14.4, -36.8),
		Color3.fromRGB(22, 20, 18), Enum.Material.SmoothPlastic,
		{ CanCollide = false, CanQuery = false }), "VAULT", gold)

	-- Deposit box walls
	for _, dir in ipairs({ -1, 1 }) do
		for row = 0, 5 do
			for col = 0, 7 do
				decor(m, "DepositBox", Vector3.new(0.4, 1.6, 1.8),
					CFrame.new(dir * (W / 2 - 1.6), 2 + row * 1.8, -8 - col * 2),
					row % 2 == 0 and Color3.fromRGB(150, 146, 138) or Color3.fromRGB(120, 116, 108),
					Enum.Material.Metal)
			end
		end
	end
	-- Spotlights on the money
	for _, x in ipairs({ -8, 0, 8 }) do
		decor(m, "Spot", Vector3.new(1.6, 0.4, 1.6), CFrame.new(x, H - 1.2, -22), gold, Enum.Material.Neon)
	end
	decor(m, "GoldRunner", Vector3.new(6, 0.08, 24), CFrame.new(0, 0.05, -22), gold, Enum.Material.Neon)

	-- Extra slots: this is the payday room AND every 5th depth guarantees
	-- an ATM in the first available slot.
	propSlot(m, CFrame.new(0, 0.1, -12))
	propSlot(m, CFrame.new(-11, 0.1, -20))
	propSlot(m, CFrame.new(11, 0.1, -20))
	propSlot(m, CFrame.new(-11, 0.1, -30))
	propSlot(m, CFrame.new(11, 0.1, -30))
	propSlot(m, CFrame.new(0, 0.1, -28))
	m:SetAttribute("RoomTheme", "Luxury")
	m:SetAttribute("SetpieceId", "JackpotVault")
	m:SetAttribute("ForcedDepth", 5)
	m.Parent = folder
	table.insert(built, m)
end

-- 7. GRAND ATRIUM (depth 8) — the deep-run visual payoff.
do
	local m, W, L, H = newRoom("GrandAtrium_E", {
		Width = 54, Length = 60, Height = 30,
		Floor = Color3.fromRGB(214, 210, 200), FloorMaterial = Enum.Material.Marble,
		Wall = Color3.fromRGB(66, 64, 60), DoorWidth = 14,
	})
	local purple = Color3.fromRGB(210, 150, 255)

	-- Skylight
	decor(m, "Skylight", Vector3.new(26, 0.4, 30), CFrame.new(0, H - 0.6, -30),
		Color3.fromRGB(235, 240, 255), Enum.Material.Neon).Transparency = 0.25
	for _, x in ipairs({ -13, 13 }) do
		decor(m, "SkyBeam", Vector3.new(0.6, 0.8, 30), CFrame.new(x, H - 1, -30),
			Color3.fromRGB(80, 80, 90), Enum.Material.Metal)
	end

	-- Upper balcony ring
	for _, dir in ipairs({ -1, 1 }) do
		part(m, "Balcony", Vector3.new(11, 1, L - 12), CFrame.new(dir * (W / 2 - 5.5), 14, -L / 2),
			Color3.fromRGB(180, 176, 168), Enum.Material.Marble)
		for i = 0, 12 do
			decor(m, "Baluster", Vector3.new(0.35, 3, 0.35),
				CFrame.new(dir * (W / 2 - 11), 16, -8 - i * 3.6), Color3.fromRGB(200, 196, 188), Enum.Material.Marble)
		end
		decor(m, "Handrail", Vector3.new(0.5, 0.5, L - 12),
			CFrame.new(dir * (W / 2 - 11), 17.6, -L / 2), purple, Enum.Material.Neon)
	end

	-- Escalator suggestion
	part(m, "EscalatorRun", Vector3.new(8, 1, 22),
		CFrame.new(-16, 7, -34) * CFrame.Angles(math.rad(-32), 0, 0),
		Color3.fromRGB(120, 122, 130), Enum.Material.DiamondPlate)
	decor(m, "EscalatorRail", Vector3.new(0.4, 3, 22),
		CFrame.new(-12.2, 8.6, -34) * CFrame.Angles(math.rad(-32), 0, 0), purple, Enum.Material.Neon)

	-- Centerpiece fountain
	part(m, "FountainBase", Vector3.new(14, 2, 14), CFrame.new(0, 1, -30),
		Color3.fromRGB(190, 186, 178), Enum.Material.Marble)
	decor(m, "FountainWater", Vector3.new(12, 0.4, 12), CFrame.new(0, 2.1, -30),
		Color3.fromRGB(120, 200, 235), Enum.Material.Neon).Transparency = 0.4
	part(m, "FountainColumn", Vector3.new(2.5, 6, 2.5), CFrame.new(0, 5, -30),
		Color3.fromRGB(200, 196, 188), Enum.Material.Marble)

	for _, z in ipairs({ -14, -46 }) do
		pillar(m, -20, z, H, Color3.fromRGB(190, 186, 178))
		pillar(m, 20, z, H, Color3.fromRGB(190, 186, 178))
	end
	storefront(m, CFrame.new(-W / 2 + 1.2, 0, -22) * CFrame.Angles(0, math.rad(-90), 0), 16, 11, purple, "GALLERIA")
	storefront(m, CFrame.new(W / 2 - 1.2, 0, -22) * CFrame.Angles(0, math.rad(90), 0), 16, 11, purple, "ATRIUM WEST")

	propSlot(m, CFrame.new(-16, 0.1, -14))
	propSlot(m, CFrame.new(16, 0.1, -14))
	propSlot(m, CFrame.new(-16, 0.1, -30))
	propSlot(m, CFrame.new(16, 0.1, -30))
	propSlot(m, CFrame.new(-10, 0.1, -48))
	propSlot(m, CFrame.new(10, 0.1, -48))
	propSlot(m, CFrame.new(0, 0.1, -50))
	m:SetAttribute("RoomTheme", "Concourse")
	m:SetAttribute("SetpieceId", "GrandAtrium")
	m:SetAttribute("ForcedDepth", 8)
	m.Parent = folder
	table.insert(built, m)
end

-- ── self-audit: verify the contract WingService actually enforces ──
print("== Wing template build ==")
local problems = 0
for _, m in ipairs(built) do
	local entry = m:FindFirstChild("WingEntrance", true)
	local exit = m:FindFirstChild("WingExit", true)
	local slots = 0
	for _, d in ipairs(m:GetDescendants()) do
		if d.Name == "WingPropSlot" then slots += 1 end
	end
	local tag = m:GetAttribute("SetpieceId")
		and ("SETPIECE %s @ depth %d"):format(m:GetAttribute("SetpieceId"), m:GetAttribute("ForcedDepth"))
		or ("normal  MinDepth %d  Weight %.1f"):format(m:GetAttribute("MinDepth") or 1, m:GetAttribute("Weight") or 1)
	print(("  %-18s %-38s slots=%d"):format(m.Name, tag, slots))

	if not (entry and entry:IsA("BasePart")) then
		problems += 1; warn(("   %s is MISSING a WingEntrance BasePart"):format(m.Name))
	end
	if not (exit and exit:IsA("BasePart")) then
		problems += 1; warn(("   %s is MISSING a WingExit BasePart"):format(m.Name))
	end
	if slots == 0 then
		problems += 1; warn(("   %s has NO WingPropSlot — jackpot floors can't place their ATM"):format(m.Name))
	end
	if m:GetAttribute("RoomTheme") == nil then
		problems += 1; warn(("   %s has no RoomTheme"):format(m.Name))
	end
end

-- Confirm each forced setpiece depth is covered exactly once.
local forced = {}
for _, m in ipairs(built) do
	local d = m:GetAttribute("ForcedDepth")
	if d then forced[d] = (forced[d] or 0) + 1 end
end
for _, d in ipairs({ 3, 5, 8 }) do
	if (forced[d] or 0) == 0 then
		problems += 1
		warn(("   No template claims forced depth %d"):format(d))
	end
end

print(("== Built %d templates in ServerStorage.%s — %d problem(s) =="):format(#built, FOLDER_NAME, problems))
if problems == 0 then
	print("All clear. Press Play — depth 3 / 5 / 8 will now spawn real setpieces.")
end
