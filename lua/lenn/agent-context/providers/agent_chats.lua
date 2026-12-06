-- Agent chats provider: attach the conversation of a persistent agent (1:1)
-- or of a channel as context. Complements "Threads" (coding-agent sessions).
local M = {
  name = "Agent chats",
  icon = "󰭻",
}

local function store() return require("lenn.persistent-agents.store") end
local function channels() return require("lenn.persistent-agents.channels") end

function M.available(ctx)
  local root = store().root(ctx and ctx.cwd)
  if #store().list(root) + #channels().list(root) == 0 then return false, "no hay agentes ni canales" end
  return true
end

function M.make_item(root, key)
  return {
    provider = "agent_chats",
    key = "agent_chats:" .. root .. ":" .. key,
    label = "@Chat:" .. key,
    root = root,
    chat = key, -- "vigia" | "#general"
  }
end

function M.items(ctx, cb)
  local root = store().root(ctx.cwd)
  local keys = vim.deepcopy(store().list(root))
  for _, ch in ipairs(channels().list(root)) do keys[#keys + 1] = "#" .. ch end
  -- The conversation being written in is not offered
  keys = vim.tbl_filter(function(k) return k ~= ctx.exclude end, keys)
  vim.ui.select(keys, {
    prompt = "Adjuntar conversación",
    format_item = function(k) return (k:match("^#") and "󰭹  " or "󰚩  ") .. k end,
  }, function(k) cb(k and M.make_item(root, k) or nil) end)
end

function M.resolve(item, _, limits)
  local entries
  if item.chat:match("^#") then
    entries = channels().history(item.root, item.chat:sub(2), limits.thread_messages)
  else
    entries = store().history(item.root, item.chat, limits.thread_messages)
  end
  local lines = {}
  for _, e in ipairs(entries) do
    if e.role == "user" then
      lines[#lines + 1] = "[usuario " .. os.date("%d/%m %H:%M", e.ts) .. "]: " .. (e.text or "")
    elseif e.role == "assistant" then
      lines[#lines + 1] = "[" .. (e.agent or item.chat) .. " " .. os.date("%d/%m %H:%M", e.ts) .. "]: " .. (e.text or "")
    end
  end
  if #lines == 0 then return nil, "la conversación está vacía" end
  local body = require("lenn.agent-context.resolve").truncate(table.concat(lines, "\n\n"), limits.thread_bytes)
  return { tag = "agent_chat", attrs = { name = item.chat, messages = #lines }, body = body }
end

return M
