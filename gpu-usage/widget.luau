--!nonstrict
-- GPU Usage — bar widget.
-- Renders a VRAM-usage label (+ optional usage bar); hover tooltip lists the top
-- VRAM-consuming processes. Watches noctalia.state("gpu_snapshot") from the collector.
-- See docs/DESIGN.md (§11 widget, §12 tooltip, §16 formatting).

local STATE_KEY = "gpu_snapshot"
-- "rows" (Tier 1: {key,value} list) or "string" (Tier 2: aligned multiline).
-- Confirm the rendering on the bar at first run — DESIGN §12.
local TOOLTIP_MODE = "rows"

local snapshot = noctalia.state.get(STATE_KEY)
  or { available = false, loading = true, error = "", updatedAt = 0, revision = 0, gpus = {} }

-- ── config helpers ───────────────────────────────────────────────────────────
local function cfgStr(key, default)
  local v = noctalia.getConfig(key)
  if type(v) == "string" and v ~= "" then
    return v
  end
  return default
end

local function cfgInt(key, default)
  local n = tonumber(noctalia.getConfig(key))
  return n or default
end

local function cfgBool(key, default)
  local v = noctalia.getConfig(key)
  if type(v) == "boolean" then
    return v
  end
  if type(v) == "string" then
    return v == "true"
  end
  return default
end

-- ── formatting (DESIGN §16) ──────────────────────────────────────────────────
local function fmtNum(mib, unit, decimals)
  local pat = "%." .. tostring(decimals) .. "f"
  if unit == "mib" then
    return string.format(pat, mib)
  end
  return string.format(pat, mib / 1024) -- giB
end

local function unitSuffix(unit)
  return unit == "mib" and "MiB" or "GB"
end

local function fmtVal(mib, totalMib, unit, decimals)
  local pat = "%." .. tostring(decimals) .. "f"
  if unit == "pct" then
    local p = totalMib > 0 and (mib / totalMib * 100) or 0
    return string.format("%d%%", math.floor(p + 0.5))
  elseif unit == "mib" then
    return string.format(pat .. " MiB", mib)
  end
  return string.format(pat .. " GB", mib / 1024)
end

local function formatLabel(gpu)
  local unit = cfgStr("unit", "gb")
  local decimals = cfgInt("decimals", 1)
  if unit == "pct" then
    local p = gpu.totalMib > 0 and (gpu.usedMib / gpu.totalMib * 100) or 0
    return string.format("%d%%", math.floor(p + 0.5))
  end
  local used = fmtNum(gpu.usedMib, unit, decimals)
  if cfgBool("show_total", true) then
    return used .. " / " .. fmtNum(gpu.totalMib, unit, decimals) .. " " .. unitSuffix(unit)
  end
  return used .. " " .. unitSuffix(unit)
end

-- ── color by used-VRAM threshold ─────────────────────────────────────────────
local function accent(usedPct) -- 0..1
  local p100 = usedPct * 100
  if p100 >= cfgInt("threshold_critical", 90) then
    return "error"
  end
  if p100 >= cfgInt("threshold_warning", 70) then
    return "tertiary"
  end
  return "primary"
end

-- ── gpu selection ────────────────────────────────────────────────────────────
local function resolveGpu(snap)
  if not snap or type(snap.gpus) ~= "table" or #snap.gpus == 0 then
    return nil
  end
  local idx = cfgInt("gpu_index", 0) -- 0-based nvidia index → 1-based Luau
  return snap.gpus[idx + 1] or snap.gpus[1]
end

-- ── tooltip builders (DESIGN §12) ────────────────────────────────────────────
local function procLabel(p)
  return p.name .. " (" .. tostring(p.pid) .. ")"
end

