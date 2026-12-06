-- Persistent agents — channels (group chats with several agents).
--
--   <project>/.nvmoon/channels/<name>/
--     channel.json   { name, purpose, members = {agent…}, sessions = {agent = id},
--                      cursor = {agent = n}, last_seen }
--     history.jsonl  { role = "user"|"assistant"|"tool"|"system", agent?, text, ts }
--
-- Who answers a message:
--   · "@tests ¿pasan?"  → only the mentioned agents (they must answer)
--   · no mention        → every member, in order; each one may answer "PASO" if it
--                         has nothing useful to add (passes are not shown)
--   · an agent that mentions another member (@arquitecto …) hands the turn to it
-- Turns run one after another so each agent reads what the previous ones said.
-- A round stops after MAX_TURNS answers to avoid agents talking in circles.
--
-- Each member has its own Claude session per channel (separate from its 1:1
-- chat) but shares its SOUL.md and MEMORY.md.

local store = require("lenn.persistent-agents.store")
local runner = require("lenn.persistent-agents.runner")

local M = {}

M.DIR = ".nvmoon/channels"
M.MAX_TURNS = 6
M.PASS = "PASO"

-- ─── Storage ────────────────────────────────────────────────────────────────

function M.dir(root, name) return root .. "/" .. M.DIR .. "/" .. name end

