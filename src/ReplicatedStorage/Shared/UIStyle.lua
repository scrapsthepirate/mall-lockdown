-- ============================================================
-- MALL HEIST · Polish round: one look for every UI
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  UIStyle
--
-- The palette + idioms the HUD, shop, and prompts share, so no
-- two panels drift apart again. Two rules this module exists to
-- enforce (the old fixed-pixel UI broke them, which is why it
-- "sometimes scaled wrong"):
--
--   1. SIZE IN SCALE, CLAMPED IN PIXELS — containers stretch
--      with the screen but UISizeConstraint keeps them sane from
--      phone to 4K. Never hardcode a 320-pixel-wide bar again.
--   2. TEXT ALWAYS SCALES WITH LIMITS — TextScaled + a
--      UITextSizeConstraint, so text can never overflow its box
--      or shrink to unreadable.
-- ============================================================

local UIStyle = {}

UIStyle.Colors = {
	Bg        = Color3.fromRGB(15, 15, 19),   -- near-black
	Panel     = Color3.fromRGB(26, 26, 33),   -- cards / pills
	PanelHot  = Color3.fromRGB(38, 38, 48),   -- raised elements
	Stroke    = Color3.fromRGB(66, 66, 78),   -- hairline borders
	Gold      = Color3.fromRGB(240, 200, 105),-- money / highlights
	Good      = Color3.fromRGB(126, 228, 140),-- extraction / wins
	Bad       = Color3.fromRGB(255, 92, 82),  -- alarm / lockdown
	Warn      = Color3.fromRGB(255, 190, 90), -- mid alarm
	Text      = Color3.fromRGB(240, 240, 244),
	Dim       = Color3.fromRGB(160, 160, 172),
}

UIStyle.Font     = Enum.Font.Gotham
UIStyle.FontBold = Enum.Font.GothamBold
UIStyle.FontKick = Enum.Font.Bangers        -- big banners only

-- ============================================================
-- NUMBER FORMATTING
--
-- ONE implementation, shared. This used to be a `commas()` local copied
-- into HeistHUD, MilestonesUI and RunSummaryUI — three chances to drift.
--
-- WHY ABBREVIATE: "$4M" is read at a glance; "$4,000,000" has to be
-- counted. On a HUD element that updates every time you grab an orb,
-- glanceable wins. Below 10,000 we keep full precision with commas,
-- because early players need to see $2,450 tick to $2,475 — that
-- granularity IS the feedback while numbers are small.
-- ============================================================

function UIStyle.commas(n)
	local s = tostring(math.floor(math.abs(tonumber(n) or 0)))
	local out = (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
	return ((tonumber(n) or 0) < 0 and "-" or "") .. out
end

local ABBREV = {
	{ 1e12, "T" },
	{ 1e9,  "B" },
	{ 1e6,  "M" },
	{ 1e3,  "K" },
}

-- 4,000,000 -> "4M"   1,234,567 -> "1.23M"   9,999 -> "9,999"
--
-- Trailing zeros are trimmed ("4.00M" reads worse than "4M") and the
-- decimal count shrinks as the mantissa grows, so the string stays a
-- roughly constant width instead of jittering the layout.
function UIStyle.short(n)
	n = tonumber(n) or 0
	local sign = n < 0 and "-" or ""
	local absolute = math.abs(n)
	if absolute < 10000 then
		return sign .. UIStyle.commas(absolute)
	end
	for _, step in ipairs(ABBREV) do
		local divisor, suffix = step[1], step[2]
		if absolute >= divisor then
			local scaled = absolute / divisor
			local decimals = scaled < 10 and 2 or (scaled < 100 and 1 or 0)
			local text = ("%." .. decimals .. "f"):format(scaled)
			-- 4.00 -> 4, 1.20 -> 1.2
			text = text:gsub("%.?0+$", "")
			return sign .. text .. suffix
		end
	end
	return sign .. UIStyle.commas(absolute)
end

-- Money with the $ attached, so callers never rebuild the same string.
function UIStyle.money(n)
	return "$" .. UIStyle.short(n)
end

function UIStyle.corner(parent, radius)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

function UIStyle.stroke(parent, color, thickness, transparency)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color or UIStyle.Colors.Stroke
	stroke.Thickness = thickness or 1
	stroke.Transparency = transparency or 0
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

-- Subtle top-light so flat panels don't read as dead rectangles.
function UIStyle.depth(parent)
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 200, 210)),
	})
	gradient.Parent = parent
	return gradient
