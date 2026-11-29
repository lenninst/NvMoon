-- Handoff provider: attach a stored thread summary (lenn.agent-handoff) as context.
local nf = require("lenn.icons")

local M = {
  name = "Handoffs",
  icon = nf.task_history or nf.thread,
}

function M.available(ctx)
  local handoff = require("lenn.agent-handoff")
  if #handoff.list(ctx and ctx.cwd) == 0 then return false, "no handoffs yet (S on a thread)" end
  return true
end

function M.make_item(h)
  local title = h.title or "handoff"
  if vim.fn.strchars(title) > 40 then title = vim.fn.strcharpart(title, 0, 39) .. "…" end
  return {
    provider = "handoff",
    key = "handoff:" .. h.path,
    label = "@Handoff:" .. title,
    path = h.path,
    title = h.title,
  }
end

function M.items(ctx, cb)
  require("lenn.agent-handoff").pick(ctx.cwd, function(h)
    cb(h and M.make_item(h) or nil)
  end, "Add context: handoffs")
end

function M.resolve(item)
  local h = require("lenn.agent-handoff").parse(item.path)
  if not h then return nil, "handoff not found: " .. item.path end
  return {
    tag = "handoff",
    attrs = { title = h.title, source = h.source_provider, thread = h.source_thread, created = h.created },
    body = h.body,
  }
end

return M
