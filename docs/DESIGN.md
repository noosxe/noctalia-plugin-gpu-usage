# GPU Usage — Noctalia v5 Bar Widget Plugin · Design

> **Status:** DECISIONS LOCKED — v1 scope agreed (see §20). Ready for **Step 0** / implementation on your go-ahead.
> **Target host:** Noctalia **5.0.0** (Nix), plugin API level **9**.
> **Plugin id:** `noosxe/gpu-usage`
> **Scope of this doc:** everything needed to make implementation mechanical and reviewable. Nothing here is a TODO for "later" — every behavior, format, and edge case is decided. Deferred items live explicitly in §2 (Future).

---

## 0. How to review this

- If you only have 2 minutes: read **§1 Goal**, **§3 Feasibility** (esp. the pmon discovery), **§12 Tooltip design**, and **§20 Resolved Decisions**.
- All API claims are grounded in the **official v5 docs** (`docs.noctalia.dev/v5/plugins/development/`) and the authoritative type defs `noctalia.d.luau`. See **§22 References**.

---

## 1. Goal

A Noctalia v5 **bar widget** that:

1. Shows **GPU VRAM usage in GB** as a compact label (e.g. `11.6 / 24 GB`).
2. On **hover**, shows a **tooltip with a sorted list of processes consuming VRAM** (nvtop-style): process name, and its VRAM, largest first.
3. Is driven by a background **service** that polls `nvidia-smi` and publishes data to the widget via `noctalia.state`.
4. Degrades gracefully when `nvidia-smi` is missing or fails.

**Inspiration:** `nvtop`'s per-process VRAM view.

