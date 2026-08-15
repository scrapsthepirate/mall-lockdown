-- ============================================================
-- MALL HEIST · Step 1: Destruction Prototype (v2)
-- CLASS: ModuleScript
-- PARENT: ReplicatedStorage > Shared
-- NAME:  Config
--
-- EVERY game-feel knob lives here. When the plan says "prove the
-- destruction is satisfying," this file is where you prove it.
-- ============================================================

local Config = {}

-- ---------- Tool ----------
Config.TOOL_NAME = "Sledgehammer"
Config.SWING_COOLDOWN = 0.85    -- seconds between swings (server-enforced)
Config.REACH = 12                -- how far the hammer connects, in studs
Config.INPUT_BUFFER = 0.15      -- click slightly early? it still swings when ready

-- ---------- Hit detection (v2: region check, not a raycast) ----------
-- A box of space in front of the character. Can't miss point-blank,
-- which the old swept-sphere cast could (sweeps skip initial overlaps).
Config.HIT_BOX_WIDTH = 5        -- sideways forgiveness
Config.HIT_BOX_HEIGHT = 5       -- vertical forgiveness
Config.DEBUG_HITS = false       -- SHIP: false. Prints hit/miss on EVERY swing.

-- ── SWING HITBOX VISUALIZER ─────────────────────────────────
-- Draws the EXACT box the server tested for each swing, colour-coded by
-- result. Use it to tune REACH / HIT_BOX_WIDTH / HIT_BOX_HEIGHT by eye
-- instead of guessing.
--
--   GREEN  = hit a breakable prop
--   GOLD   = chipped plain structure (voxel carve)
--   RED    = missed everything
--
-- The server sends the real box it used, so what you see is genuinely
-- what the hit test evaluated — a client-side re-computation could
-- silently disagree and send you chasing ghosts.
--
-- TURN THIS OFF BEFORE SHIPPING: it fires a remote on every swing.
Config.DEBUG_SHOW_HITBOX = false

-- Seconds each visualization lingers before fading out.
Config.DEBUG_HITBOX_DURATION = 1.5

-- Also draw the voxel carve sphere (where destruction is applied).
Config.DEBUG_SHOW_CARVE = false

-- Let players toggle it live with a key instead of restarting. Set to
-- nil to disable the keybind entirely.
Config.DEBUG_HITBOX_KEY = Enum.KeyCode.F2

-- ---------- Wall ----------
Config.WALL_HP = 2              -- default hits-to-destroy
Config.CHUNK_COLS = 8           -- hidden fragmentation grid, revealed on the
Config.CHUNK_ROWS = 5           --   killing blow: 8x5 = 40 chunks bursting
Config.CHUNK_SEAM = 0.06
Config.WALL_COLOR = Color3.fromRGB(172, 155, 143)
Config.WALL_MATERIAL = Enum.Material.Concrete

-- Registration guard: bigger than this = a building, not a prop.
-- Whole structures tagged BreakableWall are REFUSED (a 200-stud
-- "prop" bursting into hundreds of chunks tanks FPS for no fun).
Config.MAX_BREAKABLE_SIZE = 60

-- ---------- Per-hit feedback on the intact wall ----------
Config.WALL_JIGGLE = 0.3       -- studs of positional shake per hit
Config.FLASH_TIME = 0.14        -- seconds of white highlight flash per hit
Config.CHIPS_PER_HIT_MIN = 3    -- cosmetic debris chunks ejected per hit
Config.CHIPS_PER_HIT_MAX = 6
Config.CHIP_SIZE_MIN = 0.35
Config.CHIP_SIZE_MAX = 0.7

-- ---------- Debris physics (velocities in studs/sec — tuned for feel, not realism) ----------
Config.HIT_SPEED_MIN = 14
Config.HIT_SPEED_MAX = 24
Config.KILL_SPEED_MIN = 22
Config.KILL_SPEED_MAX = 40
Config.UP_BIAS_HIT = 0.45
Config.UP_BIAS_KILL = 0.70
Config.SPIN_MAX = 12
Config.FALLOFF_MIN = 0.45

