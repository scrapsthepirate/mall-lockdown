-- ============================================================
-- MALL LOCKDOWN · Image registry
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  UIImages
--
-- ONE place for every image asset id in the game. Paste your uploaded
-- ids here and they appear everywhere that slot is used.
--
-- WHY A REGISTRY: hardcoding "rbxassetid://123" across a dozen UI
-- scripts means re-uploading an asset requires hunting through files.
-- One table means one edit.
--
-- EVERY SLOT IS OPTIONAL. An empty string means "not set yet" and the UI
-- silently skips the image rather than showing the grey broken-asset
-- box. So you can ship with none of these filled in and add them later.
--
-- HOW TO GET AN ID: upload in Studio (Asset Manager > Images), then
-- right-click the uploaded image > Copy Asset ID. Paste the NUMBER; the
-- rbxassetid:// prefix is added for you.
-- ============================================================

local UIImages = {}

-- ── PANEL HEADERS ──
-- Wide banner strips across the top of each menu. Roughly 3:1.
UIImages.ArmoryHeader = ""
UIImages.ShopHeader = ""
UIImages.DailyHeader = ""
UIImages.StampsHeader = ""

-- ── SHOP ICONS ──
-- Square icons beside each purchasable. Keyed to the Monetization keys,
-- so adding an entry there just needs a matching line here.
UIImages.ShopIcons = {
	VIP = "rbxassetid://139406081746181",
	UltraC4 = "rbxassetid://118697527142502",
	AutoLoot = "rbxassetid://114450370111214",
	ChargePack = "rbxassetid://123384007021590",
	CashBoost = "rbxassetid://71945226754879",
	SecondChance = "rbxassetid://125459667078266",
	SupplyDrop = "rbxassetid://89584806118809",
}

-- ── DEAL / CRATE ICONS ──
-- The SUPPLY DROP is ONE shop row whose contents change with progression,
-- but each tier is a different crate and deserves a different picture.
-- Keyed by TIER key (not deal key) — keying by deal key would make all
-- four tiers share a single icon.
--
-- Falls back to ShopIcons.SupplyDrop if a tier is left empty.
UIImages.DealIcons = {
	Starter = "rbxassetid://89584806118809", -- STARTER CRATE   · wooden box
	Rising = "rbxassetid://124664887858775", -- FIELD CRATE     · olive military
	Established = "rbxassetid://113031794500353", -- OPERATOR CRATE  · steel / cyan
	Veteran = "rbxassetid://125597429647763", -- VETERAN CRATE   · gold vault
}

-- ── GEAR ICONS ──
-- Keyed to Gear.Order ids.
UIImages.GearIcons = {
	Muffler = "rbxassetid://127505264947970",
	Boots = "rbxassetid://99633727872536",
	Duffel = "rbxassetid://131325137593309",
	Magnet = "rbxassetid://114356715562028",
	Charges = "rbxassetid://109549198095811",
	Crew = "",
}

-- ── HAMMER ICONS ──
-- Indexed by tool tier 1-5.
UIImages.HammerIcons = {
	[1] = "rbxassetid://129677558310392",
	[2] = "rbxassetid://71947695547343",
	[3] = "rbxassetid://134101874735574",
	[4] = "rbxassetid://123650494080910",
	[5] = "rbxassetid://90136411619381",
}

-- ── MISC ──
-- These four are consumed by HeistHUD (cash / alarm / stamp) and
-- C4Client (charge chip). Before this build they were declared here and
-- read by NOTHING, which is why pasting valid ids changed nothing on
-- screen. Wired up now.
UIImages.CashIcon = "rbxassetid://15040641378" -- BAG + BANK pills
UIImages.C4Icon = "rbxassetid://5124776806" -- the C4 counter chip
UIImages.AlarmIcon = "rbxassetid://18249949854" -- left of the alarm bar
UIImages.LockdownStamp = "rbxassetid://124695679871798" -- slams in when lockdown starts

-- Normalize whatever you paste. Accepts a bare number, a number as a
-- string, or a full rbxassetid:// URL — so copy-paste from any source
-- works instead of silently failing on a format mismatch.
function UIImages.Resolve(value)
	if value == nil then
		return nil
	end
	if type(value) == "number" then
		return value > 0 and ("rbxassetid://%d"):format(value) or nil
	end
	if type(value) ~= "string" or value == "" then
		return nil
	end
	if value:match("^rbxassetid://%d+$") then
		return value
	end
	if value:match("^rbxasset://") then
		return value
	end
	local digits = value:match("^%s*(%d+)%s*$")
	if digits then
		return ("rbxassetid://%s"):format(digits)
	end
	return nil -- unrecognised: treat as unset rather than showing a broken box
