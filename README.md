# Mall Lockdown — smash, grab, extract (persistent endless-wing prototype)

**Wing templates SHIPPED (current build) — the depth content finally exists:**
- `tools/BuildWingTemplates.lua` is a Studio Command Bar script that builds
  seven authored rooms into `ServerStorage.WingRoomTemplates`:
  - `Concourse_A` (MinDepth 1, w3.0), `FoodCourt_B` (1, w2.5),
    `Electronics_C` (2, w2.0), `LuxuryRow_D` (4, w1.5)
  - **`SecurityOffice_C`** — monitor wall, server racks, evidence cage. Depth 3.
  - **`JackpotVault_D`** — vault door, deposit-box walls, 6 slots. Depth 5.
  - **`GrandAtrium_E`** — skylight, balcony ring, escalator, fountain. Depth 8.
- Self-auditing: prints every room's markers/slots/attributes and warns on
  any contract violation, including an uncovered forced-setpiece depth.
- Verified: rooms chain with zero gaps, markers sit at a consistent floor
  height across all templates, and every room has ≥4 `WingPropSlot`s so a
  jackpot floor can always place its guaranteed ATM.

**Crew bots SHELVED.** `Config.CREW_ENABLED = false` and `"Crew"` removed
from `Gear.Order`. The NPC pathfinding wasn't shippable — bots wedged on
geometry and debris in procedurally-chained rooms across four fix passes.
Purchases are preserved in saves; flip both switches to bring it back with
zero migration.

**Crew bots (current build) — PHASE 2 GUARDRAIL INTENTIONALLY LIFTED:**
- Hired NPC smashers, bought as a fifth `Gear` line so they reuse the same
  server-authoritative purchase/persistence/UI path as everything else.
  0 → 5 crew, $3,500 → $65,000.
- **They are a LOOT RECOVERY tool, not a DPS tool.** Modelling pure-damage
  crew capped them at ~1.07x throughput *no matter the tuning*, because
  alarm scales with everything destroyed — their extra damage bought speed
  but their extra swings bought lockdown. Collecting has no such ceiling:
  pickups add ZERO alarm. So crew hoover orbs (13-stud sweep) for their
  boss, including during the lockdown sprint when you'd otherwise abandon
  loot. ~+$490/run at 3 crew.
