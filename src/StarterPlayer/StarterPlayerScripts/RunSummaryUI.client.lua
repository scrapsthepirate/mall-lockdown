-- ============================================================
-- MALL HEIST · Run summary / risk-reward receipt
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  RunSummaryUI
--
-- HeistService sends the authoritative fourth HEIST_RESULT payload:
-- run time, bagged loot, props wrecked, alarm peak, lockdown survival,
-- stay bonus, and payout/loss. This script only PRESENTS it.
--
-- The player's own avatar is cloned into a ViewportFrame and given a
-- little camera-orbit / bob motion — no animation asset IDs required.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))

local C = UIStyle.Colors
local player = Players.LocalPlayer

-- Delegates to the shared formatter so all three panels abbreviate
-- identically. Big numbers become 4M / 1.23M instead of 4,000,000.
local function commas(n)
	return UIStyle.short(n)
end

local function money(n)
	return ("$%s"):format(commas(n))
end

local function duration(seconds)
	seconds = math.max(0, math.floor((seconds or 0) + 0.5))
	return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

local function playReveal(won)
	local sound = Instance.new("Sound")
	sound.SoundId = Config.SOUND_RESULT_REVEAL
	sound.Volume = 0.38
	sound.PlaybackSpeed = won and 1.28 or 0.72
	sound.Parent = player:WaitForChild("PlayerGui")
	sound:Play()
	Debris:AddItem(sound, 3)
end

-- ---------- shell ----------
local gui = Instance.new("ScreenGui")
gui.Name = "RunSummaryUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 20
gui.Parent = player:WaitForChild("PlayerGui")
UIStyle.responsive(gui)

local overlay = Instance.new("Frame")
overlay.Name = "Overlay"
overlay.Size = UDim2.fromScale(1, 1)
overlay.BackgroundTransparency = 1
overlay.BorderSizePixel = 0
overlay.Visible = false
overlay.Parent = gui

local dimmer = Instance.new("Frame")
dimmer.Size = UDim2.fromScale(1, 1)
dimmer.BackgroundColor3 = Color3.new(0, 0, 0)
dimmer.BackgroundTransparency = 1
dimmer.BorderSizePixel = 0
dimmer.Parent = overlay

-- Dossier, not a generic results card: tight corners, a case stripe,
-- serial header, and divider rows make this feel like a heist receipt.
local card = UIStyle.pill(overlay, {
	name = "RunDossier",
	size = UDim2.new(0.62, 0, 0, 460),
	pos = UDim2.new(0.5, 0, 0.5, 0),
	anchor = Vector2.new(0.5, 0.5),
	bg = Color3.fromRGB(13, 16, 23),
	corner = 4,
	stroke = C.Stroke,
	strokeTransparency = 0.15,
	clamp = { 560, 440, 880, 480 },
})
UIStyle.depth(card)

local dossierStripe = Instance.new("Frame")
dossierStripe.Name = "StatusStripe"
dossierStripe.Size = UDim2.new(0, 6, 1, 0)
dossierStripe.BackgroundColor3 = C.Good
dossierStripe.BorderSizePixel = 0
dossierStripe.Parent = card

local dossierTag = UIStyle.label(card, {
	text = "MALL LOCKDOWN  //  HEIST RECEIPT", size = UDim2.new(0.52, 0, 0, 14), pos = UDim2.new(0, 24, 0, 13),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 7, max = 10,
})

local cardScale = Instance.new("UIScale")
cardScale.Scale = 1
cardScale.Parent = card

local content = Instance.new("CanvasGroup")
content.Name = "Content"
content.Size = UDim2.fromScale(1, 1)
content.BackgroundTransparency = 1
content.Parent = card

