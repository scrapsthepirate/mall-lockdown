-- ============================================================
-- MALL LOCKDOWN · Daily login streak
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  DailyRewardUI
--
-- A 7-day streak card, in the same dossier style as the rest of the UI.
-- Auto-opens once on join when a reward is waiting, because a daily
-- reward nobody notices does nothing for retention.
--
-- The client cannot grant anything: pressing CLAIM fires a remote and
-- the SERVER decides eligibility, day, and amounts. This UI only draws
-- what it's told.
-- ============================================================

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local UIImages = require(Shared:WaitForChild("UIImages"))

local C = UIStyle.Colors
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local state = nil
local autoOpened = false
local pulseRunning = false
local cardPulseRunning = false

local gui = Instance.new("ScreenGui")
gui.Name = "DailyRewardUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 8 -- above the other menus, below alerts (30)
gui.Parent = playerGui
UIStyle.responsive(gui)

local menuFocus = playerGui:FindFirstChild("MallLockdownMenuFocus")
if not menuFocus then
	menuFocus = Instance.new("BindableEvent")
	menuFocus.Name = "MallLockdownMenuFocus"
	menuFocus.Parent = playerGui
end

local dimmer = Instance.new("Frame")
dimmer.Size = UDim2.fromScale(1, 1)
dimmer.BackgroundColor3 = Color3.new(0, 0, 0)
dimmer.BackgroundTransparency = 1
dimmer.BorderSizePixel = 0
dimmer.Active = false
dimmer.ZIndex = 0
dimmer.Parent = gui

-- Tab under SHOP in the right column.
local openButton = Instance.new("TextButton")
openButton.AnchorPoint = Vector2.new(1, 0)
openButton.Size = UDim2.new(0.17, 0, 0, 30)
openButton.Position = UDim2.new(1, -12, 0, 258)
openButton.BackgroundColor3 = C.Panel
openButton.TextColor3 = C.Dim
openButton.Font = UIStyle.FontBold
openButton.Text = "DAILY"
openButton.AutoButtonColor = false
openButton.BorderSizePixel = 0
openButton.Parent = gui
UIStyle.corner(openButton, 4)
local openStroke = UIStyle.stroke(openButton, C.Stroke, 1, 0.3)
UIStyle.textFits(openButton, 9, 13)
UIStyle.clamp(openButton, 130, 26, 240, 32)
UIStyle.hoverable(openButton)

local panel = Instance.new("CanvasGroup")
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Size = UDim2.new(0.56, 0, 0.60, 0)
panel.Position = UDim2.new(0.5, 0, 0.5, 0)
panel.BackgroundColor3 = Color3.fromRGB(13, 16, 23)
panel.BorderSizePixel = 0
panel.Visible = false
panel.Parent = gui
UIStyle.corner(panel, 4)
UIStyle.stroke(panel, C.Stroke, 1)
UIStyle.clamp(panel, 500, 280, 860, 470)

-- Drives the open/close scale move. Lives on the panel itself so the
-- whole card grows in as one piece.
local panelScale = Instance.new("UIScale")
panelScale.Name = "PanelScale"
panelScale.Parent = panel

UIImages.Make(panel, UIImages.DailyHeader, {
	size = UDim2.new(1, -10, 0, 60), pos = UDim2.new(0, 5, 0, 0),
	scaleType = Enum.ScaleType.Crop, transparency = 0.25,
})

local stripe = Instance.new("Frame")
stripe.Size = UDim2.new(0, 6, 1, 0)
stripe.BackgroundColor3 = C.Good
stripe.BorderSizePixel = 0
stripe.Parent = panel

