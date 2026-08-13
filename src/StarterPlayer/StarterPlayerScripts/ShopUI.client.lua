-- ============================================================
-- MALL LOCKDOWN · Shop
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  ShopUI
--
-- Game passes and dev products, in the same dossier style as ARMORY and
-- STAMPS so it reads as part of the game rather than a bolted-on store.
--
-- SECURITY: this UI cannot grant anything. Clicking only opens a Roblox
-- purchase prompt; Roblox handles payment and the SERVER grants via
-- ProcessReceipt. There is no "give me the item" remote to exploit.
--
-- The whole button hides when no pass/product IDs are configured, so the
-- shop simply doesn't exist until you've set them up on the dashboard.
-- ============================================================

local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local UIImages = require(Shared:WaitForChild("UIImages"))

local C = UIStyle.Colors
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local passes, products, deals = {}, {}, {}

local gui = Instance.new("ScreenGui")
gui.Name = "ShopUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 7
gui.Parent = playerGui
UIStyle.responsive(gui)

-- Shared focus bus: opening the shop closes ARMORY/STAMPS, matching how
-- those two already behave toward each other.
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

-- Sits under the ARMORY tab in the right-hand column.
local openButton = Instance.new("TextButton")
openButton.Name = "OpenShop"
openButton.AnchorPoint = Vector2.new(1, 0)
openButton.Size = UDim2.new(0.17, 0, 0, 30)
openButton.Position = UDim2.new(1, -12, 0, 220)
openButton.BackgroundColor3 = C.Panel
openButton.TextColor3 = C.Gold
openButton.Font = UIStyle.FontBold
openButton.Text = "SHOP"
openButton.AutoButtonColor = false
openButton.BorderSizePixel = 0
openButton.Visible = false
openButton.Parent = gui
UIStyle.corner(openButton, 4)
UIStyle.stroke(openButton, C.Gold, 1, 0.25)
UIStyle.textFits(openButton, 9, 13)
UIStyle.clamp(openButton, 130, 26, 240, 32)
UIStyle.hoverable(openButton)

local panel = Instance.new("CanvasGroup")
panel.Name = "ShopPanel"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
-- Height is SCALE-based, not a fixed offset: on a short/wide window a
-- fixed 470px panel plus the responsive floor of 0.70 still overflowed
-- the screen, because the clamp MIN stopped it shrinking any further.
-- Wider and taller than before: the rows grew (72->92, deals 86->108) so
-- the panel needs to grow with them or you just see fewer entries at once.
panel.Size = UDim2.new(0.52, 0, 0.72, 0)
panel.Position = UDim2.new(0.5, 0, 0.5, 0)
panel.BackgroundColor3 = Color3.fromRGB(13, 16, 23)
panel.BorderSizePixel = 0
panel.Visible = false
panel.Parent = gui
UIStyle.corner(panel, 4)
UIStyle.stroke(panel, C.Stroke, 1)
-- Min height stays low enough that a 540p window still fits the whole
-- panel; the max is what actually grew.
UIStyle.clamp(panel, 480, 300, 820, 660)

-- Drives the open/close scale move. Lives on the panel itself so the
-- whole card grows in as one piece.
local panelScale = Instance.new("UIScale")
panelScale.Name = "PanelScale"
panelScale.Parent = panel

-- Optional header art. Nothing renders until an id is set in UIImages.
UIImages.Make(panel, UIImages.ShopHeader, {
	size = UDim2.new(1, -10, 0, 66), pos = UDim2.new(0, 5, 0, 0),
	scaleType = Enum.ScaleType.Crop, transparency = 0.25,
})

local stripe = Instance.new("Frame")
stripe.Size = UDim2.new(0, 6, 1, 0)
stripe.BackgroundColor3 = C.Gold
stripe.BorderSizePixel = 0
stripe.Parent = panel