-- ---------- Debris lifetime ----------
Config.SETTLE_TIME = 1.1        -- live physics, then freeze in place
Config.DESPAWN_TIME = 4.0       -- ...then fade out
Config.FADE_TIME = 0.6
Config.MAX_LIVE_CHUNKS = 220

-- ---------- Respawn ----------
-- 0 = props stay broken until HeistService rebuilds them between
-- runs (step 3). A positive value = sandbox auto-respawn timer.
Config.RESPAWN_TIME = 0

-- ---------- Heist loop (step 3): alarm, lockdown, extraction ----------
Config.ALARM_PER_HIT = 0.2        -- every landed swing makes noise
Config.ALARM_PER_BREAK = 0.5     -- default for props with no AlarmValue attribute
-- Once a prop is actually destroyed, security starts slowly tracing
-- the disturbance even while you hesitate. 0.6 = ~167 seconds from
-- zero to lockdown with no further smashing; direct destruction is
-- still by far the main alarm source.
Config.ALARM_PASSIVE_PER_SECOND = 0.4
-- Chipping structure (walls/floors) is quieter than smashing a real prop
-- — you get the destruction fantasy without it being the optimal way to
-- trigger lockdown, and without making wall-smashing entirely free.
Config.ALARM_SURFACE_MULT = 0.5
Config.LOCKDOWN_TIME = 90      -- seconds to extract once lockdown hits
-- Every second you deliberately remain in lockdown is worth this much
-- on a successful getaway. Risk/reward: busting pays none of it.
Config.LOCKDOWN_STAY_BONUS_PER_SECOND = 8
-- ── SECURITY CAMERAS ────────────────────────────────────────
-- The antagonist. Static cones that build alarm while they can see you.
--
-- Cameras rather than guards on purpose: a camera has no pathfinding, so
-- it cannot wedge on geometry the way the shelved Crew bots did. Worst
-- case it fails to spot you, which is invisible — versus a stuck guard,
-- which visibly ruins a run.
--
-- Deliberately NOT an instant fail. Being seen accelerates lockdown, it
-- does not end the run. An unavoidable bust from an unseen camera in a
-- procedurally generated room is pure frustration.
Config.CAMERA_ENABLED = true

-- How far the cone reaches. Wing rooms are 48 long, so 30 covers most
-- of a room without making the whole thing a no-go zone.
Config.CAMERA_RANGE = 30

-- Cone width in RADIANS. ~1.05 = 60 degrees total.
Config.CAMERA_FOV = 1.05

-- Alarm per second while you're in view, BEFORE the Muffler multiplier.
-- For scale: ALARM_PER_HIT is 0.2 and passive is 0.4/s, so standing in
-- a beam is roughly like smashing continuously. Enough to punish a
-- careless route, not enough to end a run on its own.
Config.CAMERA_ALARM_PER_SECOND = 2.2

-- Sweep. A static cone is a wall you learn once and route around
-- forever; a moving one creates a rhythm you have to read.
-- Arc is radians either side of the mount facing. 0 disables sweeping.
Config.CAMERA_SWEEP_ARC = 0.8
Config.CAMERA_SWEEP_SPEED = 0.55  -- radians/sec of the sine driver

-- Detection tick. 10Hz is imperceptible to a player and costs a tenth
-- of the raycasts of a per-frame check.
Config.CAMERA_TICK = 0.1

-- Chance a generated wing room mounts a camera, scaling with depth.
-- Depth 1 stays clean so the first room is never a tutorial ambush.
Config.CAMERA_ROOM_CHANCE = 0.55
Config.CAMERA_MIN_DEPTH = 2

