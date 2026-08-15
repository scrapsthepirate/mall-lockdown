-- ============================================================
-- MALL HEIST · Step 3: Alarm + Extraction (polished UI)
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  HeistHUD
--
-- The run-loop HUD, rebuilt in the polish round:
--   * top-center: ALARM bar (green -> red), "TONIGHT" modifier
--     chip pinned under it during Calm, lockdown countdown takes
--     that slot when the sirens start
--   * top-right:  BAG pill (unbanked, losable) over BANK pill
--   * center:     banner card (LOCKDOWN / CLEAN GETAWAY / BUSTED)
--   * bottom:     extraction channel bar while standing in zone
--
-- SCALE-SAFE, FINALLY: the old build hardcoded pixel widths and
-- "sometimes scaled wrong" because a 320px bar is big on a phone
-- and speck-sized at 4K. Now every container is sized in SCALE
-- with pixel CLAMPS (UIStyle.clamp), and every text is TextScaled
-- with min/max limits. Same UI reads right on every screen.
--
-- All state arrives via remotes — this script never drives the game.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local UIImages = require(Shared:WaitForChild("UIImages"))

local C = UIStyle.Colors
local player = Players.LocalPlayer

-- ---------- helpers ----------
-- Delegates to the shared formatter so all three panels abbreviate
-- identically. Big numbers become 4M / 1.23M instead of 4,000,000.
local function commas(n)
	return UIStyle.short(n)
end

-- A compact slot/counter roll for live HUD values. It does not change
-- game state — it only lets the displayed digits tick into their latest
-- server-authoritative value. A new update starts from the current
-- visible number, so frequent alarm packets never snap backward.
local rollingNumbers = {}
local function rollNumber(key, label, target, formatter)
	target = math.max(0, math.floor(target + 0.5))
	local state = rollingNumbers[key]
	if not state then
		-- HUD labels are authored at zero, so a returning player's bank
		-- and the first nonzero bag both get their satisfying first roll.
		state = { Value = 0, Token = 0 }
		rollingNumbers[key] = state
	end
	if state.Value == target then
		label.Text = formatter(target)
		return
	end

	state.Token += 1
	local token = state.Token
	local start = state.Value
	-- Bigger payouts get more visible digit travel, capped so UI stays snappy.
	local duration = math.clamp(0.14 + math.sqrt(math.abs(target - start)) * 0.012, 0.14, 0.46)
	task.spawn(function()
		local began = os.clock()
		while token == state.Token do
			local t = math.clamp((os.clock() - began) / duration, 0, 1)
			local ease = 1 - (1 - t) ^ 3
			state.Value = math.floor(start + (target - start) * ease + 0.5)
			label.Text = formatter(state.Value)
			if t >= 1 then break end
			RunService.Heartbeat:Wait()
		end
	end)
end

local function moneyText(value)
	return ("$%s"):format(commas(value))
end

local function playStinger(soundId, volume, pitch)
	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.Volume = volume
	sound.PlaybackSpeed = pitch
	sound.Parent = player:WaitForChild("PlayerGui")
	sound:Play()
	Debris:AddItem(sound, 3)
end

-- A labeled bar (back + fill + inner text), used for alarm + extract.
local function makeBar(parent, size, pos, anchor, fillColor, clamp)
	local back = UIStyle.pill(parent, {
		name = "Bar", size = size, pos = pos, anchor = anchor,
		bg = C.Bg, stroke = C.Stroke, corner = 10, clamp = clamp,
	})
	UIStyle.depth(back)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BorderSizePixel = 0
	fill.BackgroundColor3 = fillColor
	fill.Size = UDim2.new(0, 0, 1, 0)
	fill.ZIndex = 1
	fill.Parent = back
	UIStyle.corner(fill, 10)
	UIStyle.depth(fill)
	local text = UIStyle.label(back, {
		text = "", size = UDim2.new(1, -8, 1, -2), pos = UDim2.new(0, 4, 0, 1),
		bold = true, color = C.Text, min = 9, max = 13,
	})
	text.ZIndex = 2
	return back, fill, text
end

