-- ============================================================
-- MALL HEIST · Persistent milestones panel
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  MilestonesUI
--
-- Achievement authority never lives here. AchievementService sends the
-- client a read-only snapshot after data loads and after every unlock;
-- this UI only renders that saved state and career totals.
-- ============================================================

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local AchievementData = require(Shared:WaitForChild("Achievements"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local UIImages = require(Shared:WaitForChild("UIImages"))

local C = UIStyle.Colors
local player = Players.LocalPlayer

-- Delegates to the shared formatter so all three panels abbreviate
-- identically. Big numbers become 4M / 1.23M instead of 4,000,000.
local function commas(n)
	return UIStyle.short(n)
end

local playerGui = player:WaitForChild("PlayerGui")
local gui = Instance.new("ScreenGui")
gui.Name = "MilestonesUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 6
gui.Parent = playerGui
UIStyle.responsive(gui)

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

-- A small stamp counter, not a second permanent HUD bar.
-- Sized in SCALE with pixel clamps like every other tab; the old fixed
-- 102x24 offset was the last hardcoded-pixel control in the UI and it
-- looked shrunken next to the responsive ARMORY/SHOP/DAILY tabs.
local button = Instance.new("TextButton")
button.Name = "OpenStamps"
button.Size = UDim2.new(0.15, 0, 0, 28)
button.Position = UDim2.new(0, 12, 0, 153)
button.BackgroundColor3 = C.Panel
button.BorderSizePixel = 0
button.AutoButtonColor = false
button.Font = UIStyle.FontBold
button.TextColor3 = C.Dim
button.Text = "STAMPS  0/0"
button.Parent = gui
UIStyle.corner(button, 4)
local buttonStroke = UIStyle.stroke(button, C.Stroke, 1, 0.4)
UIStyle.textFits(button, 9, 13)
UIStyle.clamp(button, 120, 24, 210, 30)
UIStyle.hoverable(button)

local panel = Instance.new("CanvasGroup")
panel.Name = "CaseFile"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
-- Height is SCALE-based now. The old build was a FIXED 430px tall panel
-- with nine hand-positioned rows and NO scroll frame: a tenth stamp would
-- have rendered straight off the bottom edge with nothing to reveal it.
panel.Size = UDim2.new(0.50, 0, 0.70, 0)
panel.Position = UDim2.new(0.5, 0, 0.5, 0)
panel.BackgroundColor3 = Color3.fromRGB(13, 16, 23)
panel.BorderSizePixel = 0
panel.Visible = false
panel.Parent = gui
UIStyle.corner(panel, 4)
UIStyle.stroke(panel, C.Stroke, 1)
UIStyle.clamp(panel, 470, 300, 800, 640)

-- Drives the open/close scale move. Lives on the panel itself so the
-- whole card grows in as one piece.
local panelScale = Instance.new("UIScale")
panelScale.Name = "PanelScale"
panelScale.Parent = panel

UIImages.Make(panel, UIImages.StampsHeader, {
	size = UDim2.new(1, -10, 0, 60), pos = UDim2.new(0, 5, 0, 0),
	scaleType = Enum.ScaleType.Crop, transparency = 0.25,
})

local stripe = Instance.new("Frame")
stripe.Size = UDim2.new(0, 6, 1, 0)
stripe.BackgroundColor3 = C.Gold
stripe.BorderSizePixel = 0
stripe.Parent = panel

UIStyle.label(panel, {
	text = "CASE FILE // CAREER STAMPS", size = UDim2.new(1, -84, 0, 26), pos = UDim2.new(0, 22, 0, 15),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Gold, min = 13, max = 20,
})

local closeButton = Instance.new("TextButton")
closeButton.Size = UDim2.new(0, 32, 0, 32)
closeButton.Position = UDim2.new(1, -46, 0, 15)
closeButton.BackgroundColor3 = C.PanelHot
closeButton.BorderSizePixel = 0
closeButton.AutoButtonColor = false
closeButton.Font = UIStyle.FontBold
closeButton.TextColor3 = C.Text
closeButton.Text = "X"
closeButton.Parent = panel
UIStyle.corner(closeButton, 4)
UIStyle.textFits(closeButton, 12, 17)
UIStyle.hoverable(closeButton)

local career = UIStyle.label(panel, {
	text = "", size = UDim2.new(1, -84, 0, 17), pos = UDim2.new(0, 22, 0, 41),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 9, max = 12,
})

local headerRule = Instance.new("Frame")
headerRule.Name = "HeaderRule"
headerRule.Size = UDim2.new(1, -40, 0, 1)
headerRule.Position = UDim2.new(0, 20, 0, 62)
headerRule.BackgroundColor3 = C.Gold
headerRule.BackgroundTransparency = 0.72
headerRule.BorderSizePixel = 0
headerRule.Parent = panel

-- ── completion bar ──
-- One glance answer to "how far through the set am I", which nine
-- LOCKED/EARNED words alone never gave.
local progressBack = Instance.new("Frame")
progressBack.Name = "ProgressBack"
progressBack.Size = UDim2.new(1, -40, 0, 8)
progressBack.Position = UDim2.new(0, 20, 0, 74)
progressBack.BackgroundColor3 = Color3.fromRGB(10, 12, 18)
progressBack.BorderSizePixel = 0
progressBack.Parent = panel
UIStyle.corner(progressBack, 4)
UIStyle.stroke(progressBack, C.Stroke, 1, 0.6)

local progressFill = Instance.new("Frame")
progressFill.Name = "Fill"
progressFill.Size = UDim2.new(0, 0, 1, 0)
progressFill.BackgroundColor3 = C.Gold
progressFill.BorderSizePixel = 0
progressFill.Parent = progressBack
UIStyle.corner(progressFill, 4)
UIStyle.depth(progressFill)

-- ── scrolling manifest ──
local scroll = Instance.new("ScrollingFrame")
scroll.Name = "StampManifest"
scroll.Size = UDim2.new(1, -32, 1, -110)
scroll.Position = UDim2.new(0, 20, 0, 92)
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 3
scroll.ScrollBarImageColor3 = C.Gold
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.Parent = panel

local scrollLayout = Instance.new("UIListLayout")
scrollLayout.SortOrder = Enum.SortOrder.LayoutOrder
scrollLayout.Padding = UDim.new(0, 6)
scrollLayout.Parent = scroll

local scrollPadding = Instance.new("UIPadding")
scrollPadding.PaddingBottom = UDim.new(0, 14)
scrollPadding.Parent = scroll

-- Each stamp gets a WAX-SEAL medallion in its own colour instead of the
-- old bare text row. Achievements are trophies — the panel should feel
-- like a collection, not a checklist. Locked seals are hollow rings;
-- earned ones fill in and take a coloured stroke.
local rows = {}
for index, id in ipairs(AchievementData.Order) do
	local def = AchievementData.Get(id)
	local row = Instance.new("Frame")
	row.Name = id
	row.Size = UDim2.new(1, 0, 0, 74)
	row.LayoutOrder = index
	row.BackgroundColor3 = C.Panel
	row.BorderSizePixel = 0
	row.Parent = scroll
	UIStyle.corner(row, 4)

	local accent = Instance.new("Frame")
	accent.Name = "Accent"
	accent.Size = UDim2.new(0, 5, 1, 0)
	accent.BackgroundColor3 = def.Color or C.Gold
	accent.BorderSizePixel = 0
	accent.Parent = row

	-- The seal: a filled disc for earned, a hollow ring for locked.
	local seal = Instance.new("Frame")
	seal.Name = "Seal"
	seal.Size = UDim2.fromOffset(50, 50)
	seal.Position = UDim2.new(0, 18, 0.5, 0)
	seal.AnchorPoint = Vector2.new(0, 0.5)
	seal.BackgroundColor3 = Color3.fromRGB(12, 15, 22)
	seal.BorderSizePixel = 0
	seal.Parent = row
	UIStyle.corner(seal, 25) -- half of 50 = perfect circle
	local sealStroke = UIStyle.stroke(seal, def.Color or C.Gold, 2, 0.5)

	local sealMark = UIStyle.label(seal, {
		text = "✦", size = UDim2.fromScale(1, 1), pos = UDim2.fromScale(0, 0),
		bold = true, color = def.Color or C.Gold, min = 16, max = 26,
	})

	local title = UIStyle.label(row, {
		text = def.Title, size = UDim2.new(0.56, -6, 0, 21), pos = UDim2.new(0, 82, 0, 13),
		align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 11, max = 16,
	})
	local description = UIStyle.label(row, {
		text = def.Description, size = UDim2.new(0.56, -6, 0, 19), pos = UDim2.new(0, 82, 0, 37),
		align = Enum.TextXAlignment.Left, bold = false, color = C.Dim, min = 9, max = 12,
	})

	-- Status is a chip, not loose text, so EARNED reads as a badge.
	local statusChip = Instance.new("Frame")
	statusChip.Name = "StatusChip"
	statusChip.AnchorPoint = Vector2.new(1, 0.5)
	statusChip.Size = UDim2.new(0.26, 0, 0, 30)
	statusChip.Position = UDim2.new(1, -14, 0.5, 0)
	statusChip.BackgroundColor3 = Color3.fromRGB(24, 27, 34)
	statusChip.BorderSizePixel = 0
	statusChip.Parent = row
	UIStyle.corner(statusChip, 4)
	local statusStroke = UIStyle.stroke(statusChip, C.Stroke, 1, 0.5)

	local status = UIStyle.label(statusChip, {
		text = "LOCKED", size = UDim2.fromScale(1, 1), pos = UDim2.fromScale(0, 0),
		bold = true, color = C.Dim, min = 9, max = 13,
	})

	rows[id] = {
		Frame = row, Title = title, Description = description, Status = status,
		Def = def, Seal = seal, SealStroke = sealStroke, SealMark = sealMark,
		Accent = accent, StatusChip = statusChip, StatusStroke = statusStroke,
	}
end

local snapshot = { Unlocked = {}, Stats = {}, LifetimeCash = 0 }
local pulseTween

local function render()
	local unlockedCount = 0
	for _, id in ipairs(AchievementData.Order) do
		local row = rows[id]
		local unlocked = snapshot.Unlocked and snapshot.Unlocked[id] == true
		local colour = row.Def.Color or C.Gold
		if unlocked then
			unlockedCount += 1
			row.Frame.BackgroundColor3 = Color3.fromRGB(24, 34, 27)
			row.Title.TextColor3 = colour
			row.Description.TextColor3 = C.Text
			row.Status.Text = "EARNED"
			row.Status.TextColor3 = C.Good
			row.StatusChip.BackgroundColor3 = Color3.fromRGB(31, 58, 40)
			row.StatusStroke.Color = C.Good
			row.StatusStroke.Transparency = 0.25
			-- Seal fills in with its own colour and the mark goes solid.
			row.Seal.BackgroundColor3 = colour
			row.Seal.BackgroundTransparency = 0.82
			row.SealStroke.Transparency = 0
			row.SealMark.TextColor3 = colour
			row.SealMark.TextTransparency = 0
			row.Accent.BackgroundTransparency = 0
		else
			row.Frame.BackgroundColor3 = Color3.fromRGB(16, 19, 28)
			row.Title.TextColor3 = C.Dim
			row.Description.TextColor3 = C.Dim
			row.Status.Text = "LOCKED"
			row.Status.TextColor3 = C.Dim
			row.StatusChip.BackgroundColor3 = Color3.fromRGB(24, 27, 34)
			row.StatusStroke.Color = C.Stroke
			row.StatusStroke.Transparency = 0.5
			-- Hollow ring, greyed mark.
			row.Seal.BackgroundColor3 = Color3.fromRGB(12, 15, 22)
			row.Seal.BackgroundTransparency = 0
			row.SealStroke.Transparency = 0.72
			row.SealMark.TextColor3 = C.Stroke
			row.SealMark.TextTransparency = 0.35
			row.Accent.BackgroundTransparency = 0.62
		end
	end

	local total = #AchievementData.Order
	button.Text = ("STAMPS  %d/%d"):format(unlockedCount, total)
	career.Text = ("CAREER  ·  %s PROPS  ·  %s GETAWAYS  ·  $%s BANKED"):format(
		commas(snapshot.Stats and snapshot.Stats.PropsDestroyed),
		commas(snapshot.Stats and snapshot.Stats.CleanGetaways),
		commas(snapshot.LifetimeCash))

	-- Bar tweens rather than snapping, so an unlock arriving while the
	-- panel is open visibly advances instead of teleporting.
	local fraction = total > 0 and (unlockedCount / total) or 0
	TweenService:Create(progressFill,
		TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = UDim2.new(fraction, 0, 1, 0) }):Play()
	-- Full set earns green; partial stays gold.
	progressFill.BackgroundColor3 = (unlockedCount >= total and total > 0) and C.Good or C.Gold
end

local function setOpen(open)
	if open then
		menuFocus:Fire("Stamps")
		render()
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
	if owner ~= "Stamps" and panel.Visible then setOpen(false) end
end)

button.MouseButton1Click:Connect(function() setOpen(not panel.Visible) end)
closeButton.MouseButton1Click:Connect(function() setOpen(false) end)

Remotes.Get(Remotes.ACHIEVEMENTS).OnClientEvent:Connect(function(nextSnapshot)
	local previouslyUnlocked = snapshot.Unlocked or {}
	snapshot = nextSnapshot or snapshot
	render()

	-- A quiet gold nudge when something new arrives; receipt carries the
	-- full celebration if it happened on a clean getaway.
	local newCount = 0
	for id, value in pairs(snapshot.Unlocked or {}) do
		if value and not previouslyUnlocked[id] then newCount += 1 end
	end
	if newCount > 0 then
		if pulseTween then pulseTween:Cancel() end
		buttonStroke.Color = C.Gold
		buttonStroke.Transparency = 0
		button.TextColor3 = C.Gold
		pulseTween = TweenService:Create(buttonStroke, TweenInfo.new(1.5), { Transparency = 0.4 })
		pulseTween:Play()
	end
end)