-- ── BAG WEIGHT ──────────────────────────────────────────────
-- THE decision the loop was missing.
--
-- Before this, carried[] was a pure accumulator: read for the HUD and
-- for the payout, and nothing else. Carrying $50 and carrying $50,000
-- felt identical, so "should I leave?" had exactly one answer — smash
-- until the timer forces you out. There was no greed to punish.
--
-- Now loot slows you down. A full bag is a liability you have to run
-- home with, which is what turns depth into a real gamble and makes
-- Grip Boots a meaningful purchase rather than a flat buff.
--
-- CURVE: speed = base * (1 - (1 - FLOOR) * v / (v + HALF))
-- Hyperbolic, not linear. Early loot costs almost nothing (the first
-- few hundred dollars shouldn't feel like a punishment), the middle
-- bites, and it asymptotes at FLOOR so a huge bag is never a
-- soft-lock — you can always still walk home, just painfully.
Config.WEIGHT_ENABLED = true

-- Hard floor on the slow. 0.50 = you never drop below half speed no
-- matter how rich you are. Below ~0.45 a deep run stops being tense and
-- starts being unplayable.
Config.WEIGHT_MIN_MULTIPLIER = 0.50

-- Carried value at which you've eaten HALF the maximum penalty.
-- Tuned against real earnings: a typical run banks 2-6k, so the bite
-- starts being felt right around the point players get greedy.
Config.WEIGHT_HALF_VALUE = 8000

-- Below this you move at full speed. Stops the very first pickup of a
-- run from registering as "the game got worse."
Config.WEIGHT_FREE_VALUE = 250

Config.EXTRACT_CHANNEL = 3      -- seconds standing in the zone to escape
Config.EXTRACT_RADIUS = 5       -- zone detection radius (matches the pad visual)
Config.RESULT_HOLD = 3          -- pause between run end and world reset
Config.SOUND_LOCKDOWN = "rbxassetid://91616294196888"
-- Bundled engine audio only: channel pulses rise while extracting;
-- result reveal layers under the established win/fail stinger.
Config.SOUND_EXTRACT_CHANNEL = "rbxasset://sounds/electronicpingshort.wav"
Config.SOUND_EXTRACT_WIN = "rbxassetid://132919665409307"
Config.SOUND_EXTRACT_FAIL = "rbxassetid://72074108019352"
Config.SOUND_RESULT_REVEAL = "rbxassetid://140334012603496"

-- ---------- Endless wing (persistent generated room chain) ----------
-- The hub/extraction stay put. Rooms NEVER recycle behind the player:
-- they remain until result reset because the return sprint is the game.
Config.WING_ROOM_WIDTH = 34
Config.WING_ROOM_LENGTH = 48
Config.WING_ROOM_HEIGHT = 14
Config.WING_MAX_ROOMS = 30          -- emergency safety cap, not recycling
-- Spawn the next template well BEFORE the player reaches the doorway;
-- no more room materializing directly in their face.
Config.WING_PRELOAD_DISTANCE = 25
Config.DEPTH_LOOT_MULT_PER_ROOM = 0.12   -- room 2 = x1.12, room 3 = x1.24...
Config.DEPTH_ALARM_MULT_PER_ROOM = 0.02  -- deeper props are louder
Config.DEPTH_JACKPOT_INTERVAL = 5        -- every 5th depth guarantees an ATM slot
-- Authored landmark rooms are forced at these depths when their matching
-- ServerStorage template exists; normal rooms safely fill in otherwise.
Config.SETPIECE_SECURITY_DEPTH = 3
Config.SETPIECE_VAULT_DEPTH = 5
Config.SETPIECE_ATRIUM_DEPTH = 8

-- ---------- Progression (step 5) ----------
Config.FIRST_RUN_ALARM_MULT = 0.9    -- training wheels: noise x0.9 until your first bank
Config.FIRST_RUN_LOCKDOWN_MULT = 2.0 -- ...and double the escape window
Config.WING_DEFAULT_COST = 5000      -- if a WingGate part forgets its Cost attribute
-- The optional hub gate that protects the persistent endless annex.
-- Uses the existing saved Wings table under id "endless_annex".
Config.ENDLESS_WING_GATE_COST = 5000

-- ---------- Juice (step 6 pass landed: layered sfx, sparks, roll shake) ----------
Config.SHAKE_ON_HIT = 0.30
Config.SHAKE_ON_KILL = 0.75
Config.NEARBY_SHAKE_RADIUS = 30
Config.FOV_PUNCH_KILL = 6
Config.HITSTOP_KILL = 0.07
Config.SHAKE_ROT_MAX = 0.035   -- radians of camera roll/pitch noise at full trauma
Config.IMPACT_PARTICLES = 14   -- dust puffs per hit
Config.BREAK_PARTICLES = 40    -- dust puffs per kill
Config.IMPACT_SPARKS = 6       -- bright shards per hit (glowing, fast)
Config.BREAK_SPARKS = 18       -- ...scaling up on the killing blow

-- ---------- Sounds (bundled engine audio, layered by design) ----------
-- Every combat sound = a MID layer (collide) + a BASS layer (bass.wav)
-- at randomized pitch. They never sound the same twice in a row, which
-- is most of what "good game audio" actually is.
Config.SOUND_SWING    = "rbxassetid://140527314975641"
Config.SOUND_HIT      = "rbxassetid://9119051028"
Config.SOUND_HIT_BASS = "rbxassetid://9118617342"
Config.SOUND_BREAK    = "rbxassetid://140278004623742"

-- ---------- Loot & economy (step 2) ----------
-- Loot has a Pet-Sim-style lifecycle: pop from the broken prop in a
-- visible arc, settle on the actual floor, then slowly magnet toward
-- a nearby robber. Server simulates all of it — client never chooses
-- a payout, target, or collection distance.
Config.LOOT_ORB_RADIUS = 0.45
Config.LOOT_ARC_TIME = 0.6
Config.LOOT_ARC_HEIGHT_MIN = 7
Config.LOOT_ARC_HEIGHT_MAX = 9
Config.LOOT_SCATTER_MIN = 2
Config.LOOT_SCATTER_MAX = 3.5
Config.LOOT_MAGNET_RANGE = 35
-- Orb pull is intentionally distance-sensitive: it creeps at the edge
-- of the range, then visibly accelerates as the robber commits.
Config.LOOT_MAGNET_SPEED_FAR = 1
Config.LOOT_MAGNET_SPEED_NEAR = 30
Config.LOOT_MAGNET_COLLECT_RADIUS = 4.25
Config.LOOT_DESPAWN = 45        -- seconds a pickup lives if ignored
Config.MAX_LIVE_LOOT = 80       -- perf/clutter budget for pickups
Config.AUTOSAVE_INTERVAL = 60   -- seconds between background DataStore saves
Config.DATASTORE_NAME = "MallHeist_v1"
Config.SOUND_PICKUP = "rbxassetid://133404230021566"

-- Layered ON TOP of the normal pickup for genuinely rare drops (value
-- >= LootFeedback's RARE_VALUE, currently $100 — Gold Card, high-end
-- jewellery). Leave EMPTY and the client synthesises a sparkle arpeggio
-- from SOUND_PICKUP itself, so this works with nothing uploaded.
Config.SOUND_PICKUP_RARE = ""

-- ── UI SOUNDS ───────────────────────────────────────────────
-- All optional. Every one of these falls back to a bundled engine
-- sound, so the interface has audio out of the box and you can swap in
-- uploaded assets one at a time without touching code.
--
-- Kept QUIET by design (see UIStyle.SFX volumes): menu audio is heard
-- hundreds of times per session, and anything punchy becomes grating
-- far faster than a combat sound does.
Config.SOUND_UI_CLICK   = ""  -- generic button press
Config.SOUND_UI_OPEN    = ""  -- panel opens
Config.SOUND_UI_CLOSE   = ""  -- panel closes
Config.SOUND_UI_PURCHASE = "" -- successful buy (tier/gear)
Config.SOUND_UI_DENIED  = ""  -- can't afford / locked
Config.SOUND_UI_TAB     = ""  -- switching tabs
Config.SOUND_UI_CLAIM   = ""  -- daily reward claimed

-- Rare-drop arpeggio when SOUND_PICKUP_RARE is unset. Semitones above
-- the pickup note: a major triad an octave up = unmistakably "jackpot".
Config.PICKUP_RARE_ARPEGGIO = { 12, 16, 19 }
Config.PICKUP_RARE_ARP_DELAY = 0.055  -- seconds between arpeggio notes

-- ── C4 BREACHING CHARGES ────────────────────────────────────
Config.C4_TOOL_NAME = "C4 Charge"
Config.C4_PLANT_RANGE = 14       -- how far you can reach to plant
Config.C4_FUSE = 3.5             -- seconds from plant to detonation
Config.C4_DAMAGE = 8             -- to every breakable in the blast
Config.C4_DAMAGE_RADIUS = 22     -- studs; props inside take full damage
-- How far outward the crater raycasts search for geometry to carve.
Config.C4_CARVE_RADIUS = 14
-- The actual carve radius per blast point. This is the number that makes
-- the crater bigger than a hammer chip (HIT_RADIUS_SURFACE, currently 4).
-- Volume scales with radius^3, so raising this is expensive fast — 9 is
-- roughly 11x the volume of one hammer hit, per point.
Config.C4_BLAST_CARVE_RADIUS = 9
-- How many separate carve points make up the crater. One giant carve
-- looks like a perfect sphere; several offset ones read as a real blast.
Config.C4_CARVE_POINTS = 7
Config.C4_CARVE_SPREAD = 7       -- studs the extra points scatter within
-- C4 is LOUD. This is the balance lever: it clears a room in one go, so
-- lockdown should arrive noticeably sooner for using it.
Config.C4_ALARM = 22
Config.C4_SHAKE_RADIUS = 90      -- camera shake falloff
-- ── C4 SHAKE TUNING ──
-- NOTE: trauma is clamped to 1, so at close range it's ALREADY maxed —
-- raising the input does nothing. These amplitudes are the real dials.
--
-- Shake = trauma², so falloff is steep: at half radius you feel 25% of
-- full, not 50%. SHAKE_FALLOFF lets you soften that curve.
Config.C4_SHAKE_POSITION = 5.5   -- studs of positional kick at full strength
Config.C4_SHAKE_ROTATION = 0.16  -- radians of pitch/yaw wobble
Config.C4_SHAKE_ROLL = 0.26      -- radians of roll; the most "impactful" axis
Config.C4_SHAKE_FREQUENCY = 30   -- how fast it rattles
Config.C4_SHAKE_DECAY = 1.1      -- trauma lost per second; lower = longer shake
-- 2 = the default trauma² curve. 1 = linear (much stronger at mid range).
Config.C4_SHAKE_FALLOFF = 1.6
-- One-frame lurch the instant the blast lands, on top of the rattle.
Config.C4_SHAKE_PUNCH = 3.0
Config.C4_SELF_DAMAGE = 35       -- stand in your own blast and you'll feel it
Config.C4_SOUND_BEEP = "rbxassetid://107785733040651"
Config.C4_SOUND_BOOM = "rbxassetid://139810215781954"

-- ── CREW BOTS ───────────────────────────────────────────────
-- MASTER SWITCH. false = no crew spawn at all, for anyone, even players
-- who already bought levels (their purchase is preserved in the save and
-- reactivates the moment this flips back to true).
--
-- Shelved because the NPC pathfinding isn't shippable: bots wedge on
-- geometry and debris in procedurally-chained rooms. Flip to true and
-- re-add "Crew" to Gear.Order in Shared/Gear to bring it back.
Config.CREW_ENABLED = false
-- Hired NPC smashers. Tuned to be a FORCE MULTIPLIER, never a
-- replacement for playing: they hit slower and weaker than you, and
-- their noise counts against your alarm exactly like your own swings.
Config.CREW_FOLLOW_DISTANCE = 14   -- studs behind the boss before they re-path
-- Must out-run the player's BUFFED boots (max 34) or crew permanently
-- trail behind and never reach anything worth breaking.
Config.CREW_SPRINT_SPEED = 38      -- catching up / lockdown sprint
Config.CREW_WALK_SPEED = 22        -- normal working pace
-- A wing room is 34x48, i.e. a 59-stud diagonal. A 42-stud search meant
-- crew ignored props on the far side of the room they were standing in.
Config.CREW_SEARCH_RADIUS = 65     -- how far a crew member looks for a prop
Config.CREW_LEASH_RADIUS = 80      -- past this from the boss they abandon a target
Config.CREW_SWING_COOLDOWN = 1.5   -- slower than the player's 0.85
Config.CREW_DAMAGE = 1             -- flat; hammer tiers stay the player's edge
Config.CREW_REACH = 9
Config.CREW_ALARM_MULT = 1.0       -- their noise is charged to the boss's Muffler
Config.CREW_RESPAWN_DELAY = 6      -- if one is destroyed/stuck, rebuild after this
Config.CREW_STUCK_TIME = 1.8       -- seconds of no progress before recovery
-- Stuck is measured over a WINDOW, not per frame. Per-frame displacement
-- at walking speed (~0.37 studs @60fps) is always below any sane
-- threshold, so the old per-frame test fired constantly and meant nothing.
Config.CREW_STUCK_SAMPLE = 0.6     -- seconds between progress samples
Config.CREW_STUCK_DISTANCE = 1.5   -- studs that must be covered per sample
-- How long a crew member remembers a prop it couldn't reach. Long enough
-- to go do something else, short enough that debris clearing re-opens it.
Config.CREW_BLOCK_MEMORY = 12
-- Pathfinding agent size. An R6 rig is ~4 studs wide (2-stud half-width),
-- so anything at or below 2 gives the navmesh no clearance to work with
-- and paths scrape every corner. 3.2 keeps a real margin while still
-- fitting comfortably through a ~30-stud wing doorway.
Config.CREW_AGENT_RADIUS = 3.2
Config.CREW_AGENT_HEIGHT = 6      -- R6 stands ~5; the extra stops head clipping
Config.CREW_WAYPOINT_SPACING = 6  -- fewer, straighter waypoints = less corner-hugging
-- How many consecutive ticks a crew member may be in range but WITHOUT a
-- clear shot before it gives up on that prop. Stops the classic
-- "swinging at a shop window" lock-up.
Config.CREW_BLOCKED_SHOT_LIMIT = 90
-- HOLD mode: how far from their hold point crew may still work.
Config.CREW_HOLD_RADIUS = 45
-- Crew hoover loot for their boss. This is their REAL value: collecting
-- adds no alarm, whereas extra smashing always does (pure-damage crew
-- modelled out at only ~1.07x throughput no matter the tuning).
Config.CREW_PICKUP_RADIUS = 13
-- Crew swing constantly and stand right next to you, so their impacts get
-- most of the camera shake taken off. 0 would remove it entirely; a little
-- is worth keeping so a crew break still registers peripherally.
Config.CREW_SHAKE_SCALE = 0.18
-- Orbs magnet to whichever CREW member is nearest too, using a fraction
-- of the boss's magnet range. They're a sweeper net, not a second
-- full-strength vacuum, so loot still mostly flows to the player.
Config.CREW_MAGNET_SCALE = 0.55

return Config