UIStyle.label(panel, {
	text = "BLACK MARKET", size = UDim2.new(1, -84, 0, 26), pos = UDim2.new(0, 22, 0, 15),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Gold, min = 13, max = 20,
})
UIStyle.label(panel, {
	text = "PERMANENT UPGRADES AND ONE-OFF FAVOURS.", size = UDim2.new(1, -84, 0, 17),
	pos = UDim2.new(0, 22, 0, 41),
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

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.new(1, -32, 1, -92)
scroll.Position = UDim2.new(0, 20, 0, 74)
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 3
scroll.ScrollBarImageColor3 = C.Gold
-- THE "CAN'T SCROLL TO THE BOTTOM" BUG:
-- This used to drive CanvasSize by hand from the layout's
-- AbsoluteContentSize. Those two are in DIFFERENT coordinate spaces.
-- AbsoluteContentSize is real screen pixels, i.e. already multiplied by
-- the ScreenGui's ResponsiveScale UIScale. CanvasSize.Offset is then
-- multiplied by that SAME UIScale again on the way back out.
--
-- So at the common 0.70 responsive scale, 900 offset points of rows
-- measured 630 absolute px, we wrote CanvasSize = 630, and Roblox drew a
-- 441px canvas over 900 points of content. The canvas came up short by
-- exactly the scale factor every time, which is why the last rows were
-- unreachable and why it got WORSE on smaller windows.
--
-- AutomaticCanvasSize does the measurement internally in the correct
-- space, so it can't drift. It also means adding shop entries later
-- never needs a matching canvas edit.
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.Parent = panel

-- Breathing room under the final row so it doesn't sit flush against the
-- panel edge at the bottom of the scroll.
local scrollPadding = Instance.new("UIPadding")
scrollPadding.PaddingBottom = UDim.new(0, 14)
scrollPadding.Parent = scroll

local layout = Instance.new("UIListLayout")
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Padding = UDim.new(0, 8)
layout.Parent = scroll

-- Reserve the icon column once for the whole shop (see makeRow).
local shopIconColumn = UIImages.AnySet(UIImages.ShopIcons)

-- Robux prices come from the SERVER (real dashboard values, cached there).
-- nil price = the lookup failed or the id isn't configured; the button
-- falls back to a bare BUY rather than inventing a number.
local function priceText(price)
	if type(price) ~= "number" or price <= 0 then return nil end
	return ("%d R$"):format(price)
end

local function sectionHeader(text, order)
	local header = UIStyle.label(scroll, {
		text = text, size = UDim2.new(1, 0, 0, 24), pos = UDim2.new(0, 0, 0, 0),
		align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 9, max = 13,
	})
	header.LayoutOrder = order
	return header
end

local function makeRow(entry, order, isPass)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 96)
	row.BackgroundColor3 = Color3.fromRGB(20, 24, 34)
	row.BorderSizePixel = 0
	row.LayoutOrder = order
	row.Parent = scroll

	local accent = Instance.new("Frame")
	accent.Size = UDim2.new(0, 5, 1, 0)
	accent.BackgroundColor3 = entry.Accent or C.Gold
	accent.BorderSizePixel = 0
	accent.Parent = row

	-- Icon column is reserved for the whole shop if ANY entry has an icon,
	-- so a half-filled icon set doesn't produce a ragged left edge with
	-- some rows indented and others flush.
	--
	-- The art is the most appealing thing in the row, so it gets a real
	-- framed tile rather than floating loose against the row background:
	-- a tinted well + accent-coloured stroke makes it read as a product
	-- shot instead of a stray sticker.
	local iconWell
	if shopIconColumn then
		iconWell = Instance.new("Frame")
		iconWell.Name = "IconWell"
		iconWell.Size = UDim2.fromOffset(72, 72)
		iconWell.Position = UDim2.new(0, 16, 0.5, 0)
		iconWell.AnchorPoint = Vector2.new(0, 0.5)
		iconWell.BackgroundColor3 = Color3.fromRGB(12, 15, 22)
		iconWell.BorderSizePixel = 0
		iconWell.Parent = row
		UIStyle.corner(iconWell, 6)
		UIStyle.stroke(iconWell, entry.Accent or C.Gold, 1, 0.55)
	end
	UIImages.Make(iconWell or row, UIImages.ShopIcons[entry.Key], {
		size = UDim2.fromScale(0.92, 0.92), pos = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
	})
	local textX = shopIconColumn and 100 or 16

	UIStyle.label(row, {
		text = entry.Name, size = UDim2.new(0.52, -6, 0, 22), pos = UDim2.new(0, textX, 0, 13),
		align = Enum.TextXAlignment.Left, bold = true, color = C.Text, min = 12, max = 17,
	})
	UIStyle.label(row, {
		text = entry.Blurb, size = UDim2.new(0.52, -6, 0, 30), pos = UDim2.new(0, textX, 0, 36),
		align = Enum.TextXAlignment.Left, bold = false, color = C.Dim, min = 9, max = 12,
	})
	if entry.Detail then
		UIStyle.label(row, {
			text = entry.Detail, size = UDim2.new(0.52, -6, 0, 16), pos = UDim2.new(0, textX, 0, 68),
			align = Enum.TextXAlignment.Left, bold = false, color = C.Stroke, min = 8, max = 11,
		})
	end

	local action = Instance.new("TextButton")
	action.AnchorPoint = Vector2.new(1, 0.5)
	action.Size = UDim2.new(0.3, 0, 0, 44)
	action.Position = UDim2.new(1, -12, 0.5, 0)
	action.BorderSizePixel = 0
	action.AutoButtonColor = false
	action.Font = UIStyle.FontBold
	action.Parent = row
	UIStyle.corner(action, 4)
	UIStyle.textFits(action, 10, 15)
	UIStyle.hoverable(action)

	if isPass and entry.Owned then
		action.Text = "OWNED"
		action.BackgroundColor3 = Color3.fromRGB(45, 91, 57)
		action.TextColor3 = C.Good
		action.Active = false
		row.BackgroundColor3 = Color3.fromRGB(25, 47, 34)
	else
		-- Price on the button itself. Two lines so the number reads big
		-- without the word BUY squeezing it — the cost is the thing the
		-- player is deciding on, so it gets the visual weight.
		local cost = priceText(entry.Price)
		action.Text = cost and ("BUY\n%s"):format(cost) or "BUY"
		action.BackgroundColor3 = C.PanelHot
		action.TextColor3 = C.Gold
		action.Active = true
		action.MouseButton1Click:Connect(function()
			-- Opening a prompt is ALL the client can do. Roblox takes
			-- payment and the server grants via ProcessReceipt.
			if isPass then
				MarketplaceService:PromptGamePassPurchase(player, entry.Id)
			else
				MarketplaceService:PromptProductPurchase(player, entry.Id)
			end
		end)
	end

	local divider = Instance.new("Frame")
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.Position = UDim2.new(0, 0, 1, -1)
	divider.BackgroundColor3 = C.Stroke
	divider.BackgroundTransparency = 0.45
	divider.BorderSizePixel = 0
	divider.Parent = row
	return row
end

-- Deals get a taller row because the CONTENTS are the pitch, not the
-- name. Showing the exact numbers is also what keeps this honest — the
-- player can see precisely what they're being offered before paying.
local function makeDealRow(deal, order)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 112)
	row.BackgroundColor3 = Color3.fromRGB(22, 30, 26)
	row.BorderSizePixel = 0
	row.LayoutOrder = order
	row.Parent = scroll

	local accent = Instance.new("Frame")
	accent.Size = UDim2.new(0, 5, 1, 0)
	accent.BackgroundColor3 = deal.Accent or C.Good
	accent.BorderSizePixel = 0
	accent.Parent = row

	-- Per-TIER crate art. The four supply-drop tiers are one shop row but
	-- four different crates, so keying the icon off deal.Key alone would
	-- show the same box to a brand-new player and a veteran.
	local dealHasIcon = shopIconColumn or UIImages.AnySet(UIImages.DealIcons)
	local dealWell
	if dealHasIcon then
		dealWell = Instance.new("Frame")
		dealWell.Name = "IconWell"
		dealWell.Size = UDim2.fromOffset(84, 84)
		dealWell.Position = UDim2.new(0, 16, 0.5, 0)
		dealWell.AnchorPoint = Vector2.new(0, 0.5)
		dealWell.BackgroundColor3 = Color3.fromRGB(14, 22, 17)
		dealWell.BorderSizePixel = 0
		dealWell.Parent = row
		UIStyle.corner(dealWell, 6)
		UIStyle.stroke(dealWell, deal.Accent or C.Good, 1, 0.45)
	end
	UIImages.Make(dealWell or row, UIImages.DealIcon(deal.Key, deal.TierKey), {
		size = UDim2.fromScale(0.94, 0.94), pos = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
	})
	local dealX = dealHasIcon and 112 or 16

	UIStyle.label(row, {
		text = deal.Label or deal.Name, size = UDim2.new(0.5, -6, 0, 22),
		pos = UDim2.new(0, dealX, 0, 12),
		align = Enum.TextXAlignment.Left, bold = true, color = C.Good, min = 12, max = 17,
	})

	local bits = {}
	if (deal.Cash or 0) > 0 then table.insert(bits, ("$%d"):format(deal.Cash)) end
	if (deal.Charges or 0) > 0 then table.insert(bits, ("%d C4"):format(deal.Charges)) end
	if (deal.BoostMinutes or 0) > 0 then
		table.insert(bits, ("%.1fx cash %dm"):format(deal.BoostMultiplier or 1.5, deal.BoostMinutes))
	end
	UIStyle.label(row, {
		text = table.concat(bits, "   ·   "), size = UDim2.new(0.5, -6, 0, 22),
		pos = UDim2.new(0, dealX, 0, 38),
		align = Enum.TextXAlignment.Left, bold = true, color = C.Text, min = 10, max = 15,
	})
	UIStyle.label(row, {
		text = deal.Blurb or "", size = UDim2.new(0.5, -6, 0, 30),
		pos = UDim2.new(0, dealX, 0, 66),
		align = Enum.TextXAlignment.Left, bold = false, color = C.Dim, min = 9, max = 12,
	})

	local action = Instance.new("TextButton")
	action.AnchorPoint = Vector2.new(1, 0.5)
	action.Size = UDim2.new(0.3, 0, 0, 48)
	action.Position = UDim2.new(1, -12, 0.5, 0)
	action.BackgroundColor3 = Color3.fromRGB(45, 91, 57)
	action.TextColor3 = C.Good
	action.BorderSizePixel = 0
	action.AutoButtonColor = false
	action.Font = UIStyle.FontBold
	local dealCost = priceText(deal.Price)
	action.Text = dealCost and ("BUY\n%s"):format(dealCost) or "BUY"
	action.Parent = row
	UIStyle.corner(action, 4)
	UIStyle.textFits(action, 10, 15)
	UIStyle.hoverable(action)
	action.MouseButton1Click:Connect(function()
		MarketplaceService:PromptProductPurchase(player, deal.Id)
	end)

	local divider = Instance.new("Frame")
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.Position = UDim2.new(0, 0, 1, -1)
	divider.BackgroundColor3 = C.Stroke
	divider.BackgroundTransparency = 0.45
	divider.BorderSizePixel = 0
	divider.Parent = row
	return row