local title = UIStyle.label(content, {
	text = "", size = UDim2.new(0.56, 0, 0, 36), pos = UDim2.new(0.40, 0, 0, 27),
	bold = true, color = C.Good, min = 22, max = 38, stroke = true,
})
local subtitle = UIStyle.label(content, {
	text = "", size = UDim2.new(0.56, 0, 0, 17), pos = UDim2.new(0.40, 0, 0, 62),
	bold = false, color = C.Dim, min = 10, max = 15,
})
local milestoneStamp = UIStyle.label(content, {
	text = "", size = UDim2.new(0.56, 0, 0, 14), pos = UDim2.new(0.40, 0, 0, 81),
	bold = true, color = C.Gold, min = 8, max = 11, stroke = true,
})
milestoneStamp.Visible = false

-- ---------- avatar ViewportFrame ----------
local portrait = Instance.new("ViewportFrame")
portrait.Name = "YourRobber"
portrait.Size = UDim2.new(0.30, 0, 0.62, 0)
portrait.Position = UDim2.new(0.06, 0, 0.25, 0)
portrait.BackgroundColor3 = Color3.fromRGB(25, 30, 41)
portrait.BorderSizePixel = 0
portrait.Ambient = Color3.fromRGB(170, 170, 185)
portrait.LightColor = Color3.fromRGB(255, 232, 190)
portrait.LightDirection = Vector3.new(-1, -1, -1)
portrait.Parent = content
UIStyle.corner(portrait, 3)
UIStyle.stroke(portrait, C.Stroke, 1)
local portraitCaption = UIStyle.label(content, {
	text = "OPERATIVE // " .. string.upper(player.DisplayName),
	size = UDim2.new(0.30, 0, 0, 14), pos = UDim2.new(0.06, 0, 0.88, 0),
	align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 7, max = 10,
})

local world = Instance.new("WorldModel")
world.Parent = portrait
local camera = Instance.new("Camera")
camera.Parent = portrait
portrait.CurrentCamera = camera

local avatarModel = nil
local avatarBasePivot = nil

local function rebuildPortrait()
	world:ClearAllChildren()
	avatarModel = nil
	avatarBasePivot = nil

	local character = player.Character
	if not character then return false end

	-- Player characters default to Archivable=false. Flip it only for
	-- the clone operation, then restore it instantly.
	local priorArchivable = character.Archivable
	character.Archivable = true
	local ok, clone = pcall(function() return character:Clone() end)
	character.Archivable = priorArchivable
	if not ok or not clone then return false end

	for _, descendant in ipairs(clone:GetDescendants()) do
		if descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
			descendant.CanQuery = false
			descendant.CanTouch = false
		elseif descendant:IsA("Tool") or descendant:IsA("Script") or descendant:IsA("LocalScript") then
			descendant:Destroy()
		end
	end
	clone.Parent = world

	local sourcePivot = clone:GetPivot()
	local boundsCF, bounds = clone:GetBoundingBox()
	-- Character pivots live around the HumanoidRootPart, not visual
	-- center — that's why the first version looked tiny and low. Shift
	-- by the actual bounds center so hats/accessories stay framed too.
	-- Presentation turn: the viewport camera sits on the avatar's front.
	clone:PivotTo(CFrame.new(-boundsCF.Position) * sourcePivot * CFrame.Angles(0, math.pi, 0))
	avatarModel = clone
	avatarBasePivot = clone:GetPivot()

	-- Hero framing: enough room for the full avatar, noticeably closer
	-- than the old generic viewport camera. A moderate FOV keeps it from
	-- looking like a miniature standing in an empty box.
	local cameraDistance = math.max(bounds.Y * 0.95, bounds.X * 1.5)
	camera.FieldOfView = 55
	camera.CFrame = CFrame.lookAt(Vector3.new(bounds.X * 0.12, 0, cameraDistance), Vector3.zero)
	return true
end

-- A cheap but effective avatar "idle": gentle bob + slow orbit. No
-- guessed animation asset IDs and it works for both R6/R15 avatars.
RunService.RenderStepped:Connect(function()
	if avatarModel and avatarModel.Parent and overlay.Visible and avatarBasePivot then
		local t = os.clock()
		-- A restrained presentation idle, not a spinning mannequin.
		avatarModel:PivotTo(avatarBasePivot
			* CFrame.new(0, math.sin(t * 2.0) * 0.045, 0)
			* CFrame.Angles(0, math.sin(t * 0.65) * 0.09, 0))
	end
end)

