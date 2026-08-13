# Pushing to GitHub

The repo is already initialised here with one commit. This is how to get
it onto GitHub so I can read it.

---

## The important decision first: public or private?

**Your repo contains live monetization IDs** — Game Pass and Developer
Product IDs in `src/ReplicatedStorage/Shared/Monetization.lua`.

Those IDs are **not secrets**. Any player can see them the moment a
purchase prompt opens, and nobody can grant themselves anything with one
— your `ProcessReceipt` is server-side and idempotent. There's no key, no
webhook, and no admin list anywhere in the codebase (I checked during the
security audit).

So:

| | |
|---|---|
| **Public** | I can read it directly. Anyone can read your source. |
| **Private** | Source stays yours. I *cannot* read it — you'd paste diffs. |

**If you want me reading the repo, it has to be public.** The realistic
risk is someone cloning your game's code, which for a Roblox project is
a real but modest concern — the code is the easy part to copy and the
hard part to make good.

My honest take: **go public.** You get a much tighter loop with me, and
Roblox's own discovery docs say non-unique clones get algorithmically
suppressed anyway, so a copycat hurts themselves more than you.

---

## Steps

### 1. Create the repo on GitHub

<https://github.com/new> — name it `mall-lockdown`. **Do not** initialise
with a README, .gitignore, or license; this repo already has commits and
that would cause a conflict on first push.

### 2. Push

From the project folder on your machine:

```bash
git remote add origin https://github.com/YOURNAME/mall-lockdown.git
git branch -M main
git push -u origin main
```

If it asks for a password, GitHub wants a **Personal Access Token**, not
your account password: Settings → Developer settings → Personal access
tokens → Fine-grained → give it `Contents: read and write` on this repo.

### 3. Tell me the URL

Paste the link and I'll read it directly.

---

## Getting the files onto your machine

The repo currently lives in this workspace, not on your computer. Two
ways to bridge that:

**A. Download from here.** Grab the project folder, drop it somewhere
local, then run the git commands above.

**B. Start fresh locally.** Create the folder on your machine, copy the
files in, then:

```bash
git init
git add -A
git commit -m "Mall Lockdown"
git remote add origin https://github.com/YOURNAME/mall-lockdown.git
git branch -M main
git push -u origin main
```

Either works. B is simpler if downloading a whole folder is awkward.

---

## After it's up

The loop becomes:

1. I make changes and describe them
2. You pull / copy them into your local folder
3. Rojo syncs to Studio automatically on save
4. You press Play

No more "re-paste 7 files."

If you'd rather stay private, that still works — I just can't read the
repo, so I'd hand you diffs instead of you pulling commits. Even then
you skip the per-file Studio pasting, which was the actual bottleneck.
