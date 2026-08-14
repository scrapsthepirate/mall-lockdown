-- ============================================================
-- MALL HEIST · Steps 1-3 + Step-4 support
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  PrototypeSetup
--
-- Builds the gray-box test scene from pure code — UNTIL you build
-- a real one. If workspace contains a folder/Model named
-- "MallSection" (your map), the gray box is skipped and this script
-- only self-heals the essentials: hammer, a tagged spawn, and a
-- functional extraction pad you can later replace with a real one.
--
-- v2 FIX: the extraction pad was a cylinder standing on its edge
-- (Roblox cylinders run along X — the "green dome" bug). Now it
-- lies flat and actually matches the 5-stud detection radius.
-- ============================================================

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local StarterPack = game:GetService("StarterPack")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local ToolTiers = require(Shared:WaitForChild("ToolTiers"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))

local Modules = script.Parent
local DataService = require(Modules:WaitForChild("DataService"))
local PropModels = require(Modules:WaitForChild("PropModels"))

local Setup = {}
local rng = Random.new()

local function makePart(name, size, cf, color, material, parent)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function makeLabel(parent, text, height)
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "NameLabel"
	billboard.Size = UDim2.fromOffset(120, 30)
	billboard.StudsOffsetWorldSpace = Vector3.new(0, height, 0)
	billboard.MaxDistance = 60
	billboard.AlwaysOnTop = true

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = UIStyle.FontBold
	label.TextSize = 16
	label.Text = text
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.4
	label.Parent = billboard
	billboard.Parent = parent
end

-- ---------------------------------------------------------
-- Generic breakable builder (the same anatomy Studio-built props
-- follow: Model + Body + optional Chunks + attributes + tag)
-- ---------------------------------------------------------
local function buildBreakable(name, size, cf, cols, rows, hp, lootId, color, material, transparency, alarmValue, parent)
	local model = Instance.new("Model")
	model.Name = name

	local body = makePart("Body", size, cf, color, material, model)
	body.Transparency = transparency
	body.CanQuery = true   -- <- the ONLY thing the hammer can "see"
	body.CanTouch = false
	model.PrimaryPart = body

	local chunksFolder = Instance.new("Folder")
	chunksFolder.Name = "Chunks"
	chunksFolder.Parent = model

	local cw = size.X / cols
	local ch = size.Y / rows
	for col = 0, cols - 1 do
		for row = 0, rows - 1 do
			local lx = -size.X / 2 + cw * (col + 0.5)
			local ly = -size.Y / 2 + ch * (row + 0.5)
			local jitter = 1 + (rng:NextNumber() - 0.5) * 0.09
			local chunk = makePart("Chunk",
				Vector3.new(cw - Config.CHUNK_SEAM, ch - Config.CHUNK_SEAM, size.Z - 0.05),
				cf * CFrame.new(lx, ly, 0),
				Color3.new(
					math.clamp(color.R * jitter, 0, 1),
					math.clamp(color.G * jitter, 0, 1),
					math.clamp(color.B * jitter, 0, 1)
				),
				material, chunksFolder)
			chunk.Transparency = 1                          -- hidden until the killing blow
			chunk:SetAttribute("RevealTransparency", transparency) -- ...then show like the body
			chunk.CanCollide = false
			chunk.CanQuery = false
			chunk.CanTouch = false
		end
	end

	model:SetAttribute("MaxHealth", hp)
	model:SetAttribute("RespawnTime", Config.RESPAWN_TIME)
	model:SetAttribute("LootId", lootId)
	model:SetAttribute("AlarmValue", alarmValue) -- how loud this thing dying is
	CollectionService:AddTag(model, "BreakableWall")
	model.Parent = parent

	makeLabel(body, name, size.Y / 2 + 1.5)
	return model
end

-- ---------------------------------------------------------
-- Endless wing entrance marker
-- Thin invisible marker: its CENTER = first doorway at floor height,
-- its LookVector = direction persistent rooms extend. In a real mall,
-- put/tag this Part at the exact doorway leading away from the hub.
-- ---------------------------------------------------------
local function buildEndlessWingEntrance(parent, cf)
	local marker = makePart("EndlessWingEntrance", Vector3.new(26, 0.2, 3), cf,
		Color3.fromRGB(110, 190, 255), Enum.Material.Neon, parent)
	marker.Transparency = 1
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
	CollectionService:AddTag(marker, "EndlessWingEntrance")
	return marker
