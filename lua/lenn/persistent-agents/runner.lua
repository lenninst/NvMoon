-- Persistent agents — headless runner.
--
-- Each turn is one headless CLI call (Claude Code, Codex or OpenCode, see
-- providers.lua) that resumes the agent's session, so the conversation
-- continues across turns and Neovim restarts. SOUL.md and MEMORY.md go in as
-- instructions on every turn (they may have changed).
--
-- Agents may read the project and run their allow-listed commands; they never
-- modify project files. Memories: Claude edits MEMORY.md itself; the others
-- write <memoria>…</memoria> blocks that are appended here and hidden from the chat.

local store = require("lenn.persistent-agents.store")
local providers = require("lenn.persistent-agents.providers")

local M = {}

local running = {} -- key root|name -> { job, queue = {}, source }

local function key(root, name) return root .. "|" .. name end

function M.is_busy(root, name)
  return running[key(root, name)] ~= nil
end

--- What the agent is working on: "chat" | "schedule:<id>" | "channel:<name>" | nil
function M.source(root, name)
  local entry = running[key(root, name)]
  return entry and entry.source
end

--- UUID v4. vim.uv.random, not math.random: LuaJIT seeds math.random the same
--- way on every start, so two agents would get the same session id.
local function uuid()
  local b = { vim.uv.random(16):byte(1, 16) }
  b[7] = bit.bor(bit.band(b[7], 0x0f), 0x40)
  b[9] = bit.bor(bit.band(b[9], 0x3f), 0x80)
  local hex = {}
  for i = 1, 16 do hex[i] = ("%02x"):format(b[i]) end
  local h = table.concat(hex)
  return ("%s-%s-%s-%s-%s"):format(h:sub(1, 8), h:sub(9, 12), h:sub(13, 16), h:sub(17, 20), h:sub(21, 32))
end

