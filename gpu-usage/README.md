# GPU Usage

A [Noctalia](https://noctalia.dev) v5 bar widget that shows **GPU VRAM usage** as a
compact label and, on hover, a **sorted list of the processes consuming VRAM**
(nvtop-style). NVIDIA only, via `nvidia-smi`.

![category: system](https://img.shields.io/badge/category-system-blue)
![api: 9](https://img.shields.io/badge/plugin%20api-9-green)

---

## Plugin

| | |
| --- | --- |
| **Id** | `noosxe/gpu-usage` |
| **Entries** | `noosxe/gpu-usage:gpu` (bar widget), `noosxe/gpu-usage:collector` (service) |
| **Requirements** | `nvidia-smi` (NVIDIA driver) |
| **License** | MIT |

## Installation

Requires Noctalia **v5** and an NVIDIA GPU with `nvidia-smi`. Add this repository as a plugin
source, then enable the plugin:

```sh
# 1) Add the source (once)
noctalia msg plugins source add noosxe git https://github.com/noosxe/noctalia-plugin-gpu-usage

# 2) Fetch + enable
noctalia msg plugins enable noosxe/gpu-usage
```

Or from the GUI: **Settings → Plugins → Add source**, paste the URL above, then toggle
**GPU Usage** on. Private/SSH clones need a working credential helper or SSH agent.

## Usage

Add the widget to a bar and reload:

```toml
[widget.gpu]
type = "noosxe/gpu-usage:gpu"

[bar.main]
end = [ "…", "gpu" ]
```

```sh
noctalia msg config-reload
```

The bar shows VRAM used, e.g. `11.6 / 24.0 GB` with a thin usage bar. **Hover** the
widget for a per-process breakdown, largest first:

```
NVIDIA GeForce RTX 4090            24% · 48°C · 34W
python (1786920)                   7.4 GB
Hyprland (15009)                   1.2 GB
ghostty (24188)                    0.3 GB
…
(other)                            1.2 GB
```

The `(other)` row is VRAM used by the driver/contexts that `nvidia-smi` cannot
attribute to a single process, so the list reconciles with the total.

## How it works

A background `[[service]]` polls a single `nvidia-smi` command every few seconds:

- `nvidia-smi --query-gpu=…` for totals, utilization, temperature and power;
- `nvidia-smi pmon -c 1 -s m` for **all** processes with framebuffer VRAM
  (graphics **and** compute — `--query-compute-apps` would miss the compositor,
  terminal, browser, …).

Zero-VRAM processes are hidden; the rest are merged by PID and sorted by VRAM
descending. Results publish to `noctalia.state` and the widget re-renders.

## Settings

All settings live in **Settings → Plugins → GPU Usage** (gear) and the bar
widget's own settings. Key ones:

| Setting | Default | Purpose |
| --- | --- | --- |
| `refresh_seconds` | 3 | poll cadence |
| `gpu_index` | 0 | which NVIDIA GPU (0-based) |
| `unit` | `gb` | `gb` (GiB labelled GB), `mib`, or `pct` |
| `show_total` | true | append `/ <total>` to the label |
| `glyph` | `cpu` | leading icon (Tabler name) |
| `tooltip_top_n` | 8 | max processes in the hover tooltip |
| `show_overhead_row` | true | show the `(other)` reconciliation row |
| `threshold_warning` / `threshold_critical` | 70 / 90 | % used → warning/critical color |

## IPC

The service accepts a manual-refresh event (handy for testing):

```sh
noctalia msg plugin noosxe/gpu-usage:collector all refresh
```

## Notes

- NVIDIA only in v1. AMD/Intel GPUs expose VRAM totals via sysfs but no
  per-process accounting, so they are not shown.
- `nvidia-smi` reports memory in MiB; `unit = gb` displays GiB labelled "GB"
  (the conventional VRAM unit).
- No files are written; state is in-memory only.
