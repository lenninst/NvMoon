-- Sound + desktop notification when an agent finishes or needs approval.
--
-- Works with any agent CLI (claude, codex, opencode, kiro…) because it only
-- looks at the terminal: every agent terminal is tagged with b:agent_panel.
--
--   * Busy -> quiet: the terminal printed output for a while and then went
--     silent for `quiet_ms`. The last lines are checked for an approval prompt
--     ("Do you want…", "(y/n)", "Allow"…): if found -> "approval" alert,
--     otherwise -> "done" alert.
--   * OSC 9 / OSC 777 notifications emitted by the agent itself (Claude Code,
--     Codex) trigger an alert right away.
--
-- No alert is raised for the terminal you are looking at while Neovim has focus.
--
-- :AgentNotify on|off|toggle|test

local M = {}

M.config = {
  enabled = true,
  quiet_ms = 3000, -- silence after output that counts as "stopped"
  min_busy_ms = 2500, -- ignore short blips (typing echo, redraws)
  cooldown_ms = 4000, -- min gap between two alerts of the same terminal
  scan_lines = 25, -- lines from the bottom checked for an approval prompt
  desktop = true, -- notify-send
  sounds = {
    done = "/usr/share/sounds/freedesktop/stereo/complete.oga",
    approval = "/usr/share/sounds/freedesktop/stereo/dialog-warning.oga",
  },
  approval_patterns = {
    "do you want",
    "would you like",
    "allow",
    "approve",
    "permission",
    "proceed%?",
    "continue%?",
    "%(y/n%)",
    "%[y/n%]",
    "yes, and don't ask",
    "press enter",
    "¿deseas",
    "¿quieres",
    "permitir",
    "aprobar",
  },
}

-- bufnr -> { busy_since, last_output, last_alert, attached }
local watched = {}
local nvim_focused = true
local timer

local function now()
  return vim.uv.now()
end

local function agent_name(buf)
  local name = vim.b[buf].agent_provider or "Agente"
  local task = vim.b[buf].agent_task_id
  return task and (name .. " · " .. task) or name
end

local function play(kind)
  local file = M.config.sounds[kind]
  if not file or vim.fn.filereadable(file) == 0 then return end
  for _, player in ipairs({ "pw-play", "paplay", "canberra-gtk-play" }) do
    if vim.fn.executable(player) == 1 then
      local cmd = player == "canberra-gtk-play" and { player, "-f", file } or { player, file }
      vim.system(cmd, { detach = true })
      return
    end
  end
  io.stdout:write("\a") -- last resort: terminal bell
end

--- True when the user is already looking at this terminal.
local function is_watching(buf)
  return nvim_focused and vim.api.nvim_get_current_buf() == buf
end

function M.alert(buf, kind, detail)
  if not M.config.enabled then return end
  local st = watched[buf]
  if st then
    if st.last_alert and now() - st.last_alert < M.config.cooldown_ms then return end
    st.last_alert = now()
  end
  if buf and is_watching(buf) then return end

  local title = buf and agent_name(buf) or "Agente"
  local msg = detail
    or (kind == "approval" and "Necesita tu aprobación" or "Terminó la tarea")

  play(kind)
  vim.schedule(function()
    vim.notify(title .. ": " .. msg, kind == "approval" and vim.log.levels.WARN or vim.log.levels.INFO,
      { title = "Agentes" })
  end)
  if M.config.desktop and vim.fn.executable("notify-send") == 1 then
    vim.system({
      "notify-send",
      "-a", "NvMoon",
      "-u", kind == "approval" and "critical" or "normal",
      title, msg,
    }, { detach = true })
  end
end

local function needs_approval(buf)
  local count = vim.api.nvim_buf_line_count(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, math.max(0, count - M.config.scan_lines), count, false)
  local text = table.concat(lines, "\n"):lower()
  for _, pat in ipairs(M.config.approval_patterns) do
    if text:find(pat) then return true end
  end
  return false
end

local function attach(buf)
  if watched[buf] or not vim.api.nvim_buf_is_valid(buf) then return end
  if vim.bo[buf].buftype ~= "terminal" or not vim.b[buf].agent_panel then return end
  watched[buf] = {}
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      local st = watched[buf]
      if not st then return true end -- detach
      local t = now()
      -- A long gap means a new burst of work starts here
      if not st.last_output or t - st.last_output > M.config.quiet_ms then
        st.busy_since = t
      end
      st.last_output = t
    end,
    on_detach = function() watched[buf] = nil end,
  })
end

local function tick()
  local t = now()
  for buf, st in pairs(watched) do
    if not vim.api.nvim_buf_is_valid(buf) then
      watched[buf] = nil
    elseif st.last_output and t - st.last_output >= M.config.quiet_ms then
      local busy = st.last_output - (st.busy_since or st.last_output)
      st.last_output, st.busy_since = nil, nil
      if busy >= M.config.min_busy_ms then
        M.alert(buf, needs_approval(buf) and "approval" or "done")
      end
    end
  end
end

local function scan()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do attach(buf) end
end

-- OSC 9 ("\27]9;msg") / OSC 777 ("\27]777;notify;title;body") from the agent
local function on_term_request(args)
  local seq = args.data and (args.data.sequence or args.data) or ""
  if type(seq) ~= "string" then return end
  local msg = seq:match("^\27%]9;(.*)") or seq:match("^\27%]777;notify;[^;]*;(.*)")
  if not msg or msg:match("^%d") then return end -- OSC 9;4 is a progress bar
  msg = msg:gsub("[\7\27\\]+$", "")
  local kind = (msg:lower():find("permission") or msg:lower():find("approv") or msg:lower():find("waiting"))
    and "approval" or "done"
  attach(args.buf)
  M.alert(args.buf, kind, msg ~= "" and msg or nil)
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
  local group = vim.api.nvim_create_augroup("LennAgentNotify", { clear = true })

  vim.api.nvim_create_autocmd({ "TermOpen", "BufEnter", "BufWinEnter" }, {
    group = group,
    callback = function(args)
      -- b:agent_panel is set right after termopen(), so check on the next loop
      vim.schedule(function() attach(args.buf) end)
    end,
  })
  vim.api.nvim_create_autocmd("TermRequest", { group = group, callback = on_term_request })
  vim.api.nvim_create_autocmd("FocusLost", { group = group, callback = function() nvim_focused = false end })
  vim.api.nvim_create_autocmd("FocusGained", { group = group, callback = function() nvim_focused = true end })

  if timer then timer:close() end
  timer = vim.uv.new_timer()
  local n = 0
  timer:start(1000, 1000, vim.schedule_wrap(function()
    n = n + 1
    if n % 3 == 0 then scan() end -- pick up agents tagged by any code path
    tick()
  end))

  vim.api.nvim_create_user_command("AgentNotify", function(a)
    local arg = a.args
    if arg == "test" then
      play("done")
      vim.defer_fn(function() M.alert(nil, "approval", "Prueba de aviso") end, 1200)
      return
    end
    if arg == "on" then
      M.config.enabled = true
    elseif arg == "off" then
      M.config.enabled = false
    else
      M.config.enabled = not M.config.enabled
    end
    vim.notify("Avisos de agentes: " .. (M.config.enabled and "activados" or "desactivados"))
  end, {
    nargs = "?",
    complete = function() return { "on", "off", "toggle", "test" } end,
    desc = "Agent sound/desktop alerts",
  })

  scan()
end

return M
