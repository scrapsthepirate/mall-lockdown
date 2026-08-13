-- ============================================================
-- MALL LOCKDOWN · Swing hitbox visualizer (DEBUG TOOL)
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  HitboxVisualizer
--
-- Draws the EXACT box the server tested for each swing, so REACH,
-- HIT_BOX_WIDTH and HIT_BOX_HEIGHT can be tuned by eye instead of guessed.
--
--   GREEN wireframe = hit a breakable prop
--   GOLD  wireframe = chipped plain structure (voxel carve)
--   RED   wireframe = missed everything
--   BLUE  sphere    = the voxel carve volume, where destruction applied
--
-- WHY SERVER-DRIVEN: the box is sent from CombatServer after the hit test
-- runs, so what you see is literally what was evaluated. Recomputing it
-- on the client would look right while silently disagreeing with the
-- server — the worst possible outcome for a debugging tool.
--
-- Toggle live with Config.DEBUG_HITBOX_KEY (default F2). The server gate
-- Config.DEBUG_SHOW_HITBOX still has to be on for anything to send.
--
-- SHIPPING: set Config.DEBUG_SHOW_HITBOX = false. This script then costs
-- nothing (the server never fires the remote) and can stay in place.
-- ============================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local player = Players.LocalPlayer
local enabled = true -- local toggle; the server gate is separate

local COLORS = {
	hit  = Color3.fromRGB(90, 240, 120),
	chip = Color3.fromRGB(255, 200, 90),
	miss = Color3.fromRGB(255, 90, 90),
}

-- Everything lives under one folder so it's trivially clearable and
-- never gets confused with real game geometry.
local function bin()
	local camera = workspace.CurrentCamera
	local folder = camera:FindFirstChild("HitboxDebug")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "HitboxDebug"
		folder.Parent = camera
	end
	return folder
end

-- Parented to CurrentCamera so these are purely local: they never
-- replicate, never collide, and can't be hit by the player's own swing.
local function makeAdornPart(cframe, size)
	local part = Instance.new("Part")
	part.Size = size
	part.CFrame = cframe
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1 -- the adornment does the drawing, not the part
	part.Parent = bin()
	return part
end

local function drawBox(cframe, size, color, duration)
	local host = makeAdornPart(cframe, size)

	-- SelectionBox gives clean wireframe edges. A translucent solid part
	-- would obscure the very geometry you're trying to line the box up
	-- against, which defeats the purpose.
	local box = Instance.new("SelectionBox")
	box.Adornee = host
	box.Color3 = color
	box.LineThickness = 0.06
	box.SurfaceColor3 = color
	box.SurfaceTransparency = 0.88 -- faint fill for depth reading
	box.Transparency = 0
	box.Parent = host

	-- Fade both the lines and the fill, then clean up.
	TweenService:Create(box, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Transparency = 1,
		SurfaceTransparency = 1,
	}):Play()

	Debris:AddItem(host, duration + 0.1)
	return host
end

-- The carve volume is a BOX, not a sphere.
--
-- The module's engulf() reduces a Ball hitbox to half-extents and then
-- Intersect() slices the wall along three axis-aligned plane pairs, so
-- the region actually removed is an axis-aligned box. The ball shape
-- only narrows which walls get found, not what gets carved. Drawing a
-- sphere made the visualizer disagree with the real result.
--
-- The server sends the finished CFrame+Size (already GridLock-rounded
-- and CutoutSize-scaled), so this just draws what it's given.
local function drawCarve(cframe, size, duration)
	local host = makeAdornPart(cframe, size)

	local box = Instance.new("SelectionBox")
	box.Adornee = host
	box.Color3 = Color3.fromRGB(110, 200, 255)
	box.LineThickness = 0.05
	box.SurfaceColor3 = Color3.fromRGB(110, 200, 255)
	box.SurfaceTransparency = 0.7
	box.Transparency = 0.15
	box.Parent = host

	TweenService:Create(box, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Transparency = 1,
		SurfaceTransparency = 1,
	}):Play()

	Debris:AddItem(host, duration + 0.1)
	return host
end

