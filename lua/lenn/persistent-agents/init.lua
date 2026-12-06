-- Persistent agents: agents with their own identity (SOUL.md), memory (MEMORY.md),
-- chat history and scheduled tasks, per project. They run Claude Code headless
-- (`claude -p`, resuming one session per agent) and may only read the project,
-- edit their own memory and run the shell commands you allow them.
--
-- Commands:
--   :Agents                 pick an agent (or create one) and open its chat
--   :AgentNew [name]        create a persistent agent
--   :AgentChat [name]       open the chat
--   :AgentSchedule [name]   list / add / toggle / run / delete scheduled tasks
--   :AgentDelete [name]     delete an agent (its folder)
--   :AgentChats             WhatsApp-style messenger in a new tab
--   :AgentChannel [name]    open a channel (group chat with several agents); no name = create
--
-- In Plan mode the messenger (contacts | conversation) is the centre of the layout.

local store = require("lenn.persistent-agents.store")
local runner = require("lenn.persistent-agents.runner")
local scheduler = require("lenn.persistent-agents.scheduler")

local M = {}

local function chat() return require("lenn.persistent-agents.chat") end

--- Opens an agent's conversation: in the messenger if it is on screen (Plan
--- mode), otherwise in its own split.
local function show(root, name)
  local messenger = require("lenn.persistent-agents.messenger")
  if messenger.is_open() then return messenger.select(name, "input") end
  chat().open(root, name)
end

local function refresh_plan()
  pcall(function() require("lenn.plan-panel").render() end)
end

--- "en 12 min", "mañana 09:00", …
function M.when(ts)
  if not ts then return "—" end
  local diff = ts - os.time()
  if diff <= 60 then return "ahora" end
  if diff < 3600 then return ("en %d min"):format(math.floor(diff / 60)) end
  if os.date("%Y%m%d", ts) == os.date("%Y%m%d") then return "hoy " .. os.date("%H:%M", ts) end
  if os.date("%Y%m%d", ts) == os.date("%Y%m%d", os.time() + 86400) then return "mañana " .. os.date("%H:%M", ts) end
  return os.date("%d/%m %H:%M", ts)
end

--- Earliest next run among the enabled schedules of an agent.
function M.next_run(agent)
  local best
  for _, s in ipairs(agent.schedules or {}) do
    local t = s.enabled and store.next_run(s)
    if t and (not best or t < best) then best = t end
  end
  return best
end

function M.is_busy(root, name) return runner.is_busy(root, name) end

-- ─── Create / pick ──────────────────────────────────────────────────────────

function M.new_agent(root, name, cb)
  root = root or store.root()
  local function with_name(n)
    n = n and vim.trim(n):gsub("%s+", "-"):gsub("[^%w%-_]", "") or ""
    if n == "" then return end
    vim.ui.input({ prompt = "¿Para qué es " .. n .. "? (propósito, una línea): " }, function(desc)
      if desc == nil then return end
      local agent, err = store.create(root, n, vim.trim(desc))
      if not agent then
        vim.notify("No se pudo crear " .. n .. ": " .. err, vim.log.levels.ERROR)
        return
      end
      scheduler.watch(root)
      refresh_plan()
      vim.notify("Agente persistente creado: " .. n .. "  (edita su SOUL.md con 's' en el chat)")
      if cb then cb(n) else show(root, n) end
    end)
  end
  if name and name ~= "" then with_name(name) else
    vim.ui.input({ prompt = "Nombre del agente: " }, with_name)
  end
end