end

-- ---------------------------------------------------------
-- Extraction pad (dormant until lockdown; HeistService runs it)
-- radius baked from Config.EXTRACT_RADIUS so the visual always
-- matches the detection circle.
-- ---------------------------------------------------------
local function buildExtractionZone(parent, position)
	local zone = Instance.new("Part")
	zone.Name = "ExtractionZone"
	zone.Shape = Enum.PartType.Cylinder
	-- Cylinders run along X; rotating 90° about Z stands the axis UP
	-- so the disc lies flat on the floor (the v1 "dome" bug).
	zone.Size = Vector3.new(0.5, Config.EXTRACT_RADIUS * 2, Config.EXTRACT_RADIUS * 2)
	zone.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	zone.Color = Color3.fromRGB(80, 220, 120)
	zone.Material = Enum.Material.Neon
	zone.Anchored = true
	zone.CanCollide = false
	zone.CanQuery = false
	zone.CanTouch = false
	zone.Transparency = 1

	local label = Instance.new("BillboardGui")
	label.Name = "ZoneLabel"
	label.Size = UDim2.fromOffset(160, 34)
	label.StudsOffsetWorldSpace = Vector3.new(0, 4, 0)
	label.AlwaysOnTop = true
	label.Enabled = false
	local text = Instance.new("TextLabel")
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundTransparency = 1
	text.Font = UIStyle.FontBold
	text.TextSize = 22
	text.Text = "EXTRACTION"
	text.TextColor3 = Color3.fromRGB(130, 235, 130)
	text.TextStrokeTransparency = 0.4
	text.Parent = label
	label.Parent = zone

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(80, 220, 120)
	light.Range = 16
	light.Brightness = 1.5
	light.Enabled = false
	light.Parent = zone

	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Name = "Sparkles"
	sparkles.Rate = 14
	sparkles.Lifetime = NumberRange.new(1, 1.6)
	sparkles.Speed = NumberRange.new(3, 5)
	sparkles.SpreadAngle = Vector2.new(12, 12)
	sparkles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.15, 0.3),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparkles.Color = ColorSequence.new(Color3.fromRGB(130, 235, 130))
	sparkles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparkles.Enabled = false
	sparkles.Parent = zone

	zone.Parent = parent
	CollectionService:AddTag(zone, "ExtractionZone")
	return zone
end

-- ---------------------------------------------------------
-- Sledgehammer (procedural: handle + head, welded per TIER)
-- ---------------------------------------------------------
local function toolPart(tool, handle, name, size, cf, color, material)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Anchored = false
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.Parent = tool

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = handle
	weld.Part1 = p
	weld.Parent = handle
	return p
end

