# Mall Build Guide — references + specs

Written against your actual config: rooms are **34 wide × 48 long × 14 tall**
(`Config.WING_ROOM_WIDTH/LENGTH/HEIGHT`), and you have 8 props in the
`PropModels` catalog: Plant, MallBench, CrateStack, VendingMachine,
ArcadeCabinet, DisplayCase, JewelryCase, AtmMachine.

Reference images were removed to keep the repo small — the layout
reasoning below is self-contained. Search terms that found them:
`shopping mall corridor storefronts glass`, `mall interior at night
emergency lighting security shutters`.

---

## 1. The single most useful reference

`shopping-mall-corridor-storefronts-glass-2.jpg`

A straight mall corridor: glass storefronts down both sides, tiled reflective
floor, a run of ceiling lights vanishing to a point.

**Why it matters more than the fancy atrium shots:** it is almost exactly your
wing room already. A 34×48 room *is* a corridor segment. You do not need to
redesign the layout — you need to dress the one you have.

Four things that image is doing that your grey box isn't:

| | what it does | your equivalent |
|---|---|---|
| **Floor** | Polished tile, reflective, visible grid | Floor has no Material set at all |
| **Ceiling** | Continuous light strip pulling the eye forward | No ceiling |
| **Walls** | Glass shopfronts, not solid | Flat brown |
| **Repetition** | Same bay repeated with variation | Random prop scatter |

---

## 2. Layout: what to actually build

### Keep the corridor. Don't build an atrium.

`shopping-mall-floor-plan-layout-diagram--3.webp` is a beautiful multi-floor
atrium and it is **the wrong model for you**. Atriums are vertical and open;
your game is a horizontal sprint into depth and back. A big open room removes
the very thing that makes lockdown scary — corners, doorways, and the sense
that the exit is far away.

### The bay system

Divide each 48-stud room into **3 bays of 16 studs**. Every bay gets one
storefront on the left and one on the right. That's it.

```
        <----------------- 48 studs ----------------->
        +--------+--------+--------+
   LEFT | bay 1  | bay 2  | bay 3  |     each bay = 16 long
        +--------+--------+--------+
        |                          |     <- 12-stud walkway
        +--------+--------+--------+
  RIGHT | bay 1  | bay 2  | bay 3  |
        +--------+--------+--------+
```

With 34 studs of width: **11 left storefront + 12 walkway + 11 right
storefront**. The walkway must stay clear — it's the lockdown sprint lane, and
anything in it becomes a snag point when players are panicking.

### Store types, one per bay

You already have the loot tables for these. Assign a bay a type and fill it
with the matching props:

| Store | Props to place | LootId |
|---|---|---|
| Electronics | ArcadeCabinet ×2, DisplayCase | `electronics_store` |
| Jewellery | JewelryCase ×3 | `jewelry_store` |
| Food court | VendingMachine ×2, MallBench | `food_court` |
| Clothing | DisplayCase ×2, CrateStack | `clothing_store` |
| Bank/ATM nook | AtmMachine ×2 | `atm` |
| Stockroom | CrateStack ×3 | `large_crate` |

**`clothing_store`, `storefront_glass` and `luxury_vault` are defined in
LootTables but no prop currently uses them.** Wiring bays to those is free
content — `luxury_vault` is your richest table at ~$2,093 expected.

### Depth pacing

Don't randomise every room equally. Repetition with escalation reads as
progress:

- **Depth 1–2** — food court, clothing. Cheap, safe, teaches the loop.
- **Depth 3** — security office setpiece (you have `SETPIECE_SECURITY_DEPTH = 3`)
- **Depth 4–5** — electronics, jewellery. Real money.
- **Depth 5** — vault setpiece (`SETPIECE_VAULT_DEPTH = 5`)
- **Depth 6+** — jewellery + vault mixes, `luxury_vault` tables
- **Depth 8** — atrium setpiece (`SETPIECE_ATRIUM_DEPTH = 8`). *This* is where
  an open two-storey space belongs — as a rare landmark, not the default room.

---

## 3. The five cheap wins

Ordered by visual impact per minute of work. None need modelling.

### 1. Give the floor a material
Currently unset, which is why it reads as baseplate. Use a light tile colour
with `Enum.Material.Pebble` or `SmoothPlastic`, and add a darker grout grid
every 8 studs with thin parts. Instantly stops looking like Studio default.

### 2. Add a ceiling with a light strip
Your rooms are 14 tall and open to the skybox — that's why it feels like a
film set. A simple ceiling slab plus a continuous Neon strip running the length
of the room does two jobs: it encloses the space and creates the vanishing-point
pull from the reference image.

### 3. Storefront glass instead of solid walls
Bay walls should be a dark frame with a large `Glass` panel and
`Transparency ≈ 0.5`. You can see loot through them before you break in, which
makes the prop rarity tags land far harder.

### 4. Lighting
There is currently **no Lighting setup at all** — the only touch in the whole
codebase is the lockdown red tint. Defaults are noon sun with no atmosphere.

- `Technology = Future`
- `ClockTime ≈ 21` — you're breaking in after hours
- `Atmosphere` with light haze so distance reads
- Warm `PointLight`s in the ceiling strip
- Your existing lockdown tint then has something to contrast *against*

### 5. Security shutters
`mall-interior-at-night-emergency-lightin-1.jpg` shows the real thing. A
half-closed shutter over a storefront is the single most "we are robbing this
place" prop you can add, and it's a box with a ribbed texture. Also gives the
lockdown state something to visually slam shut.

---

## 4. Reference index

| File | Use it for |
|---|---|
| `shopping-mall-corridor-storefronts-glass-2.jpg` | **Primary.** Corridor proportions, ceiling lights, glass rhythm |
| `shopping-mall-corridor-storefronts-glass-1.jpg` | Jewellery case layout and lighting |
| `shopping-mall-corridor-storefronts-glass-4.jpg` | Display case interiors |
| `mall-interior-at-night-emergency-lightin-1.jpg` | Security shutters, closed-store look |
| `mall-interior-at-night-emergency-lightin-3.jpg` | Abandoned/empty mall mood |
| `shopping-mall-floor-plan-layout-diagram--3.webp` | Atrium — **depth 8 setpiece only**, not the default room |
| `shopping-mall-floor-plan-layout-diagram--2.jpg` | Real corridor width standards |
| `dumbbell-mall-layout-two-anchor-stores-p-3.jpg` | Shopfront frontage rhythm |

---

## 5. Why this is the highest-value work left

Roblox's own docs list **first-play bounce rate under 60 seconds** as a
top-priority ranking signal, and only organic Recommended-for-You traffic feeds
the growth loop. A player who lands in a grey box leaves inside 30 seconds no
matter how good the economy underneath is.

Your UI, loop, monetization and persistence are all at shippable quality. The
environment is the one thing still reading as prototype, and it's the first
thing a new player sees.
