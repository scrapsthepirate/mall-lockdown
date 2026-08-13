-- ============================================================
-- MALL HEIST · Feel polish
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  LootTracker
--
-- Two always-fresh guidance outlines, refreshed 4x a second:
--   * GREEN — nearest live loot orb ("where's the money")
--   * GOLD  — nearest unbroken breakable prop ("what can I smash")
--
-- IMPORTANT: the GOLD prop highlight is ALSO the white hit flash.
-- A Roblox object can only render one Highlight cleanly per prop;
-- a second server Highlight made the gold outline blink away. There
-- is now exactly ONE Highlight on a breakable at a time. On LastHit,
-- this same outline turns white, gets a short white fill punch, then
-- eases back to gold — no disappearance, no fighting instances.
-- ============================================================

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer

local REFRESH = 0.25
local LOOT_RANGE = 90
local PROP_RANGE = 110

local GOLD = Color3.fromRGB(240, 200, 105)
local LOOT_GREEN = Color3.fromRGB(126, 228, 140)
local WHITE = Color3.new(1, 1, 1)
local FLASH_HOLD = 0.045
local FLASH_RETURN = 0.16

-- An intentionally unparented Highlight is still a perfectly good
-- reusable instance. Do not recreate it every refresh: reparenting a
-- new Highlight was part of the visible flicker problem.
local function ensureHighlight(tracked, name, color)
	if tracked.instance then
		return tracked.instance
	end

	local highlight = Instance.new("Highlight")
	highlight.Name = name
	highlight.FillTransparency = 1
	highlight.OutlineColor = color
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Destroying:Connect(function()
		if tracked.instance == highlight then
			tracked.instance = nil
			tracked.target = nil
		end
	end)
	tracked.instance = highlight
	return highlight
end

local lootTracked = {}
local propTracked = {
	target = nil,
	styleTween = nil,
	flashToken = 0,
}

local function playerRoot()
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart")
end

local function nearestLoot(hrp)
	local bin = workspace:FindFirstChild("LootBin")
	if not bin then return nil end

	local best, bestDist = nil, LOOT_RANGE
	for _, part in ipairs(bin:GetChildren()) do
		if part:IsA("BasePart") then
			local dist = (part.Position - hrp.Position).Magnitude
			if dist < bestDist then
				best, bestDist = part, dist
			end
		end
	end
	return best
end

local function nearestBreakable(hrp)
	local best, bestDist = nil, PROP_RANGE
	for _, instance in ipairs(CollectionService:GetTagged("BreakableWall")) do
		if not instance:GetAttribute("Broken") then
			local dist = (instance:GetPivot().Position - hrp.Position).Magnitude
			if dist < bestDist then
				best, bestDist = instance, dist
			end
		end
	end
	return best
end

local function setPropBase(highlight)
	highlight.OutlineColor = GOLD
	highlight.OutlineTransparency = 0
	highlight.FillColor = GOLD
	highlight.FillTransparency = 1
end

-- This is the full hit flash now. It reuses PropTracker rather than
-- spawning a DamageFlash Highlight on the server. The outline remains
-- visible throughout: gold -> white punch -> gold.
local function flashCurrentProp(instance)
	if propTracked.target ~= instance then return end
	local highlight = ensureHighlight(propTracked, "PropTracker", GOLD)
	if highlight.Parent ~= instance then return end

	propTracked.flashToken += 1
	local token = propTracked.flashToken
	if propTracked.styleTween then
		propTracked.styleTween:Cancel()
		propTracked.styleTween = nil
	end

	highlight.OutlineColor = WHITE
	highlight.OutlineTransparency = 0
	highlight.FillColor = WHITE
	highlight.FillTransparency = 0.5

	task.delay(FLASH_HOLD, function()
		if token ~= propTracked.flashToken
			or propTracked.target ~= instance
			or highlight.Parent ~= instance then
			return
		end
		local tween = TweenService:Create(highlight,
			TweenInfo.new(FLASH_RETURN, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				OutlineColor = GOLD,
				FillColor = GOLD,
				FillTransparency = 1,
			})
		propTracked.styleTween = tween
		tween:Play()
	end)
end

local function freshHit(instance)
	local lastHit = instance:GetAttribute("LastHit")
	return lastHit ~= nil and (workspace:GetServerTimeNow() - lastHit) < 0.3
end

local function setPropTarget(prop)
	if propTracked.target == prop then return end

	if propTracked.styleTween then
		propTracked.styleTween:Cancel()
		propTracked.styleTween = nil
	end
	propTracked.flashToken += 1 -- cancels any delayed return from the old target
	propTracked.target = prop

	local highlight = ensureHighlight(propTracked, "PropTracker", GOLD)
	setPropBase(highlight)
	if prop then
		highlight.Parent = prop
		-- Handles joining during a hit / swapping targets just after one.
		if freshHit(prop) then
			task.defer(flashCurrentProp, prop)
		end
	else
		highlight.Parent = nil
	end
end

-- Attribute events make hit feedback immediate instead of waiting up
-- to REFRESH seconds for the nearest-prop scan. Every tagged prop is
-- watched, but only the one currently tracked by PropTracker responds.
local breakableConnections = {}
local function watchBreakable(instance)
	if breakableConnections[instance] then return end

	local hitConnection = instance:GetAttributeChangedSignal("LastHit"):Connect(function()
		flashCurrentProp(instance)
	end)
	local brokenConnection = instance:GetAttributeChangedSignal("Broken"):Connect(function()
		if instance:GetAttribute("Broken") and propTracked.target == instance then
			local hrp = playerRoot()
			setPropTarget(hrp and nearestBreakable(hrp) or nil)
		end
	end)
	breakableConnections[instance] = { hitConnection, brokenConnection }
end

local function unwatchBreakable(instance)
	local connections = breakableConnections[instance]
	if not connections then return end
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	breakableConnections[instance] = nil
end

for _, instance in ipairs(CollectionService:GetTagged("BreakableWall")) do
	watchBreakable(instance)
end
CollectionService:GetInstanceAddedSignal("BreakableWall"):Connect(watchBreakable)
CollectionService:GetInstanceRemovedSignal("BreakableWall"):Connect(unwatchBreakable)

while true do
	task.wait(REFRESH)
	local hrp = playerRoot()

	local loot = hrp and nearestLoot(hrp) or nil
	local lootHighlight = ensureHighlight(lootTracked, "LootTracker", LOOT_GREEN)
	if loot then
		if lootHighlight.Parent ~= loot then
			lootHighlight.Parent = loot
		end
	elseif lootHighlight.Parent then
		lootHighlight.Parent = nil
	end

	setPropTarget(hrp and nearestBreakable(hrp) or nil)
end