local function pick(root, prompt, cb, allow_new)
  local names = store.list(root)
  local items = vim.deepcopy(names)
  if allow_new then items[#items + 1] = "+ Nuevo agente" end
  if #items == 0 then
    vim.notify("No hay agentes persistentes en este proyecto (:AgentNew)", vim.log.levels.WARN)
    return
  end
  vim.ui.select(items, {
    prompt = prompt,
    format_item = function(item)
      if item == "+ Nuevo agente" then return item end
      local agent = store.load(root, item) or {}
      local next_run = M.next_run(agent)
      return ("󰚩 %s%s%s"):format(item,
        runner.is_busy(root, item) and "  · pensando…" or "",
        next_run and ("  · ⏰ " .. M.when(next_run)) or "")
    end,
  }, function(choice)
    if not choice then return end
    if choice == "+ Nuevo agente" then M.new_agent(root) else cb(choice) end
  end)
end

function M.open_chat(root, name)
  root = root or store.root()
  if name and name ~= "" then
    if not store.load(root, name) then
      vim.notify("No existe el agente " .. name, vim.log.levels.ERROR)
      return
    end
    return show(root, name)
  end
  pick(root, "Agentes persistentes", function(n) show(root, n) end, true)
end

function M.delete_agent(root, name)
  root = root or store.root()
  local function del(n)
    if vim.fn.confirm("¿Borrar el agente " .. n .. " (memoria, historial y tareas)?", "&Sí\n&No", 2) ~= 1 then return end
    runner.cancel(root, n)
    chat().close(root, n)
    store.delete(root, n)
    refresh_plan()
    require("lenn.persistent-agents.messenger").refresh()
  end
  if name and name ~= "" then del(name) else pick(root, "Borrar agente", del) end
end

-- ─── Schedules menu ─────────────────────────────────────────────────────────

local function add_schedule(root, name, done)
  vim.ui.input({ prompt = "¿Cada cuándo? (every 30m · every 2h · daily 09:00 · weekdays 09:00): " }, function(spec)
    if not spec or vim.trim(spec) == "" then return end
    local ok, err = store.parse_spec(spec)
    if not ok then
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    vim.ui.input({ prompt = "¿Qué debe hacer? " }, function(prompt)
      if not prompt or vim.trim(prompt) == "" then return end
      local s = store.add_schedule(root, name, spec, vim.trim(prompt))
      vim.notify(("Tarea programada: %s · próxima %s"):format(s.spec, M.when(store.next_run(s))))
      if done then done() end
    end)
  end)
end

local function schedule_actions(root, name, s, reopen)
  vim.ui.select({ "Ejecutar ahora", s.enabled and "Pausar" or "Activar", "Editar instrucción", "Borrar" }, {
    prompt = s.spec .. " — " .. s.prompt,
  }, function(action)
    if not action then return reopen() end
    if action == "Ejecutar ahora" then
      scheduler.run(root, name, s)
      show(root, name)
      return
    elseif action == "Pausar" or action == "Activar" then
      store.update_schedule(root, name, s.id, function(x)
        x.enabled = not x.enabled
        -- Re-enabling shouldn't fire every slot missed while paused.
        if x.enabled then x.last_run = os.time() end
      end)
    elseif action == "Editar instrucción" then
      vim.ui.input({ prompt = "Instrucción: ", default = s.prompt }, function(p)
        if p and vim.trim(p) ~= "" then
          store.update_schedule(root, name, s.id, function(x) x.prompt = vim.trim(p) end)
        end
        reopen()
      end)
      return
    elseif action == "Borrar" then
      store.remove_schedule(root, name, s.id)
    end
    reopen()
  end)
end

function M.schedules_menu(root, name)
  root = root or store.root()
  if not name or name == "" then
    return pick(root, "Tareas programadas de…", function(n) M.schedules_menu(root, n) end)
  end
  local function reopen()
    refresh_plan()
    chat().refresh(root, name)
    M.schedules_menu(root, name)
  end
  local agent = store.load(root, name)
  if not agent then return end
  local items = vim.deepcopy(agent.schedules)
  items[#items + 1] = { new = true }
  vim.ui.select(items, {
    prompt = "⏰ Tareas de " .. name,
    format_item = function(s)
      if s.new then return "+ Nueva tarea programada" end
      return ("%s %-16s %-14s %s"):format(s.enabled and "●" or "○", s.spec,
        s.enabled and M.when(store.next_run(s)) or "pausada", s.prompt)
    end,
  }, function(s)
    if not s then return end
    if s.new then return add_schedule(root, name, reopen) end
    schedule_actions(root, name, s, reopen)
  end)
end

-- ─── Provider / model ───────────────────────────────────────────────────────

--- Provider first, then model ("default", suggestions, or typed by hand).
function M.model_menu(root, name, done)
  root = root or store.root()
  local providers = require("lenn.persistent-agents.providers")
  local agent = store.load(root, name)
  if not agent then return end
  local current = agent.provider or "claude"
  vim.ui.select(providers.available(), {
    prompt = "Proveedor de " .. name,
    format_item = function(id)
      return (id == current and "● " or "○ ") .. providers.get(id).name
        .. (id == current and ("  (" .. ((agent.model and agent.model ~= "") and agent.model or "default") .. ")") or "")
    end,
  }, function(provider_id)
    if not provider_id then return end
    local items = { "default" }
    vim.list_extend(items, providers.models(provider_id))
    items[#items + 1] = "Otro…"
    vim.ui.select(items, {
      prompt = "Modelo (" .. providers.get(provider_id).name .. ")",
      format_item = function(m)
        local active = provider_id == current and (m == (agent.model or "default"))
        return (active and "● " or "  ") .. m
      end,
    }, function(model)
      if not model then return end
      local function apply(m)
        local label = runner.set_model(root, name, provider_id, m)
        if label then vim.notify(name .. " → " .. label, vim.log.levels.INFO, { title = "Agentes" }) end
        require("lenn.persistent-agents.messenger").refresh()
        if done then done() end
      end
      if model == "Otro…" then
        vim.ui.input({ prompt = "Modelo: ", default = provider_id == current and agent.model or "" }, function(m)
          if m and vim.trim(m) ~= "" then apply(vim.trim(m)) end
        end)
      else
        apply(model)
      end
    end)
  end)
end

-- ─── Channels ───────────────────────────────────────────────────────────────

local channels = require("lenn.persistent-agents.channels")

--- Toggle members one by one (works with any vim.ui.select).
function M.channel_members(root, name, done)
  root = root or store.root()
  local ch = channels.load(root, name)
  if not ch then return end
  local agents = store.list(root)
  if #agents == 0 then
    vim.notify("Primero crea agentes persistentes (:AgentNew)", vim.log.levels.WARN)
    return
  end
  local items = vim.deepcopy(agents)
  items[#items + 1] = "✓ Listo"
  vim.ui.select(items, {
    prompt = "Miembros de #" .. name .. " (elige para añadir/quitar)",
    format_item = function(item)
      if item == "✓ Listo" then return item end
      return (vim.tbl_contains(ch.members, item) and "[x] " or "[ ] ") .. "󰚩 " .. item
    end,
  }, function(choice)
    if not choice or choice == "✓ Listo" then
      require("lenn.persistent-agents.messenger").refresh()
      if done then done() end
      return
    end
    channels.update(root, name, function(c)
      if vim.tbl_contains(c.members, choice) then
        c.members = vim.tbl_filter(function(m) return m ~= choice end, c.members)
        channels.append(root, name, { role = "system", text = choice .. " salió del canal" })
      else
        table.insert(c.members, choice)
        channels.append(root, name, { role = "system", text = choice .. " se unió al canal" })
      end
    end)
    M.channel_members(root, name, done)
  end)
end

--- Adds an agent to a channel: one that exists and isn't a member yet, or a
--- new one created on the spot.
function M.channel_add(root, name, done)
  root = root or store.root()
  local ch = channels.load(root, name)
  if not ch then return end
  local function add(agent)
    channels.update(root, name, function(c)
      if not vim.tbl_contains(c.members, agent) then table.insert(c.members, agent) end
    end)
    channels.append(root, name, { role = "system", text = agent .. " se unió al canal" })
    require("lenn.persistent-agents.messenger").refresh()
    vim.notify(agent .. " añadido a #" .. name, vim.log.levels.INFO, { title = "Agentes" })
    if done then done() end
  end
  local items = vim.tbl_filter(function(a) return not vim.tbl_contains(ch.members, a) end, store.list(root))
  items[#items + 1] = "+new"
  vim.ui.select(items, {
    prompt = "Añadir a #" .. name,
    format_item = function(item)
      if item == "+new" then return "󰐕  Crear un agente nuevo y añadirlo" end
      local a = store.load(root, item) or {}
      return "󰚩  " .. item .. ((a.description and a.description ~= "") and ("  ·  " .. a.description) or "")
    end,
  }, function(choice)
    if not choice then return end
    if choice == "+new" then return M.new_agent(root, nil, add) end
    add(choice)
  end)
end

function M.channel_purpose(root, name, done)
  root = root or store.root()
  local ch = channels.load(root, name)
  if not ch then return end
  vim.ui.input({ prompt = "Propósito de #" .. name .. ": ", default = ch.purpose }, function(p)
    if p == nil then return end
    channels.update(root, name, function(c) c.purpose = vim.trim(p) end)
    if done then done() end
  end)
end

function M.new_channel(root, cb)
  root = root or store.root()
  vim.ui.input({ prompt = "Nombre del canal (sin #): " }, function(n)
    n = n and vim.trim(n):gsub("^#", ""):gsub("%s+", "-"):gsub("[^%w%-_]", "") or ""
    if n == "" then return end
    vim.ui.input({ prompt = "¿Para qué es #" .. n .. "? " }, function(purpose)
      if purpose == nil then return end
      local ch, err = channels.create(root, n, vim.trim(purpose), {})
      if not ch then
        vim.notify("No se pudo crear #" .. n .. ": " .. err, vim.log.levels.ERROR)
        return
      end
      M.channel_members(root, n, function()
        if cb then cb("#" .. n) else show(root, "#" .. n) end
      end)
    end)
  end)
end

function M.delete_channel(root, name)
  root = root or store.root()
  if vim.fn.confirm("¿Borrar el canal #" .. name .. " y su historial? (los agentes no se borran)", "&Sí\n&No", 2) ~= 1 then
    return false
  end
  channels.delete(root, name)
  require("lenn.persistent-agents.messenger").refresh()
  return true
end

-- ─── Setup ──────────────────────────────────────────────────────────────────

function M.setup()
  local function complete(_, line)
    if line:match("^%s*AgentChannel") then return channels.list(store.root()) end
    return store.list(store.root())
  end
  local cmds = {
    Agents = { function() M.open_chat() end, "Agentes persistentes: abrir chat" },
    AgentChats = { function() require("lenn.persistent-agents.messenger").toggle() end,
      "Chats estilo WhatsApp con los agentes persistentes" },
    AgentNew = { function(a) M.new_agent(nil, a.args) end, "Crear agente persistente" },
    AgentChat = { function(a) M.open_chat(nil, a.args) end, "Chat con un agente persistente" },
    AgentSchedule = { function(a) M.schedules_menu(nil, a.args) end, "Tareas programadas de un agente" },
    AgentDelete = { function(a) M.delete_agent(nil, a.args) end, "Borrar agente persistente" },
    AgentModel = { function(a)
      if a.args ~= "" then return M.model_menu(nil, a.args) end
      pick(store.root(), "Cambiar modelo de…", function(n) M.model_menu(nil, n) end)
    end, "Cambiar proveedor / modelo de un agente" },
    AgentChannel = { function(a)
      if a.args == "" then return M.new_channel() end
      show(store.root(), "#" .. a.args:gsub("^#", ""))
    end, "Abrir un canal (sin nombre: crear uno)" },
  }
  for cmd, def in pairs(cmds) do
    vim.api.nvim_create_user_command(cmd, def[1], {
      nargs = (cmd == "Agents" or cmd == "AgentChats") and 0 or "?",
      complete = (cmd ~= "Agents" and cmd ~= "AgentChats") and complete or nil,
      desc = def[2],
    })
  end
  scheduler.start()
end

return M