end

-- Rule 2 in one call: text that fills its box, within limits.
function UIStyle.textFits(label, minSize, maxSize)
	label.TextScaled = true
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = minSize or 9
	constraint.MaxTextSize = maxSize or 48
	constraint.Parent = label
	return constraint
end

-- Rule 1 in one call: pixel guardrails on a scale-sized element.
function UIStyle.clamp(frame, minX, minY, maxX, maxY)
	local constraint = Instance.new("UISizeConstraint")
	constraint.MinSize = Vector2.new(minX or 0, minY or 0)
	constraint.MaxSize = Vector2.new(maxX or math.huge, maxY or math.huge)
	constraint.Parent = frame
	return constraint
end

-- One responsive scale owner per ScreenGui. This is the layer old UI
-- lacked: fixed offsets are still useful for hairlines/margins, but the
-- COMPLETE interface now shrinks/grows with the actual viewport first.
-- 1600×900 is our authored baseline; phones/square windows stay legible
-- at 70%, while wide desktop screens never become comically oversized.
function UIStyle.responsive(gui, minScale, maxScale)
	local scale = gui:FindFirstChild("ResponsiveScale")
	if not scale then
		scale = Instance.new("UIScale")
		scale.Name = "ResponsiveScale"
		scale.Parent = gui
	end
	local min = minScale or 0.70
	local max = maxScale or 1.00
	local function update()
		local camera = workspace.CurrentCamera
		if not camera then return end
		local viewport = camera.ViewportSize
		local ratio = math.min(viewport.X / 1600, viewport.Y / 900)
		scale.Scale = math.clamp(ratio, min, max)
	end
	update()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(update)
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(update)
	end
	return scale
end

-- A flat, code-only TextLabel with sane defaults.
function UIStyle.label(parent, props)
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = props.bold and UIStyle.FontBold or UIStyle.Font
	label.TextColor3 = props.color or UIStyle.Colors.Text
	label.Text = props.text or ""
	label.TextXAlignment = props.align or Enum.TextXAlignment.Center
	label.Size = props.size
	label.Position = props.pos
	label.AnchorPoint = props.anchor or Vector2.zero
	label.TextStrokeTransparency = props.stroke and 0.75 or 1
	label.Parent = parent
	UIStyle.textFits(label, props.min or 9, props.max or 48)
	return label
end

-- Hover/press feedback for an action button.
--
-- AutoButtonColor is deliberately off everywhere in this UI because its
-- flat darkening fights the accent colours. This does the job properly:
-- it brightens toward the button's OWN colour on hover and dips on press,
-- so a green BUY and a grey SEALED both respond in their own palette.
--
-- Re-callable: each call rebinds against the button's colour AT THAT
-- MOMENT, which matters because refresh functions recolour these buttons
-- constantly (affordable vs not, owned vs sealed).
function UIStyle.hoverable(button, enabledCheck)
	local TweenService = game:GetService("TweenService")
	local conns = button:GetAttribute("__HoverBound")
	if not conns then
		button:SetAttribute("__HoverBound", true)

		local function target(scale)
			local base = button.BackgroundColor3
			return Color3.new(
				math.clamp(base.R * scale, 0, 1),
				math.clamp(base.G * scale, 0, 1),
				math.clamp(base.B * scale, 0, 1))
		end
		local function go(scale, time)
			if enabledCheck and not enabledCheck() then return end
			if not button.Active then return end
			TweenService:Create(button, TweenInfo.new(time),
				{ BackgroundColor3 = target(scale) }):Play()
		end

		-- Store the resting colour so we can always return to it exactly
		-- rather than compounding rounding errors across hovers.
		local resting = button.BackgroundColor3
		button:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
			if not button:GetAttribute("__Hovering") then
				resting = button.BackgroundColor3
			end
		end)

		button.MouseEnter:Connect(function()
			if enabledCheck and not enabledCheck() then return end
			if not button.Active then return end
			button:SetAttribute("__Hovering", true)
			resting = resting or button.BackgroundColor3
			TweenService:Create(button, TweenInfo.new(0.09), {
				BackgroundColor3 = Color3.new(
					math.clamp(resting.R * 1.28 + 0.03, 0, 1),
					math.clamp(resting.G * 1.28 + 0.03, 0, 1),
					math.clamp(resting.B * 1.28 + 0.03, 0, 1)),
			}):Play()
		end)
		button.MouseLeave:Connect(function()
			button:SetAttribute("__Hovering", false)
			TweenService:Create(button, TweenInfo.new(0.12),
				{ BackgroundColor3 = resting }):Play()
		end)
		-- Click SFX lives here so every hoverable button gets audio for
		-- free, instead of 15 call sites each remembering to add it.
		-- Inactive buttons stay silent: a dead control that still clicks
		-- feels broken.
		button.MouseButton1Down:Connect(function()
			go(0.82, 0.05)
			if button.Active and not (enabledCheck and not enabledCheck()) then
				UIStyle.playSound("Click")
			end
		end)
		button.MouseButton1Up:Connect(function()
			if button:GetAttribute("__Hovering") then go(1.28, 0.09) end
		end)
	end
	return button