local function buildTooltipRows(gpu, snap)
  if not snap.available then
    return snap.error ~= "" and snap.error or noctalia.tr("label.unavailable")
  end
  if snap.loading then
    return noctalia.tr("tooltip.loading")
  end
  local unit = cfgStr("unit", "gb")
  local decimals = cfgInt("decimals", 1)
  local rows = {}
  if cfgBool("show_util_in_tooltip", true) then
    table.insert(rows, {
      key = gpu.name,
      value = string.format("%d%% · %d°C · %.0fW", gpu.utilPct, gpu.tempC, gpu.powerW),
    })
  end
  local limit = cfgInt("tooltip_top_n", 8)
  local shown = 0
  for _, p in ipairs(gpu.processes) do
    if shown >= limit then
      break
    end
    table.insert(
      rows,
      { key = procLabel(p), value = fmtVal(p.fbMib, gpu.totalMib, unit, decimals) }
    )
    shown = shown + 1
  end
  if #gpu.processes == 0 then
    table.insert(rows, { key = noctalia.tr("tooltip.no_processes"), value = "" })
  end
  if cfgBool("show_overhead_row", true) and gpu.overheadMib > 0 then
    table.insert(rows, {
      key = noctalia.tr("tooltip.other"),
      value = fmtVal(gpu.overheadMib, gpu.totalMib, unit, decimals),
    })
  end
  return rows
end

local function buildTooltipString(gpu, snap)
  if not snap.available then
    return snap.error ~= "" and snap.error or noctalia.tr("label.unavailable")
  end
  if snap.loading then
    return noctalia.tr("tooltip.loading")
  end
  local unit = cfgStr("unit", "gb")
  local decimals = cfgInt("decimals", 1)
  local lines = {}
  if cfgBool("show_util_in_tooltip", true) then
    table.insert(
      lines,
      string.format("%s · %d%% · %d°C · %.0fW", gpu.name, gpu.utilPct, gpu.tempC, gpu.powerW)
    )
  end
  local limit = cfgInt("tooltip_top_n", 8)
  local shown = {}
  for _, p in ipairs(gpu.processes) do
    if #shown >= limit then
      break
    end
    table.insert(shown, p)
  end
  local maxName = 0
  for _, p in ipairs(shown) do
    local n = #procLabel(p)
    if n > maxName then
      maxName = n
    end
  end
  local function pad(s)
    return s .. string.rep(" ", math.max(1, maxName - #s + 2))
  end
  for _, p in ipairs(shown) do
    table.insert(lines, pad(procLabel(p)) .. fmtVal(p.fbMib, gpu.totalMib, unit, decimals))
  end
  if #shown == 0 then
    table.insert(lines, noctalia.tr("tooltip.no_processes"))
  end
  if cfgBool("show_overhead_row", true) and gpu.overheadMib > 0 then
    table.insert(
      lines,
      pad(noctalia.tr("tooltip.other")) .. fmtVal(gpu.overheadMib, gpu.totalMib, unit, decimals)
    )
  end
  return table.concat(lines, "\n")
end

local function applyTooltip(gpu, snap)
  if TOOLTIP_MODE == "string" then
    barWidget.setTooltip(buildTooltipString(gpu, snap))
  else
    barWidget.setTooltip(buildTooltipRows(gpu, snap))
  end
end

-- ── render ───────────────────────────────────────────────────────────────────
local function render()
  local gpu = resolveGpu(snapshot)
  local available = snapshot.available == true and gpu ~= nil
  local usedPct = (available and gpu.totalMib > 0) and (gpu.usedMib / gpu.totalMib) or 0
  local color = available and accent(usedPct) or "on_surface_variant"

  local children = {}
  if cfgBool("show_glyph", true) then
    table.insert(children, ui.glyph({ name = cfgStr("glyph", "cpu"), size = 14, color = color }))
  end

  if not available then
    local text = snapshot.loading and noctalia.tr("label.loading")
      or noctalia.tr("label.unavailable")
    table.insert(children, ui.label({ text = text, color = color }))
    local c = barWidget.isVertical() and ui.column or ui.row
    barWidget.render(c({ gap = 5, align = "center" }, children))
    barWidget.setTooltip(
      snapshot.loading and noctalia.tr("tooltip.loading")
        or (snapshot.error ~= "" and snapshot.error or noctalia.tr("label.unavailable"))
    )
    return
  end

  table.insert(children, ui.label({ text = formatLabel(gpu), fontWeight = "bold", color = color }))
  local c = barWidget.isVertical() and ui.column or ui.row
  barWidget.render(c({ gap = 5, align = "center" }, children))
  applyTooltip(gpu, snapshot)
end

-- ── init ─────────────────────────────────────────────────────────────────────
noctalia.state.watch(STATE_KEY, function(value)
  if type(value) == "table" then
    snapshot = value
    render()
  end
end)
noctalia.setUpdateInterval(2000)
render()

function update()
  render()
end
