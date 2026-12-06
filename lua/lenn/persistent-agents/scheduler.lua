-- Persistent agents — scheduler (runs only while Neovim is open).
--
-- A uv timer checks every minute the projects this Neovim has visited (cwd at
-- startup + every DirChanged). A schedule that came due while Neovim was closed
-- runs once when it is next opened, not once per missed slot.
--
-- last_run is written BEFORE the agent runs, re-reading agent.json, so a second
-- Neovim open on the same project sees it and doesn't run the same slot again.

local store = require("lenn.persistent-agents.store")
local runner = require("lenn.persistent-agents.runner")

local M = {}

local timer
local roots = {}

function M.watch(root)
  if root and root ~= "" then roots[root] = true end
end

local function notify(name, msg, level)
  local ok, an = pcall(require, "lenn.agent-notify")
  if ok and an.alert and level ~= vim.log.levels.ERROR then
    an.alert(nil, "done", name .. ": " .. msg)
  else
    vim.notify(name .. ": " .. msg, level or vim.log.levels.INFO, { title = "Agentes" })
  end
end

--- Runs a schedule now (also used by the "run now" menu entry).
function M.run(root, name, schedule)
  store.update_schedule(root, name, schedule.id, function(s) s.last_run = os.time() end)
  local chat = require("lenn.persistent-agents.chat")
  runner.send(root, name, schedule.prompt, chat.handlers(root, name, function(ok, reply, err)
    if chat.is_open(root, name) then return end
    if ok then
      local first = (reply or ""):match("[^\n]+") or "(sin respuesta)"
      notify(name, "⏰ " .. schedule.spec .. " → " .. first:sub(1, 120))
    else
      notify(name, "⏰ " .. schedule.spec .. " falló: " .. (err or "?"), vim.log.levels.ERROR)
    end
  end), { source = "schedule:" .. schedule.id })
  chat.refresh(root, name) -- the scheduled message is in the history now
end

function M.tick()
  local now = os.time()
  for root in pairs(roots) do
    for _, name in ipairs(store.list(root)) do
      local agent = store.load(root, name)
      for _, s in ipairs(agent and agent.schedules or {}) do
        local due = s.enabled and store.next_run(s)
        -- Busy agents are skipped this minute instead of piling up a queue.
        if due and due <= now and not runner.is_busy(root, name) then
          M.run(root, name, s)
        end
      end
    end
  end
end

function M.start()
  if timer then return end
  M.watch(store.root())
  timer = vim.uv.new_timer()
  -- First check shortly after startup (catch-up), then every minute.
  timer:start(15000, 60000, vim.schedule_wrap(function()
    local ok, err = pcall(M.tick)
    if not ok then vim.notify("Scheduler: " .. tostring(err), vim.log.levels.ERROR, { title = "Agentes" }) end
  end))
  vim.api.nvim_create_autocmd("DirChanged", {
    group = vim.api.nvim_create_augroup("lenn_persistent_agents", { clear = true }),
    callback = function() M.watch(store.root()) end,
  })
end

function M.stop()
  if timer then timer:stop(); timer:close(); timer = nil end
end

return M
