-- ============================================================
-- MALL HEIST · Step 3: Alarm + Extraction
-- CLASS: ModuleScript
-- PARENT: ServerScriptService > Modules
-- NAME:  HeistService
--
-- The run loop. This is what turns smashing into a game:
--
--   CALM     — smash freely. Every swing and every broken prop
--              feeds the alarm. Pickups fill your CARRIED bag
--              (unbanked, losable).
--   LOCKDOWN — alarm hit 100. Lights go red, siren runs, the
--              extraction pad lights up, countdown starts.
--              Stand in the zone for EXTRACT_CHANNEL seconds to
--              escape and BANK your bag (DataService, leaderstat).
--   BUSTED   — timer expires, or you die holding loot: bag is gone.
--              Then the mall rebuilds and the next run begins.
--
-- DESIGNED FOR PARTIES LATER (step 10): the alarm is global (one
-- mall, one siren); bags and extraction channels are per-player.
-- Solo today, crew-ready by construction.
--
-- STEP-2 NOTE LANDED: LootService no longer banks on pickup. Its
-- "cash sink" is hijacked below so pickups feed the carried bag.
-- DataService itself needed zero changes — cash is still only
-- written server-side, now once per successful extraction.
-- ============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Log = require(Shared:WaitForChild("Log"))
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Gear = require(Shared:WaitForChild("Gear"))

local Modules = script.Parent
local BreakableService = require(Modules:WaitForChild("BreakableService"))
local LootService = require(Modules:WaitForChild("LootService"))
local DataService = require(Modules:WaitForChild("DataService"))
local AchievementService = require(Modules:WaitForChild("AchievementService"))
local ContractService = require(Modules:WaitForChild("ContractService"))
local VarietyService = require(Modules:WaitForChild("VarietyService"))
local WingService = require(Modules:WaitForChild("WingService"))

local HeistService = {}

local PHASE = { CALM = "Calm", LOCKDOWN = "Lockdown", RESULT = "Result" }

local phase = PHASE.CALM
local alarm = 0                  -- 0..100, global
local lockdownEndsAt = 0
local carried = {}               -- [Player] -> number (unbanked)
local extractProgress = {}       -- [Player] -> 0..1
local lastSentProgress = {}      -- [Player] -> 0..1
local resetScheduled = false
local alarmArmed = false      -- passive trace starts only after a prop BREAKS

-- Run-summary authority. Per-player values make the UI party-safe later;
-- today, in solo, they are simply the honest receipt for your heist.
local runStartedAt = os.clock()
local lockdownStartedAt = 0
local alarmPeak = 0
local runStats = {}           -- [Player] = { LootEarned, PropsDestroyed }

local zonePart = nil
local spawnCF = nil
local tint = nil                 -- ColorCorrectionEffect
local tintBase = nil             -- stored neutral values
local alarmSound = nil
local ambientTrack = nil          -- SoundService.Ambient (calm loop)
local lockdownTrack = nil         -- SoundService.Lockdown (heist loop)

-- Late-required in Init (no cycle: IntegrityService requires nothing of ours).
local integrityService = nil
-- ProgressionService owns walkspeed. Late-bound because IT requires US
-- for the weight lookup, so a top-level require here would be a cycle.
local progressionService = nil
local function getProgression()
	if progressionService then return progressionService end
	local ok, result = pcall(function()
		return require(Modules:WaitForChild("ProgressionService"))
	end)
	if ok then progressionService = result end
	return progressionService
end

-- The bag changed, so the player's speed has changed. Every path that
-- touches carried[] must call this or the weight silently desyncs from
-- what the player is actually holding.
local function refreshWeight(player)
	local progression = getProgression()
	if progression and progression.ApplyWalkSpeed then
		progression.ApplyWalkSpeed(player)
	end
end

local heistStateRemote, carriedRemote, resultRemote, extractRemote, flagsRemote
local broadcastAt = 0