-- A two-part pill: dim TAG on the left, bold VALUE on the right.
local function makeStatPill(parent, name, tag, bg, valueColor, pos, tagColor)
	local pill = UIStyle.pill(parent, {
		name = name, size = UDim2.new(0.16, 0, 0, 32), pos = pos,
		anchor = Vector2.new(1, 0), bg = bg, corner = 9,
		stroke = valueColor, strokeTransparency = 0.45,
		clamp = { 150, 28, 260, 40 }, -- max roomy enough for the pop animation
	})
	-- Optional cash glyph. Tinted to the pill's own value color so one
	-- uploaded icon serves both the green BAG and the white BANK without
	-- needing two uploads. Text shifts right only when it actually renders.
	local coin = UIImages.Make(pill, UIImages.CashIcon, {
		size = UDim2.fromOffset(18, 18), pos = UDim2.new(0, 9, 0.5, 0),
		anchor = Vector2.new(0, 0.5), tint = valueColor,
	})
	local tagX = coin and 31 or 10
	UIStyle.label(pill, {
		text = tag, size = UDim2.new(0.4, -8, 1, 0), pos = UDim2.new(0, tagX, 0, 0),
		align = Enum.TextXAlignment.Left, bold = true, color = tagColor or C.Dim, min = 9, max = 13,
	})
	local value = UIStyle.label(pill, {
		text = "$0", size = UDim2.new(0.6, -10, 1, 0), pos = UDim2.new(0.4, 0, 0, 0),
		align = Enum.TextXAlignment.Right, bold = true, color = valueColor, min = 12, max = 19,
	})
	return pill, value
end

-- ---------- build UI ----------
local gui = Instance.new("ScreenGui")
gui.Name = "HeistHUD"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
-- Base HUD deliberately sits BELOW the menus (Armory 6, Shop 7) so an
-- open panel covers it. Alerts are a separate, much higher layer below.
gui.DisplayOrder = 2
gui.Parent = player:WaitForChild("PlayerGui")
UIStyle.responsive(gui)

-- === Endless-wing depth (top left) ===
local depthPill = UIStyle.pill(gui, {
	name = "DepthPill", size = UDim2.new(0.20, 0, 0, 42), pos = UDim2.new(0, 12, 0, 104),
	bg = C.Panel, corner = 9, stroke = C.Gold, strokeTransparency = 0.42,
	clamp = { 190, 38, 310, 44 },
})
local depthLabel = UIStyle.label(depthPill, {
	text = "HUB", size = UDim2.new(1, -14, 0, 20), pos = UDim2.new(0, 7, 0, 2),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Gold, min = 9, max = 14,
})
local depthSubLabel = UIStyle.label(depthPill, {
	text = "WING READY", size = UDim2.new(1, -14, 0, 15), pos = UDim2.new(0, 7, 0, 22),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 8, max = 10,
})

-- === Alarm meter (top center) ===
local alarmGroup = Instance.new("Frame")
alarmGroup.Name = "AlarmGroup"
alarmGroup.BackgroundTransparency = 1
alarmGroup.AnchorPoint = Vector2.new(0.5, 0)
alarmGroup.Position = UDim2.new(0.5, 0, 0, 50)
alarmGroup.Size = UDim2.new(0.26, 0, 0, 42)
alarmGroup.Parent = gui
UIStyle.clamp(alarmGroup, 220, 42, 480, 42)

UIStyle.label(alarmGroup, {
	text = "A L A R M", size = UDim2.new(1, 0, 0, 12), pos = UDim2.new(0, 0, 0, 0),
	bold = true, color = C.Dim, min = 9, max = 12, stroke = true,
})
local _, alarmFill, alarmText = makeBar(alarmGroup,
	UDim2.new(1, 0, 0, 22), UDim2.new(0, 0, 0, 16), Vector2.new(0, 0),
	C.Good, nil)

-- Optional alarm glyph, parked just OUTSIDE the bar's left edge so it
-- never overlaps the fill or the percentage text inside it. It pulses
-- with the bar during lockdown (driven in the phase handler below).
local alarmIcon = UIImages.Make(alarmGroup, UIImages.AlarmIcon, {
	size = UDim2.fromOffset(24, 24), pos = UDim2.new(0, -30, 0, 15),
	anchor = Vector2.new(0, 0), tint = C.Bad,
})

-- === Tonight-modifier chip (Calm) / lockdown countdown (same slot) ===
local modChip = UIStyle.pill(gui, {
	name = "ModChip", size = UDim2.new(0.22, 0, 0, 20), pos = UDim2.new(0.5, 0, 0, 98),
	anchor = Vector2.new(0.5, 0), bg = C.Panel, corner = 10,
	stroke = C.Gold, strokeTransparency = 0.35, clamp = { 160, 20, 360, 22 },
})
modChip.Visible = false
local modChipLabel = UIStyle.label(modChip, {
	text = "", size = UDim2.new(1, -16, 1, 0), pos = UDim2.new(0, 8, 0, 0),
	bold = true, color = C.Gold, min = 9, max = 13,
})

