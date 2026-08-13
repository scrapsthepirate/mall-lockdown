# Security audit — Mall Lockdown

Full review of every client→server surface. Date: 2026-08-05.

---

## Remote surface: 5 entry points

| remote | handler | verdict |
|---|---|---|
| `SWING` | CombatServer | **safe** |
| `PLANT_C4` | C4Service | **safe** |
| `BUY_TIER` | ProgressionService | **safe** |
| `BUY_GEAR` | ProgressionService | **safe** |
| `CREW_MODE` | CrewService | **safe** (feature shelved anyway) |

Every one validates argument **type** before use, so the classic
`FireServer(nil)` / `FireServer({})` crash attempts fail closed.

### SWING
- Type + magnitude check on the direction vector (0.5–1.5, then normalized),
  so a client can't pass a 10,000-length vector to extend reach.
- Server-side rate limit at `SWING_COOLDOWN * 0.85`. Auto-clickers gain nothing.
- Requires a living character, a Head, and the actual tool equipped.
- **Damage comes from the server's own `ToolTiers.Get(DataService.GetToolTier(player))`** —
  the client never names a damage value or a target.
- Target selection is a server-side `GetPartBoundsInBox`. The client
  supplies a direction, never a part.

### PLANT_C4
- Same direction validation as SWING.
- `planting[player]` guard blocks re-entrancy from spammed remotes.
- Charge count is server state; decremented server-side before the plant.
- Requires the C4 tool actually equipped.
- Plant position comes from a **server raycast**, not from the client.
- Damage/radius/fuse all read from Config server-side.

### BUY_TIER
- **Sequence enforced**: only `current + 1` is purchasable. You cannot
  jump to tier 5, and cannot re-buy an owned tier.
- Cost read from `ToolTiers`, never from the client.
- `SpendCash` must succeed before the tier is granted (no grant-then-charge).

### BUY_GEAR
- Client sends only a **line id string**, validated against `Gear.Get`.
- Level is derived server-side as `current + 1`; max enforced.
- Cost from `Gear.CostOf`. Payment before grant.

### CREW_MODE
- Mode string validated against a fixed allowlist inside `SetMode`.
- Worst case is a player toggling their own already-owned crew's behaviour.

---

## Currency

**There is no remote that touches cash.** Verified: zero `AddCash` /
`SpendCash` references anywhere outside `ServerScriptService`.

Only three server call sites:
- `LootService.CashSink` — orb pickup
- `HeistService` — extraction payout
- `DataService` itself

### Fixed in this pass

**`SpendCash` accepted negative amounts.** A negative cost passed the
affordability check and then *added* money via the subtraction. No caller
does this today, but "no caller does this today" isn't a guarantee — one
future item priced at `-100` would have minted cash. Now refused.

**No NaN/infinity guard on cash.** Any server bug producing `nan` would
persist to the DataStore and be **unrecoverable**: `nan ~= nan`, so it
poisons every later comparison and displays as "nan" forever. Both
functions now sanitize type, NaN, and infinity, and clamp to `0 … 1e12`.

---

## Loot pickup

- `state.claimed` flag makes double-collection impossible.
- The `Touched` fallback (the one path a client can influence by moving)
  additionally requires: grounded phase, a living humanoid, a real Player,
  and a **12-stud distance check** — so teleport-grabbing a distant orb fails.
- Orb values are rolled server-side from `LootTables`.

## Extraction

- `onExtracted` is only reachable from the server's own heartbeat, which
  verifies the player is inside the zone radius. No remote path exists.
- Payout is composed entirely from server state (bag, stay bonus, contract,
  Duffel level). The client contributes nothing.

## Persistence

- Session locking prevents the same account being loaded twice (dupe vector).
- Volatile sessions never overwrite real saves.
- Schema normalization clamps every field on load, so a corrupted or
  hand-edited profile can't produce out-of-range values.

---

## Remaining risk: LOW

The one structural note is that **`DEBUG_HITS = true` ships as `true`**.
That's not a security hole, but it spams server Output on every swing and
should be off for release. See the ship-prep checklist.