-- ---------------------------------------------------------
-- First-run training wheels (step 5 "guaranteed first-run win")
-- Until someone banks their first bag, noise is softer and the
-- escape window is longer. LifetimeCash == the detector — it only
-- exists after a successful extraction.
-- ---------------------------------------------------------
local function allFirstTimers()
	for _, player in ipairs(Players:GetPlayers()) do
		local data = DataService.Get(player)
		if data and (data.LifetimeCash or 0) > 0 then
			return false
		end
	end
	return true
end

local function sendFlags(player)
	task.delay(2.5, function()
		if not player.Parent then return end
		local data = DataService.Get(player)
		flagsRemote:FireClient(player, {
			FirstTimer = not (data and (data.LifetimeCash or 0) > 0),
		})
	end)
end

-- ---------------------------------------------------------
-- Small utilities
-- ---------------------------------------------------------

local function broadcastState(force)
	local now = os.clock()
	if not force and now - broadcastAt < 0.2 then return end
	broadcastAt = now

	-- Phase/alarm are shared, but depth is personal: two robbers can be
	-- at different spots in the persistent chain. Fire tailored payloads
	-- instead of pretending generated depth is each player's location.
	for _, player in ipairs(Players:GetPlayers()) do
		local wing = WingService.GetPlayerState(player)
		ContractService.RecordDepth(player, wing.CurrentDepth)
		heistStateRemote:FireClient(player, {
			Phase = phase,
			Alarm = alarm,
			TimeLeft = (phase == PHASE.LOCKDOWN) and math.max(0, lockdownEndsAt - now) or 0,
			ModifierName = VarietyService.ModifierName,     -- HUD pins this as a chip all run
			ModifierBanner = VarietyService.ModifierBanner, -- shown once as a banner at roll
			ModifierRoll = VarietyService.ModifierRoll,     -- changes even on repeat modifiers
			Depth = wing.CurrentDepth,
			HomeRooms = wing.HomeRooms,
			FurthestDepth = wing.FurthestDepth,
			RoomsReturned = wing.RoomsReturned,
			DepthMultiplier = wing.LootMultiplier,
			GeneratedDepth = wing.GeneratedDepth,
			WingAccessOpen = wing.AccessOpen,
			WingAccessRequired = wing.AccessRequired,
			Contract = ContractService.GetClientState(player),
		})
	end
end

local function sendCarried(player)
	-- Ship the weight multiplier alongside the amount. A slow the player
	-- can feel but not SEE reads as the game being broken, so the HUD
	-- needs to attribute it to the bag explicitly.
	local weight = 1
	local progression = getProgression()
	if progression and progression.WeightMultiplier then
		weight = progression.WeightMultiplier(player)
	end
	carriedRemote:FireClient(player, carried[player] or 0, weight)
end

local function teleportToSpawn(player)
	local character = player.Character
	if character and spawnCF then
		character:PivotTo(spawnCF)
	end
end

local function noBagsRemaining()
	for _, amount in pairs(carried) do
		if amount > 0 then return false end
	end
	return true
end

local function statsFor(player)
	local stats = runStats[player]
	if not stats then
		stats = { LootEarned = 0, PropsDestroyed = 0, NewAchievements = {} }
		runStats[player] = stats
	end
	return stats
end

local function makeRunSummary(player, won, baseLoot, stayBonus)
	local stats = statsFor(player)
	local wing = WingService.GetPlayerState(player)
	local now = os.clock()
	local lockdownTime = lockdownStartedAt > 0
		and math.max(0, now - lockdownStartedAt) or 0
	local newAchievements = {}
	for _, achievement in ipairs(stats.NewAchievements or {}) do
		table.insert(newAchievements, achievement)
	end
	return {
		Won = won,
		NewAchievements = newAchievements,
		RunTime = math.max(0, now - runStartedAt),
		FurthestDepth = wing.FurthestDepth,
		RoomsReturned = wing.RoomsReturned,
		LootEarned = stats.LootEarned,
		PropsDestroyed = stats.PropsDestroyed,
		AlarmPeak = alarmPeak,
		LockdownTime = lockdownTime,
		BaseLoot = baseLoot,
		StayBonus = stayBonus or 0,
		TotalPayout = won and (baseLoot + (stayBonus or 0)) or 0,
	}