-- ---------- stat receipt ----------
local rows = {}
local function makeRow(index)
	local row = Instance.new("Frame")
	row.Name = "Stat" .. index
	row.Size = UDim2.new(0.55, 0, 0, 31)
	row.Position = UDim2.new(0.40, 0, 0, 104 + (index - 1) * 34)
	row.BackgroundColor3 = (index % 2 == 0) and Color3.fromRGB(20, 24, 34) or Color3.fromRGB(16, 19, 28)
	row.BackgroundTransparency = 0.14
	row.BorderSizePixel = 0
	row.Parent = content
	local divider = Instance.new("Frame")
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.Position = UDim2.new(0, 0, 1, -1)
	divider.BackgroundColor3 = C.Stroke
	divider.BackgroundTransparency = 0.45
	divider.BorderSizePixel = 0
	divider.Parent = row
	local label = UIStyle.label(row, {
		text = "", size = UDim2.new(0.58, -8, 1, 0), pos = UDim2.new(0, 10, 0, 0),
		align = Enum.TextXAlignment.Left, bold = true, color = C.Dim, min = 8, max = 11,
	})
	local value = UIStyle.label(row, {
		text = "", size = UDim2.new(0.42, -12, 1, 0), pos = UDim2.new(0.58, 0, 0, 0),
		align = Enum.TextXAlignment.Right, bold = true, color = C.Text, min = 10, max = 15,
	})
	rows[index] = { Frame = row, Label = label, Value = value }
end
for i = 1, 8 do makeRow(i) end

local footer = UIStyle.label(content, {
	text = "", size = UDim2.new(0.84, 0, 0, 20), pos = UDim2.new(0.10, 0, 1, -28),
	bold = true, color = C.Gold, min = 10, max = 14,
})

local summaryToken = 0
local function rollValue(label, target, formatter, token)
	local start = 0
	local durationSeconds = math.clamp(0.16 + math.sqrt(math.abs(target)) * 0.012, 0.18, 0.56)
	local began = os.clock()
	while token == summaryToken do
		local t = math.clamp((os.clock() - began) / durationSeconds, 0, 1)
		local ease = 1 - (1 - t) ^ 3
		label.Text = formatter(math.floor(start + target * ease + 0.5))
		if t >= 1 then break end
		RunService.Heartbeat:Wait()
	end
end

local function hideSummary(token)
	if token ~= summaryToken then return end
	TweenService:Create(dimmer, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
	TweenService:Create(content, TweenInfo.new(0.25), { GroupTransparency = 1 }):Play()
	local tween = TweenService:Create(cardScale, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.94 })
	tween:Play()
	tween.Completed:Once(function()
		if token == summaryToken then overlay.Visible = false end
	end)
end

