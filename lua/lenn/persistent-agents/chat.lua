-- Persistent agents — conversation view (WhatsApp-style bubbles).
--
--                       ╭─────────────────────╮
--                       │ corre los tests     │      ← you, right
--                       ╰─────────────── 10:32 ╯
--   ╭──────────────────────────╮
--   │ 12 pasan, 1 falla en …   │                     ← agent, left
--   ╰─ 10:33 ──────────────────╯
--               ⚙ Bash: npm test                     ← tool calls, centered
--
-- Used standalone (:AgentChat opens its own split) or embedded in the messenger
-- (Plan mode), which hands in the windows to draw in.
--
-- A conversation is either an agent's 1:1 chat (name = "vigia") or a channel
-- (name = "#general"): in a channel each agent bubble carries the agent's name.
-- Channel keys: a añadir agente (o click en «󰀄 Añadir agente») · g gestionar miembros
--               e propósito · R nuevas sesiones · x cancelar ronda
--
-- Conversation keys: M (or click the winbar button) proveedor / modelo
--                    i escribir · x cancelar · R nueva sesión · m MEMORY.md
--                    s SOUL.md · t tareas programadas · c comandos · q cerrar/volver
-- Input keys:        <CR> enviar · <C-j> nueva línea · <C-k> ir a la conversación

local store = require("lenn.persistent-agents.store")
local runner = require("lenn.persistent-agents.runner")
local channels = require("lenn.persistent-agents.channels")

local M = {}

local chats = {} -- root|name -> { root, name, buf, input, win, input_win, on_quit, live, live_tools, base }

local ns = vim.api.nvim_create_namespace("lenn_persistent_chat")
local ns_input = vim.api.nvim_create_namespace("lenn_persistent_chat_input")

local function key(root, name) return root .. "|" .. name end
local function valid_buf(b) return b and vim.api.nvim_buf_is_valid(b) end
local function valid_win(w) return w and vim.api.nvim_win_is_valid(w) end
local function hhmm(ts) return os.date("%H:%M", ts or os.time()) end
local dw = vim.fn.strdisplaywidth

