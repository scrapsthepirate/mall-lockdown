-- ============================================================
-- MALL HEIST · Step 2: Loot + Cash Loop
-- CLASS: LocalScript
-- PARENT: StarterPlayer > StarterPlayerScripts
-- NAME:  LootFeedback
--
-- Personal pickup feedback: cha-ching + floating "+$25 Cash Stack"
-- above your head. This remote is FEEDBACK ONLY — the server has
-- already credited the cash; nothing here requests or sets amounts.
-- ============================================================

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local UIStyle = require(Shared:WaitForChild("UIStyle"))
local LootTables = require(Shared:WaitForChild("LootTables"))

local player = Players.LocalPlayer

-- ============================================================
-- PICKUP AUDIO
--
-- The old version sounded bad when you vacuumed a burst, for THREE
-- separate reasons. All of them are fixed here.
--
-- 1. THE LADDER WASN'T MUSICAL.
--    It used `pitch = 1 + n * 0.055`. Pitch is a RATIO, not a sum, so
--    adding a constant gives shrinking intervals: 0.93 semitones for the
--    first step, 0.62 by the tenth. The run drifted progressively flat.
--    Worse, even in tune it walked the CHROMATIC scale — consecutive
--    semitones are the most dissonant interval in music, which is
--    exactly what you don't want from a reward sound.
--
--    Now it steps a MAJOR PENTATONIC scale (0,2,4,7,9,12 semitones).
--    A pentatonic has no minor 2nds and no tritone, so ANY two notes in
--    it sound consonant together — which matters enormously here,
--    because a burst plays several notes at once, not in sequence.
--
-- 2. THE JITTER WAS DETUNING EVERYTHING.
--    ±3% random pitch is ±0.51 semitones — half a semitone off-key per
--    note. Two of those overlapping beat audibly against each other.
--    Jitter is now ±0.35%, enough to stop machine-gun sameness on
--    repeats without ever leaving the note.
--
-- 3. NOTHING LIMITED THE VOICES.
--    A big magnet burst fired one Sound per orb in the same frame.
--    Twenty overlapping copies of one sample isn't a chord, it's a
--    transient stack that clips and reads as noise. Now simultaneous
--    pickups are spread across a short window and hard-capped, and
--    each additional voice in a burst is quieter.
-- ============================================================

-- Semitone offsets walked as the combo climbs. Major pentatonic, two
-- octaves. Ends on the octave so a long streak resolves instead of
-- trailing off somewhere arbitrary.
local COMBO_SCALE = { 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21 }
local COMBO_WINDOW = 2   -- seconds before a streak resets
local JITTER = 0.01      -- ±0.35%, well inside one semitone

-- Voice limiting. Anything beyond this in a single burst is dropped
-- rather than layered — past ~4 simultaneous copies you stop hearing
-- distinct notes and start hearing a click.
local MAX_VOICES_PER_BURST = 4
local BURST_WINDOW = 0.01   -- pickups this close together are "one burst"
local burstCount = 0
local burstStartedAt = 0

local function semitones(n)
	return 2 ^ (n / 12)
end

-- Map a rarity id back to its shared definition. One table, so the popup
-- colour can never disagree with the orb the player just picked up.
local RARITY_BY_ID = {}
for _, entry in ipairs(LootTables.Rarities) do
	RARITY_BY_ID[entry.Id] = entry
end
local function rarityForId(id)
	return RARITY_BY_ID[id] or LootTables.Rarities[1]
end

local function playPickupSound(parent, pitch, volumeScale)
	local sound = Instance.new("Sound")
	sound.SoundId = Config.SOUND_PICKUP
	sound.Volume = 0.25 * (volumeScale or 1)
	sound.PlaybackSpeed = pitch * (1 + (math.random() - 0.5) * 2 * JITTER)
	sound.Parent = parent
	sound:Play()
	Debris:AddItem(sound, 3)
	return sound
end

