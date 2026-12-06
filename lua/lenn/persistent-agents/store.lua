-- Persistent agents — storage (per project).
--
--   <project>/.nvmoon/persistent-agents/<name>/
--     agent.json     { name, description, role?, model?, session_id?, commands = {}, schedules = {} }
--     SOUL.md        who the agent is: personality, purpose, rules (written by you)
--     MEMORY.md      what it remembers between conversations (the agent updates it)
--     history.jsonl  chat transcript, one JSON entry per line
--
-- A schedule: { id, spec = "every 30m" | "daily 09:00" | "weekdays 09:00",
--               prompt, enabled = true, last_run? (epoch seconds) }

local M = {}

M.DIR = ".nvmoon/persistent-agents"

function M.root(cwd)
  return require("lenn.agent-roles").project_root(cwd)
end

function M.base_dir(root)
  return (root or M.root()) .. "/" .. M.DIR
end

function M.agent_dir(root, name)
  return M.base_dir(root) .. "/" .. name
end

local function read_json(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return nil end
  local okd, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  return okd and type(data) == "table" and data or nil
end

local function write_json(path, data)
  vim.fn.writefile({ vim.json.encode(data) }, path)
end

--- Names of the persistent agents of a project, sorted.
function M.list(root)
  local names = {}
  for _, path in ipairs(vim.fn.globpath(M.base_dir(root), "*/agent.json", false, true)) do
    names[#names + 1] = vim.fn.fnamemodify(path, ":h:t")
  end
  table.sort(names)
  return names
end

function M.load(root, name)
  local data = read_json(M.agent_dir(root, name) .. "/agent.json")
  if not data then return nil end
  data.name = name
  data.commands = data.commands or {}
  data.schedules = data.schedules or {}
  return data
end

function M.save(root, agent)
  local dir = M.agent_dir(root, agent.name)
  vim.fn.mkdir(dir, "p")
  write_json(dir .. "/agent.json", agent)
end

--- Re-read, apply fn(agent) and save: keeps concurrent writers (two Neovims) from
--- clobbering each other's fields.
function M.update(root, name, fn)
  local agent = M.load(root, name)
  if not agent then return nil end
  fn(agent)
  M.save(root, agent)
  return agent
end

local SOUL_TEMPLATE = {
  "# %s",
  "",
  "> Quién es este agente. Se le envía en cada mensaje. Edítalo a tu gusto.",
  "",
  "## Propósito",
  "",
  "",
  "",
  "## Cómo trabaja",
  "",
  "- Responde en español, breve y al grano.",
  "- No modifica archivos del proyecto: lee, ejecuta los comandos permitidos y reporta.",
  "- Si algo requiere cambios, los propone para que otro agente o el usuario los haga.",
  "",
}

local MEMORY_TEMPLATE = {
  "# Memoria",
  "",
  "> El agente actualiza este archivo con lo que deba recordar entre conversaciones.",
  "",
}

function M.create(root, name, description)
  local dir = M.agent_dir(root, name)
  if vim.fn.filereadable(dir .. "/agent.json") == 1 then return nil, "ya existe" end
  vim.fn.mkdir(dir, "p")
  local soul = vim.deepcopy(SOUL_TEMPLATE)
  soul[1] = soul[1]:format(name)
  soul[7] = description ~= "" and description or "(describe su propósito)"
  vim.fn.writefile(soul, dir .. "/SOUL.md")
  vim.fn.writefile(MEMORY_TEMPLATE, dir .. "/MEMORY.md")
  local agent = { name = name, description = description, commands = {}, schedules = {},
    created = os.date("%Y-%m-%d %H:%M") }
  M.save(root, agent)
  return agent
end

function M.delete(root, name)
  vim.fn.delete(M.agent_dir(root, name), "rf")
end

function M.read_file(root, name, file)
  local ok, lines = pcall(vim.fn.readfile, M.agent_dir(root, name) .. "/" .. file)
  return ok and table.concat(lines, "\n") or ""
end

-- ─── History ────────────────────────────────────────────────────────────────

--- entry: { role = "user"|"assistant"|"tool"|"system", text, source = "chat"|"schedule:<id>", ts }
function M.append_history(root, name, entry)
  entry.ts = entry.ts or os.time()
  vim.fn.writefile({ vim.json.encode(entry) }, M.agent_dir(root, name) .. "/history.jsonl", "a")
end

function M.history(root, name, limit)
  local ok, lines = pcall(vim.fn.readfile, M.agent_dir(root, name) .. "/history.jsonl")
  if not ok then return {} end
  local first = limit and math.max(1, #lines - limit + 1) or 1
  local out = {}
  for i = first, #lines do
    local okd, entry = pcall(vim.json.decode, lines[i])
    if okd and type(entry) == "table" then out[#out + 1] = entry end
  end
  return out
end

-- ─── Schedules ──────────────────────────────────────────────────────────────

local WEEKDAYS = { [2] = true, [3] = true, [4] = true, [5] = true, [6] = true } -- os.date wday: 1 = Sunday

--- Parses a schedule spec. Returns a table or nil, error.
function M.parse_spec(spec)
  spec = vim.trim(spec or ""):lower()
  local n, unit = spec:match("^every%s+(%d+)%s*([mhd])$")
  if n then
    local secs = tonumber(n) * ({ m = 60, h = 3600, d = 86400 })[unit]
    if secs < 60 then return nil, "mínimo 1 minuto" end
    return { kind = "every", secs = secs }
  end
  local kind, hh, mm = spec:match("^(%a+)%s+(%d%d?):(%d%d)$")
  if (kind == "daily" or kind == "weekdays") and tonumber(hh) < 24 and tonumber(mm) < 60 then
    return { kind = kind, hour = tonumber(hh), min = tonumber(mm) }
  end
  return nil, "formato: every 30m | every 2h | daily 09:00 | weekdays 09:00"
end

--- Next run (epoch seconds) after `from` for a parsed spec.
local function next_time(parsed, from)
  if parsed.kind == "every" then return from + parsed.secs end
  local d = os.date("*t", from)
  for offset = 0, 7 do
    local t = os.time({ year = d.year, month = d.month, day = d.day + offset,
      hour = parsed.hour, min = parsed.min, sec = 0 })
    local wday = os.date("*t", t).wday
    if t > from and (parsed.kind == "daily" or WEEKDAYS[wday]) then return t end
  end
end

--- When the schedule is due next: the first slot after its last run (or after
--- its creation if it never ran).
function M.next_run(schedule)
  local parsed = M.parse_spec(schedule.spec)
  if not parsed then return nil end
  return next_time(parsed, schedule.last_run or schedule.created or os.time())
end

function M.add_schedule(root, name, spec, prompt)
  local ok, err = M.parse_spec(spec)
  if not ok then return nil, err end
  local schedule
  M.update(root, name, function(agent)
    schedule = { id = ("%x"):format(vim.uv.hrtime()), spec = vim.trim(spec),
      prompt = prompt, enabled = true, created = os.time() }
    table.insert(agent.schedules, schedule)
  end)
  return schedule
end

function M.update_schedule(root, name, id, fn)
  return M.update(root, name, function(agent)
    for _, s in ipairs(agent.schedules) do
      if s.id == id then fn(s) end
    end
  end)
end

function M.remove_schedule(root, name, id)
  return M.update(root, name, function(agent)
    agent.schedules = vim.tbl_filter(function(s) return s.id ~= id end, agent.schedules)
  end)
end

return M
