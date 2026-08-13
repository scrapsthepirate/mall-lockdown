# Monetization setup

## 1. Create the items on the Creator Dashboard

**Game Passes** (Creations → your game → Associated Items → Passes):

| Name | Suggested price | What it does |
|---|---|---|
| Inside Man | **149 R$** | +25% cash on every extraction |
| Demo Expert | **199 R$** | First C4 each run is double strength |
| Magnet Rig | **79 R$** | 2.5× loot pull range |

**Developer Products** (same page → Developer Products):

| Name | Suggested price | What it does |
|---|---|---|
| Charge Pack | **25 R$** | +3 C4 charges now |
| Fence Connection | **79 R$** | 1.5× cash for 15 minutes |
| Second Chance | **49 R$** | Recover the bag you just lost |

**Supply Drop tiers** — four separate products, one per tier. The shop
only ever shows the ONE the player qualifies for:

| Tier | Shown when lifetime cash is | Suggested price | Contents |
|---|---|---|---|
| Starter Crate | $0 – $7,999 | **49 R$** | $2,500 · 3 C4 · 1.5× 15m |
| Field Crate | $8,000 – $39,999 | **99 R$** | $4k–12k · 4 C4 · 1.5× 15m |
| Operator Crate | $40,000 – $149,999 | **149 R$** | $12k–30k · 6 C4 · 1.5× 20m |
| Veteran Crate | $150,000+ | **199 R$** | $30k–90k · 10 C4 · 1.5× 25m |

Pricing logic: passes are the "I like this game" purchase and sit under
150 R$ so they're an easy call. Products are impulse-priced — the moment
you'd buy Second Chance is the moment you just lost $4,000 of loot.

## 2. Paste the IDs

Open `ReplicatedStorage/Shared/Monetization` and replace each `Id = 0`
with the numeric ID from the dashboard.

**Anything left at 0 stays hidden.** The shop only shows configured
items, so you can ship with two passes live and add the rest later.
If nothing is configured, the SHOP button never appears at all.

## 3. Paste the files

| file | where |
|---|---|
| `Monetization` **(new)** | ReplicatedStorage > Shared |
| `Remotes` | ReplicatedStorage > Shared |
| `MonetizationService` **(new)** | ServerScriptService > Modules |
| `DataService` | ServerScriptService > Modules |
| `HeistService` | ServerScriptService > Modules |
| `LootService` | ServerScriptService > Modules |
| `C4Service` | ServerScriptService > Modules |
| `PrototypeSetup` | ServerScriptService > Modules |
| `ServerMain` | ServerScriptService |
| `ShopUI` **(new)** | StarterPlayer > StarterPlayerScripts |

## 4. Test it

Developer products can be tested in Studio without spending real Robux —
Studio purchases are simulated. Check Output for:

```
[MallLockdown] <you> purchased ChargePack
```

Try these deliberately:
- Buy **Second Chance** when you haven't been busted → should refuse and
  say so, **not charge**
- Buy **Charge Pack** without owning the Charges gear → should still give
  you the C4 tool
- Buy **Fence Connection**, then rejoin → the boost timer should still be
  running (it's stored as an absolute time, not a countdown)
- Plant C4 with **Demo Expert** owned → first charge of the run says
  "SHAPED CHARGE ARMED" and leaves a visibly bigger crater; the second
  charge is normal

---

## Design rules I stuck to

**Nothing skips the game.** No pass grants a hammer tier or gear level.
Your upgrade ladder is ~$300k of in-game cash and that *is* the retention
— selling past it would remove the reason to play.

**No pass touches the alarm rate.** That's the core tension. Slow Response
gives more *escape* time; it doesn't make you quieter.

**Products refuse payment when they'd do nothing.** Buying a time
extension outside lockdown, or Second Chance with no lost bag, returns
`NotProcessedYet` — the player keeps their Robux. A shop that takes money
for a no-op generates refund requests and one-star reviews.

**Second Chance returns loot you actually earned**, capped to the real
amount lost, single-use per bust. It never invents cash.

---

## Why ProcessReceipt is written the way it is

Roblox can call `ProcessReceipt` **more than once** for the same purchase
(server restarts, network retries). Two ways to get this wrong, both
involving real money:

- Grant, then fail to record → player gets it free again next join
- Return `PurchaseGranted` on an error → **player paid and got nothing**

So every receipt is recorded in the saved profile by its unique
`PurchaseId`. The order is deliberate:

1. Already recorded? Return `PurchaseGranted` — don't grant twice
2. Player missing / profile unloaded → `NotProcessedYet`, retry later
3. Grant inside a `pcall`; any failure → `NotProcessedYet`
4. Record the receipt **before** returning `PurchaseGranted`

A crash between 3 and 4 can only ever cost a duplicate grant, never the
player's money. Receipts also survive volatile-session recovery (union
merge) and are pruned to the newest 200 so a heavy spender's profile
can't outgrow the DataStore limit.


---

## Adaptive deals — how they work and why

The Supply Drop slot shows **one** offer, chosen from the player's own
lifetime earnings. Four separate Developer Products with four dashboard
prices, so both the price and the contents scale together.

| lifetime | tier | cash granted |
|---|---|---|
| $0 | Starter | $2,500 |
| $8,000 | Field | $4,000 |
| $40,000 | Operator | $12,000 |
| $150,000 | Veteran | $30,000 |
| $600,000 | Veteran | $90,000 (capped) |

**Payouts are monotonic.** Each tier's floor is set above the previous
tier's ceiling, so progressing can never hand you a worse deal than a
brand-new player gets. I caught this in testing — with the first numbers,
a player at $8,000 would have been offered $2,400 against a new player's
$2,500. Ratchet, never regress.

### What makes this fair rather than predatory

- **No countdown timers or false scarcity.** The offer just is what it is.
- **No fake "was 500 R$, now 199 R$"** anchoring.
- **The price never rises for the same contents.** A veteran pays more
  because they receive proportionally more, and the tier is named on the
  card so they can see which bracket they're in.
- **Contents are resolved server-side** from saved stats at redemption
  time. The client is *told* its offer and can't claim a richer tier.
- **Percentage payouts are clamped** at both ends so nothing absurd or
  insulting ever gets generated.

### Why not true dynamic pricing

Roblox product prices are fixed on the dashboard and can't be changed
from code, which is why this is built as discrete tiers rather than a
computed price. That's also the honest version — everyone in a bracket
sees the same price for the same thing.