end

local function rebuild()
	for _, child in ipairs(scroll:GetChildren()) do
		if not child:IsA("UIListLayout") then child:Destroy() end
	end

	local order = 0
	-- Deals lead: they're the scaled offer and the most relevant thing.
	if #deals > 0 then
		order += 1; sectionHeader("FOR YOU", order)
		for _, deal in ipairs(deals) do
			order += 1; makeDealRow(deal, order)
		end
	end
	if #passes > 0 then
		order += 1; sectionHeader("PERMANENT", order)
		for _, pass in ipairs(passes) do
			order += 1; makeRow(pass, order, true)
		end
	end
	if #products > 0 then
		order += 1; sectionHeader("ONE-OFF", order)
		for _, product in ipairs(products) do
			order += 1; makeRow(product, order, false)
		end
	end

	-- No configured entries = no shop at all.
	openButton.Visible = (#passes + #products + #deals) > 0
end

local function setOpen(open)
	if open then
		menuFocus:Fire("Shop")
		-- Ownership may have changed since we last looked.
		Remotes.Get(Remotes.SHOP_REFRESH):FireServer()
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
	if owner ~= "Shop" and panel.Visible then setOpen(false) end
end)

openButton.MouseButton1Click:Connect(function() setOpen(not panel.Visible) end)
closeButton.MouseButton1Click:Connect(function() setOpen(false) end)