local function system_prompt(root, agent, provider)
  local rel = store.DIR .. "/" .. agent.name
  local parts = {
    "Eres un agente persistente de NvMoon llamado \"" .. agent.name .. "\". Hablas con el usuario desde una ventana de chat en Neovim y también ejecutas tareas programadas.",
    "",
    "## Tu identidad (SOUL.md)",
    store.read_file(root, agent.name, "SOUL.md"),
    "",
    "## Tu memoria (" .. rel .. "/MEMORY.md)",
    store.read_file(root, agent.name, "MEMORY.md"),
    "",
    "## Reglas",
  }
  if provider.edits_memory then
    parts[#parts + 1] = "- Cuando aprendas algo que debas recordar en futuras conversaciones (preferencias, decisiones, resultados importantes), actualiza " .. rel .. "/MEMORY.md. Es el único archivo que puedes editar."
  else
    parts[#parts + 1] = "- MEMORIA: no puedes editar archivos. Para guardar algo en tu MEMORY.md (preferencias del usuario, decisiones, resultados importantes) escribe al final de tu respuesta un bloque <memoria>una línea por recuerdo</memoria>. Si el usuario te pide recordar algo, el bloque es OBLIGATORIO. El usuario no ve el bloque; NvMoon lo guarda por ti."
  end
  parts[#parts + 1] = "- No modifiques ningún archivo del proyecto."
  if #agent.commands > 0 then
    parts[#parts + 1] = "- Comandos de shell permitidos: " .. table.concat(agent.commands, ", ") .. ". No ejecutes otros."
  else
    parts[#parts + 1] = "- No tienes comandos de shell permitidos; trabaja leyendo archivos."
  end
  if agent.role then
    local role = require("lenn.agent-roles").get(root, agent.role)
    if role then parts[#parts + 1] = "- Rol: " .. (role.title or agent.role) .. ". " .. (role.description or "") end
  end
  return table.concat(parts, "\n")
end

--- Pulls <memoria> blocks out of a reply into MEMORY.md. Returns the clean reply.
local function take_memories(root, name, reply)
  local found = {}
  local clean = reply:gsub("<memoria>(.-)</memoria>", function(body)
    for _, line in ipairs(vim.split(vim.trim(body), "\n", { plain = true })) do
      line = vim.trim(line):gsub("^[-*]%s*", "")
      if line ~= "" then found[#found + 1] = "- " .. line end
    end
    return ""
  end)
  if #found > 0 then
    vim.fn.writefile(found, store.agent_dir(root, name) .. "/MEMORY.md", "a")
  end
  return vim.trim(clean), #found
end

--- Sends `prompt` to the agent. handlers (all optional, called on the main loop):
---   on_text(delta)  streamed assistant text
---   on_tool(text)   a tool call summary
---   on_done(ok, final_text, err)
--- opts.source: "chat" | "schedule:<id>". Busy agents queue the message.
---
--- A conversation other than the agent's own chat (a channel) passes:
---   opts.session_id, opts.set_session(id)  its own session for this agent
---   opts.record(entry)                     where tool/assistant/error entries go
---                                          (the caller records the prompt itself)
---   opts.system_extra                      extra instructions (channel context)
--- Attachments (already resolved into `prompt` by the caller):
---   opts.display_text  what the chat shows as the user's message (prompt minus <context>)
---   opts.attachments   { {kind, label, path?} } chips shown on the bubble
---   opts.images        absolute image paths, passed natively where the CLI supports it
function M.send(root, name, prompt, handlers, opts)
  handlers, opts = handlers or {}, opts or {}
  local k = key(root, name)
  if running[k] then
    table.insert(running[k].queue, { prompt = prompt, handlers = handlers, opts = opts })
    return "queued"
  end
  local agent = store.load(root, name)
  if not agent then
    if handlers.on_done then handlers.on_done(false, nil, "agente no encontrado: " .. name) end
    return
  end
  local provider = providers.get(agent.provider)
  if vim.fn.executable(provider.bin) == 0 then
    if handlers.on_done then handlers.on_done(false, nil, provider.bin .. " no está instalado") end
    return
  end

  local source = opts.source or "chat"
  local record = opts.record or function(e) store.append_history(root, name, e) end
  if not opts.retried and not opts.record then
    store.append_history(root, name, { role = "user", text = opts.display_text or prompt,
      attachments = opts.attachments, source = source })
  end

  local custom = opts.set_session ~= nil
  local stored
  if custom then stored = opts.session_id else stored = agent.session_id end
  local function save_session(id)
    if custom then opts.set_session(id) else store.update(root, name, function(a) a.session_id = id end) end
  end
  local resume = stored ~= nil
  -- Claude takes the id we choose; Codex / OpenCode announce theirs in the output.
  local session = stored or (not provider.assigns_session and uuid() or nil)
  local entry = { queue = {}, source = source }
  running[k] = entry

  local text, partial, errors, failure = {}, "", {}, nil
  local ctx = {
    streamed = false,
    text = function(t)
      text[#text + 1] = t
      if handlers.on_text then handlers.on_text(t) end
    end,
    separate = function()
      if #text > 0 then
        text[#text + 1] = "\n\n"
        if handlers.on_text then handlers.on_text("\n\n") end
      end
    end,
    tool = function(summary)
      record({ role = "tool", text = summary, source = source })
      if handlers.on_tool then handlers.on_tool(summary) end
    end,
    session = function(id) if not resume then session = id end end,
    error = function(msg) failure = msg end,
  }

  local function handle(line)
    local ok, ev = pcall(vim.json.decode, line)
    if ok and type(ev) == "table" then provider.parse(ev, ctx) end
  end

  -- Start the next queued message, carrying the rest of the queue over.
  local function drain()
    running[k] = nil
    local nxt = table.remove(entry.queue, 1)
    if not nxt then return end
    M.send(root, name, nxt.prompt, nxt.handlers, nxt.opts)
    local current = running[k]
    for _, q in ipairs(entry.queue) do
      if current then table.insert(current.queue, q) else M.send(root, name, q.prompt, q.handlers, q.opts) end
    end
  end

  local function finish(code)
    local reply = vim.trim(table.concat(text))
    local ok = code == 0 and not failure
    if ok then
      if not resume and session then save_session(session) end
      local saved
      reply, saved = take_memories(root, name, reply)
      if saved > 0 then
        record({ role = "system", text = "📝 " .. saved .. (saved == 1 and " recuerdo guardado" or " recuerdos guardados")
          .. " en MEMORY.md", source = source })
        if reply == "" then reply = "Anotado." end
      end
      record({ role = "assistant", text = reply, source = source })
      if handlers.on_done then handlers.on_done(true, reply) end
      return drain()
    end
    local err = failure or table.concat(errors, "\n")
    if err == "" then err = "terminó con código " .. tostring(code) end
    -- A stored session the CLI no longer has: start a fresh one and retry once.
    local lerr = err:lower()
    if resume and not opts.retried and (lerr:find("no conversation found") or lerr:find("session not found")
        or lerr:find("no rollout found") or lerr:find("thread not found")) then
      save_session(nil)
      local retry = vim.tbl_extend("force", opts, { retried = true })
      retry.session_id = nil
      table.insert(entry.queue, 1, { prompt = prompt, handlers = handlers, opts = retry })
      return drain()
    end
    record({ role = "system", text = "Error: " .. err, source = source })
    if handlers.on_done then handlers.on_done(false, reply, err) end
    drain()
  end

  local cmd, env = provider.cmd({
    prompt = prompt,
    system = system_prompt(root, agent, provider) .. (opts.system_extra and ("\n\n" .. opts.system_extra) or ""),
    session = session,
    resume = resume,
    model = (agent.model and agent.model ~= "" and agent.model ~= "default") and agent.model or nil,
    commands = agent.commands,
    images = opts.images or {},
    memory_rel = store.DIR .. "/" .. agent.name .. "/MEMORY.md",
  })

  local ok, job = pcall(vim.system, cmd, {
    cwd = root,
    env = env,
    text = true,
    stdout = function(_, data)
      if not data then return end
      partial = partial .. data
      local lines = vim.split(partial, "\n", { plain = true })
      partial = table.remove(lines)
      vim.schedule(function()
        for _, line in ipairs(lines) do handle(line) end
      end)
    end,
    stderr = function(_, data)
      if data and data ~= "" then errors[#errors + 1] = vim.trim(data) end
    end,
  }, function(res)
    vim.schedule(function()
      if partial ~= "" then handle(partial) end
      finish(res.code)
    end)
  end)
  if not ok then
    running[k] = nil
    if handlers.on_done then handlers.on_done(false, nil, "no se pudo lanzar " .. provider.bin .. ": " .. tostring(job)) end
    return
  end
  entry.job = job
  return "started"
end

function M.cancel(root, name)
  local entry = running[key(root, name)]
  if entry and entry.job then
    entry.queue = {}
    entry.job:kill(15)
    return true
  end
  return false
end

--- Forget the conversation (memory and SOUL stay).
function M.reset_session(root, name)
  store.update(root, name, function(a) a.session_id = nil end)
  store.append_history(root, name, { role = "system", text = "Nueva sesión (la memoria se conserva)", source = "chat" })
end

--- Switch provider and/or model. A different provider can't resume the old
--- session, so its sessions (1:1 and in every channel) start fresh.
function M.set_model(root, name, provider_id, model)
  local agent = store.load(root, name)
  if not agent then return end
  local changed_provider = (agent.provider or "claude") ~= provider_id
  store.update(root, name, function(a)
    a.provider = provider_id
    a.model = (model and model ~= "" and model ~= "default") and model or nil
    if changed_provider then a.session_id = nil end
  end)
  if changed_provider then
    local channels = require("lenn.persistent-agents.channels")
    for _, ch in ipairs(channels.list(root)) do
      channels.update(root, ch, function(c) c.sessions[name] = nil; c.cursor[name] = nil end)
    end
  end
  local label = providers.label(store.load(root, name))
  store.append_history(root, name, { role = "system", source = "chat",
    text = "Ahora usa " .. label .. (changed_provider and " (nueva sesión, la memoria se conserva)" or "") })
  return label
end

return M
