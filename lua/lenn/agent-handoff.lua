-- Thread handoffs: compress a saved agent conversation into a summary file and
-- hand it to another thread (new or running).
--
--   summarize(thread)  read transcript (lenn.agent-context.transcripts), compress
--                      it with a headless summarizer, store it as Markdown
--   continue_in_new    start a new thread (any provider) with the summary as prompt
--   send_to_active     open the compose float with an @Handoff mention
--
-- Storage: <project root>/.nvmoon/handoffs/<YYYYMMDD-HHMMSS>-<slug>.md
-- (same project root as lenn.agent-roles). Each file has YAML-ish frontmatter
-- with the source thread, so a handoff can always be traced back.

local M = {}

M.config = {
  -- Headless summarizer: reads the prompt on stdin, writes the summary on stdout.
  -- No tools (pure text) and no session persistence (does not appear as a thread).
  summarizer = { "claude", "-p", "--model", "haiku", "--tools", "", "--no-session-persistence" },
  summarizer_name = "claude-haiku",
  timeout_ms = 180000,
  input_bytes = 240 * 1024,   -- transcript sent to the summarizer
  raw_bytes = 24 * 1024,      -- fallback when no summarizer: most recent part, uncompressed
}

local PROMPT = [[
Prepara un TRASPASO (handoff) entre sesiones de agentes de IA de programación.
Resume la conversación de abajo para que OTRO agente, que no tiene acceso a ella,
pueda continuar el trabajo sin repetir lo ya hecho.

Reglas:
- Escribe en el idioma de la conversación.
- Sé denso y concreto: rutas de archivos, nombres de funciones, comandos, mensajes de error exactos.
- No inventes nada que no esté en la conversación. Si algo quedó sin confirmar, dilo.
- Omite saludos, rodeos y pasos que se descartaron sin consecuencias.
- Máximo unas 600 palabras.

Responde SOLO con estas secciones en Markdown:
## Objetivo
## Estado actual
## Decisiones tomadas
## Archivos y código relevantes
## Pendiente / siguientes pasos
## Advertencias
]]

-- ─── Storage ────────────────────────────────────────────────────────────────

function M.dir(cwd)
  return vim.fs.joinpath(require("lenn.agent-roles").project_root(cwd), ".nvmoon", "handoffs")
end

local function slug(text)
  text = (text or "thread"):lower():gsub("[^%w]+", "-"):gsub("^-+", ""):gsub("-+$", "")
  return text:sub(1, 40) ~= "" and text:sub(1, 40) or "thread"
end

local function one_line(text)
  return ((text or ""):gsub("[\r\n]+", " "):gsub('"', "'"))
end