local function read_json(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return nil end
  local okd, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  return okd and type(data) == "table" and data or nil
end

function M.list(root)
  local names = {}
  for _, path in ipairs(vim.fn.globpath(root .. "/" .. M.DIR, "*/channel.json", false, true)) do
    names[#names + 1] = vim.fn.fnamemodify(path, ":h:t")
  end
  table.sort(names)
  return names
end

function M.load(root, name)
  local data = read_json(M.dir(root, name) .. "/channel.json")
  if not data then return nil end
  data.name = name
  data.members = data.members or {}
  -- vim.json decodes {} as an empty list; keep them as maps
  data.sessions = type(data.sessions) == "table" and data.sessions or {}
  data.cursor = type(data.cursor) == "table" and data.cursor or {}
  return data
end

local function save(root, ch)
  vim.fn.mkdir(M.dir(root, ch.name), "p")
  local copy = vim.deepcopy(ch)
  if vim.tbl_isempty(copy.sessions) then copy.sessions = vim.empty_dict() end
  if vim.tbl_isempty(copy.cursor) then copy.cursor = vim.empty_dict() end
  vim.fn.writefile({ vim.json.encode(copy) }, M.dir(root, ch.name) .. "/channel.json")
end

function M.update(root, name, fn)
  local ch = M.load(root, name)
  if not ch then return nil end
  fn(ch)
  save(root, ch)
  return ch
end

function M.create(root, name, purpose, members)
  if M.load(root, name) then return nil, "ya existe" end
  local ch = { name = name, purpose = purpose or "", members = members or {}, sessions = {}, cursor = {},
    created = os.date("%Y-%m-%d %H:%M") }
  save(root, ch)
  return ch
end

function M.delete(root, name)
  M.cancel(root, name)
  vim.fn.delete(M.dir(root, name), "rf")
end

function M.append(root, name, entry)
  entry.ts = entry.ts or os.time()
  vim.fn.writefile({ vim.json.encode(entry) }, M.dir(root, name) .. "/history.jsonl", "a")
end

function M.history(root, name, limit)
  local ok, lines = pcall(vim.fn.readfile, M.dir(root, name) .. "/history.jsonl")
  if not ok then return {}, 0 end
  local first = limit and math.max(1, #lines - limit + 1) or 1
  local out = {}
  for i = first, #lines do
    local okd, e = pcall(vim.json.decode, lines[i])
    if okd and type(e) == "table" then e.index = i; out[#out + 1] = e end
  end
  return out, #lines
end

-- ─── Rounds ─────────────────────────────────────────────────────────────────

local active = {} -- root|name -> { queue = {agent…}, required = {agent = true}, turns, current }

local function key(root, name) return root .. "|" .. name end

function M.is_busy(root, name) return active[key(root, name)] ~= nil end

function M.current_agent(root, name)
  local r = active[key(root, name)]
  return r and r.current
end

--- Members mentioned as @name in `text`, in order of appearance. @todos = all.
function M.mentions(text, members)
  if text:find("@todos") or text:find("@all") then return vim.deepcopy(members) end
  local found = {}
  for _, m in ipairs(members) do
    local pos = text:find("@" .. vim.pesc(m) .. "%f[^%w_%-]")
    if pos then found[#found + 1] = { m, pos } end
  end
  table.sort(found, function(a, b) return a[2] < b[2] end)
  return vim.tbl_map(function(f) return f[1] end, found)
end

function M.is_pass(text)
  return vim.trim(text or ""):upper():gsub("[%.!]$", "") == M.PASS
end

local function context(root, ch, agent)
  local members = {}
  for _, m in ipairs(ch.members) do
    local a = store.load(root, m)
    members[#members + 1] = "@" .. m .. (m == agent and " (tú)" or "")
      .. ((a and a.description and a.description ~= "") and (": " .. a.description) or "")
  end
  return table.concat({
    "## Canal #" .. ch.name,
    "Estás en un canal de grupo con el usuario y otros agentes." .. (ch.purpose ~= "" and (" Propósito del canal: " .. ch.purpose) or ""),
    "Miembros:\n- " .. table.concat(members, "\n- "),
    "Los mensajes nuevos te llegan como líneas \"[autor]: texto\". Responde solo con tu mensaje, sin prefijo [" .. agent .. "].",
    "Para pedirle algo a otro agente del canal, menciónalo con @nombre: le tocará responder después de ti.",
    "Sé breve: es un chat.",
  }, "\n")
end

--- New messages since the agent last spoke in the channel.
--- Also returns the images attached in those messages.
local function build_prompt(root, ch, agent, required)
  local history = M.history(root, ch.name)
  local seen = ch.cursor[agent] or 0
  local lines, images = {}, {}
  for _, e in ipairs(history) do
    if e.index > seen and e.agent ~= agent then
      if e.role == "user" then
        lines[#lines + 1] = "[usuario]: " .. e.text .. (e.context and ("\n" .. e.context) or "")
        vim.list_extend(images, e.images or {})
      elseif e.role == "assistant" then lines[#lines + 1] = "[" .. (e.agent or "?") .. "]: " .. e.text end
    end
  end
  if #lines == 0 then lines = { "(sin mensajes nuevos)" } end
  local ask = required
    and "Te han mencionado: responde."
    or ("El mensaje es para todo el canal: responde si te concierne o si se pide a todos. "
      .. "Responde exactamente " .. M.PASS .. " solo si otro agente ya dijo lo que tú dirías o si no tiene que ver con tu rol.")
  return "Mensajes nuevos en #" .. ch.name .. ":\n" .. table.concat(lines, "\n") .. "\n\n" .. ask, images
end

local next_turn

--- Starts the next queued turn of a round. ui(agent) returns runner handlers;
--- ui.finished() is called when the round ends.
next_turn = function(root, name, ui)
  local k = key(root, name)
  local r = active[k]
  if not r then return end
  local agent = table.remove(r.queue, 1)
  local ch = M.load(root, name)
  if not agent or not ch or r.turns >= M.MAX_TURNS then
    if agent and ch then
      M.append(root, name, { role = "system", text = "Ronda detenida tras " .. M.MAX_TURNS .. " respuestas" })
    end
    active[k] = nil
    if ui.finished then ui.finished() end
    return
  end
  if not store.load(root, agent) then return next_turn(root, name, ui) end -- deleted member
  r.turns = r.turns + 1
  r.current = agent
  local required = r.required[agent]
  local handlers = ui.handlers(agent)
  local done = handlers.on_done

  handlers.on_done = function(ok, reply, err)
    local _, count = M.history(root, name)
    M.update(root, name, function(c) c.cursor[agent] = count end)
    -- Hand-offs: members mentioned in the reply answer next.
    if ok and reply and not M.is_pass(reply) then
      for _, m in ipairs(M.mentions(reply, ch.members)) do
        if m ~= agent and not vim.tbl_contains(r.queue, m) then
          table.insert(r.queue, m)
          r.required[m] = true
        end
      end
    end
    if done then done(ok, reply, err) end
    vim.schedule(function() next_turn(root, name, ui) end)
  end

  local prompt, images = build_prompt(root, ch, agent, required)
  runner.send(root, agent, prompt, handlers, {
    images = images,
    source = "channel:" .. name,
    session_id = ch.sessions[agent],
    set_session = function(id)
      M.update(root, name, function(c) c.sessions[agent] = id end)
    end,
    record = function(e)
      e.agent = agent
      if e.role == "assistant" and M.is_pass(e.text) then return end
      M.append(root, name, e)
    end,
    system_extra = context(root, ch, agent),
  })
end

--- The user posts `text` in the channel. extra (optional): { context, attachments, images }
--- from the chat's attachments; the context reaches each agent on its next turn.
function M.send(root, name, text, ui, extra)
  extra = extra or {}
  local ch = M.load(root, name)
  if not ch then return end
  M.append(root, name, { role = "user", text = text, context = extra.context,
    attachments = extra.attachments, images = extra.images })
  if #ch.members == 0 then
    M.append(root, name, { role = "system", text = "El canal no tiene agentes: añade agentes con «󰀄 Añadir agente» o 'a'" })
    if ui.finished then ui.finished() end
    return "empty"
  end
  local targets = M.mentions(text, ch.members)
  local explicit = #targets > 0
  if not explicit then targets = vim.deepcopy(ch.members) end
  local k = key(root, name)
  if active[k] then
    -- A round is running: the new message joins it.
    for _, m in ipairs(targets) do
      if not vim.tbl_contains(active[k].queue, m) and active[k].current ~= m then table.insert(active[k].queue, m) end
      if explicit then active[k].required[m] = true end
    end
    return "joined"
  end
  local required = {}
  if explicit then for _, m in ipairs(targets) do required[m] = true end end
  active[k] = { queue = targets, required = required, turns = 0 }
  next_turn(root, name, ui)
  return "started"
end

function M.cancel(root, name)
  local r = active[key(root, name)]
  if not r then return false end
  r.queue = {}
  if r.current then runner.cancel(root, r.current) end
  return true
end

function M.reset_sessions(root, name)
  M.update(root, name, function(c) c.sessions = {}; c.cursor = {} end)
  M.append(root, name, { role = "system", text = "Nuevas sesiones para todos los miembros (la memoria se conserva)" })
end

return M