local function buildSledgehammer(tier)
	local visualTier = math.clamp(tier or 1, 1, ToolTiers.Max)
	local def = ToolTiers.Get(visualTier)
	local handleLength = def.HandleLength or 4
	local handleThickness = def.HandleThickness or 0.34
	local handleColor = def.HandleColor or Color3.fromRGB(117, 86, 56)
	local accent = def.AccentColor or def.HeadColor

	local tool = Instance.new("Tool")
	tool.Name = Config.TOOL_NAME -- CombatServer validates this stable identity
	tool.ToolTip = ("%s  ·  DMG x%d"):format(def.Name, def.Damage)
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	tool:SetAttribute("Tier", visualTier)
	tool:SetAttribute("VisualTier", visualTier)
	tool:SetAttribute("VisualVersion", 8) -- v8 = original carry grip + five silhouettes + forward-facing head

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(handleThickness, handleLength, handleThickness)
	handle.Color = handleColor
	handle.Material = Enum.Material.Wood
	handle.CanCollide = false
	handle.CanQuery = false
	handle.CanTouch = false
	handle.Massless = true
	handle.Parent = tool

	local headSize = def.HeadSize or Vector3.new(2.2, 0.7, 0.9)
	local headY = handleLength * 0.5 + headSize.Y * 0.5

	-- HEAD YAW (v8): the head's long axis used to run ACROSS the body, so
	-- the hammer read like a flat axe held sideways. Yawing 90 degrees about
	-- the handle's own vertical axis points the striking face FORWARD, into
	-- the swing plane. This is deliberately applied to the HEAD GEOMETRY and
	-- NOT to tool.Grip: SledgehammerClient animates `baseGrip * CFrame.Angles(angle,0,0)`,
	-- so any yaw baked into the Grip also tilts the swing arc and drives the
	-- handle into the torso — the exact regression that got reverted before.
	local headYaw = CFrame.Angles(0, math.rad(90), 0)
	local head = toolPart(tool, handle, "Head", headSize,
		handle.CFrame * CFrame.new(0, headY, 0) * headYaw, def.HeadColor,
		def.HeadMaterial or Enum.Material.Metal)

	-- Every hammer gets a lower pommel and a visible collar. The old model
	-- was a wood sign with a cube on top; these two anchors make it read as
	-- an actual tool before tier-specific detail even begins.
	toolPart(tool, handle, "Pommel", Vector3.new(handleThickness * 1.8, 0.24, handleThickness * 1.8),
		handle.CFrame * CFrame.new(0, -handleLength * 0.5 + 0.14, 0), accent, Enum.Material.Metal)
	toolPart(tool, handle, "Collar", Vector3.new(handleThickness * 2.05, 0.22, handleThickness * 2.05),
		handle.CFrame * CFrame.new(0, handleLength * 0.36, 0), accent, Enum.Material.Metal)

	if visualTier >= 2 then
		local capSize = Vector3.new(0.14, headSize.Y + 0.10, headSize.Z + 0.10)
		toolPart(tool, handle, "HeadCapL", capSize,
			head.CFrame * CFrame.new(-(headSize.X * 0.5 + 0.04), 0, 0), accent, Enum.Material.Metal)
		toolPart(tool, handle, "HeadCapR", capSize,
			head.CFrame * CFrame.new(headSize.X * 0.5 + 0.04, 0, 0), accent, Enum.Material.Metal)
	end

	if visualTier >= 3 then
		toolPart(tool, handle, "WreckerTopPlate", Vector3.new(headSize.X * 0.76, 0.14, headSize.Z + 0.14),
			head.CFrame * CFrame.new(0, headSize.Y * 0.5 + 0.04, 0), accent, Enum.Material.Neon)
		for _, y in ipairs({ 0.12, 0.25 }) do
			toolPart(tool, handle, "GripBand", Vector3.new(handleThickness * 1.85, 0.12, handleThickness * 1.85),
				handle.CFrame * CFrame.new(0, -handleLength * y, 0), accent, Enum.Material.Metal)
		end
	end

	if visualTier >= 4 then
		-- Broad front/rear plates turn the head into a breach tool rather
		-- than simply scaling Tier 3 up again.
		toolPart(tool, handle, "BreachFace", Vector3.new(headSize.X * 0.68, headSize.Y * 0.72, 0.12),
			head.CFrame * CFrame.new(0, 0, -(headSize.Z * 0.5 + 0.05)), accent, Enum.Material.Metal)
		toolPart(tool, handle, "BreachBack", Vector3.new(headSize.X * 0.68, headSize.Y * 0.72, 0.12),
			head.CFrame * CFrame.new(0, 0, headSize.Z * 0.5 + 0.05), accent, Enum.Material.Metal)
	end

	if visualTier >= 5 then
		-- Lockbreaker: a dark outer housing, hot warning stripe, and extra
		-- cross bolts make the final silhouette distinct at a glance.
		toolPart(tool, handle, "LockbreakerHousing", Vector3.new(headSize.X * 0.48, headSize.Y + 0.20, headSize.Z + 0.20),
			head.CFrame, Color3.fromRGB(20, 22, 28), Enum.Material.Metal)
		toolPart(tool, handle, "WarningStripe", Vector3.new(headSize.X * 0.82, 0.12, headSize.Z + 0.24),
			head.CFrame * CFrame.new(0, -headSize.Y * 0.5 - 0.04, 0), accent, Enum.Material.Neon)
		for _, x in ipairs({ -headSize.X * 0.28, headSize.X * 0.28 }) do
			toolPart(tool, handle, "LockBolt", Vector3.new(0.16, 0.16, headSize.Z + 0.26),
				head.CFrame * CFrame.new(x, 0, 0), accent, Enum.Material.Metal)
		end
	end

	-- Rotation changes reverted at the user's request. This is the original
	-- carry transform from before the rotation experiments; tier geometry
	-- and five-tier visuals remain, but no experimental orientation stays.
	tool.Grip = CFrame.new(0, -1.2, 0)
	return tool
