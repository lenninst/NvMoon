-- Persistent agents — providers (headless CLIs the agents run on).
--
--   claude    claude -p --output-format stream-json      (streams text deltas)
--   codex     codex exec --json  /  codex exec resume     (whole messages)
--   opencode  opencode run --format json --session       (whole text parts)
--
-- Each adapter turns one turn into a command and parses its JSON-lines output.
-- Permissions per provider:
--   claude    enforced: read the project, edit only MEMORY.md, allow-listed commands
--   codex     read-only sandbox: commands run but cannot write anything
--   opencode  edit/webfetch denied, bash only for the allow-listed commands
-- Only Claude can write MEMORY.md itself; the others save memories by writing a
-- <memoria>…</memoria> block that NvMoon appends to MEMORY.md (see runner).

local M = {}

M.ORDER = { "claude", "codex", "opencode" }

local function rtk_variants(commands, fmt)
  local out = {}
  local rtk = vim.fn.executable("rtk") == 1
  for _, c in ipairs(commands) do
    out[#out + 1] = fmt(c)
    -- A PreToolUse hook such as RTK rewrites `git status` into `rtk git status`
    if rtk then out[#out + 1] = fmt("rtk " .. c) end
  end
  return out
end

local function shell_summary(command)
  command = tostring(command or "")
  -- codex wraps commands: /usr/bin/zsh -lc 'git status'
  command = command:match("^%S+ %-%a*c '(.*)'$") or command
  return "Bash: " .. command:gsub("\n.*", " …")
end

-- ─── Claude Code ────────────────────────────────────────────────────────────

local claude = {
  name = "Claude Code",
  bin = "claude",
  edits_memory = true,
  models = { "sonnet", "opus", "haiku", "fable" },
}

function claude.cmd(t)
  local memory = t.memory_rel
  local allow = { "Edit(" .. memory .. ")", "Write(" .. memory .. ")" }
  vim.list_extend(allow, rtk_variants(t.commands, function(c) return "Bash(" .. c .. ")" end))
  local cmd = { "claude", "-p", t.prompt,
    "--output-format", "stream-json", "--verbose", "--include-partial-messages",
    "--permission-mode", "dontAsk",
    "--settings", vim.json.encode({ permissions = { allow = allow, deny = { "WebFetch", "WebSearch" } } }),
    "--append-system-prompt", t.system,
  }
  vim.list_extend(cmd, t.resume and { "--resume", t.session } or { "--session-id", t.session })
  if t.model then vim.list_extend(cmd, { "--model", t.model }) end
  return cmd
end

function claude.parse(ev, ctx)
  if ev.type == "stream_event" and ev.event then
    local e = ev.event
    if e.type == "content_block_start" and e.content_block and e.content_block.type == "text" then
      ctx.separate()
    elseif e.type == "content_block_delta" and e.delta and e.delta.type == "text_delta" then
      ctx.streamed = true
      ctx.text(e.delta.text)
    end
  elseif ev.type == "assistant" and ev.message and type(ev.message.content) == "table" then
    for _, block in ipairs(ev.message.content) do
      if block.type == "tool_use" then
        local input = block.input or {}
        if block.name == "Bash" then
          ctx.tool(shell_summary(input.command))
        else
          local detail = input.file_path or input.pattern or input.path or input.description or ""
          ctx.tool(block.name .. (detail ~= "" and (": " .. tostring(detail)) or ""))
        end
      elseif block.type == "text" and not ctx.streamed then
        ctx.text(block.text)
      end
    end
    ctx.streamed = false
  elseif ev.type == "result" or ev.result ~= nil then
    if ev.is_error then ctx.error(type(ev.result) == "string" and ev.result or "error") end
  end
end

-- ─── Codex ──────────────────────────────────────────────────────────────────

local codex = {
  name = "Codex",
  bin = "codex",
  edits_memory = false,
  models = {},           -- free text: whatever your Codex account offers
  assigns_session = true, -- the session id comes from the CLI (thread.started)
}

function codex.cmd(t)
  local prompt = "<instrucciones_nvmoon>\n" .. t.system .. "\n</instrucciones_nvmoon>\n\n" .. t.prompt
  local cmd = { "codex", "exec" }
  if t.resume then cmd[#cmd + 1] = "resume" end
  vim.list_extend(cmd, { "--json", "--skip-git-repo-check",
    "-c", 'sandbox_mode="read-only"', "-c", 'approval_policy="never"' })
  if t.model then vim.list_extend(cmd, { "-m", t.model }) end
  for _, img in ipairs(t.images or {}) do vim.list_extend(cmd, { "-i", img }) end
  cmd[#cmd + 1] = "--" -- -i takes several values: end the options before the positionals
  if t.resume then cmd[#cmd + 1] = t.session end
  cmd[#cmd + 1] = prompt
  return cmd
end

function codex.parse(ev, ctx)
  if ev.type == "thread.started" and ev.thread_id then
    ctx.session(ev.thread_id)
  elseif ev.type == "item.started" and ev.item and ev.item.type == "command_execution" then
    ctx.tool(shell_summary(ev.item.command))
  elseif ev.type == "item.completed" and ev.item then
    local item = ev.item
    if item.type == "agent_message" and item.text then
      ctx.separate()
      ctx.text(item.text)
    elseif item.type == "file_change" then
      ctx.tool("Edit: (denegado por el sandbox de solo lectura)")
    elseif item.type == "mcp_tool_call" or item.type == "web_search" then
      ctx.tool(item.type .. ": " .. tostring(item.tool or item.query or ""))
    end
  elseif ev.type == "turn.failed" or ev.type == "error" then
    ctx.error((ev.error and ev.error.message) or ev.message or "error")
  end
end

-- ─── OpenCode ───────────────────────────────────────────────────────────────

local opencode = {
  name = "OpenCode",
  bin = "opencode",
  edits_memory = false,
  assigns_session = true,
}

function opencode.models()
  local out = vim.fn.systemlist({ "opencode", "models" })
  if vim.v.shell_error ~= 0 then return {} end
  return vim.tbl_filter(function(l) return l:match("^[%w%-_.]+/%S+$") ~= nil end, out)
end

function opencode.cmd(t)
  local prompt = "<instrucciones_nvmoon>\n" .. t.system .. "\n</instrucciones_nvmoon>\n\n" .. t.prompt
  local cmd = { "opencode", "run", "--format", "json" }
  if t.resume then vim.list_extend(cmd, { "--session", t.session }) end
  if t.model then vim.list_extend(cmd, { "-m", t.model }) end
  for _, img in ipairs(t.images or {}) do vim.list_extend(cmd, { "-f", img }) end
  cmd[#cmd + 1] = "--"
  cmd[#cmd + 1] = prompt
  local bash = { ["*"] = "deny" }
  for _, rule in ipairs(rtk_variants(t.commands, function(c) return (c:gsub(":%*$", "*")) end)) do
    bash[rule] = "allow"
  end
  local env = { OPENCODE_CONFIG_CONTENT = vim.json.encode({
    permission = { edit = "deny", webfetch = "deny", bash = bash },
  }) }
  return cmd, env
end

function opencode.parse(ev, ctx)
  if ev.sessionID then ctx.session(ev.sessionID) end
  local part = ev.part or {}
  if ev.type == "text" and part.text then
    ctx.separate()
    ctx.text(part.text)
  elseif ev.type == "tool_use" then
    local input = (part.state and part.state.input) or {}
    if part.tool == "bash" then ctx.tool(shell_summary(input.command))
    else ctx.tool((part.tool or "tool") .. ": " .. tostring(input.filePath or input.pattern or input.path or "")) end
  elseif ev.type == "error" then
    local err = ev.error or {}
    ctx.error((err.data and err.data.message) or err.message or err.name or "error")
  end
end

-- ─── Registry ───────────────────────────────────────────────────────────────

M.list = { claude = claude, codex = codex, opencode = opencode }

function M.get(id) return M.list[id or "claude"] or claude end

function M.available()
  return vim.tbl_filter(function(id) return vim.fn.executable(M.list[id].bin) == 1 end, M.ORDER)
end

--- Suggested models for a provider (the menu also offers "default" and free text).
function M.models(id)
  local p = M.get(id)
  if type(p.models) == "function" then return p.models() end
  return p.models or {}
end

--- "Claude Code · sonnet"
function M.label(agent)
  return M.get(agent.provider).name .. " · " .. ((agent.model and agent.model ~= "") and agent.model or "default")
end

return M