- **You stay the main smasher** — crew swing at 1.5s for flat 1 damage
  regardless of your hammer tier (you're ~64-75% of damage even at 5 crew),
  and they deliberately avoid whatever prop you're personally hitting.
- **Their noise is your noise.** Every crew hit routes through
  `BreakableService.Damage` with the BOSS as hitter, so alarm, contracts,
  milestones and loot all flow through existing code paths. No new cash
  authority anywhere.
- Own collision group `HeistCrew`: they collide with the world but never
  with players, each other, or debris — five bodies can't shove you off
  the extraction pad.

**Boots buffed:** ladder was 16→26 (only 62% over Roblox default). Now
18→34 — baseline is itself a perk, max is +112%, and the 120-stud run home
drops 7.5s → 3.5s.


**Gear ladder (current build) — the second progression axis:**
- **Why it exists.** Playtest said "max rooms you can get to is VERY low."
  Modelling the alarm budget confirmed it: a Tier 1 player hit lockdown at
  **depth 6**, so the depth-8 Grand Atrium was literally unreachable. The
  decomposition showed **passive alarm was ~57% of the entire run budget** —
  walking deeper was punished as hard as smashing, and hammer tiers only
  reduced swing COUNT, which barely touched that term.
- **Four lines, bought one level at a time** (`ReplicatedStorage/Shared/Gear`):
  - `SOUND MUFFLER` — −8%…−40% on all alarm you generate. THE depth stat.
  - `GRIP BOOTS` — 16→26 walkspeed. Less time inside, faster run home.
  - `LINED DUFFEL` — +8%…+55% value on the bag you actually extract.
  - `POCKET MAGNET` — 35→100 stud loot pull.
- **Depth ceiling now scales 6 → 16** with investment (2.7x), and every
  setpiece becomes reachable. Total cash sink went from $23,750 to
  **$138,150** (5.8x more to chase).
- **Bugfix found while modelling:** `SpawnWingProp` did
  `math.max(1, math.floor(alarm * mult + 0.5))`, silently rounding every
  wing prop up to ≥1 alarm — authored values of 0.5/0.7/0.9 were all
  flattened to the same number, so prop tiering did nothing in the wings.
  Same bug fixed in `WingService` for template breakables.
- **Save schema v4.** Absent gear reads as level 1, so v3 profiles migrate
  with nothing granted and nothing lost; volatile-session recovery takes
  the MAX of both timelines so paid levels can never be revoked.


**Step 6 landed — the JUICE PASS (screen shake, particles, sound):**
- **Layered combat audio** — every hit and break plays a MID crack +
  a BASS thud at randomized pitch, so nothing sounds identical twice.
  Swing whoosh swapped to a proper sword-slash. All bundled engine
  sounds (they always work, no asset permissions), layered by design.
- **Sparks + kill flash** — hits punch out emissive prop-colored
  shards now; the killing blow adds a one-frame white impact flash.
  That's the "this feels expensive" layer smash games live on.
- **Rotational camera shake** — shake now tilts the camera (mostly
  roll), not just vibrates position. Impact reads as impact.
- **Pickup pitch ladder** — vacuum a streak of orbs and the cha-ching
  climbs a rung per pickup. Greed you can hear.
- **Guidance, both ways** — the tracker outlines the nearest loot orb
  GREEN and the nearest unbroken prop GOLD (props now expose a
  replicated `Broken` attribute, so the gold outline always points at
  something actually smashable).
- **Debris ghosts through players** — burst chunks/chips use collision
  groups (`HeistDebris` vs `HeistPlayers`): they still tumble and pile
  on the WORLD, but never shove or trip a character. The setup uses
  `RegisterCollisionGroup` + `CollisionGroupSetCollidable`.
- **One prop outline, two jobs** — Roblox Highlights fight if two target
  the same prop. There is no server `DamageFlash` Highlight now: the
  player's existing gold guidance outline receives the replicated
  `LastHit` event, turns white with a quick fill punch, and eases back
  to gold without ever disappearing.

**Persistent endless wing (current build):**
- **Your mall stays the hub.** A thin, tagged `EndlessWingEntrance` marker
  at a real doorway faces outward into the generated wing. The original
  extraction pad remains back in the hub — depth is a return journey,
  not a one-way roguelite exit.
- **Generated now means chained, authored mall chunks.** Put 1–4 actual
  room Models in `ServerStorage.WingRoomTemplates`; the system clones,
  aligns, and persists them in a random chain. On a real `MallSection`,
  it intentionally pauses when no valid templates exist rather than
  attaching tiny code corridors that clash with your free-model art.
- **Rooms persist for the whole run.** The next chunk preloads 28 studs
  before the latest exit, so nothing appears in the player’s face.
  Nothing behind the player is recycled; `RunRooms` clears only after
  getaway or bust. A 30-room cap is an emergency server guard.
- **Depth pays, depth hurts.** The HUD shows the player's actual current
  `DEPTH`, `HOME` rooms to run back, multiplier, and best depth — it is
  not merely the deepest generated room. Every room adds +12% loot per
  prop and +2% alarm value; optional `WingPropSlot`s receive real
  multi-part smash props at runtime.
- **Greed has a readable threshold.** The newest exit shows `DEEPER WING`
  with the next depth's loot multiplier and preloads 28 studs early. Every
  fifth depth is a **JACKPOT FLOOR** with a guaranteed ATM in the first
  available slot. The run receipt records furthest depth and rooms walked
  back, alongside payout.

**Interface cleanup (current build):**
- **One meta menu at a time.** ARMORY and STAMPS share a local focus bus:
  opening either closes the other and dims the mall behind the active view.
  STAMPS is now a small counter; its centered Case File and the Armory use
  flat terminal/dossier rows rather than competing dashboard cards.
- **Full-screen HUD coordinates.** Custom HUDs use `IgnoreGuiInset=true`;
  `CoreGuiLayout` disables Roblox's player leaderboard and moves chat below
  the top-left depth/stamps area while retaining the normal Roblox top bar.

**Heist contracts (current build):**
- **One optional job per run.** `DEEP RETURN` (reach Depth 5), `SMASH
  QUOTA` (destroy 10 props), `CIRCUIT BREAKER` (wreck 3 electronics), or
  `VAULT JOB` (destroy an ATM at depth 5+) rolls fresh every run.
- **Only clean success pays.** The HUD tracks confirmed progress and the
  receipt prints `CONTRACT COMPLETE +$bonus` or `CONTRACT FAILED`; a bust
  forfeits the bonus. All progress and payout are server-authoritative.

**Forced landmark setpieces (current build):**
- **Security Office at depth 3** — authored electronics landmark.
- **Jackpot Vault at depth 5** — authored luxury landmark; its normal
  fifth-depth guaranteed ATM still uses the first `WingPropSlot`.
- **Grand Atrium at depth 8** — authored concourse landmark and a clear
  deep-run visual payoff.
- The deepest exit forecasts the next landmark. If its template is not
  built yet, a normal eligible room fills that depth and one Output warning
  tells you precisely which `SetpieceId`/`ForcedDepth` is missing.

**Persistent milestones (current build):**
- **Saved career goals.** Schema v3 adds server-authoritative career
  totals and unlocks, with safe forward-fill for all older saves. The
  first set: First Getaway, Annex Owner, Depth 5/10/15, a five-room
  return, 100 props wrecked, 10 clean getaways, and $10,000 banked.
- **Milestones panel.** `MILESTONES` under the depth HUD shows unlocked
  stamps, locked goal descriptions, and career totals. It receives only
  a server-sent snapshot; clients cannot unlock or edit progress.
- **Receipt stamps.** New milestones earned on a clean getaway appear
  directly on the animated run receipt. Existing annex owners receive
  their Annex Owner stamp retroactively when their saved data loads.

**Latest playtest polish (loot, modifiers, tools):**
- **Loot now behaves like loot.** A whole break's orb batch shares one
  clean floor plane: it arcs up/out, raycasts the actual floor while
  explicitly excluding the dead prop, rubble, other loot, and every
  player character/equipped hammer. The magnet uses full 3D movement
  (ramps/drops work) and accelerates strongly as you get closer. The
  server owns trajectory, range, and collection — feel, not a client-side
  cash shortcut.
- **Modifiers announce every new mall.** `ModifierRoll` increments on
  every reroll (including repeat modifiers), and the HUD gives the
  modifier banner priority over the generic reset banner. The `TONIGHT`
  chip and the big intro now agree.
- **One UI family.** Player-facing UI now routes through `UIStyle`'s
  Gotham/GothamBold pair; emphasis comes from color, scale, and motion,
  not a surprise display font.
- **Five-tier armory + corrected hammer carry.** Sledgehammer → Heavy
  Sledge → The Wrecker → Breach Hammer → Lockbreaker (DMG ×1 through ×5;
  new tiers cost $6,000 / $15,000). Every tier has a distinct silhouette,
  and visual version 4 replaces old hammers with a corrected across-hand,
  forward-canted Grip instead of the upright signpost pose.
- **UI identity pass.** First-run guidance is now a sparse bottom objective
  feed; the Armory is a scrolling terminal manifest; and result screens are
  sharp-edged heist dossiers with a case stripe, operative portrait, and
  divider rows rather than stacks of identical rounded cards.
- **Run music is stateful.** Put looping Sound objects named `Ambient` and
  `Lockdown` directly under `SoundService`: Ambient plays in Calm,
  Lockdown replaces it at lockdown, and extraction/bust stops + rewinds
  Lockdown before restarting Ambient.
- **Live numbers roll instead of snap.** BAG, BANK, and ALARM digits use
  a compact slot/counter roll into every authoritative update. Timer is
  deliberately not rolled: a resolved run enters `Result` immediately,
  zeroing/hiding the countdown, alarm, zone, siren/tint, and lockdown
  music before the short prop-rebuild hold.
- **Security trace after a break.** Once a prop is actually destroyed,
  `ALARM_PASSIVE_PER_SECOND` slowly raises alarm until lockdown; reset
  clears it. Future passive-NPC noise can call the same server
  `HeistService.AddAlarm()` path.

- **Risk-reward run receipt.** On a clean getaway, every second held in
  lockdown awards `$4` (`LOCKDOWN_STAY_BONUS_PER_SECOND`) and is banked
  only if you escape. A full animated receipt shows run time, props
  wrecked, alarm peak, loot earned, lockdown time, stay bonus, and total
  payout; busting shows the same damage receipt plus what was lost. The
  avatar portrait is a live bobbing/rotating clone in a ViewportFrame.
- **Extraction/result sound.** The extraction channel now emits personal
  pulses that speed up as the bar fills. The receipt has a reveal ping,
  layered with the established getaway/bust stinger (all bundled audio).

**Polish round (props + UI):**
- **Real prop models.** Slot/gray-box props are no longer flat blocks:
  `PropModels` builds an **ATM** (hood, lit screen, keypad), **vending
  machine** (glass you can see cans through), **display case**, **jewelry
  case** (gold trim, neon gems), **crate stack**, **arcade cabinet**
  (marquee, tilted controls), **mall bench**, and a proper **plant**.
  Anatomy: ONE invisible `Body` hitbox (the only hittable/collidable
  thing; its color/material becomes the rubble) + every visible part is
  a `Decoration` that vanishes on the kill-blow and returns on respawn.
  Same tag + attributes contract as hand-tagged props — the map builder
  never learns the difference.
- **HUD/shop/onboarding rebuilt.** One shared `UIStyle` palette; every
  container sized in **scale with pixel clamps** and every text
  **TextScaled with min/max limits** — the old fixed-pixel UI is why it
  "sometimes scaled wrong". BAG/BANK are pills (bag pops on pickup), a
  "TONIGHT" chip pins the modifier under the alarm bar, banners sit on
  a card, and the UPGRADES button glows when the next tier is affordable.
- **Model-wide jiggle + glass fix.** Hits now wobble the WHOLE prop
  (cabinet, gems and all) instead of an invisible slab. Decoration
  transparency is snapshotted (`DTrans`) so glass cases respawn as glass,
  not opaque blocks. Invisible-body props burst into SOLID rubble.

**Step 3 added (this build):**
- **Alarm meter** — every hammer hit + each prop's own `AlarmValue` feeds it
  (ATM = 30, display case = 18, wall = 10). HUD bar sweeps green → red.
- **LOCKDOWN at 100%** — pulsing red tint, siren, extraction pad lights up,
  40s countdown.
- **Extraction** — stand on the pad for a 3s channel → bag **banks**
  (leaderstat + DataStore). Timer dies or you die holding loot → **BUSTED**,
  bag lost. Mall rebuilds ~4s later for the next run.
- **CARRIED BAG replaces instant banking** (as planned in step 2): pickups
  are unbanked and losable until you extract. HUD shows BAG vs BANK.
- Props no longer auto-respawn mid-run (`RESPAWN_TIME = 0`); the world
  resets per run, by design.

**Step 5 added — progression (a reason to come back):**
- **Tool ladder**: Sledgehammer → Heavy Sledge ($750, dmg ×2) → The
  Wrecker ($2,000, dmg ×3) → Breach Hammer ($6,000, dmg ×4) → Lockbreaker
  ($15,000, dmg ×5). The ARMORY tab opens the shop; buys are server-
  validated, spend BANKED cash, and persist.
- **Wing gates**: generic static doors use `WingGate` (attrs `WingId`,
  `Cost`); the persistent annex uses its dedicated `EndlessWingGate` and
  saved `endless_annex` unlock. Both spend banked cash and persist.
  New `luxury_vault` loot table ensures wing 2 visibly out-pays wing 1.
- **Onboarding**: first-timers get action-driven hints (equip → smash →
  grab → extract) + training wheels: alarm ×0.7 and 2× lockdown time
  **until their first bank** (`LifetimeCash = 0` is the detector).
- **Schema v2**: old saves auto-forward-fill (`ToolTier`, `Wings`) —
  same trick every future schema bump will use.

**This playtest round (feel + variety):**
- **Hammer physics fix** — tool parts are now `Massless` (they were
  quietly dragging your character's physics; the classic tool bug).
- **Mouse-aimed swings** — click the thing you want to hit; falls back
  to camera direction when pointing at sky.
- **Loot tracker** — the nearest loot orb gets a see-through-walls
  outline. (Post-step-6 it also outlines the nearest unbroken prop in
  gold — you're playing with both now.)
- **Runs differ now** — PROP SLOTS + nightly modifiers, see below.

**Step 2 added (this build):**
- Cash currency with **leaderstat** (player list) + **DataStore saving**
  (session-locked, autosaved, saved on leave/shutdown)
- **LootTables**: data-driven drop tables per prop — new props need zero code
- Physical pickups arc out of broken props, land on the floor, then slowly
  magnet toward you at close range; **walk over to collect** (deliberately
  no ProximityPrompts — grabbing loot should be frictionless)
- Floating `+$value` pickup popups + cha-ching (client-side, feedback only)
- Three prop types now in the scene: **wall** (weak loot), **display case**
  (mid-tier), **ATM** (jackpot) — different LootIds, different tables
- **No remote can touch cash.** Infinite-cash-via-remote is closed by design.

The "prove the fun" build. One breakable wall, a sledgehammer, real hit
detection, debris that settles and despawns, plus the baseline juice
(shake / FOV punch / hit-stop / dust) you need to honestly judge whether
smashing feels good. Zero external assets — the scene, the wall, and the
hammer are all built from code, so it runs in an empty baseplate file.

**v2 changes (playtest feedback):**
- The intact wall is now **one big part**; the pre-fragmented chunk swap
  happens on the killing blow, like the original plan doc describes
- Every hit: wall **flashes white + jiggles**, chips spray from the impact
- **Hit detection rewritten** (swept-sphere cast → region check):
  point-blank swings used to silently miss; they can't anymore
- Clicks slightly before the cooldown ends are now buffered, not dropped

## Run it — Path A: paste into Studio (recommended, no tooling)

1. Open a **new Baseplate** in Roblox Studio.
2. In the Explorer, create:
   - a **Folder** named `Shared` inside **ReplicatedStorage**
   - a **Folder** named `Modules` inside **ServerScriptService**
3. Paste each file below into a new instance (right-click parent →
   Insert Object → pick the class → rename → paste source):

| File | Instance name | Class | Where it goes |
|---|---|---|---|
| `src/ReplicatedStorage/Shared/Config.lua` | `Config` | ModuleScript | ReplicatedStorage > Shared |
| `src/ReplicatedStorage/Shared/Remotes.lua` | `Remotes` | ModuleScript | ReplicatedStorage > Shared |
| `src/ReplicatedStorage/Shared/LootTables.lua` | `LootTables` | ModuleScript | ReplicatedStorage > Shared |
| `src/ReplicatedStorage/Shared/ToolTiers.lua` | `ToolTiers` | ModuleScript | ReplicatedStorage > Shared |
| `src/ReplicatedStorage/Shared/Achievements.lua` | `Achievements` **← NEW** | ModuleScript | ReplicatedStorage > Shared |
| `src/ReplicatedStorage/Shared/Contracts.lua` | `Contracts` **← NEW** | ModuleScript | ReplicatedStorage > Shared |
| `src/ReplicatedStorage/Shared/UIStyle.lua` | `UIStyle` **← NEW** | ModuleScript | ReplicatedStorage > Shared |
| `src/ServerScriptService/Modules/PrototypeSetup.lua` | `PrototypeSetup` | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/BreakableService.lua` | `BreakableService` | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/CombatServer.lua` | `CombatServer` | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/DataService.lua` | `DataService` | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/LootService.lua` | `LootService` | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/HeistService.lua` | `HeistService` | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/VarietyService.lua` | `VarietyService` | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/WingService.lua` | `WingService` **← NEW** | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/ProgressionService.lua` | `ProgressionService` | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/AchievementService.lua` | `AchievementService` **← NEW** | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/ContractService.lua` | `ContractService` **← NEW** | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/Modules/PropModels.lua` | `PropModels` **← NEW** | ModuleScript | ServerScriptService > Modules |
| `src/ServerScriptService/ServerMain.server.lua` | `ServerMain` | **Script** | ServerScriptService (root) |
| `src/StarterPlayer/StarterPlayerScripts/SledgehammerClient.client.lua` | `SledgehammerClient` | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/CameraEffects.client.lua` | `CameraEffects` | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/CoreGuiLayout.client.lua` | `CoreGuiLayout` **← NEW** | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/LootFeedback.client.lua` | `LootFeedback` | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/HeistHUD.client.lua` | `HeistHUD` | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/RunSummaryUI.client.lua` | `RunSummaryUI` **← NEW** | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/MilestonesUI.client.lua` | `MilestonesUI` **← NEW** | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/UpgradesUI.client.lua` | `UpgradesUI` | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/OnboardingPrompts.client.lua` | `OnboardingPrompts` | **LocalScript** | StarterPlayer > StarterPlayerScripts |
| `src/StarterPlayer/StarterPlayerScripts/LootTracker.client.lua` | `LootTracker` | **LocalScript** | StarterPlayer > StarterPlayerScripts |

4. Press **Play**.

## Run it — Path B: Rojo (optional, for later)

`default.project.json` is already wired. `rojo serve` + the Studio Rojo
plugin syncs `src/` straight in. Adopt it when the file count stops
being paste-friendly (step 3–4 is a