UIStyle.label(panel, {
	text = "PAYROLL // DAILY CUT", size = UDim2.new(1, -84, 0, 26), pos = UDim2.new(0, 22, 0, 15),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Good, min = 13, max = 20,
})
local subtitle = UIStyle.label(panel, {
	text = "", size = UDim2.new(1, -84, 0, 17), pos = UDim2.new(0, 22, 0, 41),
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

local headerRule = Instance.new("Frame")
headerRule.Name = "HeaderRule"
headerRule.Size = UDim2.new(1, -40, 0, 1)
headerRule.Position = UDim2.new(0, 20, 0, 62)
headerRule.BackgroundColor3 = C.Good
headerRule.BackgroundTransparency = 0.72
headerRule.BorderSizePixel = 0
headerRule.Parent = panel

-- Seven day cards in a row. Day 7 is deliberately WIDER than the rest:
-- it's the payoff of the whole streak and a uniform grid gave the finale
-- exactly as much visual weight as a Tuesday.
local strip = Instance.new("Frame")
strip.Size = UDim2.new(1, -40, 1, -150)
strip.Position = UDim2.new(0, 20, 0, 76)
strip.BackgroundTransparency = 1
strip.Parent = panel

-- Weighted columns: days 1-6 share equal width, day 7 takes 1.5 shares.
local DAY7_WEIGHT = 1.5
local totalWeight = 6 + DAY7_WEIGHT
local GAP = 5

local dayCards = {}
local cursor = 0
for day = 1, 7 do
	local weight = (day == 7) and DAY7_WEIGHT or 1
	local card = Instance.new("Frame")
	card.Name = ("Day%d"):format(day)
	card.Size = UDim2.new(weight / totalWeight, -GAP, 1, 0)
	card.Position = UDim2.new(cursor / totalWeight, GAP * 0.5, 0, 0)
	card.BackgroundColor3 = Color3.fromRGB(20, 24, 34)
	card.BorderSizePixel = 0
	card.Parent = strip
	UIStyle.corner(card, 5)
	local cardStroke = UIStyle.stroke(card, C.Stroke, 1, 0.55)
	cursor += weight

	-- Coloured cap across the top instead of a bare "D3" label floating
	-- in space. Gives each card a spine and makes the row read as tickets.
	local cap = Instance.new("Frame")
	cap.Name = "Cap"
	cap.Size = UDim2.new(1, 0, 0, 22)
	cap.BackgroundColor3 = Color3.fromRGB(28, 33, 45)
	cap.BorderSizePixel = 0
	cap.Parent = card
	UIStyle.corner(cap, 5)
	-- Square off the cap's bottom corners so it reads as a header band,
	-- not a floating pill inside the card.
	local capFoot = Instance.new("Frame")
	capFoot.Size = UDim2.new(1, 0, 0, 8)
	capFoot.Position = UDim2.new(0, 0, 1, -8)
	capFoot.BackgroundColor3 = cap.BackgroundColor3
	capFoot.BorderSizePixel = 0
	capFoot.Parent = cap

	local head = UIStyle.label(cap, {
		text = (day == 7) and "DAY 7" or ("D%d"):format(day),
		size = UDim2.fromScale(1, 1), pos = UDim2.fromScale(0, 0),
		bold = true, color = C.Dim, min = 9, max = 13,
	})
	head.ZIndex = 2

	local cash = UIStyle.label(card, {
		text = "", size = UDim2.new(1, -8, 0, 24), pos = UDim2.new(0, 4, 0, 32),
		bold = true, color = C.Text, min = 10, max = 17,
	})
	local extra = UIStyle.label(card, {
		text = "", size = UDim2.new(1, -8, 0, 40), pos = UDim2.new(0, 4, 0, 58),
		bold = true, color = C.Dim, min = 8, max = 12,
	})
	local tick = UIStyle.label(card, {
		text = "", size = UDim2.new(1, 0, 0, 26), pos = UDim2.new(0, 0, 1, -30),
		bold = true, color = C.Good, min = 13, max = 20,
	})
	dayCards[day] = {
		Card = card, Head = head, Cash = cash, Extra = extra, Tick = tick,
		Cap = cap, CapFoot = capFoot, Stroke = cardStroke,
	}
end

local claimButton = Instance.new("TextButton")
claimButton.AnchorPoint = Vector2.new(0.5, 1)
claimButton.Size = UDim2.new(0.46, 0, 0, 50)
claimButton.Position = UDim2.new(0.5, 0, 1, -20)
claimButton.BackgroundColor3 = Color3.fromRGB(45, 91, 57)
claimButton.TextColor3 = C.Good
claimButton.Font = UIStyle.FontBold
claimButton.Text = "CLAIM"
claimButton.AutoButtonColor = false
claimButton.BorderSizePixel = 0
claimButton.Parent = panel
UIStyle.corner(claimButton, 5)
UIStyle.textFits(claimButton, 12, 19)
UIStyle.clamp(claimButton, 200, 44, 380, 56)
UIStyle.hoverable(claimButton, function() return state ~= nil and state.CanClaim end)

local function formatCountdown(seconds)
	seconds = math.max(0, math.floor(seconds))
	return ("%dh %02dm"):format(math.floor(seconds / 3600), math.floor((seconds % 3600) / 60))
end

local function render()
	if not state then return end
	local week = state.Week or {}
	local claimDay = state.Day or 1

	for day = 1, 7 do
		local card = dayCards[day]
		local entry = week[day]
		if entry then
			card.Cash.Text = ("$%d"):format(entry.Cash or 0)
			local bits = {}
			if (entry.Charges or 0) > 0 then table.insert(bits, ("%d C4"):format(entry.Charges)) end
			if (entry.BoostSeconds or 0) > 0 then
				table.insert(bits, ("%.1fx\n%dm"):format(entry.BoostMultiplier or 1.5,
					math.floor(entry.BoostSeconds / 60)))
			end
			card.Extra.Text = table.concat(bits, "\n")
		end

		-- Already-claimed days in this streak read as done; the day on
		-- offer is highlighted; future days stay dim.
		local claimed = (day < claimDay) or (not state.CanClaim and day <= claimDay)
		local isTarget = state.CanClaim and day == claimDay
		if isTarget then
			card.Card.BackgroundColor3 = Color3.fromRGB(25, 47, 34)
			card.Cap.BackgroundColor3 = Color3.fromRGB(45, 91, 57)
			card.CapFoot.BackgroundColor3 = Color3.fromRGB(45, 91, 57)
			card.Head.TextColor3 = C.Good
			card.Cash.TextColor3 = C.Text
			card.Extra.TextColor3 = C.Good
			card.Tick.Text = "◆"
			card.Tick.TextColor3 = C.Good
			card.Stroke.Color = C.Good
			card.Stroke.Transparency = 0
		elseif claimed then
			card.Card.BackgroundColor3 = Color3.fromRGB(18, 26, 20)
			card.Cap.BackgroundColor3 = Color3.fromRGB(26, 38, 29)
			card.CapFoot.BackgroundColor3 = Color3.fromRGB(26, 38, 29)
			card.Head.TextColor3 = C.Good
			card.Cash.TextColor3 = C.Dim
			card.Extra.TextColor3 = C.Stroke
			card.Tick.Text = "✓"
			card.Tick.TextColor3 = C.Good
			card.Stroke.Color = C.Good
			card.Stroke.Transparency = 0.62
		else
			card.Card.BackgroundColor3 = Color3.fromRGB(16, 19, 28)
			card.Cap.BackgroundColor3 = Color3.fromRGB(24, 28, 38)
			card.CapFoot.BackgroundColor3 = Color3.fromRGB(24, 28, 38)
			card.Head.TextColor3 = C.Dim
			card.Cash.TextColor3 = C.Dim
			card.Extra.TextColor3 = C.Stroke
			card.Tick.Text = ""
			card.Stroke.Color = C.Stroke
			card.Stroke.Transparency = 0.62
		end

		-- Day 7 keeps a gold spine even while locked: it's the reason to
		-- keep the streak alive, so it should always look like the prize.
		if day == 7 and not isTarget then
			card.Head.TextColor3 = claimed and C.Good or C.Gold
			if not claimed then
				card.Stroke.Color = C.Gold
				card.Stroke.Transparency = 0.45
			end
		end
	end

	-- The claimable card breathes so the eye lands on it immediately.
	local targetCard = state.CanClaim and dayCards[claimDay]
	if targetCard and not cardPulseRunning then
		cardPulseRunning = true
		task.spawn(function()
			while cardPulseRunning and state and state.CanClaim do
				local live = dayCards[state.Day or 1]
				if not live then break end
				TweenService:Create(live.Stroke, TweenInfo.new(0.75), { Transparency = 0.55 }):Play()
				task.wait(0.75)
				if not (state and state.CanClaim) then break end
				TweenService:Create(live.Stroke, TweenInfo.new(0.75), { Transparency = 0 }):Play()
				task.wait(0.75)
			end
			cardPulseRunning = false
		end)
	elseif not state.CanClaim then
		cardPulseRunning = false
	end

	if state.CanClaim then
		subtitle.Text = ("DAY %d IS READY. MISS A DAY AND THE STREAK RESETS."):format(claimDay)
		claimButton.Text = "CLAIM"
		claimButton.BackgroundColor3 = Color3.fromRGB(45, 91, 57)
		claimButton.TextColor3 = C.Good
		claimButton.Active = true
		-- Claimable: pulse rather than sit permanently coloured. A static
		-- highlight competes with SHOP's gold and reads as "this button
		-- is just yellow"; a pulse reads as "something is waiting".
		openStroke.Color = C.Good
		openButton.TextColor3 = C.Good
		if not pulseRunning then
			pulseRunning = true
			task.spawn(function()
				while pulseRunning and state and state.CanClaim do
					TweenService:Create(openStroke, TweenInfo.new(0.7), { Transparency = 0 }):Play()
					task.wait(0.7)
					if not (state and state.CanClaim) then break end
					TweenService:Create(openStroke, TweenInfo.new(0.7), { Transparency = 0.65 }):Play()
					task.wait(0.7)
				end
				pulseRunning = false
				openStroke.Transparency = 0.3
			end)
		end
	else
		subtitle.Text = ("NEXT CUT IN %s"):format(formatCountdown(state.SecondsUntilNext or 0))
		claimButton.Text = ("BACK IN %s"):format(formatCountdown(state.SecondsUntilNext or 0))
		claimButton.BackgroundColor3 = C.PanelHot
		claimButton.TextColor3 = C.Dim
		claimButton.Active = false
		pulseRunning = false
		openStroke.Color = C.Stroke
		openStroke.Transparency = 0.3
		openButton.TextColor3 = C.Dim
	end
end

local function setOpen(open)
	if open then menuFocus:Fire("Daily") end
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
	if owner ~= "Daily" and panel.Visible then setOpen(false) end
end)

openButton.MouseButton1Click:Connect(function() setOpen(not panel.Visible) end)
closeButton.MouseButton1Click:Connect(function() setOpen(false) end)
claimButton.MouseButton1Click:Connect(function()
	if not state or not state.CanClaim then
		UIStyle.playSound("Denied")
		UIStyle.shake(claimButton)
		return
	end
	Remotes.Get(Remotes.DAILY_CLAIM):FireServer()
end)

Remotes.Get(Remotes.DAILY_STATE).OnClientEvent:Connect(function(newState)
	if typeof(newState) ~= "table" then return end
	-- A claim just landed if a reward WAS available and now isn't.
	-- Checking the transition rather than the flag keeps the chime off
	-- the join packet, where CanClaim is simply already false.
	local justClaimed = state ~= nil and state.CanClaim and not newState.CanClaim
	state = newState
	render()

	if justClaimed then
		UIStyle.playSound("Claim")
		local card = dayCards[newState.Day or 1]
		if card then
			local scale = card.Card:FindFirstChild("PopScale")
			if not scale then
				scale = Instance.new("UIScale")
				scale.Name = "PopScale"
				scale.Parent = card.Card
			end
			UIStyle.pop(scale, 1.22, 0.34)
		end
	end

	-- Open once on join if something's waiting. A reward the player
	-- never sees is worth nothing for retention.
	if state.CanClaim and not autoOpened then
		autoOpened = true
		task.delay(2.5, function() -- let the world load first
			if state and state.CanClaim then setOpen(true) end
		end)
	end
end)

-- Local countdown between server syncs, purely for smoothness.
task.spawn(function()
	while true do
		task.wait(1)
		if state and not state.CanClaim and (state.SecondsUntilNext or 0) > 0 then
			state.SecondsUntilNext -= 1
			render()
		end
	end
end)
