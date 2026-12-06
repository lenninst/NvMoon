-- Persistent agents — messenger (WhatsApp-style), the centre of Plan mode.
--
--   ┌ Chats ──────────┬ 󰚩 vigia · en línea ─────────┬ Plan ───────┐
--   │ 󰚩 vigia   14:59 │        ╭──────────────╮      │ Documentos  │
--   │   Rama master…  │        │ corre tests  │      │  spec.md    │
--   │                 │        ╰─────── 10:32 ╯      │             │
--   │ 󰚩 tests   09:00 │ ╭─────────────────╮          │ Fuentes     │
--   │   Todo verde  2 │ │ 12 pasan…       │          │             │
--   │                 │ ╰─ 10:33 ─────────╯          │             │
--   │ + Nuevo agente  ├──────────────────────────────┤             │
--   │                 │ Escribe un mensaje…          │             │
--   └─────────────────┴──────────────────────────────┴─────────────┘
--
-- Header: a fuzzy search over agents and channels + the 󰐕 button (clickable)
-- that offers "nuevo agente" / "nuevo canal".
--
-- Contacts keys: <CR>/l/click abrir chat · / buscar · + nuevo (agente o canal)
--                <Tab> ir a la conversación · A nuevo agente · C nuevo canal
--                t tareas (agente) / añadir agente (canal) · d borrar · r refrescar
-- Search keys:   escribir filtra · <CR> abre el primero · <Down>/<C-j> a la lista
--                <Esc> volver a la lista
--
-- Contacts mix agents (󰚩 name) and channels (󰭹 #name, group chats), sorted by
-- the most recent message.

local store = require("lenn.persistent-agents.store")
local runner = require("lenn.persistent-agents.runner")
local channels = require("lenn.persistent-agents.channels")

local M = {}

M.CONTACTS_WIDTH = 34

local state = {
  root = nil,
  current = nil,            -- selected agent name
  contacts_buf = nil, contacts_win = nil,
  conv_win = nil, input_win = nil,
  empty_buf = nil, empty_input = nil,
  search_buf = nil, search_win = nil,  -- fuzzy filter input (above the contacts)
  new_buf = nil, new_win = nil,        -- the 󰐕 button, a tiny window next to it
  query = "",
  rows = {},                -- line -> agent name | "#channel"
}

M.NEW_WIDTH = 4

local ns = vim.api.nvim_create_namespace("lenn_messenger")
local dw = vim.fn.strdisplaywidth

local function valid_win(w) return w and vim.api.nvim_win_is_valid(w) end
local function valid_buf(b) return b and vim.api.nvim_buf_is_valid(b) end

local function set_hl()
  for group, link in pairs({
    LennContactName = "Title",
    LennContactPreview = "Comment",
    LennContactTime = "Comment",
    LennContactTyping = "DiagnosticOk",
    LennContactUnread = "DiagnosticOk",
    LennContactSelected = "CursorLine",
    LennContactNew = "Special",
    LennSearchIcon = "Comment",
    LennSearchPlaceholder = "Comment",
    LennNewButton = "Special",
  }) do vim.api.nvim_set_hl(0, group, { link = link, default = true }) end
end
set_hl()
vim.api.nvim_create_autocmd("ColorScheme", { callback = set_hl })

function M.is_open()
  return (valid_win(state.contacts_win) and valid_win(state.conv_win)) and true or false
end

function M.conv_win() return valid_win(state.conv_win) and state.conv_win or nil end

function M.windows()
  return { state.search_win, state.new_win, state.contacts_win, state.conv_win, state.input_win }
end

-- ─── Contacts ───────────────────────────────────────────────────────────────

local function fit(text, width)
  text = (text or ""):gsub("%s+", " ")
  if dw(text) <= width then return text end
  return vim.fn.strcharpart(text, 0, math.max(1, width - 1)) .. "…"
end

local function short_time(ts)
  if not ts then return "" end
  if os.date("%Y%m%d", ts) == os.date("%Y%m%d") then return os.date("%H:%M", ts) end
  if os.date("%Y%m%d", ts) == os.date("%Y%m%d", os.time() - 86400) then return "ayer" end
  return os.date("%d/%m", ts)
end

--- Last message, unread count and status line for a contact.
local function summary(root, name)
  local agent = store.load(root, name) or {}
  local history = store.history(root, name, 60)
  local last, unread = nil, 0
  for i = #history, 1, -1 do
    local e = history[i]
    if not last and (e.role == "user" or e.role == "assistant") then last = e end
    if e.role == "assistant" and (e.ts or 0) > (agent.last_seen or 0) then unread = unread + 1 end
  end
  local chat = require("lenn.persistent-agents.chat")
  if chat.is_open(root, name) then unread = 0 end
  return agent, last, unread
end

function M.render()
  local buf = state.contacts_buf
  if not valid_buf(buf) then return end
  local root = state.root
  local width = valid_win(state.contacts_win) and vim.api.nvim_win_get_width(state.contacts_win) - 1
    or M.CONTACTS_WIDTH
  local lines, marks, rows = { "" }, {}, {}
  local pa = require("lenn.persistent-agents")

  local function mark(row, col, end_col, group)
    marks[#marks + 1] = { row, col, end_col, group }
  end

  -- Agents and channels mixed, most recent conversation first (like WhatsApp)
  local contacts = {}
  for _, name in ipairs(store.list(root)) do
    local agent, last, unread = summary(root, name)
    local source = runner.source(root, name)
    local busy = source ~= nil and not source:match("^channel:")
    local preview, pgroup
    if busy then
      preview, pgroup = "escribiendo…", "LennContactTyping"
    elseif last then
      preview = (last.role == "user" and (last.source or ""):match("^schedule:") and "⏰ " or "")
        .. (last.role == "user" and "Tú: " or "") .. (last.text or "")
    else
      local next_run = pa.next_run(agent)
      preview = next_run and ("⏰ " .. pa.when(next_run)) or (agent.description or "sin mensajes")
    end
    contacts[#contacts + 1] = { key = name, title = "󰚩 " .. name, last = last, unread = unread,
      preview = preview, pgroup = pgroup, ts = math.max(last and last.ts or 0, busy and os.time() or 0) }
  end
  local chat = require("lenn.persistent-agents.chat")
  for _, name in ipairs(channels.list(root)) do
    local ch = channels.load(root, name) or { members = {} }
    local history = channels.history(root, name, 60)
    local last, unread = nil, 0
    for i = #history, 1, -1 do
      local e = history[i]
      if not last and (e.role == "user" or e.role == "assistant") then last = e end
      if e.role == "assistant" and (e.ts or 0) > (ch.last_seen or 0) then unread = unread + 1 end
    end
    if chat.is_open(root, "#" .. name) then unread = 0 end
    local current = channels.current_agent(root, name)
    local preview, pgroup
    if current then
      preview, pgroup = current .. " escribiendo…", "LennContactTyping"
    elseif last then
      preview = (last.role == "user" and "Tú" or (last.agent or "?")) .. ": " .. (last.text or "")
    else
      preview = #ch.members .. " agentes" .. (ch.purpose ~= "" and (" · " .. ch.purpose) or "")
    end
    contacts[#contacts + 1] = { key = "#" .. name, title = "󰭹 #" .. name, last = last, unread = unread,
      preview = preview, pgroup = pgroup, ts = math.max(last and last.ts or 0, current and os.time() or 0) }
  end
  table.sort(contacts, function(a, b)
    if a.ts ~= b.ts then return a.ts > b.ts end
    return a.key < b.key
  end)
  local total = #contacts
  -- Fuzzy filter by name: best match first
  if state.query ~= "" then
    contacts = vim.fn.matchfuzzy(contacts, state.query, { key = "key" })
  end

  for _, c in ipairs(contacts) do
    local name, last, unread = c.key, c.last, c.unread
    local time = short_time(last and last.ts)
    -- line 1: icon + name ............ time
    local head = " " .. fit(c.title, width - dw(time) - 3)
    local l1 = head .. string.rep(" ", math.max(1, width - dw(head) - dw(time))) .. time
    -- line 2: preview ............ unread badge
    local badge = unread > 0 and (" " .. unread .. " ") or ""
    local body = "   " .. fit(c.preview, width - dw(badge) - 5)
    local l2 = body .. string.rep(" ", math.max(1, width - dw(body) - dw(badge))) .. badge

    local r1 = #lines
    lines[#lines + 1] = l1
    lines[#lines + 1] = l2
    lines[#lines + 1] = ""
    rows[r1 + 1], rows[r1 + 2] = name, name
    mark(r1, 0, #head, "LennContactName")
    mark(r1, #l1 - #time, #l1, unread > 0 and "LennContactUnread" or "LennContactTime")
    mark(r1 + 1, 3, #body, c.pgroup or "LennContactPreview")
    if badge ~= "" then mark(r1 + 1, #l2 - #badge, #l2, "LennContactUnread") end
    if name == state.current then
      marks[#marks + 1] = { r1, "line" }
      marks[#marks + 1] = { r1 + 1, "line" }
    end
  end
  if total == 0 then
    lines[#lines + 1] = "  Pulsa 󰐕 (o +) para crear"
    lines[#lines + 1] = "  un agente o un canal"
    mark(#lines - 2, 0, -1, "LennContactPreview")
    mark(#lines - 1, 0, -1, "LennContactPreview")
  elseif #contacts == 0 then
    lines[#lines + 1] = "  Sin resultados para «" .. state.query .. "»"
    mark(#lines - 1, 0, -1, "LennContactPreview")
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    if m[2] == "line" then
      vim.api.nvim_buf_set_extmark(buf, ns, m[1], 0, { line_hl_group = "LennContactSelected",
        sign_text = "▌", sign_hl_group = "LennContactUnread" })
    elseif m[3] == -1 or m[2] < m[3] then
      if m[3] == -1 then m[3] = #lines[m[1] + 1] end
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
    end
  end
  state.rows = rows
  local title = " %#Title#󰭹 Chats%*  %#Comment#" .. vim.fn.fnamemodify(root, ":t"):gsub("%%", "%%%%") .. "%*"
  if valid_win(state.search_win) then
    vim.wo[state.search_win].winbar = title
    if valid_win(state.new_win) then vim.wo[state.new_win].winbar = " " end
  elseif valid_win(state.contacts_win) then
    vim.wo[state.contacts_win].winbar = title
  end
end

local scheduled = false
--- Coalesced redraw (several chats may report changes in the same tick).
function M.refresh()
  if scheduled or not valid_buf(state.contacts_buf) then return end
  scheduled = true
  vim.schedule(function()
    scheduled = false
    M.render()
  end)
end

-- ─── Conversation ───────────────────────────────────────────────────────────

local function show_empty()
  if not valid_buf(state.empty_buf) then
    state.empty_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.empty_buf].bufhidden = "hide"
    state.empty_input = vim.api.nvim_create_buf(false, true)
    vim.bo[state.empty_input].bufhidden = "hide"
  end
  local width = valid_win(state.conv_win) and vim.api.nvim_win_get_width(state.conv_win) or 60
  local function center(t) return string.rep(" ", math.max(0, math.floor((width - dw(t)) / 2))) .. t end
  vim.bo[state.empty_buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.empty_buf, 0, -1, false, {
    "", "", "", center("󰚩"), "", center("Aún no tienes agentes persistentes"), "",
    center("Pulsa 󰐕 en Chats para crear un agente (memoria,"),
    center("chat y tareas programadas) o un canal de grupo."),
  })
  vim.bo[state.empty_buf].modifiable = false
  vim.api.nvim_win_set_buf(state.conv_win, state.empty_buf)
  vim.api.nvim_win_set_buf(state.input_win, state.empty_input)
  vim.wo[state.conv_win].winbar = ""
end

local function focus_contacts()
  if valid_win(state.contacts_win) then
    vim.cmd("stopinsert")
    vim.api.nvim_set_current_win(state.contacts_win)
  end
end

--- Shows `name`'s conversation in the centre. focus: "input" | "conversation" | nil
function M.select(name, focus)
  if not M.is_open() then return end
  local exists = name and (name:match("^#") and channels.load(state.root, name:sub(2)) or store.load(state.root, name))
  if not exists then
    state.current = nil
    show_empty()
    M.render()
    return
  end
  state.current = name
  require("lenn.persistent-agents.chat").show(state.root, name, state.conv_win, state.input_win, {
    on_quit = focus_contacts, focus = focus,
  })
  M.render()
end

--- SOUL.md / MEMORY.md from the chat: a float over the messenger.
function M.edit_file(path)
  local width = math.min(100, vim.o.columns - 8)
  local height = math.min(32, vim.o.lines - 8)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor", style = "minimal", border = "rounded",
    width = width, height = height,
    row = math.floor((vim.o.lines - height) / 2), col = math.floor((vim.o.columns - width) / 2),
    title = " " .. vim.fn.fnamemodify(path, ":h:t") .. "/" .. vim.fn.fnamemodify(path, ":t") .. "  ·  q guardar y cerrar ",
    title_pos = "center",
  })
  vim.wo[win].wrap = true
  vim.keymap.set("n", "q", function()
    if vim.bo[buf].modified then vim.cmd("silent write") end
    pcall(vim.api.nvim_win_close, win, true)
    pcall(vim.keymap.del, "n", "q", { buffer = buf })
  end, { buffer = buf, nowait = true, desc = "Guardar y cerrar" })
end

-- ─── Keymaps ────────────────────────────────────────────────────────────────

local function row_name()
  return state.rows[vim.api.nvim_win_get_cursor(0)[1]]
end

local function open_under_cursor(focus)
  local name = row_name()
  if name then M.select(name, focus or "input") end
end

--- The 󰐕 menu: new agent or new channel.
function M.new_menu()
  local pa = require("lenn.persistent-agents")
  local function opened(n) M.select(n, "input") end
  vim.ui.select({ "agent", "channel" }, {
    prompt = "Crear",
    format_item = function(item)
      return item == "agent" and "󰚩  Nuevo agente   (chat 1:1, memoria, tareas)"
        or "󰭹  Nuevo canal    (grupo con varios agentes)"
    end,
  }, function(choice)
    if choice == "agent" then pa.new_agent(state.root, nil, opened)
    elseif choice == "channel" then pa.new_channel(state.root, opened) end
  end)
end

local function focus_search()
  if valid_win(state.search_win) then
    vim.api.nvim_set_current_win(state.search_win)
    vim.cmd("startinsert!")
  end
end

local function focus_list()
  vim.cmd("stopinsert")
  if not valid_win(state.contacts_win) then return end
  vim.api.nvim_set_current_win(state.contacts_win)
  for row = 1, vim.api.nvim_buf_line_count(state.contacts_buf) do
    if state.rows[row] then return pcall(vim.api.nvim_win_set_cursor, state.contacts_win, { row, 0 }) end
  end
end

--- First contact in the (filtered) list.
local function first_contact()
  for row = 1, vim.api.nvim_buf_line_count(state.contacts_buf) do
    if state.rows[row] then return state.rows[row] end
  end
end

--- Moves the cursor to the next/previous contact (each takes 3 lines).
local function jump(dir)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local current = state.rows[row]
  local last = vim.api.nvim_buf_line_count(0)
  local r = row + dir
  while r >= 1 and r <= last do
    if state.rows[r] and state.rows[r] ~= current then
      if state.rows[r - 1] == state.rows[r] then r = r - 1 end -- first line of the contact
      vim.api.nvim_win_set_cursor(0, { r, 0 })
      return
    end
    r = r + dir
  end
end

local function setup_keymaps(buf)
  local function map(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = "Chats: " .. desc })
  end
  local pa = function() return require("lenn.persistent-agents") end
  map("<CR>", function() open_under_cursor("input") end, "abrir chat")
  map("l", function() open_under_cursor("input") end, "abrir chat")
  map("<LeftRelease>", function()
    local pos = vim.fn.getmousepos()
    if pos.winid == state.contacts_win and state.rows[pos.line] then
      pcall(vim.api.nvim_win_set_cursor, state.contacts_win, { pos.line, 0 })
      open_under_cursor("input")
    end
  end, "abrir chat (click)")
  map("/", focus_search, "buscar")
  map("+", M.new_menu, "nuevo agente o canal")
  map("<Tab>", function()
    if state.current then M.select(state.current, "conversation") end
  end, "ir a la conversación")
  map("j", function() jump(1) end, "siguiente contacto")
  map("k", function() jump(-1) end, "contacto anterior")
  map("A", function() pa().new_agent(state.root, nil, function(n) M.select(n, "input") end) end, "nuevo agente")
  map("n", function() pa().new_agent(state.root, nil, function(n) M.select(n, "input") end) end, "nuevo agente")
  map("C", function() pa().new_channel(state.root, function(n) M.select(n, "input") end) end, "nuevo canal")
  map("t", function()
    local name = row_name()
    if name and name:match("^#") then
      return pa().channel_add(state.root, name:sub(2), function() M.select(name) end)
    end
    pa().schedules_menu(state.root, name or state.current)
  end, "tareas programadas (agente) / añadir agente (canal)")
  map("d", function()
    local name = row_name()
    if not name then return end
    if name:match("^#") then
      if not pa().delete_channel(state.root, name:sub(2)) then return end
    else
      pa().delete_agent(state.root, name)
    end
    if name == state.current then M.render(); M.select(first_contact()) else M.render() end
  end, "borrar agente / canal")
  map("r", M.render, "refrescar")
end

-- ─── Windows ────────────────────────────────────────────────────────────────

local function contacts_buffer()
  if valid_buf(state.contacts_buf) then return state.contacts_buf end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "lenn-agent-contacts"
  pcall(vim.api.nvim_buf_set_name, buf, "Chats")
  setup_keymaps(buf)
  state.contacts_buf = buf
  return buf
end

local ns_search = vim.api.nvim_create_namespace("lenn_messenger_search")

local function search_decor()
  local buf = state.search_buf
  if not valid_buf(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, ns_search, 0, -1)
  vim.api.nvim_buf_set_extmark(buf, ns_search, 0, 0, {
    virt_text = { { " ", "LennSearchIcon" } }, virt_text_pos = "inline", right_gravity = false,
  })
  if (vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or "") == "" then
    vim.api.nvim_buf_set_extmark(buf, ns_search, 0, 0, {
      virt_text = { { "Buscar agente o canal…", "LennSearchPlaceholder" } }, virt_text_pos = "eol",
    })
  end
end

local function search_buffer()
  if valid_buf(state.search_buf) then return state.search_buf end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "lenn-agent-search"
  pcall(vim.api.nvim_buf_set_name, buf, "Chats/buscar")
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    buffer = buf,
    callback = function()
      -- Keep it one line (a paste could add more)
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      if #lines > 1 then vim.api.nvim_buf_set_lines(buf, 0, -1, false, { table.concat(lines, " ") }) end
      state.query = vim.trim(lines[1] or "")
      search_decor()
      M.render()
    end,
  })
  local function map(modes, lhs, fn, desc)
    vim.keymap.set(modes, lhs, fn, { buffer = buf, silent = true, nowait = true, desc = "Buscar: " .. desc })
  end
  map({ "i", "n" }, "<CR>", function()
    local first = first_contact()
    vim.cmd("stopinsert")
    if first then M.select(first, "input") end
  end, "abrir el primero")
  map("i", "<Esc>", focus_list, "volver a la lista")
  map("n", "<Esc>", focus_list, "volver a la lista")
  map({ "i", "n" }, "<Down>", focus_list, "ir a la lista")
  map({ "i", "n" }, "<C-j>", focus_list, "ir a la lista")
  map({ "i", "n" }, "<Tab>", focus_list, "ir a la lista")
  map("n", "+", M.new_menu, "nuevo agente o canal")
  map("n", "q", focus_list, "volver a la lista")
  state.search_buf = buf
  search_decor()
  return buf
end

--- The 󰐕 button: entering its window (click or <C-w>) opens the menu.
local function new_button_buffer()
  if valid_buf(state.new_buf) then return state.new_buf end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { " 󰐕" })
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_set_extmark(buf, ns_search, 0, 0, { end_col = #" 󰐕", hl_group = "LennNewButton" })
  local function press()
    if valid_win(state.contacts_win) then vim.api.nvim_set_current_win(state.contacts_win) end
    M.new_menu()
  end
  -- A click focuses the window: react only when the mouse is on it, so code
  -- that walks through windows doesn't pop the menu.
  vim.api.nvim_create_autocmd("WinEnter", {
    group = vim.api.nvim_create_augroup("lenn_messenger_new_button", { clear = true }),
    callback = function()
      local win = vim.api.nvim_get_current_win()
      if win ~= state.new_win then return end
      local pos = vim.fn.getmousepos()
      if pos.winid == win then vim.schedule(press) end
    end,
  })
  for _, lhs in ipairs({ "<CR>", "<Space>", "<LeftRelease>" }) do
    vim.keymap.set("n", lhs, press, { buffer = buf, silent = true, nowait = true, desc = "Nuevo agente o canal" })
  end
  state.new_buf = buf
  return buf
end

local function mark_win(win)
  vim.w[win].lenn_messenger = true -- agent-workspace treats it as a panel
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].statuscolumn = ""
end

--- Builds | Contacts | Conversation | to the left of opts.anchor (the Plan
--- panel). Without an anchor it opens in a new tab.
function M.open(opts)
  opts = opts or {}
  state.root = store.root()
  if M.is_open() then
    vim.api.nvim_set_current_win(state.contacts_win)
    return
  end
  if valid_win(opts.anchor) then
    vim.api.nvim_set_current_win(opts.anchor)
    vim.cmd("leftabove vsplit")
  else
    vim.cmd("tabnew")
  end
  state.conv_win = vim.api.nvim_get_current_win()
  vim.cmd("leftabove vsplit")
  state.contacts_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.contacts_win, contacts_buffer())
  mark_win(state.contacts_win)
  vim.wo[state.contacts_win].signcolumn = "yes:1"
  vim.wo[state.contacts_win].cursorline = false
  vim.wo[state.contacts_win].wrap = false
  vim.wo[state.contacts_win].winfixwidth = true
  vim.api.nvim_win_set_width(state.contacts_win, M.CONTACTS_WIDTH)

  -- Header row above the list: [ 󰍉 buscar… | 󰐕 ]
  vim.cmd("aboveleft split")
  state.search_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.search_win, search_buffer())
  vim.cmd("rightbelow vsplit")
  state.new_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.new_win, new_button_buffer())
  for _, w in ipairs({ state.search_win, state.new_win }) do
    mark_win(w)
    vim.wo[w].signcolumn = "no"
    vim.wo[w].cursorline = false
    vim.wo[w].wrap = false
    vim.wo[w].winfixheight = true
    vim.api.nvim_win_set_height(w, 1)
  end
  vim.wo[state.new_win].winfixwidth = true
  vim.api.nvim_win_set_width(state.new_win, M.NEW_WIDTH)
  vim.wo[state.contacts_win].winbar = ""

  vim.api.nvim_set_current_win(state.conv_win)
  vim.cmd("belowright split")
  state.input_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_height(state.input_win, 4)
  mark_win(state.conv_win)
  mark_win(state.input_win)

  local name = state.current
  M.select(name) -- clears state.current if it no longer exists
  if not state.current then
    name = nil -- the most recent conversation (first contact)
    for row = 1, vim.api.nvim_buf_line_count(state.contacts_buf) do
      local n = state.rows[row]
      if n then name = n; M.select(n); break end
    end
  end
  pcall(function() require("lenn.plan-panel").render() end) -- drops its own agents list
  vim.api.nvim_set_current_win(state.contacts_win)
  for row, n in pairs(state.rows) do
    if n == name and (not state.rows[row - 1] or state.rows[row - 1] ~= n) then
      pcall(vim.api.nvim_win_set_cursor, state.contacts_win, { row, 0 })
    end
  end
end

--- Keeps the contacts column at its width (called by the workspace resizer).
function M.resize()
  if valid_win(state.contacts_win) then
    pcall(vim.api.nvim_win_set_width, state.contacts_win, M.CONTACTS_WIDTH)
  end
  if valid_win(state.input_win) then pcall(vim.api.nvim_win_set_height, state.input_win, 4) end
  for _, w in ipairs({ state.search_win, state.new_win }) do
    if valid_win(w) then pcall(vim.api.nvim_win_set_height, w, 1) end
  end
  if valid_win(state.new_win) then pcall(vim.api.nvim_win_set_width, state.new_win, M.NEW_WIDTH) end
end

function M.close()
  for _, w in ipairs({ state.new_win, state.search_win, state.input_win, state.conv_win, state.contacts_win }) do
    if valid_win(w) and #vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(w)) > 1 then
      pcall(vim.api.nvim_win_close, w, true)
    end
  end
  state.contacts_win, state.conv_win, state.input_win = nil, nil, nil
  state.search_win, state.new_win = nil, nil
  pcall(function() require("lenn.plan-panel").render() end)
end

function M.toggle()
  if M.is_open() then M.close() else M.open() end
end

return M
