-- ============================================================
-- MALL LOCKDOWN · First-run objective feed
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  OnboardingPrompts
--
-- A compact security-terminal objective feed, not a generic floating
-- rounded card. It watches real player events and vanishes permanently
-- after the first successful bank.
-- ============================================================

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))

local C = UIStyle.Colors
local player = Players.LocalPlayer

local firstTimer = false
Remotes.Get(Remotes.PLAYER_FLAGS).OnClientEvent:Connect(function(flags)
	firstTimer = flags.FirstTimer == true
end)

local gui = Instance.new("ScreenGui")
gui.Name = "Onboarding"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = player:WaitForChild("PlayerGui")
UIStyle.responsive(gui)

-- Terminal-style bottom objective feed: square edges, a thin scanline,
-- left serial stripe, and two typographic weights instead of another pill.
local card = Instance.new("Frame")
card.Name = "ObjectiveFeed"
card.AnchorPoint = Vector2.new(0.5, 1)
card.Size = UDim2.new(0.46, 0, 0, 54)
card.Position = UDim2.new(0.5, 0, 1, -118)
card.BackgroundColor3 = C.Bg
card.BackgroundTransparency = 1
card.BorderSizePixel = 0
card.Parent = gui
UIStyle.clamp(card, 330, 50, 650, 58)
local cardStroke = UIStyle.stroke(card, C.Stroke, 1, 1)

local stripe = Instance.new("Frame")
stripe.BorderSizePixel = 0
stripe.BackgroundColor3 = C.Gold
stripe.BackgroundTransparency = 1
stripe.Size = UDim2.new(0, 3, 1, -12)
stripe.Position = UDim2.new(0, 8, 0, 6)
stripe.Parent = card

local header = UIStyle.label(card, {
	text = "// FIRST JOB", size = UDim2.new(1, -36, 0, 14), pos = UDim2.new(0, 20, 0, 5),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Gold, min = 7, max = 10,
})
header.TextTransparency = 1

local label = UIStyle.label(card, {
	text = "", size = UDim2.new(1, -40, 0, 29), pos = UDim2.new(0, 20, 0, 19),
	align = Enum.TextXAlignment.Left, bold = false, color = C.Text, min = 10, max = 16,
})
label.RichText = true
label.TextWrapped = true
label.TextTransparency = 1
label.TextStrokeTransparency = 1

local hintToken = 0
local objectiveNumber = 0
local function show(text, seconds, heading)
	hintToken += 1
	objectiveNumber += 1
	local token = hintToken
	header.Text = heading or ("// OBJECTIVE %02d"):format(objectiveNumber)
	label.Text = text

	local fadeIn = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(card, fadeIn, { BackgroundTransparency = 0.08 }):Play()
	TweenService:Create(cardStroke, fadeIn, { Transparency = 0.18 }):Play()
	TweenService:Create(stripe, fadeIn, { BackgroundTransparency = 0 }):Play()
	TweenService:Create(header, fadeIn, { TextTransparency = 0 }):Play()
	TweenService:Create(label, fadeIn, { TextTransparency = 0, TextStrokeTransparency = 0.85 }):Play()

	task.delay(seconds, function()
		if hintToken ~= token then return end
		local fadeOut = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(card, fadeOut, { BackgroundTransparency = 1 }):Play()
		TweenService:Create(cardStroke, fadeOut, { Transparency = 1 }):Play()
		TweenService:Create(stripe, fadeOut, { BackgroundTransparency = 1 }):Play()
		TweenService:Create(header, fadeOut, { TextTransparency = 1 }):Play()
		TweenService:Create(label, fadeOut, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	end)
end

local function waitForFirstTimer()
	while not firstTimer do task.wait(1) end
end

local function characterHasTool()
	local character = player.Character
	return character ~= nil and character:FindFirstChild(Config.TOOL_NAME) ~= nil
end

task.spawn(function()
	waitForFirstTimer()
	task.wait(1.2)

	show("<b>EQUIP</b> your sledgehammer. Press <b>1</b> to get started.", 12, "// FIRST JOB")
	while firstTimer and not characterHasTool() do task.wait(0.5) end
	if not firstTimer then return end

	show("Find a <b>GOLD OUTLINE</b> and <b>CLICK / TAP</b> to break it.", 12)
	local landed = false
	local connection
	connection = Remotes.Get(Remotes.IMPACT).OnClientEvent:Connect(function(_pos, _normal, _kill, hitter)
		if hitter == player then
			landed = true
			connection:Disconnect()
		end
	end)
	local waited = 0
	while firstTimer and not landed and waited < 25 do
		task.wait(0.5)
		waited += 0.5
	end
	if connection.Connected then connection:Disconnect() end
	if not firstTimer then return end

	show("Collect the <b>LOOT</b>. It fills your BAG, not your bank.", 12)
	local grabbed = false
	local carryConnection
	carryConnection = Remotes.Get(Remotes.CARRIED).OnClientEvent:Connect(function(amount)
		if amount > 0 then
			grabbed = true
			carryConnection:Disconnect()
		end
	end)
	waited = 0
	while firstTimer and not grabbed and waited < 25 do
		task.wait(0.5)
		waited += 0.5
	end
	if carryConnection.Connected then carryConnection:Disconnect() end
	if not firstTimer then return end

	show("Loot only counts if you <b>EXTRACT</b>. Watch the alarm.", 7, "// THE RULE")
end)

local seenLockdown = false
Remotes.Get(Remotes.HEIST_STATE).OnClientEvent:Connect(function(state)
	if firstTimer and state.Phase == "Lockdown" and not seenLockdown then
		seenLockdown = true
		show("<b>LOCKDOWN.</b> Get greedy—or sprint to the green <b>EXTRACTION</b> pad.", 8, "// SECURITY RESPONSE")
	elseif firstTimer and state.Phase == "Calm" then
		seenLockdown = false
	end
end)

Remotes.Get(Remotes.HEIST_RESULT).OnClientEvent:Connect(function(won)
	if not firstTimer then return end
	if won then
		show("<b>BANKED.</b> Armory upgrades are available top-right.", 8, "// JOB COMPLETE")
	else
		show("<b>BUSTED.</b> The bag only counts if you get out.", 8, "// JOB LOST")
	end
end)