local function showSummary(won, amount, reason, summary)
	summaryToken += 1
	local token = summaryToken
	summary = summary or {
		RunTime = 0, FurthestDepth = 0, RoomsReturned = 0,
		LootEarned = amount or 0, PropsDestroyed = 0,
		AlarmPeak = 0, BaseLoot = amount or 0,
		StayBonus = 0, TotalPayout = won and (amount or 0) or 0,
	}

	overlay.Visible = true
	dimmer.BackgroundTransparency = 1
	content.GroupTransparency = 1
	cardScale.Scale = 0.9
	-- Reset the old receipt BEFORE any optional milestone presentation.
	-- That guarantees a bad/missing optional payload can never leave the
	-- previous row shells hanging on screen again.
	for _, row in ipairs(rows) do
		row.Frame.Visible = false
		row.Label.Text = ""
		row.Value.Text = ""
	end

	dossierStripe.BackgroundColor3 = won and C.Good or C.Bad
	dossierTag.Text = won and "MALL LOCKDOWN  //  EXTRACTION RECEIPT" or "MALL LOCKDOWN  //  SECURITY INCIDENT"
	title.Text = won and "CLEAN GETAWAY" or "BUSTED"
	title.TextColor3 = won and C.Good or C.Bad
	local newAchievements = typeof(summary.NewAchievements) == "table" and summary.NewAchievements or {}
	local firstAchievement = newAchievements[1]
	if typeof(firstAchievement) == "table" then
		-- Remote payloads are display data, never trusted to be complete.
		-- Defaults keep the entire receipt alive even during a hot-reload
		-- with a stale server/module version.
		local achievementTitle = tostring(firstAchievement.Title or firstAchievement.Id or "MILESTONE")
		local achievementDescription = tostring(firstAchievement.Description or "Career progress saved")
		subtitle.Text = "New milestone earned"
		milestoneStamp.Visible = true
		milestoneStamp.Text = (#newAchievements > 1 and ("+%d  "):format(#newAchievements) or "")
			.. achievementTitle .. "  ·  " .. achievementDescription
		milestoneStamp.TextColor3 = typeof(firstAchievement.Color) == "Color3"
			and firstAchievement.Color or C.Gold
	else
		subtitle.Text = won and "Your heist receipt" or (reason or "Security shut it down")
		milestoneStamp.Visible = false
	end
	local contract = typeof(summary.Contract) == "table" and summary.Contract or nil
	if contract and won and contract.Completed then
		footer.Text = ("CONTRACT COMPLETE  ·  %s  +$%s"):format(
			tostring(contract.Title or "HEIST JOB"), commas(summary.ContractBonus or contract.PaidBonus or 0))
		footer.TextColor3 = C.Good
	elseif contract then
		footer.Text = ("CONTRACT FAILED  ·  %s"):format(tostring(contract.Title or "HEIST JOB"))
		footer.TextColor3 = C.Warn
	else
		footer.Text = won and "DEPTH PAYS. THE RETURN IS THE HEIST." or "THE BAG WASN'T BANKED. RUN IT BACK."
		footer.TextColor3 = won and C.Gold or C.Warn
	end

	if not rebuildPortrait() then
		-- Extraction can move/respawn a character in the same network beat
		-- as HEIST_RESULT. One short retry makes the avatar reliable.
		task.delay(0.25, function()
			if token == summaryToken and overlay.Visible then rebuildPortrait() end
		end)
	end
	playReveal(won)

	TweenService:Create(dimmer, TweenInfo.new(0.22), { BackgroundTransparency = 0.42 }):Play()
	TweenService:Create(content, TweenInfo.new(0.22), { GroupTransparency = 0 }):Play()
	TweenService:Create(cardScale, TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()

	local data = {
		{ "RUN TIME", summary.RunTime or 0, duration, C.Text },
		{ "FURTHEST DEPTH", summary.FurthestDepth or 0, function(value) return ("D%02d"):format(value) end, C.Gold },
		{ "ROOMS RETURNED", summary.RoomsReturned or 0, commas, C.Good },
		{ "PROPS WRECKED", summary.PropsDestroyed or 0, commas, C.Gold },
		{ "ALARM PEAK", summary.AlarmPeak or 0, function(value) return ("%d%%"):format(value) end, C.Bad },
		{ won and "LOOT EARNED" or "LOOT BAGGED", summary.LootEarned or 0, money, C.Good },
		{ won and "STAY BONUS" or "LOOT LOST", won and (summary.StayBonus or 0) or (summary.BaseLoot or 0), money, won and C.Gold or C.Bad },
		{ won and "TOTAL BANKED" or "PAYOUT", won and (summary.TotalPayout or amount or 0) or 0, money, won and C.Good or C.Dim },
	}

	for index, item in ipairs(data) do
		task.delay(0.12 + (index - 1) * 0.085, function()
			if token ~= summaryToken then return end
			local row = rows[index]
			row.Frame.Visible = true
			row.Label.Text = item[1]
			row.Value.TextColor3 = item[4]
			task.spawn(rollValue, row.Value, item[2], item[3], token)
		end)
	end

	-- Long enough to read the full animated receipt, short enough that
	-- the next mall isn't hidden forever.
	task.delay(7.5, function() hideSummary(token) end)
end

Remotes.Get(Remotes.HEIST_RESULT).OnClientEvent:Connect(showSummary)