-- === Optional run contract (always below the modifier/countdown slot) ===
-- The countdown is FAR taller than the modifier chip it replaces, so the
-- contract needs two parked positions instead of one. The old build kept
-- it at 122 in both phases, which put the big red clock straight through
-- the contract text during every lockdown.
local CONTRACT_Y_CALM = 122
local CONTRACT_Y_LOCKDOWN = 152
local contractChip = UIStyle.pill(gui, {
	name = "ContractChip", size = UDim2.new(0.30, 0, 0, 36), pos = UDim2.new(0.5, 0, 0, CONTRACT_Y_CALM),
	anchor = Vector2.new(0.5, 0), bg = C.Panel, corner = 10,
	stroke = C.Warn, strokeTransparency = 0.38, clamp = { 250, 34, 450, 40 },
})
contractChip.Visible = false
local contractTitle = UIStyle.label(contractChip, {
	text = "", size = UDim2.new(1, -16, 0, 17), pos = UDim2.new(0, 8, 0, 2),
	bold = true, color = C.Warn, min = 8, max = 12,
})
local contractProgress = UIStyle.label(contractChip, {
	text = "", size = UDim2.new(1, -16, 0, 14), pos = UDim2.new(0, 8, 0, 19),
	bold = true, color = C.Dim, min = 8, max = 10,
})

-- The clock lives in its own holder so the per-second pulse can scale it
-- from the CENTER without a UIScale on the label fighting TextScaled.
local countdownHolder = Instance.new("Frame")
countdownHolder.Name = "CountdownHolder"
countdownHolder.BackgroundTransparency = 1
-- Anchored at its own CENTER so the pulse grows symmetrically instead of
-- only downward into the contract chip.
countdownHolder.AnchorPoint = Vector2.new(0.5, 0.5)
-- Vertical center of the 44px slot that starts just below the alarm bar
-- (which ends at 92), leaving room for the 1.18x overshoot.
countdownHolder.Position = UDim2.new(0.5, 0, 0, 120)
countdownHolder.Size = UDim2.new(0.22, 0, 0, 44)
countdownHolder.Visible = false
countdownHolder.Parent = gui
UIStyle.clamp(countdownHolder, 200, 44, 400, 44)

-- Pivots the pulse about the middle of the clock instead of its top-left.
local countdownScale = Instance.new("UIScale")
countdownScale.Name = "CountdownPulse"
countdownScale.Parent = countdownHolder

-- TRUE CENTERING: the seconds and the hundredths are laid out as one
-- horizontal group that the layout centers for us. The previous version
-- parked them in fixed-fraction boxes (seconds right-aligned ending at
-- 62%, hundredths starting at 63%), which centered the SEAM rather than
-- the text — pushing the whole clock ~25px right of screen center.
local countdownLayout = Instance.new("UIListLayout")
countdownLayout.FillDirection = Enum.FillDirection.Horizontal
countdownLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
countdownLayout.VerticalAlignment = Enum.VerticalAlignment.Center
countdownLayout.SortOrder = Enum.SortOrder.LayoutOrder
countdownLayout.Padding = UDim.new(0, 3)
countdownLayout.Parent = countdownHolder

-- AutomaticSize.X + a fixed TextSize lets each label be exactly as wide as
-- its glyphs, which is what makes the group center honestly. Responsive
-- scaling still works: the ScreenGui's ResponsiveScale UIScale multiplies
-- text size along with everything else, so this stays correct on phones.
local countdown = Instance.new("TextLabel")
countdown.Name = "CountdownSeconds"
countdown.BackgroundTransparency = 1
countdown.AutomaticSize = Enum.AutomaticSize.X
countdown.Size = UDim2.new(0, 0, 0, 44)
countdown.Font = UIStyle.FontBold
countdown.TextSize = 38
countdown.TextColor3 = C.Bad
countdown.TextStrokeTransparency = 0.75
countdown.TextYAlignment = Enum.TextYAlignment.Center
countdown.Text = ""
countdown.LayoutOrder = 1
countdown.Parent = countdownHolder

local countdownMs = Instance.new("TextLabel")
countdownMs.Name = "CountdownHundredths"
countdownMs.BackgroundTransparency = 1
countdownMs.AutomaticSize = Enum.AutomaticSize.X
countdownMs.Size = UDim2.new(0, 0, 0, 44)
countdownMs.Font = UIStyle.FontBold
countdownMs.TextSize = 20
countdownMs.TextColor3 = C.Bad
countdownMs.TextStrokeTransparency = 0.75
-- Sits low against the big digits like a subscript rather than floating
-- at their mid-height.
countdownMs.TextYAlignment = Enum.TextYAlignment.Bottom
countdownMs.Text = ""
countdownMs.LayoutOrder = 2
countdownMs.TextTransparency = 0.25 -- subordinate to the whole seconds
countdownMs.Parent = countdownHolder

local msPadding = Instance.new("UIPadding")
msPadding.PaddingBottom = UDim.new(0, 7)
msPadding.Parent = countdownMs

