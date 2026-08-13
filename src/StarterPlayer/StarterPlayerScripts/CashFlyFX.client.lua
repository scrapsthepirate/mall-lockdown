-- ============================================================
-- MALL LOCKDOWN · Cash fly-to-bag effect
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  CashFlyFX
--
-- On every pickup a cash icon pops in somewhere around the screen and
-- arcs into the BAG pill on a bezier curve, trailing behind it. The BAG
-- pill then takes a hit of impact.
--
-- WHY THIS EXISTS: the loop is "smash -> orbs -> number goes up". The
-- orbs are in the world and the number is in the corner, and nothing
-- visually connected the two. This draws the line between the thing you
-- earned and the place it lands, which is most of why collection feels
-- good in games that do it well.
--
-- ── PERFORMANCE ──
-- A magnet burst can fire a dozen pickups in one frame, so:
--   * hard cap on concurrent flyers (MAX_ACTIVE)
--   * ONE RenderStepped connection drives every flyer, not one each
--   * flyers are pooled — Instance.new during a vacuum is what causes
--     the little hitch you feel on big pickups
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local UIImages = require(Shared:WaitForChild("UIImages"))
local LootTables = require(Shared:WaitForChild("LootTables"))

local C = UIStyle.Colors
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Tuning
local FLIGHT_TIME = 1.05      -- seconds from spawn to bag
local MAX_ACTIVE = 14         -- concurrent flyers; beyond this we skip
local TRAIL_SEGMENTS = 7      -- ghost dots strung behind each flyer
local TRAIL_SPACING = 0.045   -- how far back in normalised time each sits
local ICON_SIZE = 34

local rng = Random.new()

