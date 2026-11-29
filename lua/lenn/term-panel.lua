-- Vertical terminal panel with several persistent terminals ("tabs").
--
-- One window on the right of the editor shows one terminal at a time; the
-- others keep running in the background. Closing the panel only hides it.
--
--   <leader>tv            toggle the panel (creates the first terminal)
--   <leader>tn            new terminal in the panel
--   <leader>tx            close (kill) the terminal shown
--   <C-PageDown>/<C-PageUp>  next / previous terminal (also in terminal mode)
--   ]t / [t               next / previous terminal (normal mode)
--   :TermPanel N          jump to terminal N

local M = {}

local terms = {} -- list of { buf = number, name = string }
local current = 0
local win = nil
local counter = 0

local function valid_win()
  return win and vim.api.nvim_win_is_valid(win)
end

local function alive(t)
  if not (t and vim.api.nvim_buf_is_valid(t.buf)) then return false end
  local job = vim.b[t.buf].terminal_job_id
  return job and vim.fn.jobwait({ job }, 0)[1] == -1
end

-- Drop terminals whose shell exited (e.g. after typing `exit`)
local function prune()
  local kept = {}
  for i, t in ipairs(terms) do
    if alive(t) then
      kept[#kept + 1] = t
    elseif i <= current then
      current = current - 1
    end
  end
  terms = kept
  current = math.max(1, math.min(current, #terms))
  if #terms == 0 then current = 0 end
end

function M.winbar()
  local parts = {}
  for i, t in ipairs(terms) do
    local label = (" %d %s "):format(i, t.name)
    parts[#parts + 1] = (i == current and "%#TabLineSel#" or "%#TabLine#")
      .. "%" .. i .. "@v:lua.require'lenn.term-panel'.click@" .. label .. "%X"
  end
  return table.concat(parts, "") .. "%#TabLineFill#"
end

function M.click(index)
  M.show(index)
end

local function refresh_winbar()
  if valid_win() then
    vim.wo[win].winbar = "%!v:lua.require'lenn.term-panel'.winbar()"
    vim.cmd.redrawstatus()
  end
end

local function setup_buffer_maps(buf)
  local o = { buffer = buf, silent = true }
  vim.keymap.set({ "n", "t" }, "<C-PageDown>", M.next, vim.tbl_extend("force", o, { desc = "Terminal: next" }))
  vim.keymap.set({ "n", "t" }, "<C-PageUp>", M.prev, vim.tbl_extend("force", o, { desc = "Terminal: previous" }))
  vim.keymap.set("n", "]t", M.next, vim.tbl_extend("force", o, { desc = "Terminal: next" }))
  vim.keymap.set("n", "[t", M.prev, vim.tbl_extend("force", o, { desc = "Terminal: previous" }))
end

local function open_window()
  if valid_win() then return end
  -- Split from a normal editor window so the panel sits beside the code
  local base = vim.api.nvim_get_current_win()
  local function is_editor(w)
    local b = vim.api.nvim_win_get_buf(w)
    return vim.api.nvim_win_get_config(w).relative == "" and vim.bo[b].buftype == ""
  end
  if not is_editor(base) then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if is_editor(w) then base = w break end
    end
  end
  vim.api.nvim_set_current_win(base)
  vim.cmd("rightbelow vsplit")
  win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_width(win, math.max(40, math.floor(vim.o.columns * 0.35)))
  vim.wo[win].winfixwidth = true
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
end

function M.show(index)
  prune()
  if #terms == 0 then return M.new() end
  index = ((index - 1) % #terms) + 1
  current = index
  open_window()
  vim.api.nvim_win_set_buf(win, terms[current].buf)
  vim.api.nvim_set_current_win(win)
  refresh_winbar()
  vim.cmd.startinsert()
end

function M.new()
  open_window()
  counter = counter + 1
  local buf = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_set_current_win(win)
  vim.fn.jobstart({ vim.o.shell }, {
    term = true,
    cwd = vim.fn.getcwd(),
    on_exit = function()
      vim.schedule(function()
        prune()
        if valid_win() and vim.api.nvim_win_get_buf(win) == buf then
          if #terms > 0 then
            M.show(current)
          else
            pcall(vim.api.nvim_win_close, win, true)
            win = nil
          end
        end
        if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
        refresh_winbar()
      end)
    end,
  })
  vim.bo[buf].bufhidden = "hide"
  vim.b[buf].term_panel = true
  setup_buffer_maps(buf)
  terms[#terms + 1] = { buf = buf, name = "term" .. counter }
  current = #terms
  refresh_winbar()
  vim.cmd.startinsert()
end

function M.toggle()
  if valid_win() then
    vim.api.nvim_win_close(win, true)
    win = nil
  else
    M.show(current > 0 and current or 1)
  end
end

function M.next()
  if #terms > 0 then M.show(current + 1) end
end

function M.prev()
  if #terms > 0 then M.show(current - 1) end
end

--- Kill the terminal currently shown (its on_exit switches to the next one)
function M.close_current()
  local t = terms[current]
  if not t then return end
  local job = vim.b[t.buf].terminal_job_id
  if job then vim.fn.jobstop(job) end
end

function M.setup()
  vim.api.nvim_create_user_command("TermPanel", function(a)
    local n = tonumber(a.args)
    if n then M.show(n) else M.toggle() end
  end, { nargs = "?", desc = "Toggle the terminal panel, or show terminal N" })
end

return M