-- === BAG / BANK (top right) ===
local bagPill, bagValue = makeStatPill(gui, "BagPill", "BAG",
	Color3.fromRGB(20, 40, 28), C.Good, UDim2.new(1, -12, 0, 104), C.Good)
local _, bankValue = makeStatPill(gui, "BankPill", "BANK",
	C.Panel, C.Text, UDim2.new(1, -12, 0, 142))
local BAG_SIZE = bagPill.Size -- pop target, so gains feel earned

-- === Alert layer ===
-- Banners and NOTICE messages are TIME-CRITICAL and transient: "LOCKDOWN",
-- "no charges left", "purchase granted". They were on the base HUD at
-- DisplayOrder 0, so an open Armory/Shop/Stamps panel hid them completely
-- and the player never learned why an action failed.
--
-- 30 puts them above every menu (max 7) and above the run summary (20),
-- but still below the debug visualizer (100).
local alertGui = Instance.new("ScreenGui")
alertGui.Name = "HeistAlerts"
alertGui.ResetOnSpawn = false
alertGui.IgnoreGuiInset = true
alertGui.DisplayOrder = 30
alertGui.Parent = player:WaitForChild("PlayerGui")
UIStyle.responsive(alertGui)

-- === Center banner card ===
local bannerCard = UIStyle.pill(alertGui, {
	name = "BannerCard", size = UDim2.new(0.52, 0, 0, 88), pos = UDim2.new(0.5, 0, 0.3, 0),
	anchor = Vector2.new(0.5, 0), bg = C.Bg, bgTransparency = 1, corner = 14,
	stroke = C.Gold, strokeTransparency = 1, clamp = { 340, 74, 760, 96 },
})
local bannerStroke = bannerCard:FindFirstChildOfClass("UIStroke")
local banner = UIStyle.label(bannerCard, {
	text = "", size = UDim2.new(0.92, 0, 0.6, 0), pos = UDim2.new(0.04, 0, 0.06, 0),
	bold = true, color = C.Text, min = 26, max = 46, stroke = true,
})
banner.Font = UIStyle.FontBold
banner.TextTransparency = 1; banner.TextStrokeTransparency = 1
local subBanner = UIStyle.label(bannerCard, {
	text = "", size = UDim2.new(0.92, 0, 0.3, 0), pos = UDim2.new(0.04, 0, 0.62, 0),
	bold = false, color = C.Dim, min = 11, max = 17, stroke = true,
})
subBanner.TextTransparency = 1; subBanner.TextStrokeTransparency = 1

-- === Red flash overlay ===
local flash = Instance.new("Frame")
flash.Name = "Flash"
flash.Size = UDim2.fromScale(1, 1)
flash.BackgroundColor3 = C.Bad
flash.BackgroundTransparency = 1
flash.BorderSizePixel = 0
flash.Parent = alertGui -- full-screen flash belongs on the alert layer

-- === Lockdown stamp ===
-- Big one-shot overlay when the sirens start. Sized in SCALE so it reads
-- the same on a phone and a monitor, and held in a center-anchored
-- holder so the slam-in scales about its middle rather than a corner —
-- the same mistake the loot popup had.
local stampHolder = Instance.new("Frame")
stampHolder.Name = "LockdownStamp"
stampHolder.AnchorPoint = Vector2.new(0.5, 0.5)
stampHolder.Position = UDim2.new(0.5, 0, 0.42, 0)
stampHolder.Size = UDim2.new(0.34, 0, 0.34, 0)
stampHolder.BackgroundTransparency = 1
stampHolder.Visible = false
stampHolder.Parent = alertGui
UIStyle.clamp(stampHolder, 220, 220, 460, 460)

local stampScale = Instance.new("UIScale")
stampScale.Parent = stampHolder

local stampImage = UIImages.Make(stampHolder, UIImages.LockdownStamp, {
	size = UDim2.fromScale(1, 1), pos = UDim2.fromScale(0.5, 0.5),
	anchor = Vector2.new(0.5, 0.5),
})
if stampImage then
	stampImage.Rotation = -12 -- reads as a stamped mark, not a UI element
end

local stampToken = 0
local function slamStamp()
	-- No id pasted = no stamp. The banner still carries the message.
	if not stampImage then return end
	stampToken += 1
	local token = stampToken

	stampHolder.Visible = true
	stampScale.Scale = 2.4
	stampImage.ImageTransparency = 1

	TweenService:Create(stampScale,
		TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Scale = 1 }):Play()
	TweenService:Create(stampImage, TweenInfo.new(0.12), { ImageTransparency = 0 }):Play()

	task.delay(1.5, function()
		if stampToken ~= token then return end
		local fade = TweenService:Create(stampImage, TweenInfo.new(0.5), { ImageTransparency = 1 })
		fade:Play()
		fade.Completed:Once(function()
			if stampToken == token then stampHolder.Visible = false end
		end)
	end)