end

local function setZoneActive(active)
	if not zonePart then return end
	zonePart.Transparency = active and 0.35 or 1
	local light = zonePart:FindFirstChildOfClass("PointLight")
	if light then light.Enabled = active end
	local label = zonePart:FindFirstChild("ZoneLabel")
	if label then label.Enabled = active end
	local sparkles = zonePart:FindFirstChild("Sparkles")
	if sparkles then sparkles.Enabled = active end
end

local function setLockdownVisuals(on)
	if on then
		tint.TintColor = Color3.fromRGB(255, 150, 150)
		tint.Saturation = -0.25
		alarmSound:Play()
	else
		tint.TintColor = tintBase.TintColor
		tint.Saturation = tintBase.Saturation
		tint.Brightness = tintBase.Brightness
		alarmSound:Stop()
	end
end


-- Music lives in SoundService so it is actual background music, not a
-- positional sound bolted to the mall. Tracks are authored by the
-- builder as SoundService.Ambient and SoundService.Lockdown; their IDs
-- and volume stay under art/audio control, this module owns only state.
local function stopAndRewind(track)
	if not track then return end
	track:Stop()
	track.TimePosition = 0
end

local function startFromBeginning(track)
	if not track then return end
	track.TimePosition = 0
	track:Play()
end

local function setMusicLockdown(active)
	if active then
		stopAndRewind(ambientTrack)
		startFromBeginning(lockdownTrack)
	else
		-- Resolution (extract OR bust) returns immediately to the calm
		-- bed; both tracks start clean on their next relevant phase.
		stopAndRewind(lockdownTrack)
		startFromBeginning(ambientTrack)
	end
end

-- ---------------------------------------------------------
-- Run resolution
-- ---------------------------------------------------------

local scheduleResetFn -- forward-declared: assigned below, called at runtime

local function onExtracted(player)
	local amount = carried[player] or 0
	-- The clock began on lockdown, so greed has a transparent price:
	-- wait longer = bigger bonus, but get busted = lose bag AND bonus.
	local lockdownTime = lockdownStartedAt > 0 and math.max(0, os.clock() - lockdownStartedAt) or 0
	local stayBonus = math.floor(lockdownTime * Config.LOCKDOWN_STAY_BONUS_PER_SECOND + 0.5)
	local contract = ContractService.Resolve(player, true)
	local contractBonus = contract and contract.PaidBonus or 0
	-- The Duffel pays on the BAG only. Deliberately not applied to the
	-- stay bonus or contract bonus, so it can't silently multiply every
	-- future reward source that gets added to this payout line.
	local duffel = Gear.Value("Duffel", DataService.GetGearLevel(player, "Duffel"))
	local duffelBonus = math.floor(amount * (duffel - 1) + 0.5)
	-- VIP pass multiplies the BAG only, same rule as the Duffel: keeping
	-- it off the stay/contract bonuses stops it silently scaling every
	-- future reward source added to this line.
	local vipMult = 1
	do
		local okM, Monetization = pcall(function()
			return require(Modules:WaitForChild("MonetizationService"))
		end)
		if okM and Monetization then vipMult = Monetization.CashMultiplier(player) end
	end
	local vipBonus = math.floor(amount * (vipMult - 1) + 0.5)
	local payout = amount + duffelBonus + vipBonus + stayBonus + contractBonus
	carried[player] = nil
	extractProgress[player] = nil
	refreshWeight(player) -- bag banked: full speed restored

	DataService.AddCash(player, payout) -- bag + stay bonus + completed contract only
	local summary = makeRunSummary(player, true, amount, stayBonus)
	summary.Contract = contract
	summary.ContractBonus = contractBonus
	summary.DuffelBonus = duffelBonus
	summary.VipBonus = vipBonus
	summary.TotalPayout = payout
	for _, achievement in ipairs(AchievementService.RecordCleanGetaway(player, summary)) do
		table.insert(summary.NewAchievements, achievement)
	end
	sendCarried(player)
	resultRemote:FireClient(player, true, payout, nil, summary)
	flagsRemote:FireClient(player, { FirstTimer = false }) -- wheels off, forever
	teleportToSpawn(player)
	Log.event("Heist", ("%s extracted: +$%d ($%d loot + $%d duffel + $%d stay + $%d contract)"):format(
		player.Name, payout, amount, duffelBonus, stayBonus, contractBonus))

	if noBagsRemaining() then
		scheduleResetFn()
	end