-- BEHIND the HUD (DisplayOrder 1 vs HeistHUD's 2).
--
-- The cash should slide UNDER the BAG pill and disappear beneath it,
-- which reads as landing inside the bag. Drawn on top it covered the
-- number it was supposed to be feeding, and the icon visibly stopped
-- dead ON the pill rather than going into it.
local gui = Instance.new("ScreenGui")
gui.Name = "CashFlyFX"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 1
gui.Parent = playerGui

-- DELIBERATELY NO UIStyle.responsive() HERE.
--
-- Every other panel gets a responsive UIScale, but this one must not.
-- Flyers are positioned in OFFSET pixels derived from the BAG pill's
-- AbsolutePosition — and AbsolutePosition is already REAL screen pixels,
-- post-scale. A UIScale on this ScreenGui would multiply those offsets a
-- SECOND time, so at the 0.70 phone scale the cash would land ~450px
-- short of the bag. (Same coordinate-space trap as CanvasSize vs
-- AbsoluteContentSize.)
--
-- Instead we scale the icon SIZE manually against the viewport below, so
-- the effect still shrinks on small screens without touching positions.
local function responsiveScale()
	local size = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
	if not size then return 1 end
	return math.clamp(math.min(size.X / 1600, size.Y / 900), 0.70, 1.00)
end

-- ---------- flyer pool ----------
-- Reused rather than created per pickup. Instance.new inside a vacuum
-- burst is exactly the kind of allocation that shows up as a stutter.
local pool = {}
local active = {}

local function newFlyer()
	local holder = Instance.new("Frame")
	holder.Name = "Flyer"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Size = UDim2.fromOffset(ICON_SIZE, ICON_SIZE)
	holder.BackgroundTransparency = 1
	holder.Visible = false
	holder.ZIndex = 4
	holder.Parent = gui

	-- Trail dots live BEHIND the head, drawn first so the icon reads on
	-- top of its own trail.
	local trail = {}
	for i = 1, TRAIL_SEGMENTS do
		local dot = Instance.new("Frame")
		dot.Name = "Trail" .. i
		dot.AnchorPoint = Vector2.new(0.5, 0.5)
		dot.BackgroundColor3 = C.Good
		dot.BorderSizePixel = 0
		dot.ZIndex = 3
		dot.Visible = false
		dot.Parent = gui
		UIStyle.corner(dot, 999) -- fully round
		trail[i] = dot
	end

	-- The icon itself. Falls back to a coloured coin when no CashIcon
	-- asset is set, so this works with nothing uploaded.
	local icon = UIImages.Make(holder, UIImages.CashIcon, {
		size = UDim2.fromScale(1, 1), pos = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
	})
	local coin
	if not icon then
		coin = Instance.new("Frame")
		coin.Size = UDim2.fromScale(1, 1)
		coin.BackgroundColor3 = C.Gold
		coin.BorderSizePixel = 0
		coin.Parent = holder
		UIStyle.corner(coin, 999)
		UIStyle.stroke(coin, Color3.fromRGB(255, 240, 190), 2, 0.15)
		local glyph = UIStyle.label(coin, {
			text = "$", size = UDim2.fromScale(1, 1), pos = UDim2.fromScale(0, 0),
			bold = true, color = Color3.fromRGB(60, 45, 10), min = 12, max = 22,
		})
		glyph.ZIndex = 5
	end

	return { Holder = holder, Icon = icon, Coin = coin, Trail = trail }
end

local function acquire()
	local flyer = table.remove(pool)
	if not flyer then flyer = newFlyer() end
	return flyer
end

local function release(flyer)
	flyer.Holder.Visible = false
	for _, dot in ipairs(flyer.Trail) do dot.Visible = false end
	table.insert(pool, flyer)
end

-- ---------- geometry ----------
-- Quadratic bezier. The control point is what turns a boring straight
-- line into a curve that feels thrown rather than dragged.
local function bezier(p0, p1, p2, t)
	local inv = 1 - t
	return p0 * (inv * inv) + p1 * (2 * inv * t) + p2 * (t * t)
end

local function viewport()
	local camera = workspace.CurrentCamera
	return camera and camera.ViewportSize or Vector2.new(1280, 720)
end

-- An invisible full-screen frame inside OUR ScreenGui. Its
-- AbsolutePosition is the origin of the coordinate space our flyer
-- offsets are measured in.
--
-- WHY: AbsolutePosition is reported in true screen pixels, but a
-- ScreenGui's own offset origin depends on IgnoreGuiInset. Reading the
-- pill's AbsolutePosition and feeding it straight into our offsets
-- silently assumes both ScreenGuis share an origin. Subtracting this
-- reference makes the conversion exact no matter how either GUI is
-- configured — and it keeps working if IgnoreGuiInset is ever changed
-- on one of them.
local originRef = Instance.new("Frame")
originRef.Name = "OriginRef"
originRef.Size = UDim2.fromScale(1, 1)
originRef.BackgroundTransparency = 1
originRef.Visible = false
originRef.Parent = gui

-- Centre of the BAG pill, in OUR offset space.
--
-- Read LIVE every frame, not cached at launch: the pill runs a pop
-- animation on every pickup (its Size grows, and with AnchorPoint (1,0)
-- that moves the centre). A target captured at launch is stale by the
-- time the flyer arrives, which is most of why they were landing off
-- to one side.
local function bagTarget()
	local hud = playerGui:FindFirstChild("HeistHUD")
	local pill = hud and hud:FindFirstChild("BagPill")
	if pill and pill.AbsoluteSize.X > 0 then
		local centre = pill.AbsolutePosition + pill.AbsoluteSize * 0.5
		return centre - originRef.AbsolutePosition
	end
	local size = viewport()
	return Vector2.new(size.X - 100, 122) -- only used before the HUD exists
end

-- ---------- the driver ----------
-- ONE connection for every flyer. A per-flyer RenderStepped would mean
-- fourteen connections firing each frame during a vacuum.
RunService.RenderStepped:Connect(function()
	if #active == 0 then return end
	local now = os.clock()

	for index = #active, 1, -1 do
		local flight = active[index]
		local t = (now - flight.Started) / FLIGHT_TIME

		if t >= 1 then
			release(flight.Flyer)
			table.remove(active, index)
			if flight.OnArrive then flight.OnArrive() end
		else
			-- Hang, sweep, settle.
			--
			-- The old curve was pure acceleration: it was still speeding
			-- up at the moment of impact (the final 20% of time covered
			-- 29% of the distance), which read as a snap rather than an
			-- arrival. This holds briefly at the spawn so the icon is
			-- readable, sweeps through the middle, then EASES OUT into
			-- the pill so the landing lands.
			local hold = math.clamp((t - 0.12) / 0.88, 0, 1)  -- brief hang
			local eased = hold < 0.5
				and 4 * hold * hold * hold                      -- ease in
				or 1 - ((-2 * hold + 2) ^ 3) / 2                -- ease out

			-- Live target. The control point is rebased by the same delta
			-- so the curve's shape is preserved while its endpoint tracks
			-- the moving pill instead of drifting away from it.
			local liveTo = bagTarget()
			local shift = liveTo - flight.To
			local head = bezier(flight.From, flight.Control + shift * eased, liveTo, eased)
			flight.Flyer.Holder.Position = UDim2.fromOffset(head.X, head.Y)

			-- Spin and shrink slightly on approach.
			local spin = flight.Spin * eased
			if flight.Flyer.Icon then flight.Flyer.Icon.Rotation = spin end
			if flight.Flyer.Coin then flight.Flyer.Coin.Rotation = spin end
			local shrink = 1 - eased * 0.35
			flight.Flyer.Holder.Size = UDim2.fromOffset(
				ICON_SIZE * shrink * flight.Scale,
				ICON_SIZE * shrink * flight.Scale)

			-- Trail: sample the SAME curve slightly behind the head, so
			-- the dots sit on the real path instead of a straight line
			-- lagging behind it.
			for i, dot in ipairs(flight.Flyer.Trail) do
				local lag = math.max(0, eased - i * TRAIL_SPACING)
				local point = bezier(flight.From, flight.Control + shift * lag, liveTo, lag)
				local fade = i / TRAIL_SEGMENTS
				local dotSize = ICON_SIZE * 0.34 * (1 - fade * 0.75) * flight.Scale
				dot.Position = UDim2.fromOffset(point.X, point.Y)
				dot.Size = UDim2.fromOffset(dotSize, dotSize)
				dot.BackgroundColor3 = flight.Color
				dot.BackgroundTransparency = 0.25 + fade * 0.7
				dot.Visible = lag > 0
			end
		end
	end
end)

-- ---------- bag impact ----------
-- The pill takes a hit when cash lands. This is the payoff of the whole
-- flight: without it the icon just vanishes at the corner.
--
-- This also tells HeistHUD to COMMIT the pending bag value, so the
-- number starts counting up on impact rather than the instant the
-- server packet arrived. HeistHUD owns a failsafe in case a pickup
-- never produces a flyer (burst cap), so a missed ping can only ever
-- make the number slightly late, never stuck.
local cashArrivedBus = playerGui:FindFirstChild("MallLockdownCashArrived")
if not cashArrivedBus then
	cashArrivedBus = Instance.new("BindableEvent")
	cashArrivedBus.Name = "MallLockdownCashArrived"
	cashArrivedBus.Parent = playerGui
end

local bagPunchTween
local function punchBag()
	cashArrivedBus:Fire()

	local hud = playerGui:FindFirstChild("HeistHUD")
	local pill = hud and hud:FindFirstChild("BagPill")
	if not pill then return end

	local stroke = pill:FindFirstChildOfClass("UIStroke")
	if stroke then
		if bagPunchTween then bagPunchTween:Cancel() end
		stroke.Transparency = 0
		stroke.Thickness = 2.5
		bagPunchTween = TweenService:Create(stroke,
			TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Transparency = 0.45, Thickness = 1 })
		bagPunchTween:Play()
	end