end

-- ============================================================
-- UI SOUND
--
-- One tiny mixer for the whole interface. Menu audio is heard hundreds
-- of times a session, so three rules are baked in here rather than left
-- to each call site:
--
--   1. QUIET. Volumes are a fraction of gameplay sounds. A click that
--      competes with a sledgehammer becomes intolerable by minute five.
--   2. NEVER STACK. Rapid clicks (or a menu closing as another opens)
--      would otherwise fire several copies in one frame and spike.
--      A short per-key cooldown collapses them.
--   3. ALWAYS WORKS. Every slot falls back to a bundled engine sound,
--      so the UI has audio before a single asset is uploaded.
--
-- Sounds are parented to SoundService, NOT to a GUI: a sound parented
-- to an instance that gets destroyed mid-playback is cut off, and
-- panels destroy their children constantly on rebuild.
-- ============================================================

local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

-- key -> { Config slot, fallback asset, volume, pitch }
UIStyle.SFX = {
	Click    = { "SOUND_UI_CLICK",    "rbxasset://sounds/button.wav",              0.35, 1.00 },
	Open     = { "SOUND_UI_OPEN",     "rbxasset://sounds/electronicpingshort.wav", 0.30, 0.90 },
	Close    = { "SOUND_UI_CLOSE",    "rbxasset://sounds/electronicpingshort.wav", 0.24, 0.70 },
	Tab      = { "SOUND_UI_TAB",      "rbxasset://sounds/button.wav",              0.26, 1.22 },
	Purchase = { "SOUND_UI_PURCHASE", "rbxasset://sounds/electronicpingshort.wav", 0.45, 1.45 },
	Denied   = { "SOUND_UI_DENIED",   "rbxasset://sounds/button.wav",              0.32, 0.55 },
	Claim    = { "SOUND_UI_CLAIM",    "rbxasset://sounds/electronicpingshort.wav", 0.50, 1.30 },
}

local lastPlayed = {}
local SFX_COOLDOWN = 0.05

-- Config is resolved LAZILY and CACHED.
--
-- Lazily because UIStyle is shared and shouldn't hard-depend on Config
-- merely to exist. Cached because a require() plus WaitForChild on every
-- single button click is real work for a value that never changes, and
-- clicks are the most frequent UI event in the game.
local cachedConfig, configResolved = nil, false
local function resolveConfig()
	if configResolved then return cachedConfig end
	configResolved = true
	local ok, result = pcall(function()
		return require(script.Parent:WaitForChild("Config", 5))
	end)
	cachedConfig = ok and result or nil
	return cachedConfig
end

