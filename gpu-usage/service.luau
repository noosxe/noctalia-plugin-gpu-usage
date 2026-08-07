--!nonstrict
-- GPU Usage — collector service.
-- Polls nvidia-smi, parses per-GPU totals + per-process VRAM, publishes to noctalia.state.
-- See docs/DESIGN.md (§6 data sources, §7 state schema, §10 lifecycle).

local STATE_KEY = "gpu_snapshot"

-- One subprocess, atomic snapshot. Section split on the '@@PMON@@' marker line.
-- query-gpu = totals/util/temp/power (CSV); pmon = all processes with framebuffer MB.
local CMD =
  "nvidia-smi --query-gpu=index,uuid,name,memory.total,memory.used,memory.free,utilization.gpu,utilization.memory,temperature.gpu,power.draw --format=csv,noheader,nounits; echo '@@PMON@@'; nvidia-smi pmon -c 1 -s m"

local snapshot = {
  available = false,
  loading = true,
  error = "",
  updatedAt = 0,
  revision = 0,
  gpus = {},
}

local busy = false

-- ── config helpers ───────────────────────────────────────────────────────────
local function cfgInt(key, default)
  local n = tonumber(noctalia.getConfig(key))
  return n or default
end

local function refreshMs()
  local secs = cfgInt("refresh_seconds", 3)
  if secs < 1 then
    secs = 1
  end
  return secs * 1000
end

local function nowUnix()
  -- Luau is sandboxed (no os.*); %s expands to epoch seconds per the runtime-api doc.
  return tonumber(noctalia.formatTime("%s")) or 0
end

-- ── parser (validated standalone — see tests/parse_test.luau) ─────────────────
local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function splitSections(stdout)
  local before, after = {}, {}
  local inAfter = false
  for line in (stdout .. "\n"):gmatch("(.-)\n") do
    if line:find("@@PMON@@", 1, true) then
      inAfter = true
    elseif inAfter then
      table.insert(after, line)
    else
      table.insert(before, line)
    end
  end
  return before, after
end

local function parseGpuLine(line)
  local f = {}
  for col in (line .. ","):gmatch("([^,]*),") do
    table.insert(f, trim(col))
  end
  return {
    index = tonumber(f[1]) or 0,
    uuid = f[2] or "",
    name = f[3] or "GPU",
    totalMib = tonumber(f[4]) or 0,
    usedMib = tonumber(f[5]) or 0,
    freeMib = tonumber(f[6]) or 0,
    utilPct = tonumber(f[7]) or 0,
    memUtilPct = tonumber(f[8]) or 0,
    tempC = tonumber(f[9]) or 0,
    powerW = tonumber(f[10]) or 0,
  }
end

local function parsePmonRow(line)
  local gi, pid, typ, fb, _ccpm, cmd =
    line:match("^%s*(%d+)%s+(%d+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(.*)$")
  if not gi then
    return nil
  end
  return {
    gpuIndex = tonumber(gi),
    pid = tonumber(pid),
    type = typ,
    fbMib = tonumber(fb) or 0, -- '-' / N/A → 0
    name = trim(cmd),
  }
end

local function typeRank(t)
  if t == "C+G" then
    return 3
  end
  if t == "C" then
    return 2
  end
  return 1
end