Remotes.Get(Remotes.SHOP_STATE).OnClientEvent:Connect(function(newPasses, newProducts, newDeals)
	-- A pass flipping to Owned since the last packet means a purchase
	-- completed. Robux purchases resolve asynchronously, so this is the
	-- only reliable moment to celebrate one.
	if typeof(newPasses) == "table" then
		local ownedBefore = {}
		for _, pass in ipairs(passes) do ownedBefore[pass.Key] = pass.Owned end
		for _, pass in ipairs(newPasses) do
			if pass.Owned and ownedBefore[pass.Key] == false then
				UIStyle.playSound("Purchase")
				break
			end
		end
	end
	if typeof(newPasses) == "table" then passes = newPasses end
	if typeof(newProducts) == "table" then products = newProducts end
	if typeof(newDeals) == "table" then deals = newDeals end
	rebuild()
end)

-- ── active boost chip ──
-- Server pushes the authoritative remaining time every 10s; we tick it
-- down locally in between purely for smoothness.
--
-- POSITION: this used to sit at y=258 in the right-hand button column —
-- the EXACT position of DailyRewardUI's DAILY button. DailyRewardUI is
-- DisplayOrder 8 and ShopUI is 7, so the button always won and the timer
-- was completely invisible. Chasing the column further down would just
-- collide with the next thing added, so the chip now lives in the
-- bottom-right corner where nothing else is anchored.
local boostChip = UIStyle.pill(gui, {
	name = "BoostChip", size = UDim2.new(0.17, 0, 0, 40),
	pos = UDim2.new(1, -12, 1, -12), anchor = Vector2.new(1, 1),
	bg = Color3.fromRGB(38, 32, 16), corner = 6,
	stroke = C.Gold, strokeTransparency = 0.2, clamp = { 160, 36, 250, 46 },
})
boostChip.Visible = false

