-- ============================================================
-- MALL LOCKDOWN · Prop value tags
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  PropLabels
--
-- Shows what a prop is worth BEFORE you swing at it.
--
-- WHY THIS MATTERS HERE SPECIFICALLY: every swing spends alarm budget.
-- "Which prop do I hit" was already a real decision — the player just
-- had no information to make it with, so every shelf looked identical
-- and the whole risk system was invisible. A visible expected value and
-- rarity turns the alarm meter into actual strategy.
--
-- ── ENTIRELY CLIENT-SIDE, AND THAT'S SAFE ──
-- The server already replicates the LootId attribute, and LootTables is
-- a shared module, so the client can derive the label with no new remote
-- and no server cost. Nothing here can influence a payout: the actual
-- roll happens server-side in LootService and this never sends anything.
-- Worst case a cheater reads values they could have read in the module
-- anyway.
--
-- ── PERFORMANCE ──
-- A mall can hold hundreds of props. Three rules keep this cheap:
--   1. ONE BillboardGui per prop, created lazily the first time it comes
--      near, never per-frame.
--   2. MaxDistance culls rendering natively — no manual distance loop.
--   3. The scan is throttled and only walks tagged instances, not the
--      whole workspace.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LootTables = require(Shared:WaitForChild("LootTables"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))

local player = Players.LocalPlayer

-- NO VALUE GATE.
--
-- This used to skip props under a cash threshold, which is why the
-- vending machine had no tag: food_court is only ~$11 expected, below
-- the old $24 cutoff. Now that the tag shows RARITY rather than a
-- number, hiding cheap props makes no sense — "COMMON" is exactly the
-- information a player wants about a vending machine, and a prop with
-- no tag at all is indistinguishable from a prop the system missed.
--
-- Every breakable with a real loot table gets a badge.

-- Rendering distance. Past this the BillboardGui isn't drawn at all
-- (engine-level cull, costs us nothing).
local LABEL_DISTANCE = 78

-- How often we look for newly streamed-in props.
local SCAN_INTERVAL = 1.0

local tagged = {}   -- [instance] = BillboardGui

local function bodyOf(instance)
	if instance:IsA("BasePart") then return instance end
	if instance:IsA("Model") then
		return instance.PrimaryPart or instance:FindFirstChildWhichIsA("BasePart")
	end
	return nil
end

