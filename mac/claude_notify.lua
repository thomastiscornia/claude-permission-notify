-- claude-permission-notify — modulo de Hammerspoon
--
-- Muestra en la barra de menu el estado de tus sesiones de Claude Code y avisa
-- (sonido + notificacion) cuando Claude te necesita.
--
-- Uso: copiar a ~/.hammerspoon/claude_notify.lua y agregar en init.lua:
--     require("claude_notify")
--
-- Circulito:
--   🟡 titileo lento  = trabajando
--   🟢 fijo           = termino, te espera
--   🔴 titileo rapido = te necesita (permiso o herramienta trabada)

-- ======================= CONFIG =======================
local CONFIG = {
  stateDir     = os.getenv("HOME") .. "/.claude-permission-notify/sessions",
  alertOnIdle  = true,   -- avisar cuando Claude termina un turno y te espera
  stuckSeconds = 5,      -- seg. que una herramienta debe estar trabada para avisar
  staleSeconds = 90 * 60,-- sesiones sin novedad por mas de esto se ignoran
  soundStrong  = "/System/Library/Sounds/Glass.aiff",  -- te necesita
  soundGentle  = "/System/Library/Sounds/Bottle.aiff", -- termino
  icons        = { needs = "🔴", working = "🟡", done = "🟢", none = "○", off = "⚪" },
  editorBundle = "com.microsoft.VSCode", -- editor al que saltar al hacer click
}
-- ======================================================

-- IMPORTANTE: guardamos timer/watcher/menubar en una tabla GLOBAL.
-- Si fueran locales, el garbage collector de Lua los elimina a los minutos y el
-- circulito deja de actualizarse solo (sintoma: solo cambia al tocar "Refrescar").
ClaudeNotify = ClaudeNotify or {}

local tick = 0
local alertedUrgent, alertedIdle = {}, {}

local function readSessions()
  local out = {}
  local ok, iter, dobj = pcall(hs.fs.dir, CONFIG.stateDir)
  if not ok or not iter then return out end
  for file in iter, dobj do
    if file:sub(-5) == ".json" then
      local f = io.open(CONFIG.stateDir .. "/" .. file, "r")
      if f then
        local content = f:read("*a"); f:close()
        local okj, data = pcall(hs.json.decode, content)
        if okj and data and data.ts
           and (os.time() - math.floor(data.ts)) <= CONFIG.staleSeconds then
          data._id = file:sub(1, -6)
          table.insert(out, data)
        end
      end
    end
  end
  return out
end

-- Estado semantico (independiente del color elegido)
local function urgency(s)
  if s.state == "attention" then return "needs" end
  if s.state == "pretool" then
    return (os.time() - math.floor(s.ts or 0)) >= CONFIG.stuckSeconds and "needs" or "working"
  end
  if s.state == "idle" then return "done" end
  return "working"
end

local function focusProject(project)
  local app = hs.application.get(CONFIG.editorBundle) or hs.application.get("Code")
  if not app then hs.alert.show("El editor no esta abierto"); return end
  app:activate()
  if project and project ~= "" then
    for _, w in ipairs(app:allWindows()) do
      if (w:title() or ""):lower():find(project:lower(), 1, true) then w:focus(); return end
    end
  end
end

-- Prioridad al combinar varias sesiones: te necesita > trabajando > termino
local function aggregate(sessions)
  local n, w, d = false, false, false
  for _, s in ipairs(sessions) do
    local u = urgency(s)
    if u == "needs" then n = true elseif u == "working" then w = true else d = true end
  end
  if n then return "needs" elseif w then return "working" elseif d then return "done" end
  return "none"
end

local function stateLabel(s)
  local u = urgency(s)
  if u == "needs" then
    return s.state == "pretool" and "trabado (permiso?)" or "necesita permiso"
  end
  if s.state == "pretool" then return "ejecutando" end
  if s.state == "working" then return "trabajando" end
  if s.state == "idle" then return "te espera" end
  return s.state
end

local updateBar -- declarado antes para poder referenciarlo en el menu

local function buildMenu(sessions)
  local menu = {}
  if #sessions == 0 then
    table.insert(menu, { title = "Sin sesiones activas", disabled = true })
  else
    for _, s in ipairs(sessions) do
      local label = string.format("%s  %s — %s",
        CONFIG.icons[urgency(s)] or CONFIG.icons.none, s.project or "sesion", stateLabel(s))
      if s.msg and s.msg ~= "" then label = label .. "  ·  " .. s.msg end
      local proj = s.project
      table.insert(menu, { title = label, fn = function() focusProject(proj) end })
    end
  end
  table.insert(menu, { title = "-" })
  table.insert(menu, { title = "Refrescar", fn = function() updateBar() end })
  return menu
end

local function fire(sound, project, text)
  hs.execute("afplay " .. sound .. " >/dev/null 2>&1 &")
  hs.notify.new({ title = "Claude Code", subTitle = project or "sesion",
                  informativeText = text }):send()
end

local function maybeAlert(sessions)
  for _, s in ipairs(sessions) do
    local id, ts = s._id, math.floor(s.ts or 0)
    if s.state == "attention" then
      if alertedUrgent[id] ~= ts then
        alertedUrgent[id] = ts
        fire(CONFIG.soundStrong, s.project, (s.msg ~= "" and s.msg) or "Necesita tu permiso")
      end
    elseif s.state == "pretool" and (os.time() - ts) >= CONFIG.stuckSeconds then
      if alertedUrgent[id] ~= ts then
        alertedUrgent[id] = ts
        fire(CONFIG.soundStrong, s.project, "Trabado " .. (os.time() - ts) .. "s en " ..
             ((s.msg ~= "" and s.msg) or "una herramienta") .. " — puede necesitarte")
      end
    elseif s.state == "idle" then
      if CONFIG.alertOnIdle and alertedIdle[id] ~= ts then
        alertedIdle[id] = ts
        fire(CONFIG.soundGentle, s.project, "Termino — te espera")
      end
    end
  end
end

updateBar = function()
  local sessions = readSessions()
  maybeAlert(sessions)
  local state = aggregate(sessions)
  local icon = CONFIG.icons[state]
  -- Titileo: rojo rapido e insistente; amarillo lento y pausado; verde fijo.
  if state == "needs" then
    if tick % 2 == 1 then icon = CONFIG.icons.off end       -- 0.6s si / 0.6s no
  elseif state == "working" then
    if tick % 4 == 3 then icon = CONFIG.icons.off end       -- 1.8s si / 0.6s no
  end
  if ClaudeNotify.bar then
    ClaudeNotify.bar:setTitle(icon)
    ClaudeNotify.bar:setMenu(buildMenu(sessions))
  end
end

-- Arranque (idempotente: si se recarga la config, no duplica)
if ClaudeNotify.timer then ClaudeNotify.timer:stop() end
if ClaudeNotify.watcher then ClaudeNotify.watcher:stop() end
if not ClaudeNotify.bar then ClaudeNotify.bar = hs.menubar.new() end

ClaudeNotify.watcher = hs.pathwatcher.new(CONFIG.stateDir, function() updateBar() end)
if ClaudeNotify.watcher then ClaudeNotify.watcher:start() end
ClaudeNotify.timer = hs.timer.doEvery(0.6, function() tick = tick + 1; updateBar() end)

updateBar()

return ClaudeNotify
