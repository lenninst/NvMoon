-- Plan panel — the project's planning hub (input side of the task flow).
--
--   Sources (meeting notes, docs, URLs) ─► Plan documents (spec) ─► Tasks
--
-- Everything is stored per project, inside the repo:
--   <project>/.nvmoon/plan/spec.md        general specification (created on first open)
--   <project>/.nvmoon/plan/*.md|*.norg    any other plan document
--   <project>/.nvmoon/plan/sources.json   LINKED sources: paths/URLs, never copied,
--                                         so an Obsidian note you keep editing stays current
--
-- Tasks are not shown here: they live in the Threads panel's Tasks tab.
--
-- Also lists the project's persistent agents (lenn.persistent-agents): <CR> opens
-- the chat, A creates one, t manages its scheduled tasks, d deletes it.
--
-- Keys: <CR> open · o open with system app · n new doc · a link file · u link URL
--       A new agent · t agent schedules · d delete doc / unlink source / delete agent
--       r refresh · q close

local M = {}
local nf = require("lenn.icons")

local state = { buf = nil, win = nil, root = nil, rows = {} }

-- ─── Storage ────────────────────────────────────────────────────────────────

--- Project root: git toplevel of the cwd, else the cwd itself.
function M.project_root(cwd)
  cwd = cwd or vim.fn.getcwd()
  local out = vim.fn.systemlist({ "git", "-C", cwd, "rev-parse", "--show-toplevel" })
  if vim.v.shell_error == 0 and out[1] and out[1] ~= "" then return out[1] end
  return cwd
end

function M.plan_dir(root)
  return (root or M.project_root()) .. "/.nvmoon/plan"
end

local SPEC_TEMPLATE = {
  "# Especificación del sistema",
  "",
  "> Qué necesita el sistema a nivel general. Es la fuente para generar tareas.",
  "",
  "## Objetivo",
  "",
  "## Usuarios / actores",
  "",
  "## Requisitos funcionales (RF)",
  "",
  "- RF001 ",
  "",
  "## Requisitos no funcionales (RNF)",
  "",
  "- RNF001 ",
  "",
  "## Restricciones y decisiones",
  "",
  "## Fuera de alcance",
  "",
}

local function ensure_plan_dir(root)
  local dir = M.plan_dir(root)
  if vim.fn.isdirectory(dir) == 0 then vim.fn.mkdir(dir, "p") end
  local spec = dir .. "/spec.md"
  if vim.fn.filereadable(spec) == 0 then vim.fn.writefile(SPEC_TEMPLATE, spec) end
  return dir
end

--- Plan documents (.md / .norg), spec.md first.
function M.documents(root)
  local dir = M.plan_dir(root)
  local docs = {}
  for _, path in ipairs(vim.fn.globpath(dir, "*.md", false, true)) do docs[#docs + 1] = path end
  for _, path in ipairs(vim.fn.globpath(dir, "*.norg", false, true)) do docs[#docs + 1] = path end
  table.sort(docs, function(a, b)
    local sa, sb = vim.fn.fnamemodify(a, ":t") == "spec.md", vim.fn.fnamemodify(b, ":t") == "spec.md"
    if sa ~= sb then return sa end
    return a < b
  end)
  return docs
end

local function sources_file(root)
  return M.plan_dir(root) .. "/sources.json"
end

--- Linked sources: { { kind = "file"|"url", target = string, added = "YYYY-MM-DD" } }
function M.sources(root)
  local ok, lines = pcall(vim.fn.readfile, sources_file(root))
  if not ok then return {} end
  local decoded, list = pcall(vim.json.decode, table.concat(lines, "\n"))
  return decoded and type(list) == "table" and list or {}
end

local function write_sources(root, list)
  ensure_plan_dir(root)
  vim.fn.writefile({ vim.json.encode(list) }, sources_file(root))
end

function M.link_source(root, kind, target)
  local list = M.sources(root)
  for _, s in ipairs(list) do
    if s.target == target then return false end
  end
  list[#list + 1] = { kind = kind, target = target, added = os.date("%Y-%m-%d") }
  write_sources(root, list)
  return true
end

function M.unlink_source(root, target)
  local list = vim.tbl_filter(function(s) return s.target ~= target end, M.sources(root))
  write_sources(root, list)
end

-- ─── Rendering ──────────────────────────────────────────────────────────────

local function short(path)
  return vim.fn.fnamemodify(path, ":~")
end

function M.render()
  local buf = state.buf
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then return end
  local root = state.root
  local lines, hl, rows = {}, {}, {}
  local function add(text, group, row)
    lines[#lines + 1] = text
    if group then hl[#hl + 1] = { #lines - 1, group } end
    if row then rows[#lines] = row end
  end

  add(" " .. nf.task_list .. "  Plan · " .. vim.fn.fnamemodify(root, ":t"), "Title")
  add("  " .. short(M.plan_dir(root)), "Comment")
  add("")

  add(" Documentos", "Statement")
  for _, path in ipairs(M.documents(root)) do
    add("   " .. nf.file_default .. " " .. vim.fn.fnamemodify(path, ":t"), nil, { kind = "doc", path = path })
  end
  add("")

  local sources = M.sources(root)
  add((" Fuentes enlazadas (%d)"):format(#sources), "Statement")
  if #sources == 0 then
    add("   a enlazar archivo · u enlazar URL", "Comment")
  end
  for _, s in ipairs(sources) do
    if s.kind == "url" then
      add("   " .. nf.external .. " " .. s.target, nil, { kind = "source", source = s })
    else
      local missing = vim.fn.filereadable(s.target) == 0 and vim.fn.isdirectory(s.target) == 0
      add("   " .. nf.file_default .. " " .. short(s.target) .. (missing and "  (no existe)" or ""),
        missing and "DiagnosticWarn" or nil, { kind = "source", source = s })
    end
  end
  add("")

  -- In Plan mode the messenger already shows the agents as contacts.
  if not require("lenn.persistent-agents.messenger").is_open() then
    local pa = require("lenn.persistent-agents")
    local pstore = require("lenn.persistent-agents.store")
    local agents = pstore.list(root)
    add((" Agentes persistentes (%d)"):format(#agents), "Statement")
    if #agents == 0 then
      add("   A crear agente (chat + tareas programadas)", "Comment")
    end
    for _, name in ipairs(agents) do
      local agent = pstore.load(root, name) or {}
      local next_run = pa.next_run(agent)
      local busy = pa.is_busy(root, name)
      add(("   󰚩 %s%s"):format(name, busy and "  · pensando…" or (next_run and ("  · ⏰ " .. pa.when(next_run)) or "")),
        busy and "DiagnosticInfo" or nil, { kind = "pagent", name = name })
    end
    add("")
  end
  add(" <CR> abrir · o app · n doc · a archivo · u URL", "Comment")
  add(" A agente · t tareas del agente · d quitar · r refrescar · q cerrar", "Comment")

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local ns = vim.api.nvim_create_namespace("lenn_plan_panel")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, h in ipairs(hl) do
    vim.api.nvim_buf_set_extmark(buf, ns, h[1], 0, { end_row = h[1] + 1, hl_group = h[2], hl_eol = false })
  end
  state.rows = rows
end

-- ─── Actions ────────────────────────────────────────────────────────────────

local function item_under_cursor()
  return state.rows[vim.api.nvim_win_get_cursor(0)[1]]
end

-- Open a file in an editor window (not in the panel itself)
local function edit_in_editor(path)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(win)
    if win ~= state.win and vim.api.nvim_win_get_config(win).relative == "" and vim.bo[b].buftype == "" then
      vim.api.nvim_set_current_win(win)
      vim.cmd("edit " .. vim.fn.fnameescape(path))
      return
    end
  end
  vim.cmd("leftabove vsplit " .. vim.fn.fnameescape(path))
end

local function open_external(target)
  vim.ui.open(target)
end

local function open_item(external)
  local item = item_under_cursor()
  if not item then return end
  if item.kind == "pagent" then
    return require("lenn.persistent-agents").open_chat(state.root, item.name)
  end
  local target = item.kind == "doc" and item.path or item.source.target
  local is_text = item.kind == "doc"
    or (item.source.kind == "file" and vim.fn.filereadable(target) == 1
      and vim.tbl_contains({ "md", "norg", "txt", "org", "json", "yaml", "yml" }, vim.fn.fnamemodify(target, ":e")))
  if external or not is_text then
    open_external(target)
  else
    edit_in_editor(target)
  end
end

local function new_document()
  vim.ui.input({ prompt = "Nombre del documento (sin extensión): " }, function(name)
    if not name or vim.trim(name) == "" then return end
    name = vim.trim(name):gsub("%s+", "-")
    local ext = name:match("%.norg$") and "" or ".md"
    local path = ensure_plan_dir(state.root) .. "/" .. name .. ext
    if vim.fn.filereadable(path) == 0 then
      vim.fn.writefile({ "# " .. name:gsub("%.norg$", ""), "" }, path)
    end
    M.render()
    edit_in_editor(path)
  end)
end

local function link_file()
  vim.ui.input({ prompt = "Archivo a enlazar: ", completion = "file" }, function(path)
    if not path or vim.trim(path) == "" then return end
    path = vim.fn.fnamemodify(vim.fn.expand(vim.trim(path)), ":p"):gsub("/$", "")
    if vim.fn.filereadable(path) == 0 and vim.fn.isdirectory(path) == 0 then
      vim.notify("No existe: " .. path, vim.log.levels.ERROR)
      return
    end
    if M.link_source(state.root, "file", path) then
      vim.notify("Fuente enlazada: " .. short(path))
    end
    M.render()
  end)
end

local function link_url()
  vim.ui.input({ prompt = "URL a enlazar: " }, function(url)
    if not url or vim.trim(url) == "" then return end
    url = vim.trim(url)
    if not url:match("^%a[%w+.-]*://") then
      vim.notify("No parece una URL: " .. url, vim.log.levels.ERROR)
      return
    end
    M.link_source(state.root, "url", url)
    M.render()
  end)
end

local function remove_item()
  local item = item_under_cursor()
  if not item then return end
  if item.kind == "pagent" then
    return require("lenn.persistent-agents").delete_agent(state.root, item.name)
  end
  if item.kind == "source" then
    M.unlink_source(state.root, item.source.target)
    vim.notify("Fuente desenlazada (el archivo original no se toca)")
  else
    local name = vim.fn.fnamemodify(item.path, ":t")
    if vim.fn.confirm("¿Borrar el documento " .. name .. "?", "&Sí\n&No", 2) ~= 1 then return end
    vim.fn.delete(item.path)
    if name == "spec.md" then vim.notify("spec.md se recreará vacío al reabrir el Plan") end
  end
  M.render()
end

local function setup_keymaps(buf)
  local function map(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = "Plan: " .. desc })
  end
  map("<CR>", function() open_item(false) end, "abrir")
  map("o", function() open_item(true) end, "abrir con la app del sistema")
  map("n", new_document, "nuevo documento")
  map("a", link_file, "enlazar archivo")
  map("u", link_url, "enlazar URL")
  map("d", remove_item, "borrar doc / desenlazar fuente")
  map("A", function() require("lenn.persistent-agents").new_agent(state.root) end, "nuevo agente persistente")
  map("t", function()
    local item = item_under_cursor()
    require("lenn.persistent-agents").schedules_menu(state.root, item and item.kind == "pagent" and item.name or nil)
  end, "tareas programadas del agente")
  map("r", M.render, "refrescar")
  map("q", M.close, "cerrar")
end

-- ─── Window ─────────────────────────────────────────────────────────────────

local function ensure_buf()
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then return state.buf end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "plan-panel"
  pcall(vim.api.nvim_buf_set_name, buf, "Plan")
  setup_keymaps(buf)
  state.buf = buf
  return buf
end

local function find_editor_window()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(win)
    if vim.api.nvim_win_get_config(win).relative == "" and vim.bo[b].buftype == ""
      and vim.bo[b].filetype ~= "neo-tree" then
      return win
    end
  end
end

--- Open the panel (split to the right of the editor). opts.float opens it floating.
function M.open(opts)
  opts = opts or {}
  state.root = M.project_root()
  ensure_plan_dir(state.root)
  local buf = ensure_buf()
  M.render()

  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_set_current_win(state.win)
    return state.win
  end

  if opts.float then
    local width = math.min(80, vim.o.columns - 4)
    local height = math.min(30, vim.o.lines - 6)
    state.win = vim.api.nvim_open_win(buf, true, {
      relative = "editor", style = "minimal", border = "rounded",
      width = width, height = height,
      row = math.floor((vim.o.lines - height) / 2), col = math.floor((vim.o.columns - width) / 2),
      title = " Plan ", title_pos = "center",
    })
  else
    local focus = vim.api.nvim_get_current_win()
    local base = find_editor_window() or focus
    vim.api.nvim_set_current_win(base)
    vim.cmd("rightbelow vsplit")
    state.win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(state.win, buf)
    vim.api.nvim_win_set_width(state.win, 48)
    vim.wo[state.win].winfixwidth = true
  end
  local w = state.win
  vim.wo[w].number = false
  vim.wo[w].relativenumber = false
  vim.wo[w].signcolumn = "no"
  vim.wo[w].foldcolumn = "0"
  vim.wo[w].cursorline = true
  vim.wo[w].wrap = false
  return w
end

function M.close()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    pcall(vim.api.nvim_win_close, state.win, true)
  end
  state.win = nil
end

function M.toggle(opts)
  if state.win and vim.api.nvim_win_is_valid(state.win) then M.close() else M.open(opts) end
end

function M.get_win() return state.win end
function M.get_buf() return state.buf end

return M