function UIStyle.playSound(key, pitchScale)
	local entry = UIStyle.SFX[key]
	if not entry then return end

	local now = os.clock()
	if now - (lastPlayed[key] or 0) < SFX_COOLDOWN then return end
	lastPlayed[key] = now

	local assetId = entry[2]
	local config = resolveConfig()
	if config then
		local custom = config[entry[1]]
		if type(custom) == "string" and custom ~= "" then assetId = custom end
	end

	local sound = Instance.new("Sound")
	sound.SoundId = assetId
	sound.Volume = entry[3]
	-- Tiny random detune so repeated clicks don't machine-gun.
	sound.PlaybackSpeed = entry[4] * (pitchScale or 1) * (1 + (math.random() - 0.5) * 0.04)
	sound.Parent = SoundService
	sound:Play()
	Debris:AddItem(sound, 3)
	return sound
end

-- ============================================================
-- UI MOTION
-- ============================================================

-- Panel open/close. Replaces a plain transparency fade with a scale
-- move, so panels feel like they ARRIVE rather than developing out of
-- nothing. Back easing on open gives the small overshoot every other
-- animation in this game uses (BAG pill, loot popup, lockdown stamp),
-- which is what makes the interface read as one system.
--
-- Returns the tween so callers can still hook Completed.
function UIStyle.panelTransition(panel, open, scaleObject)
	local TweenService = game:GetService("TweenService")

	if scaleObject then
		if open then
			scaleObject.Scale = 0.88
			TweenService:Create(scaleObject,
				TweenInfo.new(0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = 1 }):Play()
		else
			TweenService:Create(scaleObject,
				TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Scale = 0.94 }):Play()
		end
	end

	local tween = TweenService:Create(panel,
		TweenInfo.new(open and 0.2 or 0.12,
			open and Enum.EasingStyle.Quad or Enum.EasingStyle.Quad,
			open and Enum.EasingDirection.Out or Enum.EasingDirection.In),
		{ GroupTransparency = open and 0 or 1 })
	tween:Play()
	return tween
end

-- A short shake, for "you can't afford this". Position-based so it works
-- on any GUI object without needing a UIScale.
function UIStyle.shake(guiObject, strength, duration)
	local TweenService = game:GetService("TweenService")
	strength = strength or 6
	duration = duration or 0.28

	local base = guiObject.Position
	-- Guard against overlapping shakes leaving the element off-origin.
	if guiObject:GetAttribute("__Shaking") then return end
	guiObject:SetAttribute("__Shaking", true)

	task.spawn(function()
		local began = os.clock()
		while os.clock() - began < duration do
			local t = (os.clock() - began) / duration
			-- Decaying amplitude, so it settles instead of stopping dead.
			local amount = strength * (1 - t)
			guiObject.Position = base + UDim2.fromOffset(
				math.sin(t * 48) * amount, 0)
			task.wait()
		end
		guiObject.Position = base
		guiObject:SetAttribute("__Shaking", false)
	end)
end

-- One-shot pop on any element with a UIScale. Used for value changes
-- that need to be noticed without a full animation.
function UIStyle.pop(scaleObject, overshoot, settleTime)
	local TweenService = game:GetService("TweenService")
	if not scaleObject then return end
	scaleObject.Scale = overshoot or 1.18
	TweenService:Create(scaleObject,
		TweenInfo.new(settleTime or 0.26, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Scale = 1 }):Play()
end

-- Pills are THE unit of this UI (money chips, banners, prompts).
function UIStyle.pill(parent, props)
	local frame = Instance.new("Frame")
	frame.Name = props.name or "Pill"
	frame.BackgroundColor3 = props.bg or UIStyle.Colors.Panel
	frame.BackgroundTransparency = props.bgTransparency or 0
	frame.BorderSizePixel = 0
	frame.Size = props.size
	frame.Position = props.pos
	frame.AnchorPoint = props.anchor or Vector2.zero
	frame.Parent = parent
	UIStyle.corner(frame, props.corner or 10)
	if props.stroke then
		UIStyle.stroke(frame, props.stroke, props.strokeThickness or 1, props.strokeTransparency or 0)
	end
	if props.clamp then
		UIStyle.clamp(frame, props.clamp[1], props.clamp[2], props.clamp[3], props.clamp[4])
	end
	return frame
end

return UIStyle