end

-- === Extraction channel bar (bottom center) ===
local extractGroup = Instance.new("Frame")
extractGroup.Name = "ExtractGroup"
extractGroup.BackgroundTransparency = 1
extractGroup.AnchorPoint = Vector2.new(0.5, 1)
extractGroup.Position = UDim2.new(0.5, 0, 1, -70)
extractGroup.Size = UDim2.new(0.22, 0, 0, 42)
extractGroup.Visible = false
extractGroup.Parent = gui
UIStyle.clamp(extractGroup, 210, 42, 360, 44)
local extractTitle = UIStyle.label(extractGroup, {
	text = "E X T R A C T I N G", size = UDim2.new(1, 0, 0, 14), pos = UDim2.new(0, 0, 0, 0),
	bold = true, color = C.Good, min = 10, max = 13, stroke = true,
})
local _, extractFill = makeBar(extractGroup,
	UDim2.new(1, 0, 0, 20), UDim2.new(0, 0, 0, 20), Vector2.new(0, 0),
	C.Good, nil)

-- ---------- UI behaviors ----------
local bannerToken = 0
local function showBanner(text, color, subtext)
	bannerToken += 1
	local token = bannerToken
	banner.Text = text
	banner.TextColor3 = color
	subBanner.Text = subtext or ""
	TweenService:Create(bannerCard, TweenInfo.new(0.18), { BackgroundTransparency = 0.3 }):Play()
	TweenService:Create(bannerStroke, TweenInfo.new(0.18), { Transparency = 0.35 }):Play()
	for _, element in ipairs({ banner, subBanner }) do
		TweenService:Create(element, TweenInfo.new(0.18), { TextTransparency = 0, TextStrokeTransparency = 0.5 }):Play()
	end
	task.delay(3, function()
		if bannerToken ~= token then return end -- a newer banner took over
		TweenService:Create(bannerCard, TweenInfo.new(0.6), { BackgroundTransparency = 1 }):Play()
		TweenService:Create(bannerStroke, TweenInfo.new(0.6), { Transparency = 1 }):Play()
		for _, element in ipairs({ banner, subBanner }) do
			TweenService:Create(element, TweenInfo.new(0.6), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

local function flashScreen()
	flash.BackgroundTransparency = 0.75
	TweenService:Create(flash, TweenInfo.new(0.8), { BackgroundTransparency = 1 }):Play()
end

-- Returns the whole-seconds clock and the hundredths separately.
-- NOTE: this floors rather than ceils. With hundredths visible, ceiling
-- would display "0:41.00" while 40.99s remain — the fraction would read
-- as a lie against the number beside it.
local function formatTime(seconds)
	seconds = math.max(0, seconds)
	local whole = math.floor(seconds)
	local hundredths = math.floor((seconds - whole) * 100 + 0.0001)
	return ("%d:%02d"):format(math.floor(whole / 60), whole % 60), ("%02d"):format(hundredths)
end

local function setExtractProgress(fraction)
	if fraction <= 0 then
		extractGroup.Visible = false
		extractFill.Size = UDim2.new(0, 0, 1, 0)
	else
		extractGroup.Visible = true
		extractFill:TweenSize(UDim2.new(fraction, 0, 1, 0), Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.12, true)
	end
end

-- ---------- lockdown clock ----------
-- Predicted locally between server packets. The server stays the single
-- source of truth: every HeistState packet re-anchors this, so the local
-- clock can drift for at most one broadcast interval and never decides
-- anything. It is display only.
local clockTarget = 0      -- TimeLeft reported by the newest packet
local clockAnchor = 0      -- os.clock() when that packet arrived
local clockActive = false
local lastWholeSecond = -1
local pulseTween = nil

-- The same "boing" language as the BAG pill: overshoot on Back/Out, then
-- settle. Reusing the motion vocabulary is why it reads as one interface.
local function pulseClock()
	if pulseTween then pulseTween:Cancel() end
	countdownScale.Scale = 1.18
	pulseTween = TweenService:Create(countdownScale,
		TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	pulseTween:Play()
end

RunService.RenderStepped:Connect(function()
	if not clockActive then return end

	local remaining = math.max(0, clockTarget - (os.clock() - clockAnchor))
	local whole, hundredths = formatTime(remaining)
	countdown.Text = whole
	countdownMs.Text = "." .. hundredths

	-- Tick on each whole second crossing. Driving this off the DISPLAYED
	-- value (not a timer) keeps the pop exactly on the digit change.
	local currentSecond = math.floor(remaining)
	if currentSecond ~= lastWholeSecond then
		if lastWholeSecond >= 0 then pulseClock() end
		lastWholeSecond = currentSecond
	end

	-- Final ten seconds go hot: the clock brightens and the hundredths
	-- come up to full strength, so the last stretch feels different.
	if remaining <= 10 then
		countdown.TextColor3 = C.Bad
		countdownMs.TextTransparency = 0
	else
		countdown.TextColor3 = C.Bad
		countdownMs.TextTransparency = 0.25
	end
end)

-- Active extraction gets an escalating personal confirmation pulse.
-- Only increasing channel progress plays it (walking OUT makes no noise).
local lastExtractFraction = 0
local lastExtractPulseAt = 0
local function extractionPulse(fraction)
	local now = os.clock()
	local interval = 0.48 - 0.25 * fraction -- quicker as the bar fills
	if fraction > lastExtractFraction and now - lastExtractPulseAt >= interval then
		lastExtractPulseAt = now
		playStinger(Config.SOUND_EXTRACT_CHANNEL, 0.22, 0.82 + fraction * 0.42)
	end
	lastExtractFraction = fraction
	if fraction <= 0 then lastExtractPulseAt = 0 end
end

-- ---------- remote handlers ----------
local lastPhase = nil
local lastModifierRoll = nil
Remotes.Get(Remotes.HEIST_STATE).OnClientEvent:Connect(function(state)
	-- A modifier NAME is not enough to identify a new mall: the same
	-- modifier can roll twice in a row. ModifierRoll increments for
	-- every RerollMall(), so its big intro always earns one showing.
	-- The fallback keeps this HUD friendly to an older server during a
	-- Studio hot-reload.
	local rollKey = state.ModifierRoll
	if rollKey == nil then
		rollKey = state.ModifierBanner or "plain-night"
	end

	-- THE "MODIFIER NEVER SHOWS" BUG:
	-- HeistService's reset calls VarietyService.RerollMall() and only
	-- LATER sets phase = Calm. In between, WingService.ResetRun() calls
	-- RefreshState(), which broadcasts the NEW ModifierRoll while the
	-- phase is still "Result". The old code consumed the roll on that
	-- packet, so by the time the real Calm packet arrived the roll was
	-- no longer new and the intro banner was skipped entirely.
	--
	-- Only consume the roll once the run is actually playable.
	local newModifierRoll = false
	if state.Phase == "Calm" and rollKey ~= lastModifierRoll then
		newModifierRoll = true
		lastModifierRoll = rollKey
	end

	local depth = state.Depth or 0
	local homeRooms = state.HomeRooms or depth
	local furthestDepth = state.FurthestDepth or 0
	if depth > 0 then
		depthLabel.Text = ("DEPTH %02d  ·  HOME %d"):format(depth, homeRooms)
		depthSubLabel.Text = ("×%.2f LOOT  ·  BEST %02d"):format(state.DepthMultiplier or 1, furthestDepth)
	else
		if state.WingAccessOpen == false then
			depthLabel.Text = "ANNEX LOCKED"
			depthSubLabel.Text = "UNLOCK THE HUB GATE"
		else
			depthLabel.Text = "HUB"
			depthSubLabel.Text = furthestDepth > 0
				and ("BEST DEPTH %02d  ·  MAKE THE RUN"):format(furthestDepth)
				or "WING READY"
		end
	end

	local contract = state.Contract
	if typeof(contract) == "table" and not contract.Resolved then
		contractChip.Visible = true
		if contract.Completed then
			contractTitle.Text = "CONTRACT COMPLETE"
			contractTitle.TextColor3 = C.Good
			contractProgress.Text = ("BANK IT  ·  +$%s"):format(commas(contract.Bonus or 0))
		else
			contractTitle.Text = ("CONTRACT  ·  %s"):format(contract.Title or "HEIST JOB")
			contractTitle.TextColor3 = C.Warn
			contractProgress.Text = ("%d/%d  ·  +$%s ON EXTRACT"):format(
				contract.Progress or 0, contract.Target or 0, commas(contract.Bonus or 0))
		end
	else
		contractChip.Visible = false
	end

	if state.ModifierName and state.Phase == "Calm" then
		modChipLabel.Text = ("TONIGHT: %s"):format(state.ModifierName)
		modChip.Visible = true
	else
		modChip.Visible = false
	end

	-- alarm bar
	local fraction = math.clamp(state.Alarm / 100, 0, 1)
	alarmFill:TweenSize(UDim2.new(fraction, 0, 1, 0), Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.15, true)
	if fraction < 0.5 then
		alarmFill.BackgroundColor3 = C.Good:Lerp(C.Warn, fraction * 2)
	else
		alarmFill.BackgroundColor3 = C.Warn:Lerp(C.Bad, (fraction - 0.5) * 2)
	end
	rollNumber("Alarm", alarmText, state.Alarm, tostring)

	-- The alarm glyph tracks the bar: dim and grey while things are calm,
	-- full red once the meter is into the danger half.
	if alarmIcon then
		alarmIcon.ImageColor3 = alarmFill.BackgroundColor3
		alarmIcon.ImageTransparency = 0.55 - 0.55 * fraction
	end

	-- countdown takes the chip's slot while lockdown runs
	if state.Phase == "Lockdown" then
		-- Anchor the local clock to this packet. The render loop below
		-- interpolates between packets: the server only broadcasts every
		-- 0.2s, so hundredths driven by packets alone would jump in
		-- visible 20-unit steps instead of counting.
		clockTarget = math.max(0, state.TimeLeft or 0)
		clockAnchor = os.clock()
		clockActive = true
		countdownHolder.Visible = true
	else
		clockActive = false
		countdownHolder.Visible = false
	end

	-- Lockdown's clock is much taller than the modifier chip, so the
	-- contract slides down to keep both fully readable.
	contractChip.Position = UDim2.new(0.5, 0, 0,
		(state.Phase == "Lockdown") and CONTRACT_Y_LOCKDOWN or CONTRACT_Y_CALM)

	-- Phase transitions can happen in the very same packet as a new
	-- mall roll. Never let the generic "MALL SECURED" card overwrite
	-- the new modifier card in that frame.
	if lastPhase ~= state.Phase then
		if state.Phase == "Lockdown" then
			showBanner("!! LOCKDOWN !!", C.Bad, "Security is coming — get to the extraction pad")
			flashScreen()
			slamStamp()
		elseif (lastPhase == "Lockdown" or lastPhase == "Result") and state.Phase == "Calm"
			and not (newModifierRoll and state.ModifierBanner) then
			showBanner("MALL SECURED", Color3.fromRGB(160, 200, 255), "The place is rebuilt — go again")
		end
		lastPhase = state.Phase
	end

	-- Modifier intro comes LAST, deliberately: this is the priority
	-- banner at the beginning of a new run.
	if newModifierRoll and state.ModifierBanner then
		showBanner(state.ModifierBanner, C.Gold, "")
	end
end)

-- ---------- deferred bag credit ----------
-- The BAG number waits for the flying cash icon to actually land, so the
-- count-up is CAUSED by the impact instead of racing it. CashFlyFX pings
-- this bus the moment a flyer reaches the pill.
--
-- THREE THINGS THIS MUST NOT BREAK, because CARRIED is fired from four
-- different places in HeistService — not just pickups:
--
--   1. CLEAN GETAWAY and BUSTED both zero the bag. Those must apply
--      INSTANTLY; showing $500 in the bag after you were caught is a lie.
--   2. LATE JOIN pushes the current value on spawn, with no flyer to
--      wait for.
--   3. A pickup may produce NO flyer at all — CashFlyFX caps concurrent
--      flyers and drops the overflow during a heavy vacuum. Waiting on
--      an arrival that never comes would freeze the bag permanently.
--
-- So: only INCREASES defer, and even then a failsafe commits them if no
-- arrival shows up in time.
local hudPlayerGui = player:WaitForChild("PlayerGui")
local bagCommitBus = hudPlayerGui:FindFirstChild("MallLockdownCashArrived")
if not bagCommitBus then
	bagCommitBus = Instance.new("BindableEvent")
	bagCommitBus.Name = "MallLockdownCashArrived"
	bagCommitBus.Parent = hudPlayerGui
end

local BAG_COMMIT_FAILSAFE = 1.6 -- must exceed CashFlyFX's flight time

local bagShown = 0        -- what the pill currently displays
local bagPending = nil    -- value waiting on a flyer, or nil
local bagPendingSince = 0

local popIn, popOut
local function commitBag(amount)
	bagShown = amount
	bagPending = nil
	rollNumber("Bag", bagValue, amount, moneyText)
	-- little pill-pop so gains feel earned
	if popIn then popIn:Cancel() end
	if popOut then popOut:Cancel() end
	popIn = TweenService:Create(bagPill, TweenInfo.new(0.09, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = BAG_SIZE + UDim2.new(0.012, 0, 0, 4) })
	popOut = TweenService:Create(bagPill, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = BAG_SIZE })
	popIn:Play()
	popIn.Completed:Once(function() popOut:Play() end)
end

-- Weight readout. Without this the player just feels sluggish and blames
-- the game; naming the cause turns a mystery slowdown into a legible
-- cost they chose to take on.
--
-- POSITION: sits OUTSIDE the BAG pill, to its left. The first version
-- was parented inside at the bottom edge, where it overlapped the cash
-- value — two numbers stacked in a 32px pill is unreadable. Anchoring it
-- to the pill's left edge means it still tracks the pill (including
-- through the pop animation) but occupies empty screen instead.
local bagWeightChip = UIStyle.pill(bagPill, {
	name = "WeightChip", size = UDim2.new(0, 96, 0, 22),
	pos = UDim2.new(0, -8, 0.5, 0), anchor = Vector2.new(1, 0.5),
	bg = Color3.fromRGB(46, 34, 14), corner = 5,
	stroke = C.Warn, strokeTransparency = 0.3,
})
bagWeightChip.Visible = false

local bagWeightLabel = UIStyle.label(bagWeightChip, {
	text = "", size = UDim2.new(1, -10, 1, 0), pos = UDim2.new(0, 5, 0, 0),
	align = Enum.TextXAlignment.Center, bold = true, color = C.Warn, min = 9, max = 13,
})
local bagWeightStroke = bagWeightChip:FindFirstChildOfClass("UIStroke")

Remotes.Get(Remotes.CARRIED).OnClientEvent:Connect(function(amount, weight)
	amount = tonumber(amount) or 0

	-- Only surface it once the slow is actually perceptible. Showing
	-- "-2% SPEED" on the first pickup is noise.
	weight = tonumber(weight) or 1
	local penalty = math.floor((1 - weight) * 100 + 0.5)
	if penalty >= 5 then
		bagWeightChip.Visible = true
		bagWeightLabel.Text = ("▼ %d%% SPEED"):format(penalty)
		-- Amber while it's an annoyance, red once it's genuinely dangerous.
		local heavy = penalty >= 30
		local tint = heavy and C.Bad or C.Warn
		bagWeightLabel.TextColor3 = tint
		if bagWeightStroke then bagWeightStroke.Color = tint end
		bagWeightChip.BackgroundColor3 = heavy
			and Color3.fromRGB(52, 20, 18) or Color3.fromRGB(46, 34, 14)
	else
		bagWeightChip.Visible = false
	end
	-- Anything that is NOT a gain lands immediately: bag emptied on
	-- extract/bust, or a fresh sync on join.
	if amount <= bagShown then
		commitBag(amount)
		return
	end
	-- A gain: hold it until the cash icon touches down.
	bagPending = amount
	bagPendingSince = os.clock()
end)

bagCommitBus.Event:Connect(function()
	if bagPending then commitBag(bagPending) end
end)

-- Failsafe. If a pickup never produced a flyer (burst cap) or one was
-- lost, the number still arrives — just slightly late instead of never.
task.spawn(function()
	while true do
		task.wait(0.2)
		if bagPending and (os.clock() - bagPendingSince) > BAG_COMMIT_FAILSAFE then
			commitBag(bagPending)
		end
	end
end)

Remotes.Get(Remotes.EXTRACT).OnClientEvent:Connect(function(fraction)
	setExtractProgress(fraction)
	extractionPulse(fraction)
end)

Remotes.Get(Remotes.HEIST_RESULT).OnClientEvent:Connect(function(won, amount, _reason, summary)
	setExtractProgress(0)
	lastExtractFraction = 0
	lastExtractPulseAt = 0
	-- Server moves the run to Result immediately; hide locally too so
	-- the final countdown frame cannot tick under the result card.
	-- Stopping PREDICTION matters most here: without clearing this the
	-- local clock would keep counting down behind the receipt.
	clockActive = false
	lastWholeSecond = -1
	countdownScale.Scale = 1
	countdownHolder.Visible = false
	if won then
		-- New server payload = full RunSummaryUI receipt. Keep the old
		-- banner only as a graceful fallback during a Studio hot-reload.
		if not summary then
			showBanner("CLEAN GETAWAY", C.Good, ("+$%s banked"):format(commas(amount)))
		end
		playStinger(Config.SOUND_EXTRACT_WIN, 0.5, 1.4)
	else
		if not summary then
			showBanner("BUSTED", C.Bad, ("Lost $%s in loot"):format(commas(amount)))
		end
		playStinger(Config.SOUND_EXTRACT_FAIL, 0.6, 0.5)
		flashScreen()
	end
end)

-- Generic server messages (purchases, denials, unlocks) reuse the banner.
Remotes.Get(Remotes.NOTICE).OnClientEvent:Connect(function(text)
	showBanner(text, C.Gold, "")
end)

-- BANK mirrors the leaderstat (no extra remote needed)
task.spawn(function()
	local leaderstats = player:WaitForChild("leaderstats", 10)
	local cash = leaderstats and leaderstats:WaitForChild("Cash", 10)
	if cash then
		rollNumber("Bank", bankValue, cash.Value, moneyText)
		cash.Changed:Connect(function(value)
			rollNumber("Bank", bankValue, value, moneyText)
		end)
	end
end)
