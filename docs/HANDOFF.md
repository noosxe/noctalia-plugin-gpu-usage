# Handoff — noosxe/gpu-usage

> Active session context. **Read this first** when resuming work.
> Update it whenever a feature completes — before commit / push / opening a PR.
> Last updated: 2026-08-07

## Overall state

`noosxe/gpu-usage` **v1 is implemented and live** on the dev host (Nix, Noctalia 5.0.0,
NVIDIA RTX 4090). The bar widget shows VRAM as `X / Y GB`; hovering lists the top
VRAM-consuming processes (nvtop-style), collected via `nvidia-smi pmon`.

Validated green: `luau-lsp analyze` type-clean, `taplo` + `jq` valid, `stylua --check`
clean, and the parser proven against live `nvidia-smi` output.

The design is locked in [`DESIGN.md`](./DESIGN.md) (see §20 Resolved Decisions).
Workflow rules are in [`../AGENTS.md`](../AGENTS.md).

## Done — overall

- Flake dev shell (`nix develop`): luau, luau-lsp, stylua, taplo, jq. `.luaurc` +
  `.vscode/settings.json` load vendored `noctalia.d.luau`.
- `gpu-usage/` plugin complete: `plugin.toml` (2 plugin-level + 10 widget settings, **no
  panel**), `service.luau` (collector → `noctalia.state`), `widget.luau` (label + hover
  tooltip), `translations/en.json`.
- Parser validated standalone against real `nvidia-smi` output (scratch test in `/tmp`;
  all assertions pass).
- Plugin registered as a `path` source + enabled; **renders correctly on the bar**.

## Done — last session

- **Removed the usage-bar segment** (`show_progress` / `ui.progress`) per user request —
  the widget is now label-only; label color still tracks warning/critical thresholds.
  Removed from `widget.luau`, `plugin.toml`, `translations/en.json`, and re-synced every
  mention out of `DESIGN.md`. Re-validated all green.
- Added `AGENTS.md` (git + handoff workflow) and this `HANDOFF.md`.
- Expanded `.gitignore`; staged all files with `git add -A`.
- Added an **Installation** section to `gpu-usage/README.md` (remote git-source + `enable` commands; the root README's local-dev instructions are kept as-is).

## Next session

- **Tooltip usefulness review** (user-flagged, deferred): the user has concerns about the
  hover tooltip but hasn't detailed them yet. Likely candidates: truncated process names
  from `pmon` (e.g. `renderD129 --cr`), and clarity of the `(other)`/overhead row. **Wait
  for the user's specifics, then fix.**
- **Confirm tooltip Tier** — `widget.luau` currently uses `TOOLTIP_MODE = "rows"` (Tier 1,
  `{key,value}` rows). If rows render poorly on hover, switch to `"string"` (Tier 2,
  aligned multiline). User reports it renders fine so far, so likely keep "rows".
- **Polish for a community-plugins PR** (optional, when ready): generate `thumbnail.webp`
  (960×540 via the official generator), final README pass.
- **Promote the parser test** out of `/tmp` into a committed `tests/` dir with a fixture,
  so the parser has a permanent regression check.

## Open notes

- **Initial release on `main`** — first push establishes remote `main`; after that `main` is
  protected and all further work goes on branches per `AGENTS.md`.
- `noctalia.d.luau` is vendored + gitignored — re-fetch when the Noctalia plugin API
  changes.
- Home-Manager / bar config is **user-managed**.