-- Small on-screen readout so you can see the live numbers while tuning
-- without alt-tabbing to Config.
local gui = Instance.new("ScreenGui")
gui.Name = "HitboxDebugUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 100
gui.Enabled = false
gui.Parent = player:WaitForChild("PlayerGui")

local label = Instance.new("TextLabel")
label.AnchorPoint = Vector2.new(0, 1)
label.Position = UDim2.new(0, 12, 1, -12)
label.Size = UDim2.new(0, 300, 0, 66)
label.BackgroundColor3 = Color3.fromRGB(12, 12, 16)
label.BackgroundTransparency = 0.25
label.BorderSizePixel = 0
label.Font = Enum.Font.Code
label.TextSize = 13
label.TextColor3 = Color3.fromRGB(180, 255, 190)
label.TextXAlignment = Enum.TextXAlignment.Left
label.TextYAlignment = Enum.TextYAlignment.Top
label.Text = ""
label.Parent = gui

local padding = Instance.new("UIPadding")
padding.PaddingLeft = UDim.new(0, 8)
padding.PaddingTop = UDim.new(0, 6)
padding.Parent = label

local counts = { hit = 0, chip = 0, miss = 0 }
local lastCarveSize = nil -- declared before refreshLabel reads it

local function refreshLabel(lastResult)
	local total = counts.hit + counts.chip + counts.miss
	local accuracy = total > 0 and ((counts.hit + counts.chip) / total * 100) or 0
	-- Show the ACTUAL carve size, which is usually not radius*2: GridLock
	-- rounds it to whole studs and CutoutSize scales it.
	local carveText = lastCarveSize
		and ("%.0f x %.0f x %.0f"):format(lastCarveSize.X, lastCarveSize.Y, lastCarveSize.Z)
		or "none (chunk-swap)"
	label.Text = ("HITBOX DEBUG  [%s to toggle]\nreach %.0f  box %.0f x %.0f\nhit %d   chip %d   miss %d   (%.0f%% connect)\nlast: %s   carve: %s")
		:format(
			Config.DEBUG_HITBOX_KEY and Config.DEBUG_HITBOX_KEY.Name or "n/a",
			Config.REACH, Config.HIT_BOX_WIDTH, Config.HIT_BOX_HEIGHT,
			counts.hit, counts.chip, counts.miss, accuracy,
			lastResult or "-", carveText)
	label.TextColor3 = COLORS[lastResult] or Color3.fromRGB(200, 200, 210)
end

Remotes.Get(Remotes.DEBUG_HITBOX).OnClientEvent:Connect(function(cframe, size, result, carveCF, carveSize)
	if not enabled then return end
	if typeof(cframe) ~= "CFrame" or typeof(size) ~= "Vector3" then return end

	gui.Enabled = true
	local duration = Config.DEBUG_HITBOX_DURATION or 1.5
	drawBox(cframe, size, COLORS[result] or COLORS.miss, duration)

	-- carveCF is nil when no carve happened (a killing blow uses the
	-- chunk-swap instead), so nothing is drawn and the readout says so.
	if Config.DEBUG_SHOW_CARVE and typeof(carveCF) == "CFrame" and typeof(carveSize) == "Vector3" then
		drawCarve(carveCF, carveSize, duration)
		lastCarveSize = carveSize
	else
		lastCarveSize = nil
	end

	if counts[result] then counts[result] += 1 end
	refreshLabel(result)
end)

if Config.DEBUG_HITBOX_KEY then
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then return end -- don't steal the key while typing
		if input.KeyCode ~= Config.DEBUG_HITBOX_KEY then return end
		enabled = not enabled
		gui.Enabled = enabled
		if not enabled then
			bin():ClearAllChildren()
		else
			refreshLabel(nil)
		end
		print(("[MallLockdown] Hitbox visualizer %s"):format(enabled and "ON" or "OFF"))
	end)
end

-- One-time hint, only when the server gate is actually on.
if Config.DEBUG_SHOW_HITBOX then
	print(("[MallLockdown] Hitbox visualizer active — press %s to toggle."):format(
		Config.DEBUG_HITBOX_KEY and Config.DEBUG_HITBOX_KEY.Name or "n/a"))
end