-- Agents in a channel get a stable colour each (by name).
local AGENT_COLORS = { "DiagnosticInfo", "DiagnosticHint", "Special", "Constant", "Function", "String", "Type" }
local function agent_hl(name)
  local h = 0
  for i = 1, #name do h = (h * 31 + name:byte(i)) % 1000 end
  return AGENT_COLORS[h % #AGENT_COLORS + 1]
end

local function set_hl()
  local groups = {
    LennChatMine = "DiagnosticOk",       -- your bubble border
    LennChatTheirs = "FloatBorder",      -- agent bubble border
    LennChatTime = "Comment",
    LennChatLabel = "DiagnosticWarn",    -- "⏰ daily 09:00" on scheduled messages
    LennChatSystem = "Comment",          -- tool calls, queued notes
    LennChatError = "DiagnosticError",
    LennChatDay = "Title",
    LennChatPlaceholder = "Comment",
    LennChatModel = "PmenuSel",          -- provider · model button in the winbar
    LennChatChip = "Pmenu",              -- a pending attachment
    LennChatChipX = "DiagnosticError",
  }
  for group, link in pairs(groups) do vim.api.nvim_set_hl(0, group, { link = link, default = true }) end
end
set_hl()
vim.api.nvim_create_autocmd("ColorScheme", { callback = set_hl })

-- ─── Layout helpers ─────────────────────────────────────────────────────────

--- Word wrap to `width` display cells, keeping each paragraph's indentation.
local function wrap(text, width)
  local out = {}
  for _, para in ipairs(vim.split((text or ""):gsub("\t", "  "), "\n", { plain = true })) do
    local indent = para:match("^(%s*)")
    if dw(indent) > width / 2 then indent = "" end
    local line = indent
    local function push() out[#out + 1] = line; line = indent end
    for word in para:gmatch("%S+") do
      while dw(word) > width - dw(indent) do -- a word longer than the bubble: hard split
        if line ~= indent then push() end
        local n = width - dw(indent)
        out[#out + 1] = indent .. vim.fn.strcharpart(word, 0, n)
        word = vim.fn.strcharpart(word, n)
      end
      if word ~= "" then
        if line == indent then line = line .. word
        elseif dw(line) + 1 + dw(word) <= width then line = line .. " " .. word
        else push(); line = line .. word end
      end
    end
    push()
  end
  while #out > 1 and vim.trim(out[#out]) == "" do table.remove(out) end
  return out
end

--- Lines + highlights for one bubble. hl rows are relative to the bubble.
local function bubble(text, opts)
  local width = opts.width
  local inner = math.max(8, math.floor(width * 0.78) - 4)
  local body = wrap(text, inner)
  local tl = " " .. opts.time .. " "
  local label = opts.label and (" " .. opts.label .. " ") or nil
  local bw = math.max(dw(tl) - 1, label and dw(label) or 0, 1)
  for _, l in ipairs(body) do bw = math.max(bw, dw(l)) end
  local L = bw + 2
  local pad = string.rep(" ", opts.mine and math.max(0, width - (bw + 4) - 1) or 1)
  local border = opts.mine and "LennChatMine" or "LennChatTheirs"

  local lines, hl = {}, {}
  local function add(line, marks)
    lines[#lines + 1] = pad .. line
    for _, m in ipairs(marks) do
      hl[#hl + 1] = { #lines - 1, #pad + m[1], m[2] and (#pad + m[2]) or -1, m[3] }
    end
  end

  if label then
    local top = "╭─" .. label .. string.rep("─", L - 1 - dw(label)) .. "╮"
    add(top, { { 0, nil, border }, { #"╭─", #"╭─" + #label, opts.label_hl or "LennChatLabel" } })
  else
    add("╭" .. string.rep("─", L) .. "╮", { { 0, nil, border } })
  end
  for _, l in ipairs(body) do
    local line = "│ " .. l .. string.rep(" ", bw - dw(l)) .. " │"
    add(line, { { 0, #"│", border }, { #line - #"│", nil, border } })
  end
  if opts.mine then
    local left = "╰" .. string.rep("─", L - dw(tl) - 1)
    add(left .. tl .. "─╯", { { 0, nil, border }, { #left, #left + #tl, "LennChatTime" } })
  else
    add("╰─" .. tl .. string.rep("─", L - dw(tl) - 1) .. "╯",
      { { 0, nil, border }, { #"╰─", #"╰─" + #tl, "LennChatTime" } })
  end
  return lines, hl
end

local function centered(text, width, group)
  local t = vim.fn.strcharpart(text, 0, width - 2)
  local pad = string.rep(" ", math.max(0, math.floor((width - dw(t)) / 2)))
  return pad .. t, { { 0, #pad, -1, group } }
end

local function day_label(ts)
  local d = os.date("%Y%m%d", ts)
  if d == os.date("%Y%m%d") then return "Hoy" end
  if d == os.date("%Y%m%d", os.time() - 86400) then return "Ayer" end
  return os.date("%d/%m/%Y", ts)
end

local function win_width(chat)
  if valid_win(chat.win) then
    local info = vim.fn.getwininfo(chat.win)[1]
    return math.max(24, vim.api.nvim_win_get_width(chat.win) - (info and info.textoff or 0) - 1)
  end
  return 80
end

local function schedule_label(chat, source)
  local id = source and source:match("^schedule:(.+)$")
  if not id or chat.channel then return nil end
  local agent = store.load(chat.root, chat.name)
  for _, s in ipairs(agent and agent.schedules or {}) do
    if s.id == id then return "⏰ " .. s.spec end
  end
  return "⏰ tarea programada"
end

--- Lines + highlights (absolute rows from 0) for a list of history entries.
local function build(chat, entries, width, last_day)
  local lines, hl = {}, {}
  local function put(ls, hs)
    local base = #lines
    vim.list_extend(lines, ls)
    for _, h in ipairs(hs) do hl[#hl + 1] = { base + h[1], h[2], h[3], h[4] } end
  end
  for _, e in ipairs(entries) do
    local day = day_label(e.ts or os.time())
    if day ~= last_day then
      local l, h = centered("── " .. day .. " ──", width, "LennChatDay")
      put({ "", l, "" }, { { 1, h[1][2], h[1][3], h[1][4] } })
      last_day = day
    end
    if e.role == "user" or e.role == "assistant" then
      local text = e.text ~= "" and e.text or "(sin respuesta)"
      if e.attachments and #e.attachments > 0 then
        local chips = {}
        for _, a in ipairs(e.attachments) do chips[#chips + 1] = M.attachment_icon(a.kind) .. " " .. a.label end
        text = table.concat(chips, "\n") .. (e.text ~= "" and ("\n\n" .. e.text) or "")
      end
      local label, label_hl
      if e.role == "user" then
        label = schedule_label(chat, e.source)
      elseif chat.channel and e.agent then
        label, label_hl = "󰚩 " .. e.agent, agent_hl(e.agent)
      end
      local l, h = bubble(text, { mine = e.role == "user", time = hhmm(e.ts), width = width,
        label = label, label_hl = label_hl })
      put(l, h)
      put({ "" }, {})
    else
      local is_error = (e.text or ""):find("^Error") ~= nil
      local icon = e.role == "tool" and "⚙ " or (e.role == "queued" and "⏳ " or (is_error and "⚠ " or "· "))
      local who = (chat.channel and e.agent) and (e.agent .. " · ") or ""
      local l, h = centered(icon .. who .. (e.text or ""):gsub("\n", " "), width,
        e.role == "system" and (e.text or ""):find("^Error") and "LennChatError" or "LennChatSystem")
      put({ l }, h)
    end
  end
  return lines, hl, last_day
end

-- ─── Rendering ──────────────────────────────────────────────────────────────

local function set_lines(buf, first, last, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, first, last, false, lines)
  vim.bo[buf].modifiable = false
end

local function apply_hl(buf, offset, hl)
  for _, h in ipairs(hl) do
    local row = offset + h[1]
    local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    local end_col = (h[3] == -1 or h[3] > #line) and #line or h[3]
    if h[2] < end_col then
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, h[2], { end_col = end_col, hl_group = h[4] })
    end
  end
end

local function scroll_bottom(chat)
  if valid_win(chat.win) and vim.api.nvim_win_get_buf(chat.win) == chat.buf then
    pcall(vim.api.nvim_win_set_cursor, chat.win, { vim.api.nvim_buf_line_count(chat.buf), 0 })
  end
end

local function shown(chat)
  return valid_win(chat.win) and vim.api.nvim_win_get_buf(chat.win) == chat.buf
end

local function statusline(s) return (s:gsub("%%", "%%%%")) end

local function history(chat)
  if chat.channel then return (channels.history(chat.root, chat.channel, 300)) end
  return store.history(chat.root, chat.name, 300)
end

local function busy(chat)
  if chat.channel then return channels.is_busy(chat.root, chat.channel) end
  -- A turn in a channel streams there, not into the 1:1 chat
  local source = runner.source(chat.root, chat.name)
  return source ~= nil and not source:match("^channel:")
end

local function update_winbar(chat)
  if not shown(chat) then return end
  if chat.channel then
    local ch = channels.load(chat.root, chat.channel) or { members = {} }
    local current = channels.current_agent(chat.root, chat.channel)
    local status = current and ("%#DiagnosticOk#" .. statusline(current) .. " escribiendo…%*")
      or ("%#Comment#" .. #ch.members .. " agentes: " .. statusline(table.concat(ch.members, ", ")) .. "%*")
    vim.wo[chat.win].winbar = " %#Title#󰭹 #" .. statusline(chat.channel) .. "%*  " .. status
      .. "%=%@v:lua.LennChannelAddClick@%#LennChatModel# 󰀄 Añadir agente %*%X "
      .. "%@v:lua.LennAgentModelClick@%#LennChatModel# 󰧑 modelos ▾ %*%X"
      .. "%#Comment# @nombre · g miembros · e propósito %*"
    return
  end
  local agent = store.load(chat.root, chat.name) or { schedules = {} }
  local status
  local source = runner.source(chat.root, chat.name)
  if source and source:match("^channel:") then
    status = "%#Comment#en #" .. statusline(source:sub(9)) .. "…%*"
  elseif source then
    status = "%#DiagnosticOk#escribiendo…%*"
  else
    local next_run = require("lenn.persistent-agents").next_run(agent)
    status = next_run and ("%#Comment#⏰ " .. require("lenn.persistent-agents").when(next_run) .. "%*")
      or "%#Comment#en línea%*"
  end
  -- Clickable provider · model selector (same as `M`)
  local model = "%@v:lua.LennAgentModelClick@%#LennChatModel# 󰧑 "
    .. statusline(require("lenn.persistent-agents.providers").label(agent)) .. " ▾ %*%X"
  vim.wo[chat.win].winbar = " %#Title#󰚩 " .. statusline(chat.name) .. "%*  " .. status .. "%=" .. model
    .. "%#Comment# m memoria · s soul · t tareas · c comandos %*"
end

local function notify_messenger()
  local ok, messenger = pcall(require, "lenn.persistent-agents.messenger")
  if ok then messenger.refresh() end
end

--- Full redraw from history (+ the streaming reply, if any).
function M.render(chat)
  if not valid_buf(chat.buf) then return end
  local width = win_width(chat)
  local lines, hl, last_day = build(chat, history(chat), width)
  if #lines == 0 then
    local hint = chat.channel
      and ("Escribe en #" .. chat.channel .. ": responden todos, o usa @nombre para hablar con uno")
      or ("Escribe para empezar a hablar con " .. chat.name)
    lines = { "", (centered(hint, width, "LennChatSystem")) }
    hl = { { 1, 0, -1, "LennChatSystem" } }
  end
  chat.base, chat.last_day, chat.live_tools = #lines, last_day, {}
  if chat.live == nil and busy(chat) then chat.live = "" end
  set_lines(chat.buf, 0, -1, lines)
  vim.api.nvim_buf_clear_namespace(chat.buf, ns, 0, -1)
  apply_hl(chat.buf, 0, hl)
  if chat.live then M.render_live(chat) end
  scroll_bottom(chat)
  update_winbar(chat)
  if shown(chat) then
    if chat.channel then
      channels.update(chat.root, chat.channel, function(c) c.last_seen = os.time() end)
    else
      store.update(chat.root, chat.name, function(a) a.last_seen = os.time() end)
    end
  end
  notify_messenger()
end

--- Redraws only the tail: tool calls of the current turn + the streaming bubble.
function M.render_live(chat)
  if not (valid_buf(chat.buf) and chat.base) then return end
  local width = win_width(chat)
  local entries = {}
  for _, t in ipairs(chat.live_tools or {}) do entries[#entries + 1] = { role = "tool", text = t, ts = os.time() } end
  for _, e in ipairs(entries) do e.agent = chat.live_agent end
  entries[#entries + 1] = { role = "assistant", text = chat.live ~= "" and chat.live or "escribiendo…",
    ts = os.time(), agent = chat.live_agent }
  local lines, hl = build(chat, entries, width, chat.last_day)
  set_lines(chat.buf, chat.base, -1, lines)
  vim.api.nvim_buf_clear_namespace(chat.buf, ns, chat.base, -1)
  apply_hl(chat.buf, chat.base, hl)
  scroll_bottom(chat)
end

--- Handlers for runner.send that stream into the chat if it exists (now or
--- later). `done` is called first; the redraw is deferred because the runner
--- marks the agent idle (or starts the next queued message) right after.
function M.handlers(root, name, done)
  return {
    on_text = function(delta)
      local chat = chats[key(root, name)]
      if not chat then return end
      chat.live = (chat.live or "") .. delta
      M.render_live(chat)
    end,
    on_tool = function(summary)
      local chat = chats[key(root, name)]
      if not chat then return end
      chat.live = chat.live or ""
      chat.live_tools = chat.live_tools or {}
      table.insert(chat.live_tools, summary)
      M.render_live(chat)
    end,
    on_done = function(ok, reply, err)
      if done then done(ok, reply, err) end
      vim.schedule(function()
        local chat = chats[key(root, name)]
        if chat then
          chat.live = busy(chat) and "" or nil
          M.render(chat)
        else
          notify_messenger()
        end
      end)
    end,
  }
end

--- UI callbacks for channels.send: each agent's turn streams into the channel.
function M.channel_ui(root, channel)
  local k = key(root, "#" .. channel)
  return {
    handlers = function(agent)
      local chat = chats[k]
      if chat then
        chat.live, chat.live_agent, chat.live_tools = "", agent, {}
        M.render(chat)
      end
      local h = M.handlers(root, "#" .. channel, function(ok, _, err)
        if not ok then vim.notify(agent .. " en #" .. channel .. ": " .. (err or "error"), vim.log.levels.ERROR,
          { title = "Agentes" }) end
      end)
      return h
    end,
    finished = function()
      vim.schedule(function()
        local chat = chats[k]
        if chat then chat.live, chat.live_agent = nil, nil; M.render(chat) else notify_messenger() end
      end)
    end,
  }
end

-- ─── Attachments ────────────────────────────────────────────────────────────
-- Reuses lenn.agent-context providers (files, threads, agent chats, images,
-- audio, selection, branch diff…). Pending attachments show as chips in the
-- input bar; on send they are resolved into a <context> block for the agent.

local ATTACH_ICONS = {
  files = "󰈙", image = "󰋩", audio = "󰍬", threads = "", agent_chats = "󰭻",
  selection = "󰒉", branch_diff = "", symbols = "󰊕", handoff = "󰆴",
}

function M.attachment_icon(kind) return ATTACH_ICONS[kind] or "󰁦" end

--- "@Image:shot.png" → "shot.png"
local function chip_label(item)
  return ((item.label or item.key or "?"):gsub("^@", ""):gsub("^%a+:", ""))
end

local update_input_bar -- defined with the windows

function M.attach_menu(chat)
  local ctxmod = require("lenn.agent-context")
  local ctx = { cwd = chat.root, exclude = chat.name }
  local cats = {}
  for _, c in ipairs(ctxmod.categories) do
    local provider = ctxmod.provider(c.id)
    local ok = provider and (not provider.available or provider.available(ctx))
    if ok then cats[#cats + 1] = { id = c.id, provider = provider } end
  end
  local names = {
    files = "Archivo o carpeta", threads = "Hilo de un agente de código", agent_chats = "Chat de un agente o canal",
    image = "Imagen", audio = "Audio / nota de voz", selection = "Selección del editor",
    branch_diff = "Diff de la rama", symbols = "Símbolo (LSP)", handoff = "Handoff",
  }
  vim.ui.select(cats, {
    prompt = "Adjuntar a " .. chat.name,
    format_item = function(c) return M.attachment_icon(c.id) .. "  " .. (names[c.id] or c.provider.name) end,
  }, function(c)
    if not c then return end
    c.provider.items(ctx, function(item)
      if not item then return end
      chat.pending = chat.pending or {}
      for _, p in ipairs(chat.pending) do
        if p.item.key == item.key then return end -- already attached
      end
      table.insert(chat.pending, { item = item, provider = c.provider, kind = c.id })
      update_input_bar(chat)
      if valid_win(chat.input_win) then
        vim.api.nvim_set_current_win(chat.input_win)
        vim.cmd("startinsert!")
      end
    end)
  end)
end

function M.detach(chat, index)
  if not chat.pending or #chat.pending == 0 then return end
  table.remove(chat.pending, index or #chat.pending)
  update_input_bar(chat)
end

--- Resolves the pending attachments. Returns context, meta, images (or nil if none).
local function take_attachments(chat)
  if not chat.pending or #chat.pending == 0 then return nil end
  local ctxmod = require("lenn.agent-context")
  -- Images are copied into the project so every provider may read them
  local dir = chat.root .. "/.nvmoon/attachments"
  local meta, images, entries = {}, {}, {}
  for _, p in ipairs(chat.pending) do
    local item = p.item
    if p.kind == "image" and item.path and not vim.startswith(item.path, chat.root .. "/") then
      vim.fn.mkdir(dir, "p")
      local copy = dir .. "/" .. os.date("%Y%m%d-%H%M%S-") .. vim.fn.fnamemodify(item.path, ":t")
      if vim.uv.fs_copyfile(item.path, copy) then item.path = copy end
    end
    if p.kind == "image" and item.path then images[#images + 1] = item.path end
    meta[#meta + 1] = { kind = p.kind, label = chip_label(item), path = item.path }
    entries[#entries + 1] = { item = item, provider = p.provider }
  end
  local context, warnings = require("lenn.agent-context.resolve").resolve_all(entries, { cwd = chat.root },
    ctxmod.config.limits)
  if #warnings > 0 then
    vim.notify(table.concat(warnings, "\n"), vim.log.levels.WARN, { title = "Adjuntos" })
  end
  chat.pending = {}
  update_input_bar(chat)
  return context, meta, images
end

function _G.LennChatDetach(index)
  local win = vim.fn.getmousepos().winid
  for _, chat in pairs(chats) do
    if chat.input_win == win then return M.detach(chat, index) end
  end
end

function _G.LennChatAttachClick()
  local win = vim.fn.getmousepos().winid
  for _, chat in pairs(chats) do
    if chat.input_win == win or chat.win == win then return M.attach_menu(chat) end
  end
end

-- ─── Sending ────────────────────────────────────────────────────────────────

local function send(chat)
  if not valid_buf(chat.input) then return end
  local text = vim.trim(table.concat(vim.api.nvim_buf_get_lines(chat.input, 0, -1, false), "\n"))
  local has_attachments = chat.pending and #chat.pending > 0
  if text == "" and not has_attachments then return end
  vim.api.nvim_buf_set_lines(chat.input, 0, -1, false, { "" })

  local context, meta, images = take_attachments(chat)
  if context == "" then context = nil end
  local prompt = text ~= "" and text or "Te comparto estos adjuntos."
  if context then prompt = prompt .. "\n\n" .. context end

  if chat.channel then
    channels.send(chat.root, chat.channel, text, M.channel_ui(chat.root, chat.channel),
      { context = context, attachments = meta, images = images })
    M.render(chat)
    return
  end
  local status = runner.send(chat.root, chat.name, prompt, M.handlers(chat.root, chat.name, function(ok, _, err)
    if not ok then vim.notify(chat.name .. ": " .. (err or "error"), vim.log.levels.ERROR, { title = "Agentes" }) end
  end), { source = "chat", display_text = text, attachments = meta, images = images })

  if status == "queued" then
    local width = win_width(chat)
    local l = centered("⏳ En cola: " .. text:gsub("\n", " "), width, "LennChatSystem")
    set_lines(chat.buf, -1, -1, { l })
    scroll_bottom(chat)
  elseif status == "started" then
    chat.live = ""
    M.render(chat) -- your bubble (already in history) + "escribiendo…"
  end
end

-- ─── Side files ─────────────────────────────────────────────────────────────

local function edit_side_file(chat, file)
  local path = store.agent_dir(chat.root, chat.name) .. "/" .. file
  local ok, messenger = pcall(require, "lenn.persistent-agents.messenger")
  if chat.on_quit and ok then return messenger.edit_file(path) end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(win)
    if win ~= chat.win and win ~= chat.input_win and vim.api.nvim_win_get_config(win).relative == ""
      and vim.bo[b].buftype == "" then
      vim.api.nvim_set_current_win(win)
      vim.cmd("edit " .. vim.fn.fnameescape(path))
      return
    end
  end
  vim.cmd("topleft vsplit " .. vim.fn.fnameescape(path))
end

local function edit_commands(chat)
  local agent = store.load(chat.root, chat.name)
  vim.ui.input({
    prompt = "Comandos permitidos (separados por ;  ej. npm test; git log:*): ",
    default = table.concat(agent.commands, "; "),
  }, function(input)
    if input == nil then return end
    local commands = {}
    for _, c in ipairs(vim.split(input, ";", { plain = true })) do
      if vim.trim(c) ~= "" then commands[#commands + 1] = vim.trim(c) end
    end
    store.update(chat.root, chat.name, function(a) a.commands = commands end)
    M.render(chat)
  end)
end

-- ─── Buffers & windows ──────────────────────────────────────────────────────

local function quit(chat)
  if chat.on_quit then chat.on_quit() else M.close(chat.root, chat.name) end
end

local function focus_input(chat)
  if valid_win(chat.input_win) then
    vim.api.nvim_set_current_win(chat.input_win)
    vim.cmd("startinsert!")
  end
end

local function placeholder(chat)
  if not valid_buf(chat.input) then return end
  vim.api.nvim_buf_clear_namespace(chat.input, ns_input, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(chat.input, 0, -1, false)
  if #lines <= 1 and (lines[1] or "") == "" then
    vim.api.nvim_buf_set_extmark(chat.input, ns_input, 0, 0, {
      virt_text = { { chat.channel and ("Escribe en #" .. chat.channel .. "  (@nombre para mencionar)…")
        or ("Escribe un mensaje a " .. chat.name .. "…"), "LennChatPlaceholder" } },
      virt_text_pos = "overlay",
    })
  end
end

local function model_menu(chat)
  local pa = require("lenn.persistent-agents")
  local function done() M.render(chat) end
  if not chat.channel then return pa.model_menu(chat.root, chat.name, done) end
  local ch = channels.load(chat.root, chat.channel)
  if not ch or #ch.members == 0 then return end
  local labels = {}
  for _, m in ipairs(ch.members) do
    local a = store.load(chat.root, m)
    labels[m] = a and require("lenn.persistent-agents.providers").label(a) or "?"
  end
  vim.ui.select(ch.members, {
    prompt = "Cambiar modelo de… (#" .. chat.channel .. ")",
    format_item = function(m) return "󰚩 " .. m .. "  ·  " .. labels[m] end,
  }, function(m) if m then pa.model_menu(chat.root, m, done) end end)
end

--- Click on a channel's "Añadir agente" button.
function _G.LennChannelAddClick()
  local win = vim.fn.getmousepos().winid
  for _, chat in pairs(chats) do
    if chat.win == win and shown(chat) and chat.channel then
      return require("lenn.persistent-agents").channel_add(chat.root, chat.channel, function() M.render(chat) end)
    end
  end
end

--- Click on the winbar's model button: the chat is the one under the mouse.
function _G.LennAgentModelClick()
  local win = vim.fn.getmousepos().winid
  for _, chat in pairs(chats) do
    if chat.win == win and shown(chat) then return model_menu(chat) end
  end
end

local function setup_keymaps(chat)
  local function map(buf, mode, lhs, fn, desc)
    vim.keymap.set(mode, lhs, fn, { buffer = buf, silent = true, nowait = true, desc = "Agente: " .. desc })
  end
  local t = chat.buf
  map(t, "n", "i", function() focus_input(chat) end, "escribir")
  if not chat.channel then map(t, "n", "a", function() focus_input(chat) end, "escribir") end
  map(t, "n", "q", function() quit(chat) end, "cerrar / volver a contactos")
  map(t, "n", "M", function() model_menu(chat) end, "cambiar proveedor / modelo")
  if chat.channel then
    local pa = function() return require("lenn.persistent-agents") end
    map(t, "n", "x", function()
      if channels.cancel(chat.root, chat.channel) then vim.notify("Ronda cancelada") end
    end, "cancelar ronda")
    map(t, "n", "R", function()
      if vim.fn.confirm("¿Nuevas sesiones para todos los miembros?", "&Sí\n&No", 2) == 1 then
        channels.reset_sessions(chat.root, chat.channel)
        M.render(chat)
      end
    end, "nuevas sesiones")
    map(t, "n", "a", function() pa().channel_add(chat.root, chat.channel, function() M.render(chat) end) end,
      "añadir agente (existente o nuevo)")
    map(t, "n", "g", function() pa().channel_members(chat.root, chat.channel, function() M.render(chat) end) end,
      "gestionar miembros (añadir / quitar)")
    map(t, "n", "e", function() pa().channel_purpose(chat.root, chat.channel, function() M.render(chat) end) end,
      "propósito")
  else
  map(t, "n", "x", function()
    if runner.cancel(chat.root, chat.name) then vim.notify("Cancelado") end
  end, "cancelar")
  map(t, "n", "R", function()
    if vim.fn.confirm("¿Empezar una nueva sesión? (la memoria se conserva)", "&Sí\n&No", 2) == 1 then
      runner.reset_session(chat.root, chat.name)
      M.render(chat)
    end
  end, "nueva sesión")
  map(t, "n", "m", function() edit_side_file(chat, "MEMORY.md") end, "editar memoria")
  map(t, "n", "s", function() edit_side_file(chat, "SOUL.md") end, "editar soul")
  map(t, "n", "c", function() edit_commands(chat) end, "comandos permitidos")
  map(t, "n", "t", function()
    require("lenn.persistent-agents").schedules_menu(chat.root, chat.name)
  end, "tareas programadas")
  end

  local i = chat.input
  map(i, { "i", "n" }, "<C-a>", function() vim.cmd("stopinsert"); M.attach_menu(chat) end, "adjuntar")
  map(t, "n", "<C-a>", function() M.attach_menu(chat) end, "adjuntar")
  map(i, { "i", "n" }, "<C-x>", function() M.detach(chat) end, "quitar el último adjunto")
  map(i, "i", "<CR>", function() send(chat) end, "enviar")
  map(i, "n", "<CR>", function() send(chat) end, "enviar")
  map(i, "i", "<C-j>", function() vim.api.nvim_put({ "", "" }, "c", false, true) end, "nueva línea")
  map(i, "n", "q", function() quit(chat) end, "cerrar / volver a contactos")
  map(i, { "n", "i" }, "<C-k>", function()
    if valid_win(chat.win) then vim.cmd("stopinsert"); vim.api.nvim_set_current_win(chat.win) end
  end, "ir a la conversación")
end

local function scratch(name, ft)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = ft
  pcall(vim.api.nvim_buf_set_name, buf, name)
  return buf
end

local function ensure_bufs(chat)
  if not valid_buf(chat.buf) then
    chat.buf = scratch((chat.channel and "channel://" or "agent://") .. chat.name, "lenn-agent-chat")
    vim.bo[chat.buf].modifiable = false
  end
  if not valid_buf(chat.input) then
    chat.input = scratch((chat.channel and "channel://" or "agent://") .. chat.name .. "/input", "markdown")
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufEnter" }, {
      buffer = chat.input, callback = function() placeholder(chat) end,
    })
  end
  setup_keymaps(chat)
  placeholder(chat)
end

local function style(win, input)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].statuscolumn = ""
  vim.wo[win].cursorline = false
  vim.wo[win].list = false
  vim.wo[win].wrap = input and true or false
  vim.wo[win].linebreak = true
  vim.wo[win].winfixwidth = true
  if input then vim.wo[win].winfixheight = true end
end

local INPUT_HINTS = "%#Comment#<CR> enviar · <C-a> adjuntar · <C-j> línea · <C-k> conversación%*"

--- Input bar: the attach button + pending attachments as chips (click ✕ to remove).
update_input_bar = function(chat)
  if not (valid_win(chat.input_win) and vim.api.nvim_win_get_buf(chat.input_win) == chat.input) then return end
  local bar = " %@v:lua.LennChatAttachClick@%#LennChatModel# 󰁦 Adjuntar %*%X "
  if chat.pending and #chat.pending > 0 then
    for i, p in ipairs(chat.pending) do
      local label = vim.fn.strcharpart(chip_label(p.item), 0, 28)
      bar = bar .. "%#LennChatChip# " .. M.attachment_icon(p.kind) .. " " .. statusline(label)
        .. (p.item.transcribing and " …" or "") .. " %*"
        .. "%" .. i .. "@v:lua.LennChatDetach@%#LennChatChipX#✕%*%X "
    end
    bar = bar .. "%=%#Comment#<C-x> quitar último%*"
  else
    bar = bar .. INPUT_HINTS
  end
  vim.wo[chat.input_win].winbar = bar
end

local function get(root, name)
  local k = key(root, name)
  chats[k] = chats[k] or { root = root, name = name, channel = name:match("^#(.+)$") }
  return chats[k]
end

--- Shows an agent's conversation in the given windows (the messenger's).
--- opts.on_quit: what `q` does. opts.focus = "input" | "conversation" | nil.
function M.show(root, name, win, input_win, opts)
  opts = opts or {}
  local chat = get(root, name)
  ensure_bufs(chat)
  -- Whoever was drawn in these windows no longer owns them.
  for _, other in pairs(chats) do
    if other ~= chat and (other.win == win or other.input_win == input_win) then
      other.win, other.input_win = nil, nil
    end
  end
  chat.win, chat.input_win, chat.on_quit = win, input_win, opts.on_quit
  vim.api.nvim_win_set_buf(win, chat.buf)
  vim.api.nvim_win_set_buf(input_win, chat.input)
  style(win)
  style(input_win, true)
  update_input_bar(chat)
  M.render(chat)
  if opts.focus == "input" then focus_input(chat)
  elseif opts.focus == "conversation" then vim.api.nvim_set_current_win(win) end
end

--- Standalone chat in its own split (:AgentChat outside Plan mode).
function M.open(root, name)
  local chat = get(root, name)
  ensure_bufs(chat)
  chat.on_quit = nil
  if not shown(chat) then
    vim.cmd("botright vsplit")
    chat.win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_width(chat.win, math.max(50, math.floor(vim.o.columns * 0.4)))
    vim.api.nvim_win_set_buf(chat.win, chat.buf)
    style(chat.win)
  end
  if not (valid_win(chat.input_win) and vim.api.nvim_win_get_buf(chat.input_win) == chat.input) then
    vim.api.nvim_set_current_win(chat.win)
    vim.cmd("belowright split")
    chat.input_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(chat.input_win, chat.input)
    vim.api.nvim_win_set_height(chat.input_win, 4)
    style(chat.input_win, true)
    update_input_bar(chat)
  end
  M.render(chat)
  focus_input(chat)
end

function M.close(root, name)
  local chat = chats[key(root, name)]
  if not chat then return end
  for _, w in ipairs({ chat.input_win, chat.win }) do
    if valid_win(w) and #vim.api.nvim_tabpage_list_wins(0) > 1 then pcall(vim.api.nvim_win_close, w, true) end
  end
  chat.win, chat.input_win = nil, nil
end

function M.is_open(root, name)
  local chat = chats[key(root, name)]
  return chat ~= nil and shown(chat)
end

function M.refresh(root, name)
  local chat = chats[key(root, name)]
  if chat then M.render(chat) else notify_messenger() end
end

-- Bubbles depend on the window width: redraw on resize.
vim.api.nvim_create_autocmd("WinResized", {
  group = vim.api.nvim_create_augroup("lenn_persistent_chat_resize", { clear = true }),
  callback = function()
    for _, win in ipairs(vim.v.event.windows or {}) do
      for _, chat in pairs(chats) do
        if chat.win == win and shown(chat) then M.render(chat) end
      end
    end
  end,
})

return M
