-- ============================================================
-- MALL HEIST · Persistent endless wing foundation
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  WingService
--
-- CURRENT MALL = HUB + EXTRACTION. A tagged entrance points outward
-- into a generated chain of rooms. The chain is deliberately PERSISTENT:
-- rooms never recycle behind the player, because lockdown requires the
-- full dangerous sprint back to the original hub/extraction pad.
--
-- A room is generated only when a player reaches the furthest room's
-- exit. On cleanup/reset, the whole RunRooms folder is removed and the
-- first room is rebuilt. The cap is only a runaway-server safety guard.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))

local Modules = script.Parent
local PropModels = require(Modules:WaitForChild("PropModels"))

local WingService = {
	CurrentDepth = 0,
	CurrentLootMultiplier = 1,
}

local ENTRANCE_TAG = "EndlessWingEntrance"
local GATE_TAG = "EndlessWingGate"
local TEMPLATE_FOLDER = "WingRoomTemplates" -- ServerStorage folder, builder-owned art
local ENTRY_MARKER = "WingEntrance"          -- BasePart inside each template
local EXIT_MARKER = "WingExit"               -- BasePart inside each template
local SLOT_MARKER = "WingPropSlot"           -- optional BasePart(s), runtime fills them

local rng = Random.new()
local entrance = nil
local rooms = {} -- ordered: { Model, Depth, EntryCF, ExitCF, BoundsCF, BoundsSize, ExitSign }
local playerDepth = {}     -- [Player] = current room depth (0 = hub)
local playerFurthest = {}  -- [Player] = deepest room reached this run
local playerReturned = {}  -- [Player] = number of room-depth steps walked back
local heistService = nil
local capWarned = false
local useAuthoredTemplates = false
-- No EndlessWingGate tagged? Preserve the old open-access behavior.
-- Add the gate tag in a real hub and ProgressionService controls this.
local accessRequired = false
local accessOpen = true
local missingSetpieceWarnings = {} -- [depth] = true, one useful warning per run

-- Exact authored landmarks. Template authors set SetpieceId and
-- ForcedDepth; the code handles only placement/selection, never art.
local SETPIECES = {
	[Config.SETPIECE_SECURITY_DEPTH] = {
		Id = "SecurityOffice", Name = "SECURITY OFFICE", Color = Color3.fromRGB(120, 190, 255),
	},
	[Config.SETPIECE_VAULT_DEPTH] = {
		Id = "JackpotVault", Name = "JACKPOT VAULT", Color = Color3.fromRGB(255, 214, 96),
	},
	[Config.SETPIECE_ATRIUM_DEPTH] = {
		Id = "GrandAtrium", Name = "GRAND ATRIUM", Color = Color3.fromRGB(210, 150, 255),
	},
}

local function setpieceForDepth(depth)
	return SETPIECES[depth]
end

-- ---------------------------------------------------------
-- Room building primitives
-- ---------------------------------------------------------
local function makePart(parent, name, size, cf, color, material, extra)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	if extra then
		for key, value in pairs(extra) do
			part[key] = value
		end
	end
	part.Parent = parent
	return part
end