local boostAccent = Instance.new("Frame")
boostAccent.Name = "Accent"
boostAccent.Size = UDim2.new(0, 4, 1, -12)
boostAccent.Position = UDim2.new(0, 0, 0, 6)
boostAccent.BackgroundColor3 = C.Gold
boostAccent.BorderSizePixel = 0
boostAccent.ZIndex = 2
boostAccent.Parent = boostChip
UIStyle.corner(boostAccent, 2)

-- Multiplier gets its own big readout; the clock sits beside it smaller.
-- One label reading "1.5x  4:12" made the number that matters compete
-- with the number that's just counting down.
local boostMultLabel = UIStyle.label(boostChip, {
	text = "", size = UDim2.new(0.44, -10, 1, 0), pos = UDim2.new(0, 14, 0, 0),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Gold, min = 13, max = 19,
})
local boostLabel = UIStyle.label(boostChip, {
	text = "", size = UDim2.new(0.56, -14, 1, 0), pos = UDim2.new(0.44, 0, 0, 0),
	align = Enum.TextXAlignment.Right, bold = true, color = C.Text, min = 11, max = 16,
})

local boostMult, boostLeft = 1, 0
local function renderBoost()
	boostChip.Visible = boostLeft > 0 and boostMult > 1
	if not boostChip.Visible then return end
	boostMultLabel.Text = ("%.1fx"):format(boostMult)
	boostLabel.Text = ("%d:%02d"):format(
		math.floor(boostLeft / 60), math.floor(boostLeft % 60))
	-- Last 60s goes amber-to-red so the player knows to cash in now.
	local ending = boostLeft <= 60
	boostLabel.TextColor3 = ending and C.Bad or C.Text
	boostAccent.BackgroundColor3 = ending and C.Bad or C.Gold
end

Remotes.Get(Remotes.BOOST_STATE).OnClientEvent:Connect(function(multiplier, seconds)
	if typeof(multiplier) == "number" then boostMult = multiplier end
	if typeof(seconds) == "number" then boostLeft = seconds end
	renderBoost()
end)

task.spawn(function()
	while true do
		task.wait(1)
		if boostLeft > 0 then
			boostLeft -= 1
			renderBoost()
		end
	end
end)

rebuild()