end

-- ---------------------------------------------------------
-- C4 charge tool
-- ---------------------------------------------------------
-- Only issued to players who own at least one charge, so a player who
-- never bought the Gear line doesn't get a useless tool in their hotbar.
local function buildC4Tool()
	local tool = Instance.new("Tool")
	tool.Name = Config.C4_TOOL_NAME
	tool.ToolTip = "Plant on any surface. Big hole, big noise."
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	tool:SetAttribute("C4Version", 1)

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(1.5, 0.5, 1)
	handle.Color = Color3.fromRGB(58, 58, 64)
	handle.Material = Enum.Material.SmoothPlastic
	handle.CanCollide = false
	handle.CanQuery = false
	handle.CanTouch = false
	handle.Massless = true
	handle.Parent = tool

	local function detail(name, size, offset, color, material)
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.CFrame = handle.CFrame * CFrame.new(offset)
		part.Color = color
		part.Material = material or Enum.Material.SmoothPlastic
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Massless = true
		part.Parent = tool
		local weld = Instance.new("WeldConstraint")
		weld.Part0, weld.Part1 = handle, part
		weld.Parent = handle
		return part
	end

	detail("Tape", Vector3.new(1.62, 0.14, 1.08), Vector3.new(0, 0.05, 0),
		Color3.fromRGB(210, 190, 90))
	detail("Light", Vector3.new(0.24, 0.24, 0.24), Vector3.new(0.45, 0.3, 0),
		Color3.fromRGB(255, 60, 50), Enum.Material.Neon)

	tool.Grip = CFrame.new(0, -0.3, 0)
	return tool
end

-- Keep each player's C4 tool in sync with their owned charge count.
function Setup.GiveC4(player, force)
	task.defer(function()
		while player.Parent and not DataService.Get(player) do task.wait(0.1) end
		if not player.Parent then return end

		local Gear = require(Shared:WaitForChild("Gear"))
		local owned = Gear.Value("Charges", DataService.GetGearLevel(player, "Charges"))

		local backpack = player:FindFirstChildOfClass("Backpack")
		if not backpack then return end
		local character = player.Character

		local existing = {}
		for _, container in ipairs({ backpack, character }) do
			if container then
				for _, child in ipairs(container:GetChildren()) do
					if child:IsA("Tool") and child.Name == Config.C4_TOOL_NAME then
						table.insert(existing, child)
					end
				end
			end
		end

		-- force = a product grant just happened, so issue the tool even
		-- though their GEAR level is still 0. Otherwise a player who buys
		-- a Charge Pack without owning the gear line gets charges they
		-- physically cannot use.
		if owned <= 0 and not force then
			-- Sold nothing / owns nothing: make sure no stale tool lingers.
			for _, tool in ipairs(existing) do tool:Destroy() end
			return
		end
		if #existing == 1 then return end -- already correct

		for _, tool in ipairs(existing) do tool:Destroy() end
		buildC4Tool().Parent = backpack
	end)
end