end

-- ---------- spawn ----------
local function launch(tier)
	if #active >= MAX_ACTIVE then return end

	local size = viewport()
	local target = bagTarget()

	-- Spawn somewhere random-ish around the middle of the screen, biased
	-- away from the very edges so nothing appears half off-screen.
	local from = Vector2.new(
		rng:NextNumber(size.X * 0.22, size.X * 0.78),
		rng:NextNumber(size.Y * 0.30, size.Y * 0.72))

	-- Control point perpendicular to the travel direction. Alternating
	-- the side each time stops a burst from becoming one thick rope.
	local delta = target - from
	local distance = delta.Magnitude
	if distance < 1 then return end
	local direction = delta.Unit
	local perpendicular = Vector2.new(-direction.Y, direction.X)
	local bend = distance * rng:NextNumber(0.18, 0.42) * (rng:NextInteger(0, 1) == 0 and 1 or -1)
	local control = from + direction * (distance * 0.45) + perpendicular * bend

	local flyer = acquire()
	-- Higher rarity flies bigger and in its own colour, so a Legendary
	-- pickup is visible from the corner of your eye.
	local scale = (1 + (tier and tier.Weight or 0) * 0.11) * responsiveScale()
	local colour = (tier and tier.Weight >= 1) and tier.Color or C.Good

	flyer.Holder.Size = UDim2.fromOffset(ICON_SIZE * scale, ICON_SIZE * scale)
	flyer.Holder.Position = UDim2.fromOffset(from.X, from.Y)
	flyer.Holder.Visible = true
	if flyer.Coin then flyer.Coin.BackgroundColor3 = colour end
	if flyer.Icon then flyer.Icon.ImageColor3 = Color3.new(1, 1, 1) end

	table.insert(active, {
		Flyer = flyer,
		From = from,
		Control = control,
		To = target,
		Started = os.clock(),
		Spin = rng:NextNumber(-220, 220),
		Scale = scale,
		Color = colour,
		OnArrive = punchBag,
	})
end

-- ---------- hook ----------
local RARITY_BY_ID = {}
for _, entry in ipairs(LootTables.Rarities) do
	RARITY_BY_ID[entry.Id] = entry
end

Remotes.Get(Remotes.LOOT).OnClientEvent:Connect(function(_itemName, value, rarityId)
	local tier = RARITY_BY_ID[rarityId] or LootTables.RarityOf(value)
	launch(tier)
end)