**v1 has no click interaction and no panel** — the widget only renders + shows a hover tooltip. (See §20 #2.)

---

## 2. Non-goals (v1) and future

**v1 (this design):**
- NVIDIA GPUs only, via `nvidia-smi` (already installed on the target host — RTX 4090).
- Hover tooltip = sorted process list.
- One GPU displayed per widget instance (selectable by index; multi-GPU NVIDIA supported via setting).
- **No** click handlers and **no** panel — purely render + hover.

**Explicitly out of v1 (future work, documented so we don't design ourselves into a corner):**
- A click-to-open detail **panel** (full process list, history graph, etc.). Designed in outline in §13 so the state schema already supports it; just not built in v1.
- **AMD/Intel GPU VRAM.** The host also has an AMD iGPU; `/sys/class/drm/card*/device/mem_info_vram_*` gives **totals only, no per-process accounting**. NVIDIA-only for v1.
- Kill-process actions.
- VRAM history graph / sparkline.
- Full process-name resolution beyond `pmon`'s truncated names.
- NVML library binding (we shell out to `nvidia-smi`; no Python/`pynvml` dependency).

---

## 3. Feasibility (confirmed against official v5 docs + the live host)

**Yes — and the host makes it easy.** Confirmed on the live machine:

```
01:00.0 NVIDIA Corporation AD102 [GeForce RTX 4090]   ← target
0d:00.0 AMD/ATI Granite Ridge [Radeon Graphics]        ← iGPU, out of v1 scope
nvidia-smi 595.84 present; nvtop 3.3.2 present
```

### 3.1 The data source choice (important)

Two `nvidia-smi` queries were compared on the live host. **They are not equivalent:**

| Query | What it lists | Live result |
|---|---|---|
| `nvidia-smi --query-compute-apps=pid,process_name,used_memory` | only **compute** contexts | 2 rows (python 7538 MB, one steamwebhelper) |
| `nvidia-smi pmon -c 1 -s m` | **all** processes (graphics **and** compute) with framebuffer MB | 14 rows (Hyprland 1220, ghostty 481, materialgram 620, zen-beta 234, …) |

`--query-compute-apps` silently **misses ~3 GB of attributed VRAM** (the compositor, terminal, browser, etc. are all "graphics" contexts). For an nvtop-style view, **`pmon` is the correct source.** It also runs in **~26 ms** (memory-only mode skips the 1-second utilization sampling delay).

➡ **v1 uses `pmon` for the process list.** Totals/util/temp/power come from `--query-gpu` (clean CSV). See §6.

### 3.2 The API supports the pattern (official docs)

- `[[service]]` + `[[widget]]` entries — *manifest doc*.
- `noctalia.runAsync(cmd, cb)` → `cb({exitCode, stdout, stderr, …})` — *runtime-api doc*.
- `noctalia.state.set/get/watch` — service publishes, widget watches — *runtime-api doc*.
- `barWidget.render(ui.tree)` for composite content; `barWidget.setTooltip(...)` for hover — *entries + declarative-ui docs*.
- `noctalia.commandExists("nvidia-smi")`, `noctalia.getConfig(key)`, `noctalia.setUpdateInterval(ms)` — *runtime-api doc*.

The only runtime unknown is whether `setTooltip` renders an **array of `{key,value}` rows** as a two-column list (the type defs permit it; the prose docs only document the string form). This is fully de-risked by a **3-tier tooltip fallback** (§12) and a **Step-0 spike** in the impl plan (§21). Hover-with-a-list is achievable no matter what.

---

## 4. System context

- **Host:** single NVIDIA RTX 4090 (24 GB) + AMD iGPU. Nix-managed Noctalia 5.0.0, started by a user systemd unit.
- **Active config:** `~/.config/noctalia/config.toml` is a **read-only symlink into the Nix store** (Home-Manager managed). ⇒ Placing a new widget on the bar requires a **Home-Manager rebuild**. **The user manages the HM/noctalia config themselves** (§20 #3) — this is a dev-loop note, not something the plugin has to handle.
- `nvidia-smi` is on `PATH` (`/run/current-system/sw/bin/nvidia-smi`).
- Plugins are trusted, unsandboxed Luau (per the community-plugins README) — shelling out to `nvidia-smi` is expected and fine.

---

## 5. Architecture & data flow

```
                ┌─────────────────────────── service.luau ([[service]]) ──┐
                │  poll loop (update)                                       │
                │   noctalia.commandExists("nvidia-smi")?                   │
                │   noctalia.runAsync(COMBINED_CMD, onResult)               │
                │       parse stdout (CSV gpus + pmon procs)                │
                │       aggregate by GPU index, merge pids, drop fb==0,     │
                │       sort procs by fb desc                               │
                │       noctalia.state.set("gpu_snapshot", snapshot)        │
                └──────────────────────────┬────────────────────────────────┘
                                           │ noctalia.state (in-memory, per-plugin)
                                           ▼
                ┌────────────────────────── widget.luau ([[widget]]) ──────┐
                │  noctalia.state.watch("gpu_snapshot", render)             │
                │   render(): barWidget.render(ui.row{ glyph, label, prog })│
                │            barWidget.setTooltip(tooltipRows)              │
                │   (no click handlers in v1)                               │
                └───────────────────────────────────────────────────────────┘

   ┌──────────────── (FUTURE, not v1) panel.luau ([[panel]]) ─────────────┐
   │  full process list in ui.scroll, totals + util/power …  opened later │
   │  via noctalia.togglePanel("noosxe/gpu-usage:details")                │
   └───────────────────────────────────────────────────────────────────────┘
```

**Why a service** (not polling inside the widget): matches the canonical pattern (`mini-docker`, `drive-health`), keeps subprocess ownership in one place, and lets the future panel share the same data without double-spawning `nvidia-smi`. The widget stays pure presentation.

---

## 6. Data sources

### 6.1 The single combined poll command

One subprocess, atomic snapshot (totals + procs from the same instant):

```sh
nvidia-smi --query-gpu=index,uuid,name,memory.total,memory.used,memory.free,utilization.gpu,utilization.memory,temperature.gpu,power.draw --format=csv,noheader,nounits; printf '\n__PMON__\n'; nvidia-smi pmon -c 1 -s m
```

### 6.2 Sample output (from the live host)

```
0, GPU-9034940e-…, NVIDIA GeForce RTX 4090, 24564, 11880, 12200, 62, 48, 49, 32.97
<__PMON__>
# gpu         pid   type     fb   ccpm    command 
# Idx           #    C/G     MB     MB    name 
    0      15009     G   1220      0    Hyprland       
    0      24188     G    481      0    ghostty        
    0     1786920     C   7538      0    python         
    0     2541019   C+G     14      0    steamwebhelper 
    … (14 rows)
```

### 6.3 Parsing rules

- **Section 1 (GPUs):** lines before `__PMON__`. Each is CSV `index, uuid, name, totalMib, usedMib, freeMib, utilGpu, utilMem, tempC, powerW`. Split on `,`, trim each field. Numeric fields via `tonumber`.
- **Section 2 (processes):** lines after `__PMON__`. Skip lines starting with `#` and blanks. Remaining columns (memory-only `-s m`): `gpu pid type fb ccpm command…`. Parse with the pattern `^%s*(%d+)%s+(%d+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(.*)$` → `gpuIndex, pid, type, fb, ccpm, cmd`. `fb` may be `-` → treat as `0`. `cmd` = process name (trim trailing whitespace; `pmon` already shows the basename, truncated to ~15 chars).
- **Aggregate per GPU index:** group process rows by `gpuIndex`. Within a group, **merge rows that share a `pid`** (sum `fbMib`; type priority `C+G > C > G`). **Drop any process whose merged `fbMib == 0`** (zero-VRAM processes are hidden — §20 #6). Sort the group by `fbMib` **descending**.
- **Units:** every `nvidia-smi` memory figure is in **MiB** (despite the "MB" label). Convert to GiB = `MiB / 1024` for display. See §16.

### 6.4 Attributed vs total reconciliation (important, documented honestly)

`--query-gpu memory.used` (total used) generally **exceeds** the sum of per-process `fb` from `pmon`. On the live host: used **11880 MiB** vs attributed sum **~10799 MiB** → **~1081 MiB unattributed** (driver/context, page tables, reserved, GPU allocator pools). This is expected and normal.

- **Label** shows the **total used** (matches what `nvidia-smi` and nvtop's top bar show).
- **Tooltip** shows attributed processes (fb > 0); an optional final **`(other / overhead)`** row shows `usedMib − sum(fb)` so the numbers reconcile. Setting `show_overhead_row` (default **on**). The value is clamped to `≥ 0`.

---

## 7. State schema

Published by the service under the single key **`gpu_snapshot`**. Plain data only (no functions — `noctalia.state` copies values across entries). The shape is designed to also feed a future panel unchanged:

```lua
{
  available   = true,          -- nvidia-smi present AND last poll succeeded
  loading     = false,         -- true until first successful poll
  error       = "",            -- human-readable when not available
  updatedAt   = 1691234567,    -- unix seconds of last successful poll
  revision    = 42,            -- bumped on every publish (change detection)
  gpus = {                     -- 1-based Luau array; one entry per NVIDIA GPU
    {
      index        = 0,        -- nvidia 0-based index (== pmon gpu column)
      uuid         = "GPU-9034940e-…",
      name         = "NVIDIA GeForce RTX 4090",
      totalMib     = 24564,
      usedMib      = 11880,
      freeMib      = 12200,
      utilPct      = 62,       -- SM utilization %
      memUtilPct   = 48,       -- memory controller utilization %
      tempC        = 49,
      powerW       = 32.97,
      processes    = {         -- sorted fbMib desc; pid-merged; zero-VRAM dropped
        { pid = 1786920, name = "python",        fbMib = 7538, type = "C"   },
        { pid =  15009, name = "Hyprland",       fbMib = 1220, type = "G"   },
        { pid =  24188, name = "ghostty",        fbMib =  481, type = "G"   },
        …
      },
      attributedMib = 10799,   -- sum of processes[].fbMib
      overheadMib   = 1081,    -- max(0, usedMib - attributedMib)
    },
    …
  },
}
```

The widget selects `snapshot.gpus[gpu_index + 1]` (Luau 1-based ↔ nvidia 0-based).

---

## 8. Entries & manifest

Two entries in v1 (widget + service). Full `plugin.toml`:

```toml
id           = "noosxe/gpu-usage"
name         = "GPU Usage"
version      = "0.1.0"
plugin_api   = 9
author       = "noosxe"
license      = "MIT"
icon         = "cpu"
description  = "GPU VRAM usage as a bar label with a hover tooltip of per-process VRAM (nvtop-style), via nvidia-smi."
tags         = ["bar", "service", "system", "hardware", "monitoring", "utility"]
dependencies = ["nvidia-smi"]

# ── plugin-level settings (shared by service + widget), edited in Settings → Plugins ──
[[setting]]
key             = "refresh_seconds"
type            = "int"
label_key       = "settings.refresh_seconds.label"
description_key = "settings.refresh_seconds.description"
default         = 3
min             = 1
max             = 60

[[setting]]
key             = "gpu_index"
type            = "int"
label_key       = "settings.gpu_index.label"
description_key = "settings.gpu_index.description"
default         = 0
min             = 0

# ── bar widget ──
[[widget]]
id    = "gpu"
entry = "widget.luau"

  [[widget.setting]]
  key             = "unit"
  type            = "select"
  label_key       = "settings.unit.label"
  description_key = "settings.unit.description"
  default         = "gb"
  options = [
    { value = "gb",  label_key = "settings.unit.options.gb"  },
    { value = "mib", label_key = "settings.unit.options.mib" },
    { value = "pct", label_key = "settings.unit.options.pct" },
  ]

  [[widget.setting]]
  key             = "decimals"
  type            = "int"
  label_key       = "settings.decimals.label"
  description_key = "settings.decimals.description"
  default         = 1
  min             = 0
  max             = 2

  [[widget.setting]]
  key             = "show_total"
  type            = "bool"
  label_key       = "settings.show_total.label"
  description_key = "settings.show_total.description"
  default         = true

  [[widget.setting]]
  key             = "show_glyph"
  type            = "bool"
  label_key       = "settings.show_glyph.label"
  description_key = "settings.show_glyph.description"
  default         = true

  [[widget.setting]]
  key             = "glyph"
  type            = "glyph"
  label_key       = "settings.glyph.label"
  description_key = "settings.glyph.description"
  default         = "cpu"

  [[widget.setting]]
  key             = "tooltip_top_n"
  type            = "int"
  label_key       = "settings.tooltip_top_n.label"
  description_key = "settings.tooltip_top_n.description"
  default         = 8
  min             = 1
  max             = 30
  advanced        = true

  [[widget.setting]]
  key             = "show_overhead_row"
  type            = "bool"
  label_key       = "settings.show_overhead_row.label"
  description_key = "settings.show_overhead_row.description"
  default         = true
  advanced        = true

  [[widget.setting]]
  key             = "show_util_in_tooltip"
  type            = "bool"
  label_key       = "settings.show_util_in_tooltip.label"
  description_key = "settings.show_util_in_tooltip.description"
  default         = true
  advanced        = true

  [[widget.setting]]
  key             = "threshold_warning"
  type            = "int"
  label_key       = "settings.threshold_warning.label"
  description_key = "settings.threshold_warning.description"
  default         = 70
  min             = 0
  max             = 100
  advanced        = true

  [[widget.setting]]
  key             = "threshold_critical"
  type            = "int"
  label_key       = "settings.threshold_critical.label"
  description_key = "settings.threshold_critical.description"
  default         = 90
  min             = 0
  max             = 100
  advanced        = true

# ── background collector ──
[[service]]
id    = "collector"
entry = "service.luau"

# NOTE: a [[panel]] entry ("details") is intentionally ABSENT in v1 — no click UI.
#       See §13 for the future design; the state schema in §7 already supports it.
```

> `icon = "cpu"` because the bundled Tabler set has **no `gpu` icon**; closest semantic options are `cpu`, `video`, `device-tv`, `server-bolt`. Default `cpu`; user-overridable via the `glyph` widget setting (§20 #6).

---

## 9. Settings catalog (summary)

| Key | Scope | Type | Default | Purpose |
|---|---|---|---|---|
| `refresh_seconds` | plugin | int 1–60 | 3 | poll cadence |
| `gpu_index` | plugin | int ≥0 | 0 | which NVIDIA GPU the widget shows |
| `unit` | widget | select gb/mib/pct | gb | label/tooltip unit (`gb` = GiB labelled "GB") |
| `decimals` | widget | int 0–2 | 1 | decimal places for gb/mib |
| `show_total` | widget | bool | true | show `/ <total>` in the label |
| `show_glyph` | widget | bool | true | show the leading glyph |
| `glyph` | widget | glyph | cpu | glyph name |
| `tooltip_top_n` | widget | int 1–30 | 8 *(adv)* | max process rows in the tooltip |
| `show_overhead_row` | widget | bool | true *(adv)* | show the `(other / overhead)` reconciliation row |
| `show_util_in_tooltip` | widget | bool | true *(adv)* | header row with util%/temp/power |
| `threshold_warning` | widget | int 0–100 | 70 *(adv)* | % used → warning color |
| `threshold_critical` | widget | int 0–100 | 90 *(adv)* | % used → critical color |

*(adv) = `advanced = true` (hidden behind "show advanced").*

**All remain configurable in v1** — the manifest doc confirms v5 supports every type used here (`int`, `select`, `bool`, `glyph`), so nothing is deferred (§20 #5).

**Scope rationale (from manifest doc):** `refresh_seconds`/`gpu_index` are plugin-level because the **service** needs them. The rest are widget presentation → widget-entry settings. Setting changes rebuild the widget automatically; the service adapts via `onConfigChanged` (no restart — see §10).

---

## 10. Service design (`service.luau`)

**Lifecycle & polling:**

- **Top-level (runs once at load):** build the initial snapshot `{loading=true}`; `noctalia.state.set("gpu_snapshot", snapshot)`; read `refresh_seconds`; `noctalia.setUpdateInterval(refreshMs)`.
- **`update()`** (called every interval):
  1. If `busy` (previous poll still in flight) → **skip** this tick (prevents overlap).
  2. If `not noctalia.commandExists("nvidia-smi")` → publish `{available=false, error=tr("error.no_nvidia_smi")}` and return.
  3. `busy = true`; `noctalia.runAsync(COMBINED_CMD, onResult, 8000)` (8s timeout; `pmon` normally ~26 ms).
- **`onResult(r)`** (the async callback):
  - If `r.exitCode ~= 0` or stdout empty → publish `{available=false, error=r.stderr or tr("error.smi_failed")}`, `busy=false`, return.
  - Else parse (§6.3), build the `gpus` array, compute `attributedMib`/`overheadMib`, publish snapshot with `available=true`, `loading=false`, `updatedAt=now`, `revision += 1`; `busy=false`.
  - Wrap parse in `pcall`; on parse error, log via `noctalia.log` and publish `{available=false, error=tr("error.parse")}` (never crash the service).
- **`onConfigChanged()`** (defined → service is **not** restarted on setting change): re-read `refresh_seconds`, call `noctalia.setUpdateInterval(refreshMs)`. (`noctalia.state` survives anyway, but avoiding restart keeps the poll cadence seamless.)
- **`onExit(_signal)`**: no-op (the `pmon -c 1` subprocess exits in ~26 ms on its own; nothing to clean up).

**Polling guard rationale:** `pmon` is fast, but if a future host is slow we never want overlapping `nvidia-smi` calls. The `busy` flag + skip is cheap insurance.

---

## 11. Widget design (`widget.luau`)

**Init:** `local snapshot = noctalia.state.get("gpu_snapshot") or {loading=true}`; `noctalia.state.watch("gpu_snapshot", render)`; `noctalia.setUpdateInterval(1000)` (the widget ticks only to keep `loading`/time displays fresh; real data arrives via the watch). Render once at load.

**`render()`:**

1. Resolve the active GPU: `local gpu = snapshot.gpus and snapshot.gpus[(getConfig("gpu_index") or 0) + 1]`. If `nil` (index out of range, or no GPUs) → fall back to `gpus[1]`; if still nil, render the **unavailable** state.
2. Compute `usedPct = usedMib / totalMib` (0–1).
3. Build children for `barWidget.render(ui.row{…})`:
   - If `show_glyph`: `ui.glyph{ name=getConfig("glyph"), size=14, color=accent }`.
   - `ui.label{ text=formatLabel(gpu), fontWeight="bold", color=accent }`.
   - Container = `barWidget.isVertical() and ui.column or ui.row` (bar-thickness rule from declarative-ui doc).
   - If `not snapshot.available`: render a muted glyph + short error label (e.g. `tr("label.unavailable")`).
4. `barWidget.setTooltip(buildTooltip(gpu, snapshot))` (§12).

**`formatLabel(gpu)`** (see §16 for the full spec):
- `unit=gb`: `"11.6"` (+ ` / 24.0 GB` if `show_total`) → `"11.6 / 24.0 GB"` (or `"11.6 GB"`).
- `unit=mib`: `"11880"` (+ ` / 24564 MiB`).
- `unit=pct`: `"48%"` (`show_total` ignored).

**Color (`accent`)** by `usedPct`:
- `≥ threshold_critical%` → `"error"`
- `≥ threshold_warning%` → `"tertiary"`
- else → `"primary"`
- (Palette role tokens, so it tracks the active theme — declarative-ui doc.)

**Click handlers:** **none in v1.** `onClick`/`onRightClick`/`onMiddleClick` are simply not defined — the widget is render + hover only (§20 #2, #6). A future `onClick → noctalia.togglePanel(...)` is the obvious v1.1 addition once §13 is built.

---

## 12. Tooltip design (the hover process list) — 3-tier fallback

The requirement is **hover → sorted process list**. The type defs let `setTooltip` take `{ {key, value} }`; the prose docs only document the string form. We get hover-with-a-list **regardless** via this fallback chain, decided at **Step-0 spike** (§21):

**Tier 1 (preferred):** `barWidget.setTooltip(arrayOfRows)` where each row is `{ key = "<name> (<pid>)", value = "<vram>" }`. If the host renders these as a clean two-column list, use it.

**Tier 2 (if Tier 1 renders poorly):** `barWidget.setTooltip(multilineString)` — a single string with `\n` separators and manual right-alignment of the VRAM column. Still **hover**, still a list:

```
RTX 4090 · 62% · 49°C · 33W
python        7.4 GB
Hyprland      1.2 GB
ghostty       0.5 GB
materialgram  0.6 GB
…
(other)       1.1 GB
```

**Tier 3 (only if neither string nor rows render usefully — unlikely):** fall back to a single-string tooltip with just the totals summary (`Used 11.6 / 24 GB · 62%`); the full per-process list would then wait for the v1.1 panel. *(Hover is never lost — only the per-process detail degrades.)*

**Row construction (Tiers 1 & 2 share this logic):**
- Optional header row (if `show_util_in_tooltip`): `key = gpu.name`, `value = "<util>% · <temp>°C · <power>W"`.
- Top `tooltip_top_n` processes (all already have `fbMib > 0` — zero-VRAM processes are dropped in §6.3): `key = "<name> (<pid>)"`, `value = formatVRAM(proc.fbMib)`.
- If `show_overhead_row` and `overheadMib > 0`: final row `key = tr("tooltip.other")` (e.g. `"(other)"`), `value = formatVRAM(overheadMib)`.
- If **no processes** (all dropped / none) and not loading: a single info row `tr("tooltip.no_processes")`.
- If `loading` (first poll pending): `tr("tooltip.loading")`.
- If `not available`: the error string.

`formatVRAM(mib)` mirrors `formatLabel`'s unit: `gb`→`7.4 GB`, `mib`→`7538 MiB`, `pct`→`31%` (of total).

---

## 13. Panel — FUTURE (not v1)

Kept as an outline so the §7 state schema already supports it; **not built in v1** (§20 #2). When it lands (v1.1+):

- `[[panel]] id = "details" entry = "panel.luau" width = 420 height = 460 placement = "floating" position = "auto" open_near_click = true`.
- Widget gains `onClick() → noctalia.togglePanel("noosxe/gpu-usage:details")`.
- `onOpen(context)`: read snapshot, `panel.render(tree)`.
- Tree: header (gpu.name + `<used>/<total>` + util/temp/power subline), then `ui.scroll` of **all** processes: `ui.row{ glyph(type), label(name), label(pid, muted), label(value) }`, sorted desc, `key = tostring(pid)`.
- Out of even v1.1: kill buttons (would need confirm + `noctalia.runAsync("kill -TERM <pid>")`).
- Panels are **click-to-open**, never hover — so hover richness always comes from the §12 tooltip, not the panel.

---

## 14. Error handling & degraded states

| Situation | Detection | Widget shows | Tooltip |
|---|---|---|---|
| `nvidia-smi` not on PATH | `noctalia.commandExists` | muted glyph + `tr("label.unavailable")` | `tr("error.no_nvidia_smi")` |
| `nvidia-smi` exits ≠0 / empty | `r.exitCode ~= 0` | same | `r.stderr` or `tr("error.smi_failed")` |
| Parse failure (unexpected output) | `pcall` around parse | same | `tr("error.parse")`; full detail in `noctalia.log` |
| No NVIDIA GPU at all | `#gpus == 0` after a successful poll | same | `tr("error.no_gpu")` |
| `gpu_index` out of range | `gpus[idx] == nil` | fall back to `gpus[1]`; if none, unavailable | — |
| First poll not yet back | `snapshot.loading` | glyph + `tr("label.loading")` | `tr("tooltip.loading")` |
| No processes using VRAM | `#processes == 0` | normal label | single `tr("tooltip.no_processes")` row |

The service **never crashes** on bad data (all parsing under `pcall`); it always publishes a coherent snapshot.

---

## 15. Edge cases

- **Same pid in multiple pmon rows** (e.g. a process with both G and C contexts) → merge: sum `fbMib`, type = highest priority `C+G > C > G`.
- **`fb` is `-` or `0`** → process is **dropped** (zero-VRAM processes are hidden — §20 #6). They contribute 0 to `attributedMib`, so the overhead reconciliation is unaffected.
- **pmon truncates names to ~15 chars** (e.g. `renderD129 --cr`) → used as-is in v1. Full-name resolution via `/proc/<pid>/comm` or `/proc/<pid>/cmdline` is a documented future enhancement (`noctalia.readFile`).
- **Very long process list** → tooltip caps at `tooltip_top_n` (sorted, so the largest are always shown); the future panel shows all in a scroll.
- **Dual/multi NVIDIA GPU** → all collected; widget picks `gpu_index`. Summing across GPUs for a single label would be misleading, so v1 shows one GPU per widget instance. Two instances can show two GPUs (manifest supports multiple `[widget.<name>]` with the same `type`).
- **AMD iGPU** → not visible to `nvidia-smi`; ignored in v1 (§2).
- **Poll slower than `refresh_seconds`** → `busy` guard skips overlapping ticks.
- **Config value type mismatch** → coerce defensively (`tonumber`, defaults) — never read an undeclared key (the docs say it logs a warning and returns nil).

---

## 16. Units & formatting spec

- All `nvidia-smi` memory values are **MiB**. 1 GiB = 1024 MiB.
- **`unit = "gb"`** (default): display **GiB**, labelled `GB` (the common VRAM convention; a "24 GB" 4090 = 24564 MiB = 23.99 GiB). `decimals` decimal places. Examples: `11.6 GB`, `7.4 GB`.
  - Label with `show_total`: `11.6 / 24.0 GB`.
- **`unit = "mib"`**: raw MiB, no division. `11880 / 24564 MiB`.
- **`unit = "pct"`**: `round(usedMib/totalMib*100)` `%`. `48%`. (`show_total` ignored.)
- Process/overhead values follow the same `unit`/`decimals`.
- Helper `fmt(mib, unit, decimals)` is the single source for all number formatting.

---

## 17. File layout

```
gpu-usage/
  plugin.toml          # §8
  service.luau         # §10  (collector)
  widget.luau          # §11  (bar label + tooltip)
  translations/
    en.json            # §18
  README.md            # public plugin page (follows official README_TEMPLATE)
  thumbnail.webp       # 960×540, via the official thumbnail generator
```

*(A future `panel.luau` would be added here when §13 is built — not in v1.)*

---

## 18. Translations (`translations/en.json`) — keys used above

```json
{
  "title": "GPU Usage",
  "label.loading": "…",
  "label.unavailable": "nvidia-smi",

  "tooltip.loading": "Collecting GPU stats…",
  "tooltip.no_processes": "No processes using VRAM",
  "tooltip.other": "(other)",

  "error.no_nvidia_smi": "nvidia-smi not found on PATH",
  "error.smi_failed": "nvidia-smi failed to run",
  "error.parse": "Could not parse nvidia-smi output",
  "error.no_gpu": "No NVIDIA GPU detected",

  "settings.refresh_seconds.label": "Refresh seconds",
  "settings.refresh_seconds.description": "How often the service polls nvidia-smi.",
  "settings.gpu_index.label": "GPU index",
  "settings.gpu_index.description": "Which NVIDIA GPU to display (0-based, as shown by nvidia-smi).",
  "settings.unit.label": "Unit",
  "settings.unit.description": "How VRAM amounts are displayed.",
  "settings.unit.options.gb": "GB",
  "settings.unit.options.mib": "MiB",
  "settings.unit.options.pct": "Percent",
  "settings.decimals.label": "Decimals",
  "settings.decimals.description": "Decimal places for GB / MiB values.",
  "settings.show_total.label": "Show total",
  "settings.show_total.description": "Append the GPU's total VRAM to the label.",
  "settings.show_glyph.label": "Show glyph",
  "settings.show_glyph.description": "Show a leading icon in the bar.",
  "settings.glyph.label": "Glyph",
  "settings.glyph.description": "Tabler icon name shown in the bar.",
  "settings.tooltip_top_n.label": "Tooltip process limit",
  "settings.tooltip_top_n.description": "Maximum number of processes listed in the hover tooltip.",
  "settings.show_overhead_row.label": "Show overhead row",
  "settings.show_overhead_row.description": "Show unattributed VRAM (driver/context) as a final tooltip row.",
  "settings.show_util_in_tooltip.label": "Show GPU stats in tooltip",
  "settings.show_util_in_tooltip.description": "Show utilization, temperature and power as a tooltip header row.",
  "settings.threshold_warning.label": "Warning threshold %",
  "settings.threshold_warning.description": "Used-VRAM percent at which the label turns warning color.",
  "settings.threshold_critical.label": "Critical threshold %",
  "settings.threshold_critical.description": "Used-VRAM percent at which the label turns critical color."
}
```

---

## 19. Dev & test workflow

**Install the plugin from this checkout (runtime, no rebuild):**
```sh
noctalia msg plugins source add dev path /home/mechsoull/Projects/noctalia-plugin-gpu-usage
noctalia msg plugins enable noosxe/gpu-usage
```
`.luau` edits **hot-reload**; manifest changes apply on the next `config-reload`.

**Placing the widget on the bar:** add to your Noctalia config (Home-Manager managed — **you handle this** per §20 #3):
```toml
[widget.gpu]
type = "noosxe/gpu-usage:gpu"   # full entry id: author/plugin:widget-id

[bar.main]
end = [ …, "gpu" ]              # append the widget name to start/center/end
```
then apply via your usual HM rebuild + `noctalia msg config-reload`. The service runs and populates `noctalia.state` as soon as the plugin is enabled, but the widget only renders once it's placed on a bar.

**Logs:** `~/.cache/noctalia/noctalia.log` (service `noctalia.log(...)` lines land here). Watch with `tail -f`.

**Verify data quickly (no UI):** the combined command in §6.1 should print one CSV line + a `__PMON__` section; the parser must turn that into exactly the §7 shape (with zero-VRAM processes dropped).

---

## 20. Resolved Decisions

1. **AMD iGPU scope** → **NVIDIA-only in v1.** (AMD has no per-process VRAM; deferred.)
2. **Click / panel in v1** → **None.** No panel, no click handlers — widget is render + hover only. Panel is a future outline (§13).
3. **Home-Manager config** → **User-managed.** The plugin doesn't touch it; the user adds `[widget.gpu]` and the bar entry themselves (§19).
4. **Author handle** → **`noosxe`** → plugin id `noosxe/gpu-usage`, directory `gpu-usage`.
5. **Configurable defaults** → **All remain configurable settings in v1.** v5 supports every setting type used here (`int`, `select`, `bool`, `glyph` — confirmed in the manifest doc), so nothing is deferred. Defaults: `refresh_seconds=3`, `tooltip_top_n=8`, `unit=gb` (GiB labelled "GB"), thresholds 70/90.
   - *(Interpretation note: I read "(not in v1)" as "drop any setting v5 can't express". Since v5 expresses all of them, none drop. If you actually meant "defer some advanced settings to v2", say which and I'll trim.)*
6. **Zero-VRAM processes** → **Hidden** (dropped in aggregation, §6.3).
   **Click handlers** → **No-op / absent** for all buttons in v1 (§11).
   **Default glyph** → **`cpu`** (no `gpu` icon in the Tabler set); user-overridable via the `glyph` setting.

---

## 21. Implementation plan *(starts on your go-ahead; Step 0 first)*

- **Step 0 (de-risk, ~5 min):** scaffold a throwaway 3-line widget that calls `barWidget.setTooltip({{key="a",value="1"},{key="b",value="2"}})` and confirm rendering. Picks tooltip Tier 1 vs Tier 2 (§12). *This is design validation, not feature work — I can run it before you green-light the rest if you want.*
- **Step 1:** `plugin.toml` (§8) + `translations/en.json` (§18) + empty `service.luau`/`widget.luau`; add path source + enable; confirm it loads and logs.
- **Step 2:** `service.luau` — combined command, CSV+pmon parser under `pcall`, pid-merge + zero-VRAM drop + sort, state publish (§6, §7, §10). Verify via log + `noctalia.state` in the widget.
- **Step 3:** `widget.luau` — label + color (§11, §16). Place on bar (you do the HM change). Confirm live numbers.
- **Step 4:** tooltip (Tier chosen in Step 0) with top-N + overhead + header (§12). Confirm hover list sorts and reconciles.
- **Step 5:** error/degraded states (§14), edge cases (§15), `onConfigChanged`.
- **Step 6:** README (per official template), `thumbnail.webp`, polish, then decide whether to PR to `noctalia-dev/community-plugins`.

*(Panel / click interaction is deliberately absent from this plan — it's §13, future.)*

Each step ends in a verifiable state; nothing is left half-done.

---

## 22. References

- Official v5 docs (read via `web-reader`, all confirmed present):
  - Development overview: `https://docs.noctalia.dev/v5/plugins/development/`
  - Manifest & settings: `…/development/manifest/`
  - Entry scripts (lifecycle per entry kind): `…/development/entries/`
  - Runtime API (`runAsync`, `state`, `getConfig`, `commandExists`…): `…/development/runtime-api/`
  - Declarative UI (`ui.*`, tooltips, `barWidget.render`): `…/development/declarative-ui/`
  - Workflow: `…/development/workflow/`
- Type definitions (single source of truth for the API): `noctalia.d.luau` in `noctalia-dev/official-plugins`.
- Reference plugins (read from the host's cached `community-plugins` clone, confirmed v5 / `plugin_api = 9`): `mini-docker` (widget+service+panel+state pattern), `drive-health` (hardware monitoring analog).
- Data: `nvidia-smi --query-gpu` and `nvidia-smi pmon -c 1 -s m` (verified live on the RTX 4090).

---

## Appendix A — parsing sketches (Luau, illustrative — final form is impl)

```lua
local function trim(s) return (tostring(s or ""):gsub("^%s+",""):gsub("%s+$","")) end

-- Section 1: one CSV line per GPU
local function parseGpuLine(line)
  local f = {}
  for col in (line .. ","):gmatch("([^,]*),") do table.insert(f, trim(col)) end
  return {
    index      = tonumber(f[1]) or 0,
    uuid       = f[2] or "",
    name       = f[3] or "GPU",
    totalMib   = tonumber(f[4]) or 0,
    usedMib    = tonumber(f[5]) or 0,
    freeMib    = tonumber(f[6]) or 0,
    utilPct    = tonumber(f[7]) or 0,
    memUtilPct = tonumber(f[8]) or 0,
    tempC      = tonumber(f[9]) or 0,
    powerW     = tonumber(f[10]) or 0,
  }
end

-- Section 2: pmon data rows (skip '#' headers / blanks)
local function parsePmonRow(line)
  local gi, pid, typ, fb, _ccpm, cmd = line:match(
    "^%s*(%d+)%s+(%d+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(.*)$")
  if not gi then return nil end
  return { gpuIndex = tonumber(gi), pid = tonumber(pid), type = typ,
           fbMib = tonumber(fb) or 0, name = trim(cmd) }
end
```

## Appendix B — render sketch (Luau, illustrative)

```lua
local function accent(pct)
  if pct * 100 >= (getConfig("threshold_critical") or 90) then return "error"
  elseif pct * 100 >= (getConfig("threshold_warning") or 70) then return "tertiary"
  else return "primary" end
end

-- Tier 1 tooltip (see §12 for Tier 2 string form)
local function buildTooltipRows(gpu, snap)
  if not snap.available then return snap.error or tr("label.unavailable") end
  local rows = {}
  if getConfig("show_util_in_tooltip") ~= false then
    table.insert(rows, { key = gpu.name,
      value = string.format("%d%% · %d°C · %.0fW", gpu.utilPct, gpu.tempC, gpu.powerW) })
  end
  local n = tonumber(getConfig("tooltip_top_n")) or 8
  for i = 1, math.min(n, #gpu.processes) do      -- processes are already fbMib>0, sorted desc
    local p = gpu.processes[i]
    table.insert(rows, { key = p.name .. " (" .. p.pid .. ")", value = fmt(p.fbMib) })
  end
  if getConfig("show_overhead_row") ~= false and gpu.overheadMib > 0 then
    table.insert(rows, { key = tr("tooltip.other"), value = fmt(gpu.overheadMib) })
  end
  return rows
end
```