local function parse(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines then return nil end
  local meta, body_start = {}, 1
  if lines[1] == "---" then
    for i = 2, #lines do
      if lines[i] == "---" then body_start = i + 1; break end
      local key, value = lines[i]:match("^([%w_]+):%s*(.-)%s*$")
      if key then meta[key] = value:gsub('^"(.*)"$', "%1") end
    end
  end
  meta.path = path
  meta.body = vim.trim(table.concat(lines, "\n", body_start))
  meta.title = meta.title or vim.fn.fnamemodify(path, ":t:r")
  return meta
end
M.parse = parse

--- Handoffs of a project, newest first.
function M.list(cwd)
  local result = {}
  for _, path in ipairs(vim.fn.glob(M.dir(cwd) .. "/*.md", false, true)) do
    local h = parse(path)
    if h then table.insert(result, h) end
  end
  table.sort(result, function(a, b) return a.path > b.path end) -- filenames start with a timestamp
  return result
end

local function save(cwd, thread, body, info)
  local dir = M.dir(cwd)
  vim.fn.mkdir(dir, "p")
  local path = vim.fs.joinpath(dir, os.date("%Y%m%d-%H%M%S") .. "-" .. slug(thread.title) .. ".md")
  local lines = {
    "---",
    'title: "' .. one_line(thread.title or "Untitled thread") .. '"',
    "source_provider: " .. (thread.provider or "?"),
    "source_thread: " .. (thread.id or "?"),
    "source_cwd: " .. (thread.cwd or cwd),
    "created: " .. os.date("!%Y-%m-%dT%H:%M:%SZ"),
    "messages: " .. tostring(info.total),
    "method: " .. info.method,
    "---",
    "",
  }
  vim.list_extend(lines, vim.split(body, "\n", { plain = true }))
  if vim.fn.writefile(lines, path) ~= 0 then return nil end
  return path
end

-- ─── Summarize ──────────────────────────────────────────────────────────────

--- Transcript as text: the first user message (the original goal) is always
--- kept, then as many recent messages as fit.
local function transcript_text(messages, max_bytes)
  local transcripts = require("lenn.agent-context.transcripts")
  local text, info = transcripts.render(messages, max_bytes, #messages)
  if info.included < info.total and messages[1] and messages[1].role == "user" then
    local first = messages[1].text
    if #first > 4000 then first = first:sub(1, 4000) .. "\n… (truncated)" end
    text = "## User (primer mensaje)\n" .. first .. "\n\n… (" .. (info.total - info.included)
      .. " mensajes intermedios omitidos)\n\n" .. text
  end
  return text, info
end

--- thread = { provider, id, title, cwd }. cb(handoff|nil, err) on the main loop.
function M.summarize(thread, cb)
  cb = cb or function() end
  local transcripts = require("lenn.agent-context.transcripts")
  if not thread or not thread.id or not transcripts.supported(thread.provider) then
    return cb(nil, "no transcript reader for " .. tostring(thread and thread.provider))
  end
  local messages, err = transcripts.read(thread.provider, thread.id)
  if not messages then return cb(nil, err) end
  if #messages == 0 then return cb(nil, "thread has no messages") end
  local cwd = thread.cwd or vim.fn.getcwd()

  local function finish(body, method, info)
    local path = save(cwd, thread, body, { total = info.total, method = method })
    if not path then return cb(nil, "could not write handoff in " .. M.dir(cwd)) end
    cb(parse(path))
  end

  local exe = M.config.summarizer[1]
  if not exe or vim.fn.executable(exe) ~= 1 then
    local raw, info = transcript_text(messages, M.config.raw_bytes)
    vim.notify("Handoff: summarizer '" .. tostring(exe) .. "' not found, storing the recent transcript uncompressed",
      vim.log.levels.WARN)
    return finish(raw, "raw", info)
  end

  local text, info = transcript_text(messages, M.config.input_bytes)
  local input = PROMPT .. string.format('\n<transcript agent="%s" title="%s">\n%s\n</transcript>\n',
    thread.provider, one_line(thread.title), text)

  vim.notify(string.format("Handoff: summarizing “%s” (%d messages)…", thread.title or thread.id, info.total),
    vim.log.levels.INFO)
  -- Run outside the project so the summarizer never picks up project files or settings.
  vim.system(M.config.summarizer, { stdin = input, text = true, cwd = vim.fn.stdpath("cache"),
    timeout = M.config.timeout_ms }, function(result)
    vim.schedule(function()
      local summary = vim.trim(result.stdout or "")
      if result.code ~= 0 or summary == "" then
        local reason = vim.trim(result.stderr or "")
        local raw, raw_info = transcript_text(messages, M.config.raw_bytes)
        vim.notify("Handoff: summarizer failed (" .. (reason ~= "" and reason or ("exit " .. result.code))
          .. "), storing the recent transcript uncompressed", vim.log.levels.WARN)
        return finish(raw, "raw", raw_info)
      end
      finish(summary, M.config.summarizer_name, info)
    end)
  end)
end

-- ─── Hand it over ───────────────────────────────────────────────────────────

function M.prompt_for(handoff, instruction)
  local text = "Continúas el trabajo de una sesión anterior"
    .. (handoff.source_provider and (" (" .. handoff.source_provider .. ")") or "")
    .. ". Este es su resumen de traspaso:\n\n<handoff title=\"" .. one_line(handoff.title) .. "\">\n"
    .. handoff.body .. "\n</handoff>\n\n"
  if instruction and instruction ~= "" then
    return text .. instruction
  end
  return text .. "Confirma en dos líneas que entiendes el estado y continúa con los siguientes pasos pendientes."
end

--- Start a new thread with the handoff as initial prompt.
function M.continue_in_new(handoff, cwd)
  cwd = cwd or handoff.source_cwd or vim.fn.getcwd()
  local ws = require("lenn.agent-workspace")
  local providers = ws.get_providers()
  vim.ui.select(providers, {
    prompt = "Continue handoff in:",
    format_item = function(p) return string.format("%s %s", p.icon or "", p.name) end,
  }, function(provider)
    if not provider then return end
    vim.ui.input({ prompt = "Extra instruction (optional): " }, function(instruction)
      if instruction == nil then return end
      ws.start_thread_with_prompt(provider.name, cwd, M.prompt_for(handoff, instruction))
    end)
  end)
end

--- Open the compose float for the running session with the handoff attached.
function M.send_to_active(handoff)
  local item = require("lenn.agent-context.providers.handoff").make_item(handoff)
  require("lenn.agent-context.compose").open({ mentions = { item } })
end

-- ─── UI ─────────────────────────────────────────────────────────────────────

local function label(h)
  return string.format("%s  %s · %s", (h.created or ""):sub(1, 16):gsub("T", " "), h.title,
    h.source_provider or "?")
end
M.label = label

--- Pick a handoff. cb(handoff|nil). Uses Snacks with a preview when available.
function M.pick(cwd, cb, title)
  local handoffs = M.list(cwd)
  if #handoffs == 0 then
    vim.notify("No handoffs in " .. M.dir(cwd) .. " — press S on a thread to create one", vim.log.levels.INFO)
    return cb(nil)
  end
  if rawget(_G, "Snacks") and Snacks.picker then
    local items = {}
    for _, h in ipairs(handoffs) do
      items[#items + 1] = { text = label(h), handoff = h, file = h.path }
    end
    local chosen
    Snacks.picker.pick({
      title = title or "Handoffs",
      items = items,
      format = function(item)
        local h = item.handoff
        return {
          { (h.created or ""):sub(1, 10) .. " ", "Comment" },
          { h.title .. " " },
          { (h.source_provider or "?") .. " ", "Special" },
          { h.method == "raw" and "raw" or "", "WarningMsg" },
        }
      end,
      preview = "file",
      confirm = function(picker, item) chosen = item; picker:close() end,
      on_close = function() vim.schedule(function() cb(chosen and chosen.handoff or nil) end) end,
    })
    return
  end
  vim.ui.select(handoffs, { prompt = title or "Handoffs:", format_item = label }, cb)
end

--- Browse handoffs and act on one.
function M.browse(cwd)
  cwd = cwd or vim.fn.getcwd()
  M.pick(cwd, function(h)
    if not h then return end
    local actions = {
      { id = "new", label = "Continuar en un thread nuevo" },
      { id = "active", label = "Enviar a la sesión activa (compose)" },
      { id = "edit", label = "Abrir / editar resumen" },
      { id = "delete", label = "Borrar" },
    }
    vim.ui.select(actions, { prompt = h.title, format_item = function(a) return a.label end }, function(a)
      if not a then return end
      if a.id == "new" then M.continue_in_new(h, cwd)
      elseif a.id == "active" then M.send_to_active(h)
      elseif a.id == "edit" then vim.cmd.edit(vim.fn.fnameescape(h.path))
      elseif a.id == "delete" then
        if vim.fn.confirm("Delete handoff “" .. h.title .. "”?", "&Yes\n&No", 2) == 1 then
          vim.fn.delete(h.path)
          vim.notify("Handoff deleted", vim.log.levels.INFO)
        end
      end
    end)
  end)
end

--- Summarize a thread, then offer what to do with the result.
function M.create(thread)
  M.summarize(thread, function(h, err)
    if not h then
      vim.notify("Handoff failed: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    vim.notify("Handoff saved: " .. vim.fn.fnamemodify(h.path, ":~:."), vim.log.levels.INFO)
    vim.ui.select({ "Continuar en un thread nuevo", "Enviar a la sesión activa", "Abrir resumen", "Nada" },
      { prompt = "Handoff “" .. h.title .. "” listo:" }, function(choice)
        if choice == "Continuar en un thread nuevo" then M.continue_in_new(h)
        elseif choice == "Enviar a la sesión activa" then M.send_to_active(h)
        elseif choice == "Abrir resumen" then vim.cmd.edit(vim.fn.fnameescape(h.path)) end
      end)
  end)
end

--- Pick any saved thread and summarize it (current project first).
function M.create_from_picker(cwd)
  cwd = cwd or vim.fn.getcwd()
  local transcripts = require("lenn.agent-context.transcripts")
  require("lenn.agent-workspace").list_threads(function(threads)
    local mine, others = {}, {}
    for _, t in ipairs(threads or {}) do
      if t.id and transcripts.supported(t.provider) then
        table.insert(t.cwd == cwd and mine or others, t)
      end
    end
    local list = vim.list_extend(mine, others)
    vim.ui.select(list, {
      prompt = "Summarize thread:",
      format_item = function(t)
        return string.format("%s · %s · %s", t.provider, t.title or t.id, vim.fn.fnamemodify(t.cwd or "", ":t"))
      end,
    }, function(t) if t then M.create(t) end end)
  end)
end

--- :AgentHandoff — summarize the thread of the current agent terminal, or pick one.
function M.create_current_or_pick()
  local b = vim.b
  if b.agent_panel and b.agent_thread_id and b.agent_provider then
    return M.create({ provider = b.agent_provider, id = b.agent_thread_id,
      title = b.agent_task_title or (b.agent_provider .. " session"), cwd = b.agent_project_cwd })
  end
  M.create_from_picker()
end

-- ─── Transfer: one shortcut, any provider → any provider ────────────────────

local function norm(path)
  return path and (vim.fn.fnamemodify(path, ":p"):gsub("/+$", "")) or ""
end

--- The session the user is "in": the agent terminal under the cursor, else the active one.
local function current_session()
  local ws = require("lenn.agent-workspace")
  local buf = vim.api.nvim_get_current_buf()
  for _, s in ipairs(ws.running_sessions()) do
    if s.bufnr == buf then return s end
  end
  if vim.b[buf].agent_panel then
    return { provider = vim.b[buf].agent_provider, thread_id = vim.b[buf].agent_thread_id,
      cwd = vim.b[buf].agent_project_cwd, bufnr = buf, title = vim.b[buf].agent_task_title }
  end
  local active = ws.active_session()
  if active and active.bufnr then
    for _, s in ipairs(ws.running_sessions()) do
      if s.bufnr == active.bufnr then return s end
    end
  end
  return active
end

local function pick_thread(threads, cwd, prompt, cb)
  local transcripts = require("lenn.agent-context.transcripts")
  local mine, others = {}, {}
  for _, t in ipairs(threads or {}) do
    if t.id and transcripts.supported(t.provider) then
      table.insert(norm(t.cwd) == norm(cwd) and mine or others, t)
    end
  end
  vim.ui.select(vim.list_extend(mine, others), {
    prompt = prompt,
    format_item = function(t)
      return string.format("%s · %s · %s", t.provider, t.title or t.id, vim.fn.fnamemodify(t.cwd or "", ":t"))
    end,
  }, cb)
end

--- Find the saved thread behind a session. Fresh sessions don't know their id
--- yet: use the newest thread of the same provider + project updated since the
--- session started. Falls back to a picker.
local function resolve_source(session, cb)
  if session and session.thread_id and session.thread_id ~= "resume-picker" then
    return cb({ provider = session.provider, id = session.thread_id,
      title = session.title or (session.provider .. " session"), cwd = session.cwd })
  end
  require("lenn.agent-workspace").list_threads(function(threads)
    if session and session.provider then
      local best
      for _, t in ipairs(threads or {}) do
        if t.provider == session.provider and norm(t.cwd) == norm(session.cwd)
          and (t.updated or 0) >= (session.started_at or 0) - 5
          and (not best or (t.updated or 0) > (best.updated or 0)) then
          best = t
        end
      end
      if best then
        if session.raw then session.raw.thread_id = best.id end -- remember for next time
        return cb(best)
      end
    end
    pick_thread(threads, session and session.cwd or vim.fn.getcwd(), "Pass context FROM thread:", cb)
  end)
end

local function pick_target(source, cb)
  local ws = require("lenn.agent-workspace")
  local options = {}
  for _, s in ipairs(ws.running_sessions()) do
    if s.thread_id ~= source.id and s.job then
      table.insert(options, { kind = "session", session = s,
        label = string.format("→ %s — %s (abierta)", s.provider or "Agent", s.title or "session") })
    end
  end
  for _, p in ipairs(ws.get_providers()) do
    table.insert(options, { kind = "new", provider = p,
      label = string.format("+ Thread nuevo: %s %s", p.icon or "", p.name) })
  end
  table.insert(options, { kind = "save", label = "Solo guardar el resumen" })
  vim.ui.select(options, {
    prompt = "Pass context of “" .. (source.title or source.id) .. "” TO:",
    format_item = function(o) return o.label end,
  }, cb)
end

--- Reuse the newest handoff of this thread, or generate a fresh one.
local function get_handoff(source, cb)
  local existing
  for _, h in ipairs(M.list(source.cwd)) do
    if h.source_thread == source.id then existing = h; break end
  end
  if not existing then return M.summarize(source, cb) end
  vim.ui.select({ "Generar resumen nuevo", "Usar el resumen guardado (" .. (existing.created or "?") .. ")" },
    { prompt = "Este thread ya tiene un resumen:" }, function(choice)
      if not choice then return cb(nil, "cancelled") end
      if choice:match("^Usar") then return cb(existing) end
      M.summarize(source, cb)
    end)
end

local function deliver(h, target, instruction)
  if target.kind == "save" then
    vim.notify("Handoff saved: " .. vim.fn.fnamemodify(h.path, ":~:."), vim.log.levels.INFO)
    return
  end
  local text = M.prompt_for(h, instruction)
  local cwd = h.source_cwd and vim.fn.isdirectory(h.source_cwd) == 1 and h.source_cwd or vim.fn.getcwd()
  if target.kind == "new" then
    require("lenn.agent-workspace").start_thread_with_prompt(target.provider.name, cwd, text)
    vim.notify("Context passed to a new " .. target.provider.name .. " thread", vim.log.levels.INFO)
  else
    local s = target.session
    local ok, err = require("lenn.agent-context.compose").paste(s.job, s.provider, text)
    if not ok then
      vim.notify("Could not send to " .. (s.provider or "session") .. ": " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    require("lenn.agent-workspace").focus_session(s)
    vim.notify("Context passed to " .. (s.provider or "session") .. " — " .. (s.title or ""), vim.log.levels.INFO)
  end
end

--- Pass the context of one thread to another, whatever the providers.
--- opts.source = thread { provider, id, title, cwd } to skip source detection.
function M.transfer(opts)
  opts = opts or {}
  local function with_source(source)
    if not source then return end
    if not require("lenn.agent-context.transcripts").supported(source.provider) then
      return vim.notify("Cannot read " .. tostring(source.provider) .. " transcripts", vim.log.levels.WARN)
    end
    pick_target(source, function(target)
      if not target then return end
      local function go(instruction)
        get_handoff(source, function(h, err)
          if not h then
            if err ~= "cancelled" then vim.notify("Handoff failed: " .. tostring(err), vim.log.levels.ERROR) end
            return
          end
          deliver(h, target, instruction)
        end)
      end
      if target.kind == "save" then return go(nil) end
      vim.ui.input({ prompt = "Instrucción para el thread destino (opcional): " }, function(instruction)
        if instruction == nil then return end
        go(instruction)
      end)
    end)
  end
  if opts.source then return with_source(opts.source) end
  resolve_source(current_session(), with_source)
end

vim.api.nvim_create_user_command("AgentTransfer", function() M.transfer() end,
  { desc = "Pass the context of the current thread to another thread (any provider)" })

vim.api.nvim_create_user_command("AgentHandoff", function() M.create_current_or_pick() end,
  { desc = "Summarize an agent thread into a handoff" })
vim.api.nvim_create_user_command("AgentHandoffs", function() M.browse() end,
  { desc = "Browse handoffs: continue in a new thread, send, edit, delete" })

return M
