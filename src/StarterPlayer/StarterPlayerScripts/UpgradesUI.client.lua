-- ============================================================
-- MALL LOCKDOWN · Armory terminal
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  UpgradesUI
--
-- Server remains the purchase authority. This is a compact armory dossier
-- built for a five-tier ladder: flat tier strips, a scrolling manifest,
-- and strong silhouette colors instead of repeated rounded-card UI.
-- ============================================================

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local ToolTiers = require(Shared:WaitForChild("ToolTiers"))
local Gear = require(Shared:WaitForChild("Gear"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local UIImages = require(Shared:WaitForChild("UIImages"))

local C = UIStyle.Colors
local player = Players.LocalPlayer

local currentTier = 1
local currentCash = 0
local gearLevels = {}   -- [lineId] = owned level, filled by GEAR_STATE
local activeTab = "Hammers"

local playerGui = player:WaitForChild("PlayerGui")
local gui = Instance.new("ScreenGui")
gui.Name = "UpgradesUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 6
gui.Parent = playerGui
UIStyle.responsive(gui)

-- One shared local focus bus keeps meta panels from stacking into a
-- debug-dashboard. Menus are intentionally mutually exclusive.
local menuFocus = playerGui:FindFirstChild("MallLockdownMenuFocus")
if not menuFocus then
	menuFocus = Instance.new("BindableEvent")
	menuFocus.Name = "MallLockdownMenuFocus"
	menuFocus.Parent = playerGui
end

local dimmer = Instance.new("Frame")
dimmer.Name = "MenuDimmer"
dimmer.Size = UDim2.fromScale(1, 1)
dimmer.BackgroundColor3 = Color3.new(0, 0, 0)
dimmer.BackgroundTransparency = 1
dimmer.BorderSizePixel = 0
dimmer.Active = false
dimmer.ZIndex = 0
dimmer.Parent = gui

-- Small armory tab, intentionally rectangular and quiet until a tier is affordable.
local openButton = Instance.new("TextButton")
openButton.Name = "OpenArmory"
openButton.AnchorPoint = Vector2.new(1, 0)
openButton.Size = UDim2.new(0.17, 0, 0, 30)
openButton.Position = UDim2.new(1, -12, 0, 182)
openButton.BackgroundColor3 = C.Panel
openButton.TextColor3 = C.Dim
openButton.Font = UIStyle.FontBold
openButton.Text = "ARMORY"
openButton.AutoButtonColor = false
openButton.BorderSizePixel = 0
openButton.Parent = gui
UIStyle.corner(openButton, 4)
local openStroke = UIStyle.stroke(openButton, C.Stroke, 1, 0.25)
UIStyle.textFits(openButton, 9, 13)
UIStyle.clamp(openButton, 130, 26, 240, 32)
UIStyle.hoverable(openButton)

local panel = Instance.new("CanvasGroup")
panel.Name = "ArmoryPanel"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
-- Grown to match the bigger tier/gear rows (64->86, 72->96). Without this
-- the larger rows would just mean fewer visible at once.
panel.Size = UDim2.new(0.50, 0, 0.70, 0)
panel.Position = UDim2.new(0.5, 0, 0.5, 0)
panel.BackgroundColor3 = Color3.fromRGB(13, 16, 23)
panel.BorderSizePixel = 0
panel.Visible = false
panel.Parent = gui
UIStyle.corner(panel, 4)
UIStyle.stroke(panel, C.Stroke, 1)
UIStyle.clamp(panel, 470, 290, 800, 640)

-- Drives the open/close scale move. Lives on the panel itself so the
-- whole card grows in as one piece.
local panelScale = Instance.new("UIScale")
panelScale.Name = "PanelScale"
panelScale.Parent = panel

UIImages.Make(panel, UIImages.ArmoryHeader, {
	size = UDim2.new(1, -10, 0, 60), pos = UDim2.new(0, 5, 0, 0),
	scaleType = Enum.ScaleType.Crop, transparency = 0.25,
})

local stripe = Instance.new("Frame")
stripe.Size = UDim2.new(0, 6, 1, 0)
stripe.BackgroundColor3 = C.Gold
stripe.BorderSizePixel = 0
stripe.Parent = panel

UIStyle.label(panel, {
	text = "ARMORY // HAMMER PLATFORM", size = UDim2.new(1, -84, 0, 26), pos = UDim2.new(0, 22, 0, 15),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Gold, min = 13, max = 20,
})
local subtitle = UIStyle.label(panel, {
	text = "ONE TIER AT A TIME. BANKED CASH ONLY.", size = UDim2.new(1, -84, 0, 17), pos = UDim2.new(0, 22, 0, 41),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 9, max = 12,
})

local closeButton = Instance.new("TextButton")
closeButton.Size = UDim2.new(0, 32, 0, 32)
closeButton.Position = UDim2.new(1, -46, 0, 15)
closeButton.BackgroundColor3 = C.PanelHot
closeButton.TextColor3 = C.Text
closeButton.Font = UIStyle.FontBold
closeButton.Text = "X"
closeButton.AutoButtonColor = false
closeButton.BorderSizePixel = 0
closeButton.Parent = panel
UIStyle.corner(closeButton, 4)
UIStyle.textFits(closeButton, 12, 17)
UIStyle.hoverable(closeButton)

-- Hairline rule under the header. Separates panel chrome from the
-- scrolling content so the header doesn't read as the first row.
local headerRule = Instance.new("Frame")
headerRule.Name = "HeaderRule"
headerRule.Size = UDim2.new(1, -40, 0, 1)
headerRule.Position = UDim2.new(0, 20, 0, 62)
headerRule.BackgroundColor3 = C.Gold
headerRule.BackgroundTransparency = 0.72
headerRule.BorderSizePixel = 0
headerRule.Parent = panel

-- Two ladders now share the panel, so a flat tab strip picks between
-- them. Kept as square terminal tabs rather than another rounded card.
local tabBar = Instance.new("Frame")
tabBar.Name = "TabBar"
tabBar.Size = UDim2.new(1, -40, 0, 32)
tabBar.Position = UDim2.new(0, 20, 0, 66)
tabBar.BackgroundTransparency = 1
tabBar.BorderSizePixel = 0
tabBar.Parent = panel

local tabButtons = {}
local function makeTab(id, text, order)
	local button = Instance.new("TextButton")
	button.Name = "Tab" .. id
	button.Size = UDim2.new(0.5, -3, 1, 0)
	button.Position = UDim2.new(0.5 * (order - 1), order == 1 and 0 or 3, 0, 0)
	button.BackgroundColor3 = C.Panel
	button.Font = UIStyle.FontBold
	button.Text = text
	button.TextColor3 = C.Dim
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.Parent = tabBar
	UIStyle.corner(button, 3)
	UIStyle.textFits(button, 8, 12)
	UIStyle.hoverable(button)
	local underline = Instance.new("Frame")
	underline.Name = "Underline"
	underline.Size = UDim2.new(1, 0, 0, 2)
	underline.Position = UDim2.new(0, 0, 1, -2)
	underline.BackgroundColor3 = C.Gold
	underline.BackgroundTransparency = 1
	underline.BorderSizePixel = 0
	underline.Parent = button
	tabButtons[id] = { Button = button, Underline = underline }
	return button
end
makeTab("Hammers", "HAMMERS", 1)
makeTab("Gear", "GEAR", 2)

local scroll = Instance.new("ScrollingFrame")
scroll.Name = "TierManifest"
scroll.Size = UDim2.new(1, -32, 1, -158)
scroll.Position = UDim2.new(0, 20, 0, 106)
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 3
scroll.ScrollBarImageColor3 = C.Gold
-- CANVAS SIZING, THE ONLY SAFE WAY:
-- This used to be a hand-computed `ToolTiers.Max * 70 - 6`, which ended
-- the canvas EXACTLY at the last row's bottom pixel — no bottom padding,
-- and one wrong constant away from clipping the final entry. It also had
-- to be kept in sync by hand every time a tier or a row height changed.
--
-- AutomaticCanvasSize measures the real laid-out content in the correct
-- coordinate space, so it can never drift out of sync with the rows and
-- never fights the ScreenGui's responsive UIScale.
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.Parent = panel

local hammerLayout = Instance.new("UIListLayout")
hammerLayout.SortOrder = Enum.SortOrder.LayoutOrder
hammerLayout.Padding = UDim.new(0, 6)
hammerLayout.Parent = scroll

local hammerPadding = Instance.new("UIPadding")
hammerPadding.PaddingBottom = UDim.new(0, 14)
hammerPadding.Parent = scroll

local gearScroll = Instance.new("ScrollingFrame")
gearScroll.Name = "GearManifest"
gearScroll.Size = UDim2.new(1, -32, 1, -158)
gearScroll.Position = UDim2.new(0, 20, 0, 106)
gearScroll.BackgroundTransparency = 1
gearScroll.BorderSizePixel = 0
gearScroll.ScrollBarThickness = 3
gearScroll.ScrollBarImageColor3 = C.Gold
gearScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
gearScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
gearScroll.Visible = false
gearScroll.Parent = panel

local gearLayout = Instance.new("UIListLayout")
gearLayout.SortOrder = Enum.SortOrder.LayoutOrder
gearLayout.Padding = UDim.new(0, 6)
gearLayout.Parent = gearScroll

local gearPadding = Instance.new("UIPadding")
gearPadding.PaddingBottom = UDim.new(0, 14)
gearPadding.Parent = gearScroll

local cashLabel = UIStyle.label(panel, {
	text = "", size = UDim2.new(1, -44, 0, 22), pos = UDim2.new(0, 22, 1, -36),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Good, min = 11, max = 16,
})

-- Lazily attach a UIScale to a row so it can pop when purchased.
-- Created on demand rather than up front: most rows are never bought in
-- a given session, and 11 unused UIScales is 11 pointless instances.
local function rowPop(frame)
	if not frame then return nil end
	local existing = frame:FindFirstChild("PopScale")
	if existing then return existing end
	local scale = Instance.new("UIScale")
	scale.Name = "PopScale"
	scale.Parent = frame
	return scale
end

-- Reserve the icon column once per ladder so partially-filled icon sets
-- still produce a straight left edge. See the note in buildRow.
local hammerIconColumn = UIImages.AnySet(UIImages.HammerIcons)
local gearIconColumn = UIImages.AnySet(UIImages.GearIcons)

local rows = {}
local function buildRow(index, def)
	local row = Instance.new("Frame")
	row.Name = "Tier" .. index
	row.Size = UDim2.new(1, 0, 0, 90)
	-- Position is owned by the UIListLayout now. The old hand-placed
	-- offset (index-1)*70 had to agree with the hand-computed CanvasSize
	-- or rows silently fell off the end of the canvas.
	row.LayoutOrder = index
	row.BackgroundColor3 = Color3.fromRGB(20, 24, 34)
	row.BorderSizePixel = 0
	row.Parent = scroll

	local accent = Instance.new("Frame")
	accent.Size = UDim2.new(0, 5, 1, 0)
	accent.BackgroundColor3 = def.AccentColor or def.HeadColor
	accent.BorderSizePixel = 0
	accent.Parent = row

	-- The hammer art is the sell for this whole panel, so it gets a
	-- framed well tinted to the tier's own accent instead of floating
	-- loose. Locked tiers dim theirs (see refreshRow) so the ladder
	-- reads as a progression at a glance.
	local iconWell
	if hammerIconColumn then
		iconWell = Instance.new("Frame")
		iconWell.Name = "IconWell"
		iconWell.Size = UDim2.fromOffset(68, 68)
		iconWell.Position = UDim2.new(0, 56, 0.5, 0)
		iconWell.AnchorPoint = Vector2.new(0, 0.5)
		iconWell.BackgroundColor3 = Color3.fromRGB(12, 15, 22)
		iconWell.BorderSizePixel = 0
		iconWell.Parent = row
		UIStyle.corner(iconWell, 6)
		UIStyle.stroke(iconWell, def.AccentColor or def.HeadColor, 1, 0.5)
	end
	local hammerImage = UIImages.Make(iconWell or row, UIImages.HammerIcons[index], {
		size = UDim2.fromScale(0.94, 0.94), pos = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
	})
	-- RAGGED-ROW FIX: indent is decided by whether the LADDER uses icons,
	-- not by whether THIS row happens to have one. Deciding per-row meant
	-- that with only tier 1 uploaded, tier 1's text sat at x=92 and tiers
	-- 2-5 at x=50 — four rows visibly out of line with the first.
	local rowTextX = hammerIconColumn and 136 or 58

	local tierNumber = UIStyle.label(row, {
		text = ("%02d"):format(index), size = UDim2.new(0, 40, 0, 26), pos = UDim2.new(0, 14, 0, 10),
		align = Enum.TextXAlignment.Left, bold = true, color = def.HeadColor, min = 15, max = 21,
	})
	local name = UIStyle.label(row, {
		text = def.Name, size = UDim2.new(0.46, -6, 0, 22), pos = UDim2.new(0, rowTextX, 0, 10),
		align = Enum.TextXAlignment.Left, bold = true, color = C.Text, min = 12, max = 17,
	})
	local blurb = UIStyle.label(row, {
		text = def.Blurb, size = UDim2.new(0.46, -6, 0, 19), pos = UDim2.new(0, rowTextX, 0, 35),
		align = Enum.TextXAlignment.Left, bold = false, color = C.Dim, min = 9, max = 12,
	})
	local damage = UIStyle.label(row, {
		text = ("DMG ×%d"):format(def.Damage), size = UDim2.new(0.46, -6, 0, 18), pos = UDim2.new(0, rowTextX, 0, 60),
		align = Enum.TextXAlignment.Left, bold = true, color = def.AccentColor or C.Gold, min = 10, max = 14,
	})

	local action = Instance.new("TextButton")
	action.Name = "Action"
	action.AnchorPoint = Vector2.new(1, 0.5)
	action.Size = UDim2.new(0.29, 0, 0, 46)
	action.Position = UDim2.new(1, -12, 0.5, 0)
	action.BackgroundColor3 = C.PanelHot
	action.BorderSizePixel = 0
	action.AutoButtonColor = false
	action.Font = UIStyle.FontBold
	action.Text = ""
	action.Parent = row
	UIStyle.corner(action, 4)
	UIStyle.textFits(action, 10, 15)
	UIStyle.hoverable(action, function() return action.Active end)

	local divider = Instance.new("Frame")
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.Position = UDim2.new(0, 0, 1, -1)
	divider.BackgroundColor3 = C.Stroke
	divider.BackgroundTransparency = 0.45
	divider.BorderSizePixel = 0
	divider.Parent = row

	rows[index] = { Frame = row, Accent = accent, Tier = tierNumber, Name = name, Blurb = blurb, Damage = damage, Button = action, Def = def, Well = iconWell, Image = hammerImage }
end

for index = 1, ToolTiers.Max do
	buildRow(index, ToolTiers.Get(index))
end

-- ---------- gear rows ----------
local gearRows = {}
local function buildGearRow(order, lineId)
	local line = Gear.Get(lineId)
	local row = Instance.new("Frame")
	row.Name = "Gear" .. lineId
	row.Size = UDim2.new(1, 0, 0, 100)
	row.LayoutOrder = order
	row.BackgroundColor3 = Color3.fromRGB(20, 24, 34)
	row.BorderSizePixel = 0
	row.Parent = gearScroll

	local accent = Instance.new("Frame")
	accent.Size = UDim2.new(0, 5, 1, 0)
	accent.BackgroundColor3 = line.Accent
	accent.BorderSizePixel = 0
	accent.Parent = row

	local gearWell
	if gearIconColumn then
		gearWell = Instance.new("Frame")
		gearWell.Name = "IconWell"
		gearWell.Size = UDim2.fromOffset(68, 68)
		gearWell.Position = UDim2.new(0, 16, 0.5, 0)
		gearWell.AnchorPoint = Vector2.new(0, 0.5)
		gearWell.BackgroundColor3 = Color3.fromRGB(12, 15, 22)
		gearWell.BorderSizePixel = 0
		gearWell.Parent = row
		UIStyle.corner(gearWell, 6)
		UIStyle.stroke(gearWell, line.Accent, 1, 0.5)
	end
	UIImages.Make(gearWell or row, UIImages.GearIcons[lineId], {
		size = UDim2.fromScale(0.94, 0.94), pos = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
	})
	local gx = gearIconColumn and 96 or 16

	UIStyle.label(row, {
		text = line.Name, size = UDim2.new(0.46, -6, 0, 22), pos = UDim2.new(0, gx, 0, 10),
		align = Enum.TextXAlignment.Left, bold = true, color = C.Text, min = 12, max = 17,
	})
	UIStyle.label(row, {
		text = line.Blurb, size = UDim2.new(0.46, -6, 0, 30), pos = UDim2.new(0, gx, 0, 34),
		align = Enum.TextXAlignment.Left, bold = false, color = C.Dim, min = 9, max = 12,
	})
	local valueLabel = UIStyle.label(row, {
		text = "", size = UDim2.new(0.46, -6, 0, 18), pos = UDim2.new(0, gx, 0, 70),
		align = Enum.TextXAlignment.Left, bold = true, color = line.Accent, min = 10, max = 14,
	})

	-- Level pips: the fastest read of "how far along am I" without
	-- another progress bar competing with the alarm meter.
	local pipHolder = Instance.new("Frame")
	pipHolder.Size = UDim2.new(0, 96, 0, 8)
	pipHolder.Position = UDim2.new(0.55, 0, 0, 17)
	pipHolder.BackgroundTransparency = 1
	pipHolder.BorderSizePixel = 0
	pipHolder.Parent = row
	local pips = {}
	local maxLevel = Gear.MaxFor(lineId)
	for i = 1, maxLevel - 1 do -- level 1 is the free baseline, not a pip
		local pip = Instance.new("Frame")
		pip.Size = UDim2.new(1 / (maxLevel - 1), -3, 1, 0)
		pip.Position = UDim2.new((i - 1) / (maxLevel - 1), 0, 0, 0)
		pip.BackgroundColor3 = C.Stroke
		pip.BorderSizePixel = 0
		pip.Parent = pipHolder
		pips[i] = pip
	end

	local action = Instance.new("TextButton")
	action.Name = "Action"
	action.AnchorPoint = Vector2.new(1, 1)
	action.Size = UDim2.new(0.29, 0, 0, 42)
	action.Position = UDim2.new(1, -12, 1, -12)
	action.BackgroundColor3 = C.PanelHot
	action.BorderSizePixel = 0
	action.AutoButtonColor = false
	action.Font = UIStyle.FontBold
	action.Text = ""
	action.Parent = row
	UIStyle.corner(action, 4)
	UIStyle.textFits(action, 10, 15)
	UIStyle.hoverable(action, function() return action.Active end)

	local divider = Instance.new("Frame")
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.Position = UDim2.new(0, 0, 1, -1)
	divider.BackgroundColor3 = C.Stroke
	divider.BackgroundTransparency = 0.45
	divider.BorderSizePixel = 0
	divider.Parent = row

	gearRows[lineId] = { Frame = row, Value = valueLabel, Pips = pips, Button = action, Line = line }
end

for order, lineId in ipairs(Gear.Order) do
	buildGearRow(order, lineId)
end

local function refreshGearRow(lineId)
	local row = gearRows[lineId]
	if not row then return end
	local line = row.Line
	local level = gearLevels[lineId] or 1
	local maxLevel = Gear.MaxFor(lineId)

	for i, pip in ipairs(row.Pips) do
		pip.BackgroundColor3 = (i < level) and line.Accent or C.Stroke
		pip.BackgroundTransparency = (i < level) and 0 or 0.5
	end

	local current = line.Format(Gear.Value(lineId, level))
	if level >= maxLevel then
		row.Value.Text = ("%s  ·  MAX"):format(current)
		row.Button.Text = "MAXED"
		row.Button.BackgroundColor3 = C.PanelHot
		row.Button.TextColor3 = C.Dim
		row.Button.Active = false
	else
		local nextValue = line.Format(Gear.Value(lineId, level + 1))
		local cost = Gear.CostOf(lineId, level + 1)
		local afford = currentCash >= cost
		row.Value.Text = ("%s  →  %s"):format(current, nextValue)
		row.Button.Text = ("BUY  $%d"):format(cost)
		row.Button.BackgroundColor3 = afford and Color3.fromRGB(45, 91, 57) or Color3.fromRGB(67, 42, 43)
		row.Button.TextColor3 = afford and C.Good or Color3.fromRGB(255, 165, 155)
		row.Button.Active = true
	end
end

local gearDebounce = false
for lineId, row in pairs(gearRows) do
	row.Button.MouseButton1Click:Connect(function()
		if gearDebounce then return end
		local level = gearLevels[lineId] or 1
		if level >= Gear.MaxFor(lineId) then return end
		if currentCash < Gear.CostOf(lineId, level + 1) then
			UIStyle.playSound("Denied")
			UIStyle.shake(row.Button)
			return
		end
		gearDebounce = true
		Remotes.Get(Remotes.BUY_GEAR):FireServer(lineId)
		task.delay(0.6, function() gearDebounce = false end)
	end)
end

local function refreshRow(index)
	local row = rows[index]
	if not row then return end
	local button, def = row.Button, row.Def
	local owned = index <= currentTier
	local equipped = index == currentTier

	if equipped then
		row.Frame.BackgroundColor3 = Color3.fromRGB(25, 47, 34)
		button.Text = "EQUIPPED"
		button.BackgroundColor3 = Color3.fromRGB(45, 91, 57)
		button.TextColor3 = C.Good
		button.Active = false
	elseif owned then
		row.Frame.BackgroundColor3 = Color3.fromRGB(22, 27, 37)
		button.Text = "OWNED"
		button.BackgroundColor3 = C.PanelHot
		button.TextColor3 = C.Dim
		button.Active = false
	elseif index == currentTier + 1 then
		local afford = currentCash >= def.Cost
		row.Frame.BackgroundColor3 = C.Panel
		button.Text = ("BUY  $%d"):format(def.Cost)
		button.BackgroundColor3 = afford and Color3.fromRGB(45, 91, 57) or Color3.fromRGB(67, 42, 43)
		button.TextColor3 = afford and C.Good or Color3.fromRGB(255, 165, 155)
		button.Active = true
	else
		row.Frame.BackgroundColor3 = Color3.fromRGB(16, 19, 28)
		button.Text = "SEALED"
		button.BackgroundColor3 = Color3.fromRGB(24, 27, 34)
		button.TextColor3 = C.Dim
		button.Active = false
	end

	-- Icon state mirrors the row state. A sealed tier's art is greyed and
	-- faded so scrolling the ladder reads as "earned / next / locked"
	-- from the pictures alone, before you read a single word.
	local sealed = (not owned) and index ~= currentTier + 1
	if row.Image then
		row.Image.ImageTransparency = sealed and 0.62 or 0
		row.Image.ImageColor3 = sealed and Color3.fromRGB(120, 124, 136) or Color3.new(1, 1, 1)
	end
	if row.Well then
		local wellStroke = row.Well:FindFirstChildOfClass("UIStroke")
		if wellStroke then
			wellStroke.Transparency = sealed and 0.85 or (equipped and 0.15 or 0.5)
		end
		row.Well.BackgroundTransparency = sealed and 0.45 or 0
	end
end

local function setTab(id)
	activeTab = id
	scroll.Visible = (id == "Hammers")
	gearScroll.Visible = (id == "Gear")
	subtitle.Text = (id == "Hammers")
		and "ONE TIER AT A TIME. BANKED CASH ONLY."
		or "STACKS WITH YOUR HAMMER. BANKED CASH ONLY."
	for tabId, tab in pairs(tabButtons) do
		local on = tabId == id
		tab.Button.BackgroundColor3 = on and C.PanelHot or C.Panel
		tab.Button.TextColor3 = on and C.Gold or C.Dim
		tab.Underline.BackgroundTransparency = on and 0 or 1
	end
end

local function refreshAll()
	for index = 1, ToolTiers.Max do refreshRow(index) end
	for _, lineId in ipairs(Gear.Order) do refreshGearRow(lineId) end
	cashLabel.Text = ("BANKED CASH AVAILABLE  //  $%d"):format(currentCash)

	-- The ARMORY tab lights up when ANYTHING is affordable, not just the
	-- next hammer — otherwise cheap gear would go unnoticed.
	local nextDef = ToolTiers.Get(math.min(currentTier + 1, ToolTiers.Max))
	local canAffordMore = currentTier < ToolTiers.Max and currentCash >= nextDef.Cost
	if not canAffordMore then
		for _, lineId in ipairs(Gear.Order) do
			local level = gearLevels[lineId] or 1
			if level < Gear.MaxFor(lineId) and currentCash >= Gear.CostOf(lineId, level + 1) then
				canAffordMore = true
				break
			end
		end
	end
	openStroke.Color = canAffordMore and C.Gold or C.Stroke
	openStroke.Transparency = canAffordMore and 0 or 0.3
	openButton.TextColor3 = canAffordMore and C.Gold or C.Dim
end

for tabId, tab in pairs(tabButtons) do
	tab.Button.MouseButton1Click:Connect(function()
		if activeTab ~= tabId then UIStyle.playSound("Tab") end
		setTab(tabId)
		refreshAll()
	end)
end
setTab("Hammers")

local buyDebounce = false
for index, row in pairs(rows) do
	row.Button.MouseButton1Click:Connect(function()
		if buyDebounce or index ~= currentTier + 1 then return end
		-- Can't afford it? Say so immediately instead of firing a remote
		-- the server will silently refuse. The shake is the whole point:
		-- a denial you can't perceive reads as the button being broken.
		if currentCash < row.Def.Cost then
			UIStyle.playSound("Denied")
			UIStyle.shake(row.Button)
			return
		end
		buyDebounce = true
		Remotes.Get(Remotes.BUY_TIER):FireServer(index)
		task.delay(1, function() buyDebounce = false end)
	end)
end

local function setOpen(open)
	if open then
		menuFocus:Fire("Armory")
		refreshAll()
	end
	panel.Visible = true
	panel.GroupTransparency = open and 1 or 0
	TweenService:Create(dimmer, TweenInfo.new(open and 0.18 or 0.12), {
		BackgroundTransparency = open and 0.55 or 1,
	}):Play()
	UIStyle.playSound(open and "Open" or "Close")
	local tween = UIStyle.panelTransition(panel, open, panelScale)
	if not open then
		tween.Completed:Once(function()
			if panel.GroupTransparency >= 0.99 then panel.Visible = false end
		end)
	end
end

menuFocus.Event:Connect(function(owner)
	if owner ~= "Armory" and panel.Visible then setOpen(false) end
end)

openButton.MouseButton1Click:Connect(function() setOpen(not panel.Visible) end)
closeButton.MouseButton1Click:Connect(function() setOpen(false) end)

Remotes.Get(Remotes.TIER_OWNED).OnClientEvent:Connect(function(tier, cash)
	-- Only celebrate an actual upgrade. This remote also fires on join
	-- and on plain cash changes, and a purchase chime on login would be
	-- a lie.
	local upgraded = tier > currentTier
	currentTier = tier
	currentCash = cash
	refreshAll()
	if upgraded then
		UIStyle.playSound("Purchase")
		local row = rows[tier]
		if row then UIStyle.pop(rowPop(row.Frame), 1.06, 0.3) end
	end
end)

Remotes.Get(Remotes.GEAR_STATE).OnClientEvent:Connect(function(levels, cash)
	local upgradedLine = nil
	if typeof(levels) == "table" then
		for lineId, newLevel in pairs(levels) do
			if newLevel > (gearLevels[lineId] or 1) then upgradedLine = lineId end
		end
		gearLevels = levels
	end
	if typeof(cash) == "number" then
		currentCash = cash
	end
	refreshAll()
	if upgradedLine then
		UIStyle.playSound("Purchase")
		local row = gearRows[upgradedLine]
		if row then UIStyle.pop(rowPop(row.Frame), 1.06, 0.3) end
	end
end)

task.spawn(function()
	local leaderstats = player:WaitForChild("leaderstats", 10)
	local cash = leaderstats and leaderstats:WaitForChild("Cash", 10)
	if cash then
		currentCash = cash.Value
		refreshAll()
		cash.Changed:Connect(function(value)
			currentCash = value
			refreshAll()
		end)
	end
end)