end

local function failPlayer(player, reason)
	local amount = carried[player] or 0
	local summary = makeRunSummary(player, false, amount, 0)
	summary.Contract = ContractService.Resolve(player, false)
	summary.ContractBonus = 0
	carried[player] = nil
	extractProgress[player] = nil
	refreshWeight(player) -- bag lost: no reason to stay slow
	HeistService.NoteLostBag(player, amount) -- enables Second Chance

	sendCarried(player)
	resultRemote:FireClient(player, false, amount, reason, summary)
	teleportToSpawn(player)
	if amount > 0 then
		Log.event("Heist", ("%s busted: lost $%d (%s)"):format(player.Name, amount, reason))
	end
end

scheduleResetFn = function()
		if resetScheduled then return end
	resetScheduled = true

	-- Resolve the ACTIVE run immediately. The prop rebuild still gets a
	-- short result hold, but the player never watches a dead countdown
	-- after extracting/busting: timer, alarm, siren/tint, zone, and music
	-- all reset NOW.
	phase = PHASE.RESULT
	alarm = 0
	lockdownEndsAt = 0
	alarmArmed = false
	setLockdownVisuals(false)
	setZoneActive(false)
	table.clear(extractProgress)
	table.clear(lastSentProgress)
	setMusicLockdown(false)
	broadcastState(true)

	task.delay(Config.RESULT_HOLD, function()
		resetScheduled = false
		VarietyService.RerollMall()     -- new run, new mall (slots + modifier)
		BreakableService.RespawnAll()   -- rebuild old run props before removal
		LootService.ClearAll()          -- stragglers don't carry over
		-- Generated rooms are persistent DURING a run, then entirely
		-- removed/rebuilt here. Never recycle behind the player.
		WingService.ResetRun()
		-- Voxel budgets are per-run: rooms are being deleted anyway, so
		-- clear the accumulated debris and hit counters back to zero.
		do
			local ok, VoxelService = pcall(function()
				return require(Modules:WaitForChild("VoxelService"))
			end)
			if ok and VoxelService then VoxelService.ResetRun() end
		end
		-- Unexploded charges die with the old rooms; everyone refills.
		do
			local okC4, C4Service = pcall(function()
				return require(Modules:WaitForChild("C4Service"))
			end)
			if okC4 and C4Service then C4Service.ResetRun() end
		end
		-- Crew were probably standing in rooms that just got deleted.
		-- Late require: CrewService requires HeistService, so a top-level
		-- require here would be circular.
		do
			local ok, CrewService = pcall(function()
				return require(Modules:WaitForChild("CrewService"))
			end)
			if ok and CrewService then CrewService.RegroupAll() end
		end
		alarm = 0
		alarmArmed = false
		lockdownStartedAt = 0
		alarmPeak = 0
		runStartedAt = os.clock()
		table.clear(runStats)
		phase = PHASE.CALM
		ContractService.StartRun()
		setLockdownVisuals(false)
		setZoneActive(false)
		table.clear(extractProgress)
		table.clear(lastSentProgress)
		broadcastState(true)
		Log.event("Heist", "Run reset — mall rebuilt, alarm cleared. Go again.")
	end)