-- Re-issue the hammer at the player's OWNED tier (DataService).
-- force=true is the upgrade path: replace EVERY stale copy and put
-- the rebuilt visual straight back in the player's hands if they had
-- it equipped. The old code rebuilt it only in Backpack, making a
-- paid upgrade appear unchanged until a manual re-equip (or worse,
-- leave an old duplicate visible).
function Setup.GiveTool(player, forceReplace)
	task.defer(function()
		-- DataService loads asynchronously. On a returning player's first
		-- CharacterAdded, issuing immediately used its temporary fallback
		-- Tier 1; the saved Tier 2/3 then had no reason to rebuild. Wait
		-- for the profile, then compare the actual visual tier below.
		while player.Parent and not DataService.Get(player) do
			task.wait(0.1)
		end
		if not player.Parent then return end

		local backpack = player:FindFirstChildOfClass("Backpack")
		if not backpack then return end
		local character = player.Character -- read AFTER the async wait
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local wantedTier = DataService.GetToolTier(player)
		local wasEquipped = false
		local oldTools = {}

		for _, container in ipairs({ backpack, character }) do
			if container then
				for _, child in ipairs(container:GetChildren()) do
					if child:IsA("Tool") and child.Name == Config.TOOL_NAME then
						table.insert(oldTools, child)
						wasEquipped = wasEquipped or (container == character)
					end
				end
			end
		end

		-- A single correct tool is left untouched. Any stale/duplicate
		-- copy is reconciled even on join; forceReplace is only needed to
		-- re-equip immediately after a live shop purchase.
		local currentVisualTier = (#oldTools == 1)
			and (oldTools[1]:GetAttribute("VisualTier") or oldTools[1]:GetAttribute("Tier"))
		local currentVisualVersion = (#oldTools == 1) and oldTools[1]:GetAttribute("VisualVersion")
		local needsReplace = forceReplace or #oldTools ~= 1
			or currentVisualTier ~= wantedTier or currentVisualVersion ~= 8
		if not needsReplace then return end

		for _, oldTool in ipairs(oldTools) do
			oldTool:Destroy()
		end

		local rebuilt = buildSledgehammer(wantedTier)
		rebuilt.Parent = backpack
		if (forceReplace or wasEquipped) and humanoid and humanoid.Health > 0 then
			humanoid:EquipTool(rebuilt) -- immediate upgrade / saved-tier visual
		end
	end)
end

-- ---------------------------------------------------------
-- Gray-box scene (skipped once a real MallSection exists)
-- ---------------------------------------------------------
local function buildGrayBox(root)
	makePart("Floor", Vector3.new(220, 2, 220), CFrame.new(0, -1, 0),
		Color3.fromRGB(58, 58, 64), Enum.Material.Concrete, root)

	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "SpawnLocation"
	spawn.Size = Vector3.new(6, 1, 6)
	spawn.CFrame = CFrame.new(0, 0.5, 12) * CFrame.Angles(0, math.rad(180), 0)
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Material = Enum.Material.SmoothPlastic
	spawn.Color = Color3.fromRGB(90, 90, 96)
	spawn.Parent = root
	CollectionService:AddTag(spawn, "HeistSpawn")

	-- === Props: LootId x AlarmValue = the greed menu ===
	-- The labeled drywall dummy stays: it's ALSO the demo of the
	-- hand-authored Chunks path (and the HP sponge you tune against).
	buildBreakable("BreakableWall", Vector3.new(18, 11, 1.2),
		CFrame.new(0, 5.5, -8), 8, 5, Config.WALL_HP, "drywall_scrap",
		Config.WALL_COLOR, Config.WALL_MATERIAL, 0, 10, root)

	-- Hero props now come through the same central PropModels catalog
	-- as Hub slots and wing rooms. No duplicate HP/loot/alarm numbers.
	PropModels.SpawnBreakable("DisplayCase", CFrame.new(-13, 0, -4), "Hub", root)
	PropModels.SpawnBreakable("AtmMachine", CFrame.new(13, 0, -4), "Hub", root)

	-- A couple of catalog planters so the test scene reads like a mall.
	PropModels.SpawnHubProp("Plant", CFrame.new(-6, 0, 6), root)
	PropModels.SpawnHubProp("Plant", CFrame.new(7, 0, 7), root)

	-- === Prop slots (run variety): each one re-rolls every run.
	-- Contract: the marker's TOP face is where the prop stands. ===
	local function slot(x, z)
		local marker = makePart("PropSlot", Vector3.new(1.4, 0.2, 1.4),
			CFrame.new(x, 0.1, z), Color3.fromRGB(240, 220, 130), Enum.Material.SmoothPlastic, root)
		marker.Transparency = 0.6 -- visible in edit mode; game hides it
		marker.CanCollide = false
		marker.CanTouch = false
		CollectionService:AddTag(marker, "PropSlot")
		return marker
	end
	slot(0, -18)
	slot(-9, -22)
	slot(9, -22)
	slot(-18, -12)
	slot(18, -12)

	-- First generated room begins beyond this doorway and keeps extending
	-- toward -Z. The real-map contract is identical (tag a doorway Part).
	buildEndlessWingEntrance(root, CFrame.new(0, 0.1, -30))
	buildExtractionZone(root, Vector3.new(10, 0.2, 14))

	-- Mall-flavor dressing around the wall
	local trim = Color3.fromRGB(90, 88, 86)
	makePart("PillarL", Vector3.new(2.2, 13, 2.2), CFrame.new(-10.1, 6.5, -8), trim, Enum.Material.Concrete, root)
	makePart("PillarR", Vector3.new(2.2, 13, 2.2), CFrame.new(10.1, 6.5, -8), trim, Enum.Material.Concrete, root)
	makePart("Lintel", Vector3.new(22.4, 2, 2.2), CFrame.new(0, 12, -8), trim, Enum.Material.Concrete, root)
end

-- ---------------------------------------------------------
-- Build
-- ---------------------------------------------------------
function Setup.Build()
	local old = workspace:FindFirstChild("MallPrototype")
	if old then old:Destroy() end

	local builderMap = workspace:FindFirstChild("MallSection")
	if not builderMap then
		local defaultBaseplate = workspace:FindFirstChild("Baseplate")
		if defaultBaseplate then defaultBaseplate:Destroy() end
		local defaultSpawn = workspace:FindFirstChild("SpawnLocation")
		if defaultSpawn then defaultSpawn:Destroy() end

		local root = Instance.new("Folder")
		root.Name = "MallPrototype"
		buildGrayBox(root)
		root.Parent = workspace
	else
		-- Builder's map active: self-heal the essentials so they can
		-- focus on making stores. (Validator nags about the rest.)
		Log.boot("Setup", "workspace.MallSection found — gray box disabled, self-healing essentials.")

		local spawn = CollectionService:GetTagged("HeistSpawn")[1]
		if not spawn then
			spawn = workspace:FindFirstChildOfClass("SpawnLocation")
			if spawn then
				CollectionService:AddTag(spawn, "HeistSpawn")
				Log.event("Setup", "Auto-tagged your SpawnLocation as HeistSpawn.")
			else
				warn("[MallHeist] No SpawnLocation found — insert one (it'll be auto-tagged).")
			end
		end

		if #CollectionService:GetTagged("EndlessWingEntrance") == 0 then
			warn("[MallHeist] No EndlessWingEntrance in your map — add a thin Part at the doorway into the procedural wing, face it outward, then tag it EndlessWingEntrance. Generated rooms intentionally will not guess their way through a free-model wall.")
		elseif #CollectionService:GetTagged("EndlessWingGate") == 0 then
			warn("[MallHeist] Endless wing is OPEN because no EndlessWingGate is tagged. Add a physical doorway Part tagged EndlessWingGate to make the $2,500 permanent annex unlock active.")
		end

		if #CollectionService:GetTagged("ExtractionZone") == 0 then
			local pos = Vector3.new(10, 0.2, 14)
			if spawn then
				local sp = spawn.CFrame.Position
				pos = Vector3.new(sp.X + 10, 0.3, sp.Z + 6)
			end
			buildExtractionZone(workspace:FindFirstChild("MallSection") or workspace, pos)
			warn("[MallHeist] No ExtractionZone in your map — spawned a temporary one near spawn. Replace it with a real pad in your layout.")
		end
	end

	-- Sledgehammer: issued per-player at their OWNED tier. No
	-- StarterPack copy — CharacterAdded re-issues on every respawn.
	local oldTool = StarterPack:FindFirstChild(Config.TOOL_NAME)
	if oldTool then oldTool:Destroy() end

	local function hookPlayer(player)
		player.CharacterAdded:Connect(function()
			Setup.GiveTool(player)
			Setup.GiveC4(player)
		end)
		Setup.GiveTool(player)
		Setup.GiveC4(player)
	end
	for _, player in ipairs(Players:GetPlayers()) do
		hookPlayer(player)
	end
	if not Setup._listening then
		Setup._listening = true
		Players.PlayerAdded:Connect(hookPlayer)
	end

	Log.boot("Setup", "Setup complete.")
end

return Setup