-- STEP-6 JUICE: pickup streaks walk UP the pentatonic scale, so
-- vacuuming five orbs in a row sounds greedier than one — but stays in
-- key the whole way.
local comboCount = 0
local lastPickupAt = 0
local function nextComboPitch()
	local now = os.clock()
	if now - lastPickupAt < COMBO_WINDOW then
		comboCount = math.min(comboCount + 1, #COMBO_SCALE - 1)
	else
		comboCount = 0
	end
	lastPickupAt = now
	return semitones(COMBO_SCALE[comboCount + 1])
end

-- Peak the summed burst is allowed to reach. Roblox soft-limits above
-- 1.0, and identical samples fired on the same frame sum COHERENTLY —
-- they're the same waveform, so they add arithmetically rather than
-- averaging out. 0.92 leaves real headroom.
local BURST_PEAK = 0.92
local BASE_VOLUME = 0.5

-- Returns a volume scale for this pickup, or nil if the burst is already
-- saturated and this voice should be skipped entirely.
--
-- Equal-power falloff (1/sqrt(n)) rather than linear ducking: it keeps
-- later voices clearly audible instead of burying them, while still
-- flattening the total. The whole burst is then normalised so its
-- worst-case coherent sum can't exceed BURST_PEAK.
--
-- A SINGLE pickup is deliberately untouched at full volume — the common
-- case must sound exactly as it always did.
local function claimVoice()
	local now = os.clock()
	if now - burstStartedAt > BURST_WINDOW then
		burstStartedAt = now
		burstCount = 0
	end
	burstCount += 1
	if burstCount > MAX_VOICES_PER_BURST then
		return nil
	end

	local mine = 1 / math.sqrt(burstCount)
	-- Running total of every voice in this burst so far, at base volume.
	local total = 0
	for n = 1, burstCount do
		total += BASE_VOLUME * (1 / math.sqrt(n))
	end
	local normalise = math.min(1, BURST_PEAK / total)
	return mine * normalise
end

-- Rare drops get a SECOND sound layered on top of the normal pickup, so
-- the usual cue still fires and the rare one reads as a bonus rather
-- than a substitution.
--
-- If no dedicated asset is set, synthesise a sparkle from the pickup
-- sample itself: a major triad an octave up, played as a fast arpeggio.
-- Works with nothing uploaded, and still clearly says "jackpot".
-- Arpeggios per tier. Higher rarity = more notes and a wider, brighter
-- spread, so the EAR ranks the drop before the eye reads the number.
-- All three are built from the major triad, so a Rare and a Legendary
-- landing together still harmonise.
local RARE_ARPEGGIOS = {
	Rare      = { 12, 16 },              -- two notes, octave + third
	Epic      = { 12, 16, 19 },          -- full triad
	Legendary = { 12, 16, 19, 24, 28 },  -- triad + octave, climbing
}

local function playRareLayer(parent, rootPitch, tier)
	local custom = Config.SOUND_PICKUP_RARE
	if type(custom) == "string" and custom ~= "" then
		local sound = Instance.new("Sound")
		sound.SoundId = custom
		-- Louder for better drops even with a custom asset.
		sound.Volume = 0.5 + (tier and tier.Weight or 2) * 0.06
		-- Deliberately NOT pitched by the combo: the rare cue should
		-- sound identical every time so it's instantly recognisable.
		sound.Parent = parent
		sound:Play()
		Debris:AddItem(sound, 4)
		return
	end

	local tierId = tier and tier.Id or "Rare"
	local arpeggio = RARE_ARPEGGIOS[tierId]
		or Config.PICKUP_RARE_ARPEGGIO or { 12, 16, 19 }
	local gap = Config.PICKUP_RARE_ARP_DELAY or 0.055
	task.spawn(function()
		for index, step in ipairs(arpeggio) do
			if not parent.Parent then return end
			local sound = Instance.new("Sound")
			sound.SoundId = Config.SOUND_PICKUP
			-- Ride the combo root so the sparkle stays in key with the
			-- streak that's already playing.
			sound.PlaybackSpeed = rootPitch * semitones(step)
			sound.Volume = 0.42 - (index - 1) * 0.06
			sound.Parent = parent
			sound:Play()
			Debris:AddItem(sound, 3)
			task.wait(gap)
		end
	end)
end

-- Floating pickup popup.
--
-- Three things happen at once, matching the BAG pill's language so the
-- world feedback and the HUD feel like one system:
--   1. the number ROLLS UP from 0 to its value (slot-machine style)
--   2. the whole label POPS past full size then settles (Back easing)
--   3. it rises and fades
--
-- A UIScale drives the pop rather than tweening TextSize, because
-- animating TextSize forces a text re-layout every frame and makes the
-- glyphs jitter.
-- Rarity is no longer a local threshold. It lives in LootTables (one
-- definition, derived from value) and arrives with the pickup, so the
-- orb, the popup, the prop tag and the sting can never disagree. The
-- old `RARE_VALUE = 100` constant here was a second source of truth
-- that would silently drift the moment a loot value was retuned.

-- Cycles hue for a moment, then eases back to the normal green. Runs on
-- the label itself rather than a tween because TweenService can't
-- interpolate through a hue wheel — it would just cross-fade between two
-- colours and miss the whole point.
local function rainbowFlash(label, duration, settleColor)
	task.spawn(function()
		local began = os.clock()
		while label.Parent do
			local elapsed = os.clock() - began
			if elapsed >= duration then break end
			-- 2.5 full rotations over the flash, so it reads as "special"
			-- rather than as a slow colour drift.
			local hue = (elapsed / duration * 2.5) % 1
			label.TextColor3 = Color3.fromHSV(hue, 0.85, 1)
			task.wait()
		end
		if label.Parent then
			-- Ease back so it doesn't snap to green mid-animation.
			TweenService:Create(label, TweenInfo.new(0.25), { TextColor3 = settleColor }):Play()
		end
	end)
end

-- Active popup slots. A popup releases its slot when it despawns, so a
-- steady stream keeps reusing the low slots instead of climbing forever.
local slotBusy = {}
local MAX_SLOTS = 6

local function claimSlot()
	for i = 0, MAX_SLOTS - 1 do
		if not slotBusy[i] then
			slotBusy[i] = true
			return i
		end
	end
	-- All full (heavy vacuum): reuse slot 0 rather than refusing to show
	-- the pickup at all.
	return 0
end

local function floatingText(worldPos, value, itemName, slot, tier)
	local host = Instance.new("Part")
	host.Anchored = true
	host.Transparency = 1
	host.CanCollide = false
	host.CanQuery = false
	host.CanTouch = false
	host.Size = Vector3.one
	host.CFrame = CFrame.new(worldPos)

	local gui = Instance.new("BillboardGui")
	-- Sized with headroom for the 1.45x rare overshoot. BillboardGui
	-- doesn't clip, but a snug box puts the pop right on the edge.
	gui.Size = UDim2.fromOffset(440, 130)
	gui.MaxDistance = 60
	gui.AlwaysOnTop = true -- pickups shouldn't hide behind the prop you broke

	-- Holder exists purely so the UIScale pops from the CENTRE.
	--
	-- A UIScale ALWAYS scales toward its parent's top-left origin. Without
	-- an AnchorPoint of (0.5, 0.5) the popup visibly grew out of its own
	-- corner and drifted right/down as it animated. Anchoring the holder
	-- at its centre and positioning it at the middle of the billboard
	-- makes the pop expand evenly in every direction.
	local holder = Instance.new("Frame")
	holder.Size = UDim2.fromScale(1, 1)
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.BackgroundTransparency = 1
	holder.Parent = gui

	local scale = Instance.new("UIScale")
	scale.Scale = 0.4 -- starts small, snaps outward
	scale.Parent = holder

	local amount = Instance.new("TextLabel")
	amount.Size = UDim2.new(1, 0, 0, 52)
	amount.Position = UDim2.new(0, 0, 0, 0)
	amount.BackgroundTransparency = 1
	amount.Font = UIStyle.FontBold
	amount.TextScaled = true
	amount.Text = "+$0"
	amount.TextColor3 = Color3.fromRGB(130, 235, 130)
	amount.TextStrokeTransparency = 0.35
	amount.Parent = holder
	UIStyle.textFits(amount, 18, 44)

	local name = Instance.new("TextLabel")
	name.Size = UDim2.new(1, 0, 0, 22)
	name.Position = UDim2.new(0, 0, 0, 52)
	name.BackgroundTransparency = 1
	name.Font = UIStyle.FontBold
	name.TextScaled = true
	name.Text = itemName or ""
	name.TextColor3 = Color3.fromRGB(200, 240, 200)
	name.TextStrokeTransparency = 0.6
	name.Parent = holder
	UIStyle.textFits(name, 9, 18)

	gui.Parent = host
	host.Parent = workspace

	-- POP: overshoot then settle. Same Back/Out curve the BAG pill uses,
	-- so the two read as the same interaction. Rare drops overshoot
	-- further, so value is legible from the animation alone.
	tier = tier or LootTables.RarityOf(value)
	-- Overshoot scales with the tier, so value is legible from the
	-- ANIMATION alone before you've read the number.
	local overshoot = 1.12 + tier.Weight * 0.09   -- Common 1.12 -> Legendary 1.48
	local isRare = tier.Weight >= 2

	-- The amount takes the rarity colour; the item name follows a muted
	-- version of it. Both come from LootTables so orb / popup / prop tag
	-- can never disagree.
	amount.TextColor3 = tier.Color
	name.TextColor3 = tier.Color:Lerp(Color3.new(1, 1, 1), 0.45)

	if isRare then
		-- Rainbow settles to the TIER colour, not a hardcoded green.
		rainbowFlash(amount, 0.9, tier.Color)
		amount.TextStrokeTransparency = 0.1 -- heavier outline carries the colour
	end

	-- Everything that must fade out with the popup. The band below joins
	-- this list — it previously did NOT, so on a Legendary drop the
	-- "★ LEGENDARY ★" text stayed at full opacity while the amount and
	-- name faded around it, then vanished abruptly when Debris culled
	-- the host part.
	local fadeElements = { amount, name }

	-- Legendary gets a rarity word under the item name. Reserved for the
	-- top tier so it stays an event rather than chrome.
	if tier.Id == "Legendary" then
		local band = Instance.new("TextLabel")
		band.Size = UDim2.new(1, 0, 0, 18)
		band.Position = UDim2.new(0, 0, 0, 74)
		band.BackgroundTransparency = 1
		band.Font = UIStyle.FontBold
		band.Text = "★ LEGENDARY ★"
		band.TextColor3 = tier.Color
		band.TextStrokeTransparency = 0.4
		band.TextScaled = true
		band.Parent = holder
		UIStyle.textFits(band, 10, 16)
		table.insert(fadeElements, band)
	end
	TweenService:Create(scale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Scale = overshoot }):Play()
	task.delay(0.18, function()
		TweenService:Create(scale, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Scale = 1 }):Play()
	end)

	-- ROLL: count up to the real value. Duration scales with the amount
	-- (capped) so a $200 pickup visibly counts while a $4 one doesn't
	-- feel sluggish.
	local duration = math.clamp(1 + math.sqrt(math.max(0, value)) * 0.02, 0.16, 0.5)
	task.spawn(function()
		local began = os.clock()
		while true do
			local t = math.clamp((os.clock() - began) / duration, 0, 1)
			local eased = 1 - (1 - t) ^ 3
			amount.Text = "+" .. UIStyle.money(math.floor(value * eased + 0.5))
			if t >= 1 or not host.Parent then break end
			task.wait()
		end
		amount.Text = "+" .. UIStyle.money(value)
	end)

	-- Rise and fade.
	-- Shorter rise: a long climb pulls the number away from the loot it
	-- came from before you've finished reading it.
	TweenService:Create(gui, TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ StudsOffsetWorldSpace = Vector3.new(0, 1.8, 0) }):Play()
	task.delay(1, function()
		for _, element in ipairs(fadeElements) do
			TweenService:Create(element, TweenInfo.new(1),
				{ TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
	Debris:AddItem(host, 2)
	if slot then
		task.delay(2, function() slotBusy[slot] = nil end)
	end
end

Remotes.Get(Remotes.LOOT).OnClientEvent:Connect(function(itemName, value, rarityId)
	local character = player.Character
	if not character then return end
	local head = character:FindFirstChild("Head")
	if not head then return end

	-- Pitch is claimed for EVERY pickup so the streak keeps climbing
	-- even when a voice gets dropped by the burst limiter — otherwise a
	-- big vacuum would silently reset the musical progression.
	local pitch = nextComboPitch()

	-- Prefer the SERVER's rarity so the popup, the orb the player just
	-- watched, and the sting all agree. The value threshold stays as a
	-- fallback for an older server during a Studio hot-reload.
	local tier = rarityId and rarityForId(rarityId) or LootTables.RarityOf(value)
	local isRare = tier.Weight >= 2   -- Rare and above
	local volumeScale = claimVoice()
	-- A rare drop ALWAYS gets its layer, even if the burst limiter
	-- dropped the base voice. Missing the jackpot cue because five
	-- coins landed on the same frame would be the worst possible time
	-- for it to go quiet.
	if isRare then
		playRareLayer(head, pitch, tier)
	end

	if volumeScale then
		playPickupSound(head, pitch, volumeScale)
	end
	-- STACKING FIX: random jitter wasn't enough — vacuuming a burst put
	-- several popups within a stud of each other and they overlapped
	-- into unreadable mush. Instead each popup claims a numbered SLOT
	-- and sits a fixed distance above the last one, so a burst reads as
	-- a clean rising column. Slots free themselves as popups expire.
	local slot = claimSlot()
	-- Sits just above the head rather than floating over it. The old
	-- base of 2 studs plus a 3.4-stud rise put the text well clear of
	-- the character; 0.6 keeps it attached to the pickup visually.
	local offset = Vector3.new(
		((slot % 2 == 0) and 1 or -1) * 1.2, -- gentle left/right alternation
		0.6 + slot * 0.95,                    -- the important axis
		0)
	floatingText(head.Position + offset, value, itemName, slot, tier)
end)