end

local function startLockdown()
	phase = PHASE.LOCKDOWN
	local duration = Config.LOCKDOWN_TIME * (allFirstTimers() and Config.FIRST_RUN_LOCKDOWN_MULT or 1)
	lockdownEndsAt = os.clock() + duration
	lockdownStartedAt = os.clock()
	setZoneActive(true)
	setLockdownVisuals(true)
	setMusicLockdown(true)
	broadcastState(true)
	Log.event("Heist", ("LOCKDOWN — %.0fs to extract"):format(duration))
end

-- ---------------------------------------------------------
-- Public API
-- ---------------------------------------------------------

-- Called by BreakableService subscriptions (see Init).
-- The alarm meter is a single SHARED value, so a player's Muffler has to
-- be applied to the noise THEY generate rather than to the meter itself.
-- Passing the source player keeps that honest in multiplayer later; a nil
-- source (ambient/global noise) is simply unmuffled.
function HeistService.AddAlarm(amount, sourcePlayer)
	if phase ~= PHASE.CALM then return end
	if allFirstTimers() then
		amount = amount * Config.FIRST_RUN_ALARM_MULT -- training wheels
	end
	amount = amount * VarietyService.AlarmMult      -- and the night's mood
	if sourcePlayer then
		-- THE depth stat. Passive alarm was ~57% of the run budget, so
		-- this is the line that actually raises the depth ceiling.
		amount = amount * Gear.Value("Muffler", DataService.GetGearLevel(sourcePlayer, "Muffler"))
		-- Silent noise tax for flagged clients. Their lockdown arrives
		-- sooner, which reads as an unlucky run rather than a penalty.
		if integrityService then
			amount = amount * integrityService.AlarmMultiplier(sourcePlayer)
		end
	end
	alarm = math.min(100, alarm + amount)
	alarmPeak = math.max(alarmPeak, alarm)
	if alarm >= 100 then
		startLockdown()
	else
		broadcastState(false)
	end
end

-- THE cash sink (hijacked onto LootService in Init).
function HeistService.AddCarried(player, amount)
	-- Silent payout tax. This is the main consequence of the integrity
	-- system: an exploiter smashing at an impossible rate earns LESS per
	-- pickup than an honest player, so the exploit is counterproductive
	-- rather than merely blocked. Nothing tells them why.
	if integrityService then
		amount = amount * integrityService.CashMultiplier(player)
	end
	carried[player] = (carried[player] or 0) + amount
	statsFor(player).LootEarned += amount
	sendCarried(player)
	refreshWeight(player) -- heavier bag, slower player
	return carried[player]
end

-- Developer product: give back the bag lost on the most recent bust.
-- Deliberately returns loot the player ACTUALLY earned rather than
-- inventing cash, and is single-use per bust so it can't be farmed.
local lostBags = {}
function HeistService.NoteLostBag(player, amount)
	if amount and amount > 0 then lostBags[player] = amount end
end

function HeistService.RecoverLostBag(player)
	local amount = lostBags[player]
	if not amount or amount <= 0 then return 0 end
	lostBags[player] = nil
	DataService.AddCash(player, amount)
	return amount
end

function HeistService.GetPhase() return phase end
function HeistService.GetCarried(player) return carried[player] or 0 end
-- WingService calls this when it appends a room so DEPTH updates now,
-- not on the next incidental alarm/heartbeat packet.
function HeistService.RefreshState() broadcastState(true) end

-- ---------------------------------------------------------
-- Init
-- ---------------------------------------------------------

