# AGENTS.md

Guidance for AI coding agents working in this repository. **Read this before doing anything.**

## What this repo is

`noctalia-plugin-gpu-usage` is the development tree for **`noosxe/gpu-usage`**, a
[Noctalia](https://noctalia.dev) **v5** bar-widget plugin. It shows GPU VRAM usage as a
label (`11.6 / 24 GB`) and, on hover, a tooltip listing the processes consuming VRAM
(nvtop-style). NVIDIA only, via `nvidia-smi`.

**Find detail in [`docs/DESIGN.md`](docs/DESIGN.md):**

- §1 Goal · §2 Non-goals (v1 vs future) · §20 Resolved Decisions — scope and choices.
- §3 Feasibility & §6 Data sources — why `nvidia-smi pmon` (not `--query-compute-apps`),
  the exact poll command, parsing rules, and the attributed-vs-total reconciliation.
- §7 State schema — the `gpu_snapshot` shape published over `noctalia.state`.
- §8 Manifest & §9 Settings — entries and every configurable setting.
- §10 Service · §11 Widget · §12 Tooltip — lifecycle and rendering.
- §14 / §15 — error states and edge cases.

**Active session context lives in [`docs/HANDOFF.md`](docs/HANDOFF.md) — read it first to resume work.**

## Layout

```
gpu-usage/                 # the plugin (id noosxe/gpu-usage; dir name matches the id segment)
  plugin.toml              # manifest + settings
  service.luau             # collector: nvidia-smi -> noctalia.state
  widget.luau              # bar label + hover tooltip
  translations/en.json
docs/
  DESIGN.md                # locked spec
  HANDOFF.md               # active session handoff (read first!)
flake.nix                  # dev shell (luau, luau-lsp, stylua, taplo, jq) + formatter
.luaurc, .vscode/          # Luau/LSP config (loads vendored noctalia.d.luau)
noctalia.d.luau            # vendored API type defs — GITIGNORED
```

## Dev environment

```sh
nix develop                # enter the shell (luau, luau-lsp, stylua, taplo, jq)

# checks (from repo root, inside the shell):
luau-lsp analyze --platform standard --definitions @noctalia=noctalia.d.luau gpu-usage
stylua --check gpu-usage                       # or: nix fmt gpu-usage
taplo check gpu-usage/plugin.toml
jq . gpu-usage/translations/en.json >/dev/null
```

Notes:

- Luau is **sandboxed** (no `io` / `os`). Use `noctalia.*` APIs — e.g.
  `noctalia.formatTime("%s")` for epoch seconds, not `os.time()`.
- `.luau` files **hot-reload** in a running Noctalia; `plugin.toml` changes need
  `noctalia msg config-reload`.
- Never edit `noctalia.d.luau` — it's vendored. Re-fetch it when the Noctalia plugin API
  changes: `curl -O https://raw.githubusercontent.com/noctalia-dev/official-plugins/main/noctalia.d.luau`

## Git workflow (follow strictly)

- **`main` is protected after the first push. All work happens on branches.**
- **Start from an up-to-date `main`:** `git switch main && git pull --ff-only` (or
  `git fetch` then fast-forward) before branching. Routine work uses short-lived
  branches; **big / long-running features** use a dedicated long-lived branch that is
  rebased onto `main` **only when the user asks**.
- **Branch names** follow conventional-commit style: `<type>/<short-scope>`, lowercase,
  hyphen-separated — e.g. `feat/vram-tooltip`, `fix/pmon-parse`, `docs/sync-design`,
  `refactor/widget-render`.
- **Commits** fully follow [Conventional Commits](https://www.conventionalcommits.org):
  `feat:` / `fix:` / `docs:` / `refactor:` / `chore:` / `test:`, optional `(scope)`,
  body, and `BREAKING CHANGE:` footer when relevant. One logical change per commit.
- **Only relevant changes in a commit.** Review `git status` and `git diff` before
  staging. Do **not** `git add -A` blindly — verify there are no unintended changes and
  that `.gitignore` is accurate (no secrets, no vendored/generated/unexpected files).
  `noctalia.d.luau` must stay ignored.
- **Stash, never discard.** To switch contexts, `git stash push -m "…"`. Never run
  `git checkout -- .`, `git reset --hard`, or `git clean -fd` without explicit user
  approval.
- **Pull requests** via the `gh` CLI:
  - If `gh` is **not installed or not authenticated**, **stop and report it** — do **not**
    attempt to install it or otherwise modify the user's system.
  - PRs are **squash-merged**, so the **PR title must be a valid Conventional Commit**
    (it becomes the squashed commit message).
  - **PR description** must be detailed: the **what** and **why**, a bulleted list of
    changes, and the exact **steps taken to test and verify** the change is functional
    (commands run, checks passed, any manual verification).
- **Force-pushing is forbidden**, with exactly one exception: use
  **`git push --force-with-lease`**, and **only when the user explicitly asks to rebase**
  a branch. Never force-push for any other reason.
- **Before opening a PR / finishing a feature:** update [`docs/HANDOFF.md`](docs/HANDOFF.md).

## Handoff workflow (keep agent context small & clean)

A single active handoff document lives at **`docs/HANDOFF.md`** so each session starts
from a compact, current picture instead of re-deriving everything.

- **Read `docs/HANDOFF.md` first** when resuming work.
- It records: overall project state, what's been done (overall + last session), and the
  concrete next steps for the next session.
- **Update it whenever a feature is complete** — before commit / push / opening a PR.
- Keep it concise and current. The goal is small, clean agent context (saves tokens,
  reduces confusion).

## Safety

- Noctalia plugins are **trusted, unsandboxed Luau** that run as the user. Be careful
  with any `noctalia.runAsync` shell command.
- Don't install or delete anything outside this repo without explicit approval.
- Don't modify the user's system, Nix config, or Noctalia config — the user manages
  Home-Manager and bar placement themselves.
