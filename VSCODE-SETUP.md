# VS Code + Rojo setup

Everything below is already configured in this repo. This is the
one-time install on your machine, then the daily loop.

---

## What this replaces

Right now every change I make ends with "re-paste N files" and you
hand-copy them into Studio. With Rojo, you **save a file and it's in
Studio in milliseconds**. No more paste lists.

That matters more the bigger this gets — the last few rounds have been
7-file re-pastes across 48 files and 17,311 lines.

---

## One-time install

### 1. Install the toolchain manager

**Rokit** pins tool versions per-project, so you and any future
collaborator run byte-identical Rojo. Install from
<https://github.com/rojo-rbx/rokit> (Windows installer available).

Then in the project folder:

```bash
rokit install
```

That reads `rokit.toml` and installs Rojo 7.5.1, StyLua, and Selene.

> Don't want Rokit? Download the Rojo binary directly from
> <https://github.com/rojo-rbx/rojo/releases> and put it on your PATH.
> Everything else still works.

### 2. Install the Roblox Studio plugin

In Studio: **Toolbox → Plugins → search "Rojo"**, install it. Or run
`rojo plugin install` from the CLI.

### 3. Install the VS Code extensions

Open the project folder in VS Code. It will prompt you to install the
recommended extensions (they're listed in `.vscode/extensions.json`):

| Extension | Why |
|---|---|
| **Rojo** (`evaera.vscode-rojo`) | Start/stop the sync server from the status bar |
| **Luau LSP** (`JohnnyMorganz.luau-lsp`) | Autocomplete, type checking, go-to-definition |
| **StyLua** | Format on save, matching the existing style |
| **Selene** | Catches bugs before you hit Play |

---

## Daily loop

```bash
rojo serve
```

Then in Studio, open the Rojo plugin and click **Connect**.

From that point: edit in VS Code → save → it's live in Studio. Press Play
to test. That's the whole loop.

VS Code tasks are wired too (`Ctrl+Shift+P` → *Run Task*):

- **Rojo: serve** — start the sync server
- **Rojo: build place** — produce `MallLockdown.rbxl` for upload
- **Rojo: sourcemap** — regenerate LSP types if autocomplete goes stale
- **Lint (selene)** / **Format check (stylua)**

---

## Important: the first sync overwrites Studio

Rojo is **one-way by default** — filesystem wins. When you connect for
the first time it will replace the matching Studio instances with what's
on disk.

Two things to do before you connect the first time:

1. **Save a backup copy of your place file.**
2. **Make sure the files here match your Studio copy.** If you've edited
   anything in Studio that I don't have — the way `LootTables` and the
   tuned Config values diverged earlier — send it to me first, or your
   Studio edits get overwritten.

Anything Rojo does **not** manage is left alone. That includes your whole
`Workspace`, Lighting, and any manually-placed models. Only the three
mapped trees are touched:

| Roblox | Filesystem | Files |
|---|---|---|
| `ReplicatedStorage` | `src/ReplicatedStorage` | 12 |
| `ServerScriptService` | `src/ServerScriptService` | 19 |
| `StarterPlayer.StarterPlayerScripts` | `src/StarterPlayer/StarterPlayerScripts` | 17 |

Verified: all 48 `.lua` files map cleanly, zero orphans, and the resulting
paths match every `require` in the codebase. For example
`src/ReplicatedStorage/Shared/Config.lua` becomes
`game.ReplicatedStorage.Shared.Config`.

---

## Naming rules Rojo follows

The suffix decides the instance type:

| File | Becomes |
|---|---|
| `Config.lua` | ModuleScript |
| `ServerMain.server.lua` | Script |
| `CashFlyFX.client.lua` | LocalScript |

This is already how the project is named, which is why the mapping works
with no extra config.

---

## Git

The repo is initialised with an initial commit. `.gitignore` excludes
built place files, `sourcemap.json`, and tool installs.

Assets **are** tracked (68 MB of PNGs). That's well inside GitHub's 1 GB
soft limit and worth it to keep source art versioned alongside the code.
If it ever becomes a problem, move `assets/` to Git LFS rather than
deleting history.

To push:

```bash
git remote add origin https://github.com/YOURNAME/mall-lockdown.git
git branch -M main
git push -u origin main
```

Make it **private** — the repo contains your live Game Pass and Developer
Product IDs.

---

## How I fit into this

I can't attach to your VS Code directly. Two options that work well:

**Option A — GitHub (recommended).** Push this repo. I can read from a
public repo, and you can pull my changes as commits instead of paste
lists. For a private repo you'd paste diffs, but the workflow is still
much tighter than now.

**Option B — keep using this chat, drop the paste step.** I edit files in
this workspace, you download the changed ones and drop them into your
local folder. Rojo picks them up instantly and syncs to Studio. Same as
today, minus the per-file Studio pasting.

Either way the big win is the same: **Studio stops being where code
lives.** It becomes just the place you press Play.