function HeistService.Init()
	local okIntegrity, integrityResult = pcall(function()
		return require(Modules:WaitForChild("IntegrityService"))
	end)
	if okIntegrity then integrityService = integrityResult end

	heistStateRemote = Remotes.Get(Remotes.HEIST_STATE)
	carriedRemote = Remotes.Get(Remotes.CARRIED)
	resultRemote = Remotes.Get(Remotes.HEIST_RESULT)
	extractRemote = Remotes.Get(Remotes.EXTRACT)
	flagsRemote = Remotes.Get(Remotes.PLAYER_FLAGS)

	-- World references (built by PrototypeSetup, found by tag).
	zonePart = CollectionService:GetTagged("ExtractionZone")[1]
	if not zonePart then
		warn("[MallHeist] No ExtractionZone found — extraction impossible!")
	end
	local spawnPart = CollectionService:GetTagged("HeistSpawn")[1]
	spawnCF = spawnPart and (spawnPart.CFrame * CFrame.new(0, 4, 0)) or CFrame.new(0, 6, 0)

	-- Red lockdown tint (server-tweened => replicated to everyone).
	tint = Lighting:FindFirstChild("LockdownTint")
	if not tint then
		tint = Instance.new("ColorCorrectionEffect")
		tint.Name = "LockdownTint"
		tint.Parent = Lighting
	end
	tintBase = { TintColor = tint.TintColor, Saturation = tint.Saturation, Brightness = tint.Brightness }

	-- Global (non-positional) siren while lockdown runs.
	local audioHost = workspace:FindFirstChild("HeistAudio")
	if not audioHost then
		audioHost = Instance.new("Folder")
		audioHost.Name = "HeistAudio"
		audioHost.Parent = workspace
	end
	alarmSound = audioHost:FindFirstChild("AlarmLoop")
	if not alarmSound then
		alarmSound = Instance.new("Sound")
		alarmSound.Name = "AlarmLoop"
		alarmSound.SoundId = Config.SOUND_LOCKDOWN
		alarmSound.Looped = true
		alarmSound.Volume = 0.35
		alarmSound.PlaybackSpeed = 0.6
		alarmSound.Parent = audioHost
	end

	local function findMusicTrack(name)
		local track = SoundService:FindFirstChild(name)
		if track and track:IsA("Sound") then
			track.Looped = true
			return track
		end
		warn(("[MallHeist] SoundService.%s is missing (or not a Sound) — that music state will be silent."):format(name))
		return nil
	end
	ambientTrack = findMusicTrack("Ambient")
	lockdownTrack = findMusicTrack("Lockdown")
	setMusicLockdown(false) -- boot / respawn state is always Calm

	-- Step-2 rewiring: pickups fill the bag now, not the bank.
	LootService.CashSink = function(player, amount)
		return HeistService.AddCarried(player, amount)
	end

	-- The alarm listens to destruction.
	BreakableService.OnDamaged(function(_model, _hitPos, _health, _maxHealth, hitter)
		HeistService.AddAlarm(Config.ALARM_PER_HIT, hitter)
	end)

	-- Chipping a WALL is noise too. Without this, smashing structure
	-- would be a free, consequence-free activity and the whole
	-- risk/reward tension of the alarm would have an obvious loophole.
	do
		local ok, CombatServer = pcall(function()
			return require(Modules:WaitForChild("CombatServer"))
		end)
		if ok and CombatServer and CombatServer.OnSurfaceChipped then
			CombatServer.OnSurfaceChipped(function(_part, _position, player)
				HeistService.AddAlarm(Config.ALARM_PER_HIT * Config.ALARM_SURFACE_MULT, player)
			end)
		end
	end
	BreakableService.OnBroken(function(model, _position, _lootId, hitter)
		-- The first actual break starts security's slow passive trace.
		-- Mere damage/swinging does NOT arm it, per the heist fantasy.
		alarmArmed = true
		local contractChanged = false
		if hitter and hitter:IsA("Player") then
			local stats = statsFor(hitter)
			stats.PropsDestroyed += 1
			local achievement = AchievementService.RecordPropDestroyed(hitter)
			if achievement then table.insert(stats.NewAchievements, achievement) end
			contractChanged = ContractService.RecordBreak(hitter, model)
		end
		HeistService.AddAlarm(model:GetAttribute("AlarmValue") or Config.ALARM_PER_BREAK, hitter)
		if contractChanged then broadcastState(true) end
	end)

	-- Dying while holding loot = busted.
	local function watchCharacter(player, character)
		local humanoid = character:WaitForChild("Humanoid", 5)
		if not humanoid then return end
		humanoid.Died:Connect(function()
			if (carried[player] or 0) > 0 then
				failPlayer(player, "Busted")
				if phase == PHASE.LOCKDOWN and noBagsRemaining() then
					scheduleResetFn()
				end
			end
		end)
	end
	Players.PlayerAdded:Connect(function(player)
		player.CharacterAdded:Connect(function(character) watchCharacter(player, character) end)
		if player.Character then watchCharacter(player, player.Character) end
		-- Late joiners get the current HUD immediately.
		sendCarried(player)
		sendFlags(player)
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		player.CharacterAdded:Connect(function(character) watchCharacter(player, character) end)
		if player.Character then watchCharacter(player, player.Character) end
		sendFlags(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		carried[player] = nil
		extractProgress[player] = nil
		lastSentProgress[player] = nil
		runStats[player] = nil
	end)

	-- One heartbeat: countdown, extraction channels, red pulse.
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()

		-- After the first destroyed prop, security slowly narrows in even
		-- while the player pauses. AddAlarm owns first-timer scaling,
		-- phase guards, the 100 cap, and the lockdown transition.
		if phase == PHASE.CALM and alarmArmed then
			-- Passive noise is the LARGEST single contributor to the run
			-- budget, so it is charged against the quietest player present
			-- rather than globally. Otherwise a maxed Muffler would leave
			-- the dominant term untouched and gear wouldn't move depth.
			local quietest, best = nil, math.huge
			for _, player in ipairs(Players:GetPlayers()) do
				local factor = Gear.Value("Muffler", DataService.GetGearLevel(player, "Muffler"))
				if factor < best then quietest, best = player, factor end
			end
			HeistService.AddAlarm(Config.ALARM_PASSIVE_PER_SECOND * dt, quietest)
		end

		if phase == PHASE.LOCKDOWN then
			if now >= lockdownEndsAt then
				for player, amount in pairs(carried) do
					if amount > 0 then
						failPlayer(player, "Time ran out")
					end
				end
				scheduleResetFn()
			else
				for _, player in ipairs(Players:GetPlayers()) do
					local amount = carried[player]
					if amount and amount > 0 then
						local character = player.Character
						local hrp = character and character:FindFirstChild("HumanoidRootPart")
						local inZone = false
						if hrp and zonePart then
							local delta = hrp.Position - zonePart.Position
							inZone = Vector3.new(delta.X, 0, delta.Z).Magnitude <= Config.EXTRACT_RADIUS
								and math.abs(delta.Y) < 6
						end

						local progress = extractProgress[player] or 0
						if inZone then
							progress += dt / Config.EXTRACT_CHANNEL
						else
							progress = math.max(0, progress - dt * 1.5 / Config.EXTRACT_CHANNEL)
						end
						progress = math.clamp(progress, 0, 1)
						extractProgress[player] = progress

						-- only replicate meaningful movement
						local sent = lastSentProgress[player] or -1
						if math.abs(progress - sent) > 0.02 or (progress == 0 and sent ~= 0) then
							lastSentProgress[player] = progress
							extractRemote:FireClient(player, progress)
						end

						if progress >= 1 then
							onExtracted(player)
						end
					end
				end
			end

			-- pulsing red while lockdown runs
			tint.Brightness = -0.06 + math.sin(now * 6) * 0.04
		end

		broadcastState(false) -- throttled internally
	end)

	ContractService.StartRun()
	Log.boot("Heist", "HeistService ready — smash, grab, contract, get out.")
end

return HeistService