local function makeLabel(instance)
	local lootId = instance:GetAttribute("LootId")
	if not lootId or lootId == "none" then return nil end

	local summary = LootTables.PropSummary(lootId)
	if not summary then return nil end

	local body = bodyOf(instance)
	if not body then return nil end

	local gui = Instance.new("BillboardGui")
	gui.Name = "RarityTag"
	gui.Size = UDim2.fromOffset(150, 30)
	gui.StudsOffsetWorldSpace = Vector3.new(0, body.Size.Y * 0.5 + 1.8, 0)
	gui.MaxDistance = LABEL_DISTANCE
	gui.AlwaysOnTop = false -- respects walls, so it can't leak through floors
	gui.ResetOnSpawn = false
	gui.Adornee = body

	-- Holder + UIScale so the whole tag can pop as one unit.
	local holder = Instance.new("Frame")
	holder.Size = UDim2.fromScale(1, 1)
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.BackgroundTransparency = 1
	holder.Parent = gui

	local scale = Instance.new("UIScale")
	scale.Scale = 0.01 -- grows in on first sight
	scale.Parent = holder

	local rarity = summary.Rarity

	-- A single rarity badge. NO cash figure: the number told players
	-- exactly how to min-max a run, which flattened the decision into
	-- arithmetic. Rarity conveys "is this worth my alarm budget" without
	-- handing over a spreadsheet.
	local chip = Instance.new("Frame")
	chip.Name = "Chip"
	chip.AnchorPoint = Vector2.new(0.5, 0.5)
	chip.Position = UDim2.fromScale(0.5, 0.5)
	chip.Size = UDim2.new(0, 104, 0, 24)
	chip.BackgroundColor3 = Color3.fromRGB(12, 15, 22)
	-- Common fades back so the eye is drawn to the good stuff. Higher
	-- tiers get a more solid chip, which reads as "this one matters".
	chip.BackgroundTransparency = (rarity.Weight == 0) and 0.45 or 0.15
	chip.BorderSizePixel = 0
	chip.Parent = holder
	UIStyle.corner(chip, 4)
	local chipStroke = UIStyle.stroke(chip, rarity.Color, 1,
		(rarity.Weight == 0) and 0.6 or 0.15)

	local tier = Instance.new("TextLabel")
	tier.Name = "Tier"
	tier.Size = UDim2.fromScale(1, 1)
	tier.BackgroundTransparency = 1
	tier.Font = UIStyle.FontBold
	tier.Text = rarity.Id:upper()
	tier.TextColor3 = rarity.Color
	tier.TextTransparency = (rarity.Weight == 0) and 0.3 or 0
	tier.TextStrokeTransparency = 0.5
	tier.TextScaled = true
	tier.Parent = chip
	UIStyle.textFits(tier, 9, 15)

	gui.Parent = body

	-- Grow in rather than snapping into existence, so props streaming in
	-- ahead of the player don't pop.
	TweenService:Create(scale,
		TweenInfo.new(0.26, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Scale = 1 }):Play()

	-- Legendary props get a slow breathing stroke. Reserved for the top
	-- tier ONLY — if everything pulses, nothing reads as special.
	if rarity.Id == "Legendary" then
		task.spawn(function()
			while chip.Parent do
				TweenService:Create(chipStroke, TweenInfo.new(0.9), { Transparency = 0.65 }):Play()
				task.wait(0.9)
				if not chip.Parent then break end
				TweenService:Create(chipStroke, TweenInfo.new(0.9), { Transparency = 0 }):Play()
				task.wait(0.9)
			end
		end)
	end

	return gui
end

local function clear(instance)
	local gui = tagged[instance]
	if gui then
		if gui.Parent then gui:Destroy() end
		tagged[instance] = nil
	end
end

local function refresh(instance)
	if not instance.Parent then
		clear(instance)
		return
	end
	-- A broken prop shouldn't advertise loot it can no longer drop.
	-- BreakableService replicates this flag for exactly this kind of use.
	local broken = instance:GetAttribute("Broken") == true
	local gui = tagged[instance]

	if broken then
		if gui then
			-- Fade out instead of vanishing mid-swing.
			local holder = gui:FindFirstChild("Frame") or gui:FindFirstChildWhichIsA("Frame")
			local scaleObject = holder and holder:FindFirstChildOfClass("UIScale")
			if scaleObject then
				TweenService:Create(scaleObject, TweenInfo.new(0.18), { Scale = 0.01 }):Play()
			end
			task.delay(0.2, function() clear(instance) end)
			tagged[instance] = nil
		end
		return
	end

	if not gui then
		tagged[instance] = makeLabel(instance)
	end
end

local function watch(instance)
	if tagged[instance] ~= nil then return end
	refresh(instance)
	instance:GetAttributeChangedSignal("Broken"):Connect(function()
		refresh(instance)
	end)
	instance.Destroying:Connect(function() clear(instance) end)
end

-- MUST match BreakableService's TAG. That module tags props
-- "BreakableWall"; VoxelConfig's separate "Breakable" tag is the voxel
-- carve system and marks structure (walls/floors), which has no loot
-- table and must NOT get a value label.
local TAG = "BreakableWall"

-- Props are tagged by BreakableService; CollectionService gives us the
-- add/remove stream for free rather than polling the workspace tree.
local function scan()
	for _, instance in ipairs(CollectionService:GetTagged(TAG)) do
		if tagged[instance] == nil then watch(instance) end
	end
end

CollectionService:GetInstanceAddedSignal(TAG):Connect(function(instance)
	-- Attributes replicate a frame or two after the instance itself.
	task.delay(0.15, function()
		if instance.Parent then watch(instance) end
	end)
end)
CollectionService:GetInstanceRemovedSignal(TAG):Connect(clear)

task.spawn(function()
	while true do
		scan()
		task.wait(SCAN_INTERVAL)
	end
end)