local function sign(parent, text, cf, color)
	local host = makePart(parent, "RoomSign", Vector3.new(10, 1.25, 0.18), cf,
		Color3.fromRGB(24, 24, 30), Enum.Material.SmoothPlastic, {
		CanCollide = false, CanQuery = false, CanTouch = false,
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.Parent = host
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.Text = text
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.65
	label.Parent = gui
	return host
end

local function runRoomsFolder()
	local folder = workspace:FindFirstChild("RunRooms")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "RunRooms"
		folder.Parent = workspace
	end
	return folder
end

-- Marker position = doorway center at FLOOR height; marker LookVector =
-- direction into the endless wing. Remove pitch/roll from free models.
local function markerCFrame(marker)
	local look = marker.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.01 then flatLook = Vector3.new(0, 0, -1) end
	local floorPos = marker.Position + Vector3.new(0, marker.Size.Y * 0.5, 0)
	return CFrame.lookAt(floorPos, floorPos + flatLook.Unit)
end

local function normalizeEntrance(marker)
	marker.Transparency = 1
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
end

local function authoredTemplates()
	local folder = ServerStorage:FindFirstChild(TEMPLATE_FOLDER)
	if not folder then return {} end

	local valid = {}
	for _, candidate in ipairs(folder:GetChildren()) do
		if candidate:IsA("Model") then
			local entry = candidate:FindFirstChild(ENTRY_MARKER, true)
			local exit = candidate:FindFirstChild(EXIT_MARKER, true)
			if entry and entry:IsA("BasePart") and exit and exit:IsA("BasePart") then
				table.insert(valid, candidate)
			else
				warn(("[MallHeist] Wing template '%s' skipped — needs BaseParts named %s and %s."):format(
					candidate.Name, ENTRY_MARKER, EXIT_MARKER))
			end
		end
	end
	return valid
end

-- ---------------------------------------------------------
-- Depth math (PROP DATA lives in PropModels' central catalog)
-- ---------------------------------------------------------
local function isJackpotDepth(depth)
	return depth > 0 and depth % Config.DEPTH_JACKPOT_INTERVAL == 0
end

local function lootMultiplierForDepth(depth)
	return 1 + math.max(0, depth - 1) * Config.DEPTH_LOOT_MULT_PER_ROOM
end

-- Room-template selection belongs here (room progression), whereas
-- PropModels owns every prop definition/pool. Setpieces reserve their
-- exact depth; normal authored templates are weighted by MinDepth/Weight.
local function pickAuthoredTemplate(depth)
	local all = authoredTemplates()
	if #all == 0 then return nil, nil end

	local plannedSetpiece = setpieceForDepth(depth)
	if plannedSetpiece then
		local candidates = {}
		for _, template in ipairs(all) do
			local setpieceId = template:GetAttribute("SetpieceId")
			local forcedDepth = template:GetAttribute("ForcedDepth")
			if setpieceId == plannedSetpiece.Id or forcedDepth == depth then
				table.insert(candidates, template)
			end
		end
		if #candidates > 0 then
			return candidates[rng:NextInteger(1, #candidates)], plannedSetpiece
		end
		if not missingSetpieceWarnings[depth] then
			missingSetpieceWarnings[depth] = true
			warn(("[MallHeist] Depth %d wants %s, but no WingRoomTemplate has SetpieceId='%s' (and ForcedDepth=%d). Using a normal room until you add it."):format(
				depth, plannedSetpiece.Name, plannedSetpiece.Id, depth))
		end
	end

	local eligible, fallback = {}, {}
	for _, template in ipairs(all) do
		local minDepth = math.max(1, math.floor(template:GetAttribute("MinDepth") or 1))
		local reserved = template:GetAttribute("SetpieceId") ~= nil
			or template:GetAttribute("ForcedDepth") ~= nil
		if not reserved then
			table.insert(fallback, template)
			if minDepth <= depth then table.insert(eligible, template) end
		end
	end
	if #eligible == 0 then eligible = fallback end
	if #eligible == 0 then eligible = all end -- authoring mistake fallback: never dead-end

	local totalWeight = 0
	for _, template in ipairs(eligible) do
		totalWeight += math.max(0.01, template:GetAttribute("Weight") or 1)
	end
	local roll = rng:NextNumber() * totalWeight
	for _, template in ipairs(eligible) do
		roll -= math.max(0.01, template:GetAttribute("Weight") or 1)
		if roll <= 0 then return template, nil end
	end
	return eligible[#eligible], nil
end

-- ---------------------------------------------------------
-- Authored template chain (the real visual solution)
-- ---------------------------------------------------------
local function makeExitStrip(parent, exitCF, depth, color)
	local strip = makePart(parent, "NextWingStrip", Vector3.new(24, 0.08, 0.9),
		exitCF * CFrame.new(0, 0.06, 0.7), color or Color3.fromRGB(130, 205, 255), Enum.Material.Neon,
		{ CanCollide = false, CanQuery = false, CanTouch = false })
	strip:SetAttribute("WingDepth", depth)
end

-- Only the deepest room owns this sign. It makes the next chunk a
-- conscious greed choice, and disappears from the old exit once more
-- mall gets generated beyond it.
local function makeExitPrompt(parent, exitCF, currentDepth)
	local nextDepth = currentDepth + 1
	local nextMult = lootMultiplierForDepth(nextDepth)
	local nextSetpiece = setpieceForDepth(nextDepth)
	local jackpot = isJackpotDepth(nextDepth)
	local host = makePart(parent, "DeeperPrompt", Vector3.new(1, 1, 1),
		exitCF * CFrame.new(0, 4.5, 1.4), Color3.new(1, 1, 1), Enum.Material.SmoothPlastic,
		{ Transparency = 1, CanCollide = false, CanQuery = false, CanTouch = false })
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(270, 58)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 1.2, 0)
	gui.AlwaysOnTop = true
	gui.MaxDistance = 90
	gui.Parent = host
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.RichText = true
	label.TextStrokeTransparency = 0.5
	if nextSetpiece then
		label.TextColor3 = nextSetpiece.Color
		label.Text = ("<b>%s →</b>\nDEPTH %02d  ·  ×%.2f LOOT"):format(
			nextSetpiece.Name, nextDepth, nextMult)
	elseif jackpot then
		label.TextColor3 = Color3.fromRGB(255, 214, 96)
		label.Text = ("<b>JACKPOT FLOOR →</b>\nDEPTH %02d  ·  ×%.2f LOOT"):format(nextDepth, nextMult)
	else
		label.TextColor3 = Color3.fromRGB(155, 220, 255)
		label.Text = ("DEEPER WING →\nDEPTH %02d  ·  ×%.2f LOOT"):format(nextDepth, nextMult)
	end
	label.Parent = gui
	return host
end

local function buildAuthoredRoom(depth, entryCF)
	local sourceTemplate, setpiece = pickAuthoredTemplate(depth)
	if not sourceTemplate then return nil end

	local clone = sourceTemplate:Clone()
	clone.Name = ("WingRoom_%02d_%s"):format(depth, clone.Name)
	clone.Parent = runRoomsFolder()

	local entry = clone:FindFirstChild(ENTRY_MARKER, true)
	local exit = clone:FindFirstChild(EXIT_MARKER, true)
	if not entry or not exit or not entry:IsA("BasePart") or not exit:IsA("BasePart") then
		clone:Destroy()
		return nil -- template was changed after the preflight; fail cleanly
	end

	-- Align the template's designated entrance exactly to the previous
	-- exit. This preserves the creator's mall art, floors, and scale.
	local delta = entryCF * entry.CFrame:Inverse()
	clone:PivotTo(delta * clone:GetPivot())
	entry = clone:FindFirstChild(ENTRY_MARKER, true)
	exit = clone:FindFirstChild(EXIT_MARKER, true)

	local lootMultiplier = lootMultiplierForDepth(depth)
	local alarmMultiplier = 1 + (depth - 1) * Config.DEPTH_ALARM_MULT_PER_ROOM
	local roomTheme = clone:GetAttribute("RoomTheme") or "Concourse"
	clone:SetAttribute("WingDepth", depth)
	clone:SetAttribute("RoomTheme", roomTheme)
	clone:SetAttribute("LootMultiplier", lootMultiplier)
	clone:SetAttribute("SetpieceId", setpiece and setpiece.Id or nil)
	clone:SetAttribute("IsSetpiece", setpiece ~= nil)

	-- The markers are contracts for the generator, never visible geometry.
	normalizeEntrance(entry)
	normalizeEntrance(exit)

	-- Optional authored slots receive catalog props. Do NOT tag stored
	-- templates BreakableWall: WingPropSlot is the runtime-only route.
	local jackpotPending = isJackpotDepth(depth)
	for _, slot in ipairs(clone:GetDescendants()) do
		if slot:IsA("BasePart") and slot.Name == SLOT_MARKER then
			local baseCF = slot.CFrame * CFrame.new(0, slot.Size.Y * 0.5, 0)
			normalizeEntrance(slot)
			local propId = jackpotPending and PropModels.JackpotId
				or PropModels.PickWingId(roomTheme, depth, rng)
			PropModels.SpawnWingProp(propId, baseCF, clone, depth)
			jackpotPending = false
		end
	end
	if jackpotPending then
		warn(("[MallHeist] Depth %d is a jackpot floor but template '%s' has no WingPropSlot — add one so its guaranteed ATM can spawn."):format(depth, clone.Name))
	end

	-- If the template contains custom tagged breakables, preserve them
	-- but apply the same depth economics once cloned into Workspace.
	for _, instance in ipairs(clone:GetDescendants()) do
		if CollectionService:HasTag(instance, "BreakableWall") and not instance:GetAttribute("DynamicProp") then
			instance:SetAttribute("WingDepth", depth)
			instance:SetAttribute("LootMultiplier", lootMultiplier)
			local baseAlarm = instance:GetAttribute("AlarmValue") or Config.ALARM_PER_BREAK
			-- Same bugfix as PropModels.SpawnWingProp: no max(1)/floor, or
			-- every template breakable quietly becomes >= 1 alarm and the
			-- builder's authored values stop mattering.
			instance:SetAttribute("AlarmValue", baseAlarm * alarmMultiplier)
		end
	end

	-- Let the voxel layer tag this room's structure as chippable. Runs
	-- AFTER props are placed so it sees the finished room. pcall'd
	-- because the voxel module is optional.
	do
		local ok, VoxelService = pcall(function()
			return require(Modules:WaitForChild("VoxelService"))
		end)
		if ok and VoxelService then VoxelService.RegisterModel(clone) end
	end

	makeExitStrip(clone, exit.CFrame, depth)
	local boundsCF, boundsSize = clone:GetBoundingBox()

	-- Security camera. This block MUST live here as well as in the
	-- gray-box buildRoom: authored templates are the real path once a
	-- creator adds WingRoomTemplates, and a camera that only spawns in
	-- the fallback is a camera nobody ever sees.
	--
	-- Two placement modes:
	--   1. Authored — a BasePart named CameraMount in the template.
	--      The builder chose the spot and the facing; we honour it.
	--   2. Derived — no marker, so mount high on the entry wall off to
	--      one side, aimed at the exit. Uses the room's real bounding
	--      box rather than Config.WING_ROOM_* because an authored room
	--      can be any size.
	if Config.CAMERA_ENABLED and depth >= Config.CAMERA_MIN_DEPTH
		and rng:NextNumber() < Config.CAMERA_ROOM_CHANCE then
		local okCam, cameraService = pcall(function()
			return require(Modules:WaitForChild("CameraService"))
		end)
		if okCam and cameraService then
			local mountCF
			local marker = clone:FindFirstChild("CameraMount", true)
			if marker and marker:IsA("BasePart") then
				mountCF = marker.CFrame
				marker.Transparency = 1
				marker.CanCollide = false
				marker.CanQuery = false
				marker.CanTouch = false
			else
				-- Derive from bounds. Look from the entry end toward the
				-- exit end so the cone covers the route you must walk.
				local halfX = boundsSize.X * 0.5
				local halfY = boundsSize.Y * 0.5
				local side = (rng:NextInteger(0, 1) == 0) and -1 or 1
				local lookFrom = entry.CFrame.Position
					+ Vector3.new(0, math.max(boundsSize.Y - 4, 4), 0)
				-- Nudge toward a side wall so one lane stays huggable.
				local rightVec = (exit.CFrame.Position - entry.CFrame.Position).Unit
					:Cross(Vector3.new(0, 1, 0))
				if rightVec.Magnitude > 0.01 then
					lookFrom = lookFrom + rightVec.Unit * (side * math.max(halfX - 2, 0))
				end
				local lookAt = exit.CFrame.Position + Vector3.new(0, math.min(halfY, 5), 0)
				if (lookAt - lookFrom).Magnitude > 0.5 then
					mountCF = CFrame.lookAt(lookFrom, lookAt)
				end
			end
			if mountCF then
				cameraService.Spawn(clone, mountCF)
			end
		end
	end

	local exitSign = makeExitPrompt(clone, exit.CFrame, depth)
	return { Model = clone, Depth = depth, EntryCF = entry.CFrame, ExitCF = exit.CFrame,
		ExitWidth = math.max(exit.Size.X, 24), BoundsCF = boundsCF, BoundsSize = boundsSize,
		ExitSign = exitSign, Setpiece = setpiece }
end

local ROOM_TEMPLATES = {
	{
		Name = "SERVICE HALL",
		Floor = Color3.fromRGB(58, 62, 70),
		Wall = Color3.fromRGB(42, 48, 58),
		Accent = Color3.fromRGB(92, 170, 255),
		PropOffsets = { Vector3.new(-9, 0, 10), Vector3.new(9, 0, 7), Vector3.new(-8, 0, -6) },
	},
	{
		Name = "FOOD COURT CUT-THROUGH",
		Floor = Color3.fromRGB(72, 62, 54),
		Wall = Color3.fromRGB(66, 48, 43),
		Accent = Color3.fromRGB(255, 174, 80),
		PropOffsets = { Vector3.new(-9, 0, 9), Vector3.new(8, 0, 3), Vector3.new(-7, 0, -8), Vector3.new(9, 0, -10) },
	},
	{
		Name = "ELECTRONICS ANNEX",
		Floor = Color3.fromRGB(49, 48, 67),
		Wall = Color3.fromRGB(39, 36, 58),
		Accent = Color3.fromRGB(210, 110, 255),
		PropOffsets = { Vector3.new(-9, 0, 10), Vector3.new(8, 0, 8), Vector3.new(-8, 0, -4), Vector3.new(8, 0, -9) },
	},
}

local function buildRoom(depth, entryCF)
	local template = ROOM_TEMPLATES[rng:NextInteger(1, #ROOM_TEMPLATES)]
	local width, length, height = Config.WING_ROOM_WIDTH, Config.WING_ROOM_LENGTH, Config.WING_ROOM_HEIGHT
	-- Center is half a room forward from the incoming doorway.
	local roomCF = entryCF * CFrame.new(0, 0, -length * 0.5)
	local model = Instance.new("Model")
	local compactTemplateName = (template.Name:gsub(" ", ""))
	model.Name = ("WingRoom_%02d_%s"):format(depth, compactTemplateName)
	model:SetAttribute("WingDepth", depth)
	model:SetAttribute("LootMultiplier", lootMultiplierForDepth(depth))
	model.Parent = runRoomsFolder()

	-- Hall shell: no walls at either end. Backtracking through exactly
	-- the same rooms is always physically possible.
	makePart(model, "Floor", Vector3.new(width, 2, length), roomCF * CFrame.new(0, -1, 0),
		template.Floor, Enum.Material.Concrete)
	makePart(model, "Ceiling", Vector3.new(width, 1, length), roomCF * CFrame.new(0, height, 0),
		Color3.fromRGB(20, 21, 26), Enum.Material.SmoothPlastic)
	for _, x in ipairs({ -width * 0.5, width * 0.5 }) do
		makePart(model, "SideWall", Vector3.new(1.2, height, length), roomCF * CFrame.new(x, height * 0.5, 0),
			template.Wall, Enum.Material.Concrete)
	end

	-- Open doorway framing at entry and unexplored exit.
	for _, z in ipairs({ length * 0.5, -length * 0.5 }) do
		for _, x in ipairs({ -width * 0.5 + 1.8, width * 0.5 - 1.8 }) do
			makePart(model, "DoorFrame", Vector3.new(1.1, height, 1.1), roomCF * CFrame.new(x, height * 0.5, z),
				template.Accent:Lerp(Color3.new(0, 0, 0), 0.5), Enum.Material.Metal)
		end
		makePart(model, "DoorHeader", Vector3.new(width - 3.6, 0.75, 1.1), roomCF * CFrame.new(0, height - 0.4, z),
			template.Accent, Enum.Material.Neon, { CanCollide = false })
	end

	-- Store bays + overhead lights sell this as a mall, not a bare tunnel.
	for _, z in ipairs({ 10, -5 }) do
		for _, x in ipairs({ -width * 0.5 + 1.0, width * 0.5 - 1.0 }) do
			makePart(model, "StoreBay", Vector3.new(0.12, 6, 12), roomCF * CFrame.new(x, 4, z),
				template.Accent:Lerp(template.Wall, 0.6), Enum.Material.SmoothPlastic, { CanCollide = false })
		end
	end
	for _, z in ipairs({ 14, 0, -14 }) do
		makePart(model, "CeilingLight", Vector3.new(width * 0.58, 0.12, 0.45), roomCF * CFrame.new(0, height - 0.8, z),
			Color3.fromRGB(235, 240, 255), Enum.Material.Neon, { CanCollide = false })
	end

	sign(model, ("DEPTH %02d  ·  %s"):format(depth, template.Name),
		roomCF * CFrame.new(0, height - 2.1, length * 0.5 - 0.7), template.Accent)

	local jackpotPending = isJackpotDepth(depth)
	for _, offset in ipairs(template.PropOffsets) do
		local propId = jackpotPending and PropModels.JackpotId
			or PropModels.PickWingId("Concourse", depth, rng)
		PropModels.SpawnWingProp(propId, roomCF * CFrame.new(offset), model, depth)
		jackpotPending = false
	end

	-- Only the furthest room's exit generates. The floor strip makes the
	-- next threshold readable without using an extraction-style beacon.
	local exitCF = roomCF * CFrame.new(0, 0, -length * 0.5)
	local strip = makePart(model, "NextWingStrip", Vector3.new(width - 5, 0.08, 0.9),
		exitCF * CFrame.new(0, 0.06, 0.65), template.Accent, Enum.Material.Neon,
		{ CanCollide = false, CanQuery = false, CanTouch = false })
	strip:SetAttribute("WingDepth", depth)

	local exitZone = makePart(model, "RoomExit", Vector3.new(width - 5, 9, 3), exitCF * CFrame.new(0, 4.5, 0.8),
		Color3.new(1, 1, 1), Enum.Material.SmoothPlastic,
		{ Transparency = 1, CanCollide = false, CanQuery = false, CanTouch = false })
	exitZone:SetAttribute("WingDepth", depth)

	-- Security camera, mounted high on the entry wall looking down the
	-- room toward the exit — i.e. it watches the path you must take.
	-- Skipped at CAMERA_MIN_DEPTH and below so the first room is never a
	-- tutorial ambush, and rolled per-room so routes stay unpredictable.
	if Config.CAMERA_ENABLED and depth >= Config.CAMERA_MIN_DEPTH
		and rng:NextNumber() < Config.CAMERA_ROOM_CHANCE then
		local okCam, cameraService = pcall(function()
			return require(Modules:WaitForChild("CameraService"))
		end)
		if okCam and cameraService then
			-- Offset to one side so the cone leaves a hugging lane along
			-- the opposite wall. A dead-centre camera would make the
			-- whole corridor uniformly hostile, which is not a decision.
			local side = (rng:NextInteger(0, 1) == 0) and -1 or 1
			local mountCF = roomCF
				* CFrame.new(side * (width * 0.5 - 1.5), height - 2.5, length * 0.5 - 2)
				* CFrame.Angles(0, side < 0 and -0.35 or 0.35, 0)
			cameraService.Spawn(model, mountCF)
		end
	end

	local boundsCF, boundsSize = model:GetBoundingBox()
	local exitSign = makeExitPrompt(model, exitCF, depth)
	return { Model = model, Depth = depth, EntryCF = entryCF, ExitCF = exitCF,
		ExitWidth = width, BoundsCF = boundsCF, BoundsSize = boundsSize, ExitSign = exitSign }
end

local function buildNextRoom(depth, entryCF)
	if useAuthoredTemplates then
		return buildAuthoredRoom(depth, entryCF)
	end
	-- Gray-box/demo fallback only. A real MallSection intentionally
	-- uses authored chunks so code corridors never clash with its art.
	return buildRoom(depth, entryCF)
end

-- ---------------------------------------------------------
-- Per-player depth / return tracking
-- ---------------------------------------------------------
local function roomAt(position)
	local found = nil
	for _, room in ipairs(rooms) do
		if room.BoundsCF and room.BoundsSize and room.Model.Parent then
			local localPos = room.BoundsCF:PointToObjectSpace(position)
			local half = room.BoundsSize * 0.5
			if math.abs(localPos.X) <= half.X + 2
				and math.abs(localPos.Z) <= half.Z + 2
				and math.abs(localPos.Y) <= half.Y + 10 then
				-- Doorway bounds may overlap by a couple studs: prefer the
				-- deeper valid room so crossing forward reads immediately.
				if not found or room.Depth > found.Depth then found = room end
			end
		end
	end
	return found
end

local function updatePlayerDepth(player)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then return false end
	local room = roomAt(root.Position)
	local nextDepth = room and room.Depth or 0
	local previousDepth = playerDepth[player] or 0
	if nextDepth == previousDepth then return false end

	if nextDepth < previousDepth then
		playerReturned[player] = (playerReturned[player] or 0) + (previousDepth - nextDepth)
	end
	playerDepth[player] = nextDepth
	playerFurthest[player] = math.max(playerFurthest[player] or 0, nextDepth)
	return true
end

function WingService.GetPlayerState(player)
	local depth = playerDepth[player] or 0
	return {
		CurrentDepth = depth,
		HomeRooms = depth,
		FurthestDepth = playerFurthest[player] or 0,
		RoomsReturned = playerReturned[player] or 0,
		LootMultiplier = lootMultiplierForDepth(math.max(1, depth)),
		GeneratedDepth = WingService.CurrentDepth,
		AccessOpen = accessOpen,
		AccessRequired = accessRequired,
	}
end

-- ProgressionService owns the purchase; WingService owns whether live
-- room generation is permitted. Opening the gate creates room 1 now.
function WingService.SetAccess(open)
	accessOpen = (open == true) or not accessRequired
	WingService.ResetRun()
end

function WingService.IsAccessOpen()
	return accessOpen
end

-- ---------------------------------------------------------
-- Public lifecycle
-- ---------------------------------------------------------
local function clearRooms()
	local folder = workspace:FindFirstChild("RunRooms")
	if folder then folder:ClearAllChildren() end
	table.clear(rooms)
	table.clear(playerDepth)
	table.clear(playerFurthest)
	table.clear(playerReturned)
	WingService.CurrentDepth = 0
	WingService.CurrentLootMultiplier = 1
	table.clear(missingSetpieceWarnings)
	capWarned = false
end

function WingService.ResetRun()
	clearRooms()
	if accessRequired and not accessOpen then
		if heistService then heistService.RefreshState() end
		Log.event("Wing", "Endless annex locked — unlock EndlessWingGate to generate rooms.")
		return
	end
	if not entrance or not entrance.Parent then
		entrance = CollectionService:GetTagged(ENTRANCE_TAG)[1]
	end
	if not entrance or not entrance:IsA("BasePart") then
		warn("[MallHeist] No EndlessWingEntrance marker — generated wing is idle. Tag a thin doorway part with EndlessWingEntrance.")
		return
	end

	normalizeEntrance(entrance)
	local templates = authoredTemplates()
	useAuthoredTemplates = #templates > 0
	if not useAuthoredTemplates and workspace:FindFirstChild("MallSection") then
		warn("[MallHeist] Your map has no valid ServerStorage.WingRoomTemplates yet — generated wing is paused instead of attaching tiny code corridors to your mall. Add template Models with WingEntrance + WingExit markers.")
		return
	end

	local firstRoom = buildNextRoom(1, markerCFrame(entrance))
	if not firstRoom then
		warn("[MallHeist] Could not build wing room 1 — check your template markers.")
		return
	end
	table.insert(rooms, firstRoom)
	WingService.CurrentDepth = 1
	WingService.CurrentLootMultiplier = 1
	if heistService then heistService.RefreshState() end
	Log.boot("Wing", ("Endless wing armed: persistent room 1 spawned (%s mode)."):format(
		useAuthoredTemplates and "authored template" or "gray-box fallback"))
end

local function spawnNextRoom()
	if #rooms >= Config.WING_MAX_ROOMS then
		if not capWarned then
			capWarned = true
			warn(("[MallHeist] Endless wing reached its %d-room emergency cap. Rooms are NOT recycled; reset the run to begin a new chain."):format(Config.WING_MAX_ROOMS))
		end
		return
	end
	local prior = rooms[#rooms]
	if not prior or not prior.Model.Parent then return end
	local nextRoom = buildNextRoom(#rooms + 1, prior.ExitCF)
	if not nextRoom then
		warn("[MallHeist] Next wing room could not be built — template contract changed mid-run.")
		return
	end
	if prior.ExitSign and prior.ExitSign.Parent then prior.ExitSign:Destroy() end
	prior.ExitSign = nil
	table.insert(rooms, nextRoom)
	WingService.CurrentDepth = nextRoom.Depth
	WingService.CurrentLootMultiplier = lootMultiplierForDepth(nextRoom.Depth)
	if heistService then heistService.RefreshState() end
	Log.verbose("Wing", ("Wing extended: depth %d%s (loot x%.2f)"):format(
		nextRoom.Depth,
		nextRoom.Setpiece and (" · " .. nextRoom.Setpiece.Name) or "",
		WingService.CurrentLootMultiplier))
end

function WingService.Init()
	-- Required only after HeistService has completed loading: no circular
	-- require at module top, and WingService can force a HUD state refresh.
	heistService = require(Modules:WaitForChild("HeistService"))
	entrance = CollectionService:GetTagged(ENTRANCE_TAG)[1]
	accessRequired = #CollectionService:GetTagged(GATE_TAG) > 0
	accessOpen = not accessRequired
	WingService.ResetRun()

	CollectionService:GetInstanceAddedSignal(ENTRANCE_TAG):Connect(function(instance)
		if instance:IsA("BasePart") and (not entrance or not entrance.Parent) then
			entrance = instance
			WingService.ResetRun()
		end
	end)
	CollectionService:GetInstanceAddedSignal(GATE_TAG):Connect(function()
		-- Hot-added gate in Studio/testing: close access until its owner
		-- unlocks it through ProgressionService.
		accessRequired = true
		accessOpen = false
		WingService.ResetRun()
	end)

	Players.PlayerRemoving:Connect(function(player)
		playerDepth[player] = nil
		playerFurthest[player] = nil
		playerReturned[player] = nil
	end)

	-- Proximity checks beat Touched here: a player can run/teleport across
	-- a threshold, and this reliably spawns exactly ONE new persistent room.
	RunService.Heartbeat:Connect(function()
		local depthChanged = false
		for _, player in ipairs(Players:GetPlayers()) do
			depthChanged = updatePlayerDepth(player) or depthChanged
		end
		if depthChanged and heistService then heistService.RefreshState() end

		if #rooms == 0 or #rooms >= Config.WING_MAX_ROOMS then return end
		if heistService and heistService.GetPhase() == "Result" then return end
		local lastRoom = rooms[#rooms]
		if not lastRoom or not lastRoom.Model.Parent then return end

		for _, player in ipairs(Players:GetPlayers()) do
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if root then
				local localPos = lastRoom.ExitCF:PointToObjectSpace(root.Position)
				-- Preload the next large mall chunk before the player reaches
				-- its doorway; no more room appearing in their face.
				if math.abs(localPos.X) <= (lastRoom.ExitWidth or Config.WING_ROOM_WIDTH) * 0.48
					and math.abs(localPos.Z) <= Config.WING_PRELOAD_DISTANCE
					and math.abs(localPos.Y) <= 10 then
					spawnNextRoom()
					break
				end
			end
		end
	end)

	Log.boot("Wing", "WingService ready (persistent procedural room chain).")
end

return WingService
