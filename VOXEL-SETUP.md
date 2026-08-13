# Voxel destruction — setup

## 1. Install the module (5 minutes, in Studio)

Get **VoxelDestruct 2.1**:
https://create.roblox.com/store/asset/18228357194/VoxelDestruction-OOP-Voxel-Destruction-Tool

Put it in **ReplicatedStorage**. The Creator Store model is named
`VoxelDestruction`; `VoxelDestruct` also works, as do `Shatterbox`,
`Demolishion`, and `VoxDestruct`. VoxelService searches ReplicatedStorage,
ServerStorage, and the Modules folder.

### Configure its Settings — REQUIRED, and not optional

Open the `Settings` ModuleScript **inside the voxel module** and set:

```lua
Settings.Tag = "Breakable"

Settings.OnClient = false       -- CRITICAL
Settings.OnServer = true        -- CRITICAL

Settings.GreedyMeshing = true   -- required for performance
Settings.PartCache = true       -- required for performance

Settings.DebrisDefaultBehavior = true  -- leave ON; it cleans up debris
Settings.DebrisReset = 10              -- seconds before debris vanishes
```

**Why OnClient/OnServer matter:** with `OnClient = true` the module
offloads destruction to each client, so a server-side carve produces
*nothing visible*. This is the single most likely reason "nothing
happens." The combination above is what actually works for a
server-authoritative game like this one.

**Why leave `DebrisDefaultBehavior = true`:** it's the module's own
debris cleanup. An earlier version of VoxelService forced it to `false`,
which — combined with server-side destruction — meant *nothing* ever
cleaned debris up, so rubble piled up forever. VoxelService now only
reads these settings and warns on mismatches; it no longer overwrites
them.

VoxelService prints the live values at startup:

```
[MallLockdown] Voxel settings: tag='Breakable' OnClient=false OnServer=true
               DebrisDefaultBehavior=true DebrisReset=10
```

If any of those look wrong, fix them in the module's Settings file.

**If you skip this whole step the game still runs.** One warning, and
destruction falls back to the existing chunk-swap. Nothing breaks.

## 2. Paste these files

| file | where |
|---|---|
| `VoxelConfig` **(new)** | ReplicatedStorage > Shared |
| `Config` | ReplicatedStorage > Shared |
| `VoxelService` **(new)** | ServerScriptService > Modules |
| `BreakableService` | ServerScriptService > Modules |
| `CombatServer` | ServerScriptService > Modules |
| `HeistService` | ServerScriptService > Modules |
| `WingService` | ServerScriptService > Modules |
| `ServerMain` | ServerScriptService |

Restart the server. Output should say:

```
[MallLockdown] VoxelService ready (VoxelDestruct) — props FULL, structure SURFACE-only.
```

## 3. What you get

**Props (FULL tier)** — display cases, ATMs, vending machines, arcade
cabinets. Each non-lethal hit carves a real hole; the killing blow still
runs the chunk-swap burst, which is cheaper and a bigger payoff than more
voxels.

**Structure (SURFACE tier)** — walls, floors, pillars, storefronts,
balconies, escalators, the vault frame. You can chip real voxel holes in
all of it. It never structurally collapses, and each surface has a hard
hit budget.

**Protected (NONE tier)** — `WingEntrance`/`WingExit`/`WingPropSlot`,
extraction pad, spawns, doorframes, signage, gates. These are excluded for
*correctness*, not performance: destroying them would break room chaining,
the win condition, or the crew navmesh.

Anything unrecognised defaults to NONE, so a free-model mall can't get
accidentally shredded.

## 4. Overriding the guesses

Tag any part in Studio:

- `VoxelFull` — fully destructible
- `VoxelSurface` — chippable only
- `VoxelNone` — never touch it

Tags always beat the name heuristics.

## 5. Why the budgets exist

Your rooms **never recycle** — extraction is back at the hub, so the run
home has to exist. Destroyed geometry therefore accumulates for the entire
run. That's the constraint Voxel Destruct 2 doesn't have, because it's a
sandbox that resets.

Modelled part counts:

| voxel size | per room | depth 10 | depth 30 |
|---|---|---|---|
| 1-stud | 2,880 | 28,800 | **86,400** |
| 2-stud | 360 | 3,600 | 10,800 |

Roblox gets unhappy past ~15–20k. So four caps in `VoxelConfig`:

| setting | value | protects against |
|---|---|---|
| `MAX_LIVE_DEBRIS` | 180 | physics solver overload |
| `SURFACE_HITS_PER_PART` | 6 | one player farming one wall |
| `SURFACE_HITS_PER_ROOM` | 60 | a room being fully pulverised |
| `TOTAL_VOXEL_PARTS` | 6000 | a 30-room grind |

Result: **~6,000 parts maximum at any depth**, with live physics flat at
~180 because debris anchors after 3s and despawns after 25s.

Hitting a cap doesn't error — the swing just plays impact FX without
carving, so a saturated wall reads as solid rather than broken.

## 6. Tuning

Everything lives in `ReplicatedStorage/Shared/VoxelConfig`:

- **Want chunkier + faster?** Raise `SURFACE_VOXEL_SIZE` to 2.5–3.0
- **Want finer detail?** Lower `PROP_VOXEL_SIZE` to 1.0 — costs depth
- **Want more rubble flying?** Raise `MAX_LIVE_DEBRIS`, watch the frame rate
- **Want walls to break more?** Raise `SURFACE_HITS_PER_PART`
- **Turn the whole thing off:** `VoxelConfig.ENABLED = false`

Wall chips add alarm at `Config.ALARM_SURFACE_MULT` (0.5×) of a prop hit,
so smashing structure has a cost but isn't the fastest route to lockdown.

## 7. Test it

1. Hit a display case 2–3 times without killing it — holes should appear
2. Hit a **wall** — it should chip, and the alarm should tick up
3. Hit the extraction pad — nothing should happen (protected)
4. Go to depth 8+, smash freely, watch the frame rate hold