-- group by gpu, merge same pid, drop zero-VRAM, sort fb desc.
local function aggregateProcesses(rows)
  local byGpu = {}
  for _, r in ipairs(rows) do
    if r.fbMib > 0 then -- zero-VRAM processes are hidden (DESIGN §6.3 / §20 #6)
      local gi = r.gpuIndex
      byGpu[gi] = byGpu[gi] or {}
      local existing = byGpu[gi][r.pid]
      if existing then
        existing.fbMib = existing.fbMib + r.fbMib
        if typeRank(r.type) > typeRank(existing.type) then
          existing.type = r.type
        end
      else
        byGpu[gi][r.pid] = { pid = r.pid, name = r.name, fbMib = r.fbMib, type = r.type }
      end
    end
  end
  local result = {}
  for gi, procs in pairs(byGpu) do
    local arr = {}
    for _, p in pairs(procs) do
      table.insert(arr, p)
    end
    table.sort(arr, function(a, b)
      return a.fbMib > b.fbMib
    end)
    result[gi] = arr
  end
  return result
end

local function buildGpus(gpuLines, pmonLines)
  local rows = {}
  for _, line in ipairs(pmonLines) do
    local t = trim(line)
    if t ~= "" and t:sub(1, 1) ~= "#" then
      local r = parsePmonRow(t)
      if r then
        table.insert(rows, r)
      end
    end
  end
  local procsByGpu = aggregateProcesses(rows)
  local gpus = {}
  for _, line in ipairs(gpuLines) do
    local t = trim(line)
    if t ~= "" and t:sub(1, 1) ~= "#" then
      local g = parseGpuLine(t)
      local procs = procsByGpu[g.index] or {}
      local attributed = 0
      for _, p in ipairs(procs) do
        attributed = attributed + p.fbMib
      end
      g.processes = procs
      g.attributedMib = attributed
      g.overheadMib = math.max(0, g.usedMib - attributed)
      table.insert(gpus, g)
    end
  end
  table.sort(gpus, function(a, b)
    return a.index < b.index
  end)
  return gpus
end

-- ── publish ──────────────────────────────────────────────────────────────────
local function publishError(msg)
  snapshot.available = false
  snapshot.loading = false
  snapshot.error = msg
  snapshot.updatedAt = nowUnix()
  snapshot.revision = snapshot.revision + 1
  noctalia.state.set(STATE_KEY, snapshot)
end

local function publishSuccess(gpus)
  snapshot.available = true
  snapshot.loading = false
  snapshot.error = ""
  snapshot.gpus = gpus
  snapshot.updatedAt = nowUnix()
  snapshot.revision = snapshot.revision + 1
  noctalia.state.set(STATE_KEY, snapshot)
end

-- ── runAsync callback ────────────────────────────────────────────────────────
local function onResult(r)
  if type(r) ~= "table" or r.exitCode ~= 0 or not r.stdout or r.stdout == "" then
    local msg = (r and type(r.stderr) == "string" and r.stderr ~= "" and r.stderr)
      or noctalia.tr("error.smi_failed")
    publishError(msg)
    busy = false
    return
  end
  local before, after = splitSections(r.stdout)
  local ok, gpus = pcall(buildGpus, before, after)
  if not ok or type(gpus) ~= "table" or #gpus == 0 then
    noctalia.log("gpu-usage: parse failed: " .. tostring(gpus))
    publishError(noctalia.tr("error.parse"))
    busy = false
    return
  end
  publishSuccess(gpus)
  busy = false
end

local function poll()
  if not noctalia.commandExists("nvidia-smi") then
    publishError(noctalia.tr("error.no_nvidia_smi"))
    return
  end
  busy = true
  local launched = noctalia.runAsync(CMD, onResult, 8000)
  if not launched then
    publishError(noctalia.tr("error.smi_failed"))
    busy = false
  end
end

-- ── lifecycle ────────────────────────────────────────────────────────────────
function update()
  if busy then
    return -- previous poll still in flight; skip this tick
  end
  poll()
end

function onConfigChanged()
  noctalia.setUpdateInterval(refreshMs())
end

function onIpc(event, _payload)
  -- dev/testing hook: force an immediate refresh. No UI is wired to it in v1.
  if event == "refresh" and not busy then
    poll()
  end
end

-- ── init ─────────────────────────────────────────────────────────────────────
noctalia.state.set(STATE_KEY, snapshot)
noctalia.setUpdateInterval(refreshMs())
update() -- first poll immediately, no waiting for the first interval