end

function UIImages.Get(slot)
	return UIImages.Resolve(slot)
end

-- Icon for a resolved deal tier, falling back to the generic deal icon
-- so a half-configured set still renders something sensible.
function UIImages.DealIcon(dealKey, tierKey)
	local tier = tierKey and UIImages.DealIcons[tierKey]
	if UIImages.Resolve(tier) then
		return tier
	end
	return dealKey and UIImages.ShopIcons[dealKey] or nil
end

-- True if ANY entry in a slot table is set. Used to decide whether rows
-- reserve an icon column: with a half-filled table you otherwise get one
-- indented row and four flush ones, which reads as broken alignment.
function UIImages.AnySet(tbl)
	if type(tbl) ~= "table" then
		return false
	end
	for _, value in pairs(tbl) do
		if UIImages.Resolve(value) then
			return true
		end
	end
	return false
end

-- Create an ImageLabel only if the slot is filled. Returns nil otherwise
-- so callers can lay out around a missing image without branching twice.
function UIImages.Make(parent, assetSlot, props)
	local resolved = UIImages.Resolve(assetSlot)
	if not resolved then
		return nil
	end

	local image = Instance.new("ImageLabel")
	image.Image = resolved
	image.BackgroundTransparency = 1
	image.ScaleType = props and props.scaleType or Enum.ScaleType.Fit
	image.Size = (props and props.size) or UDim2.fromOffset(32, 32)
	image.Position = (props and props.pos) or UDim2.fromOffset(0, 0)
	image.AnchorPoint = (props and props.anchor) or Vector2.zero
	if props and props.tint then
		image.ImageColor3 = props.tint
	end
	if props and props.transparency then
		image.ImageTransparency = props.transparency
	end
	image.ZIndex = (props and props.zIndex) or 1
	image.Parent = parent
	return image
end

-- ============================================================
-- DIAGNOSTIC
-- Run in the Command Bar:
--     require(game.ReplicatedStorage.Shared.UIImages).Debug()
--
-- Prints every slot, what you pasted, what it resolved to, AND which
-- script is supposed to consume it — so "resolved fine but I still can't
-- see it" points you straight at the consumer instead of the id.
-- ============================================================
local CONSUMERS = {
	ArmoryHeader = "UpgradesUI (panel header)",
	ShopHeader = "ShopUI (panel header)",
	DailyHeader = "DailyRewardUI (panel header)",
	StampsHeader = "NOT CONSUMED — no script reads this yet",
	CashIcon = "HeistHUD (BAG + BANK pills)",
	C4Icon = "C4Client (charge chip)",
	AlarmIcon = "HeistHUD (left of alarm bar)",
	LockdownStamp = "HeistHUD (lockdown overlay)",
}

function UIImages.Debug()
	print("===== UIImages =====")
	local function report(label, raw, consumer)
		local resolved = UIImages.Resolve(raw)
		local shown = raw
		if shown == nil then
			shown = "<nil>"
		end
		if shown == "" then
			shown = "<empty>"
		end
		print(
			("  %-22s %-30s -> %-26s | %s"):format(
				label,
				tostring(shown),
				resolved or "NOT SET / REJECTED",
				consumer or "-"
			)
		)
	end

	for _, key in ipairs({
		"ArmoryHeader",
		"ShopHeader",
		"DailyHeader",
		"StampsHeader",
		"CashIcon",
		"C4Icon",
		"AlarmIcon",
		"LockdownStamp",
	}) do
		report(key, UIImages[key], CONSUMERS[key])
	end
	for _, pair in ipairs({
		{ "ShopIcons", "shop", "ShopUI rows" },
		{ "DealIcons", "crate", "ShopUI supply-drop row (per tier)" },
		{ "GearIcons", "gear", "UpgradesUI gear rows" },
		{ "HammerIcons", "hammer", "UpgradesUI hammer rows" },
	}) do
		for key, value in pairs(UIImages[pair[1]] or {}) do
			report(("%s.%s"):format(pair[2], tostring(key)), value, pair[3])
		end
	end
	print("====================")
	print("NOT SET / REJECTED  = format wasn't recognised. Paste JUST the number.")
	print("Resolved but invisible = the id is probably a DECAL id, not an IMAGE")
	print("id. Roblox hands you the decal id on upload; ImageLabel needs the")
	print("image id. Asset Manager > right-click the image > Copy Asset ID.")
end

return UIImages
