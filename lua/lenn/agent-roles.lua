-- Agent roles & dynamic permissions (SDD multi-agent, phase 1).
--
-- Roles describe WHAT an agent does (analyst, architect, developer…) and WHAT
-- it may touch (capabilities + scope). Providers (Claude Code, Codex…) describe
-- WHICH CLI runs it. A task carries an optional `role`; when it is dispatched,
-- the role is translated into the provider's own permission flags, because
-- agents write to disk on their own and Neovim cannot intercept that.
--
-- Per-project config: <project>/.nvmoon/agents.json  (merged over defaults)
--   {
--     "enforcement": "strict",          -- "strict" = deny anything not allowed
--                                       -- "ask"    = prompt for anything not allowed
--     "test_commands": ["npm test"],    -- allowed for roles with "test"
--     "roles": {
--       "analyst": { "capabilities": ["read","edit","test"],
--                    "scope": ["src/services/**", "tests/**"] }
--     }
--   }
--
-- Capabilities: read, create, edit, delete, execute, test, git, review
-- A role may also list extra Claude Code `deny` rules, e.g. "Bash(git push:*)".
-- Supported providers so far: Claude Code (others launch without restrictions).

local M = {}

M.CONFIG_DIR = ".nvmoon"
M.CONFIG_FILE = "agents.json"

M.CAPABILITIES = { "read", "create", "edit", "delete", "execute", "test", "git", "review" }

local DEFAULT_ROLES = {
  coordinator = {
    title = "Coordinador",
    description = "Divide el objetivo en tareas, asigna roles, define alcance y dependencias, y reúne resultados. No implementa: planifica.",
    capabilities = { "read", "create", "edit", "review" },
    scope = { ".nvmoon/**" },
  },
  analyst = {
    title = "Analista",
    description = "Examina el código existente, identifica problemas y dependencias e investiga alternativas. Puede hacer correcciones pequeñas o prototipos.",
    capabilities = { "read", "edit", "test" },
    scope = { "**" },
  },
  architect = {
    title = "Arquitecto",
    description = "Diseña la solución técnica: estructuras, componentes, interfaces y configuración. Puede implementar prototipos.",
    capabilities = { "read", "create", "edit" },
    scope = { "**" },
  },
  developer = {
    title = "Desarrollador",
    description = "Implementa la funcionalidad en los módulos asignados, escribe pruebas, corrige errores y documenta los cambios.",
    capabilities = { "read", "create", "edit", "delete", "execute", "test" },
    scope = { "**" },
  },
  integrator = {
    title = "Integrador",
    description = "Integra en la rama actual las ramas de las tareas terminadas: hace merge, resuelve conflictos respetando la intención de cada tarea y ejecuta sus verificaciones.",
    capabilities = { "read", "edit", "test", "git" },
    scope = { "**" },
    -- Integration only: publishing, rewriting history and cleanup stay with the user / NvMoon.
    deny = { "Bash(git push:*)", "Bash(git reset --hard:*)", "Bash(git rebase:*)", "Bash(git branch -D:*)",
      "Bash(git branch -d:*)", "Bash(git worktree:*)", "Bash(git clean:*)", "Bash(git checkout -b:*)",
      "Bash(git switch:*)" },
  },
  auditor = {
    title = "Auditor",
    description = "Comprueba los criterios de aceptación, busca errores y regresiones, revisa calidad y que se respete la especificación. Puede corregir errores puntuales.",
    capabilities = { "read", "edit", "test", "review" },
    scope = { "**" },
  },
}

local ROLE_ORDER = { "coordinator", "analyst", "architect", "developer", "auditor", "integrator" }

-- ─── Config loading ─────────────────────────────────────────────────────────

function M.project_root(cwd)
  cwd = cwd or vim.fn.getcwd()
  -- Nested list = equal priority: the NEAREST dir with .nvmoon or .git wins.
  -- (Searching .nvmoon first would let a stray ~/.nvmoon capture every repo under ~.)
  return vim.fs.root(cwd, { { M.CONFIG_DIR, ".git" } }) or cwd
end

function M.config_path(cwd)
  return vim.fs.joinpath(M.project_root(cwd), M.CONFIG_DIR, M.CONFIG_FILE)
end

local function read_json(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines or #lines == 0 then return nil end
  local decoded_ok, value = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not decoded_ok or type(value) ~= "table" then
    vim.notify("agent-roles: invalid JSON in " .. path, vim.log.levels.WARN)
    return nil
  end
  return value
end

--- Resolved config for a project: defaults merged with .nvmoon/agents.json.
function M.load(cwd)
  local user = read_json(M.config_path(cwd)) or {}
  local roles = vim.deepcopy(DEFAULT_ROLES)
  for name, spec in pairs(type(user.roles) == "table" and user.roles or {}) do
    if type(spec) == "table" then
      -- Lists (capabilities/scope) are replaced, not merged, so a project can narrow them.
      roles[name] = vim.tbl_extend("force", roles[name] or { title = name }, spec)
    end
  end
  return {
    enforcement = user.enforcement == "ask" and "ask" or "strict",
    test_commands = type(user.test_commands) == "table" and user.test_commands or {},
    worktree = type(user.worktree) == "table" and user.worktree or {}, -- { setup = {...}, copy = {...} }
    roles = roles,
  }
end

--- Ordered list of { name, role } for pickers.
function M.list(cwd)
  local config = M.load(cwd)
  local result, seen = {}, {}
  for _, name in ipairs(ROLE_ORDER) do
    if config.roles[name] then
      table.insert(result, { name = name, role = config.roles[name] })
      seen[name] = true
    end
  end
  local extra = {}
  for name in pairs(config.roles) do
    if not seen[name] then table.insert(extra, name) end
  end
  table.sort(extra)
  for _, name in ipairs(extra) do table.insert(result, { name = name, role = config.roles[name] }) end
  return result
end

function M.get(cwd, name)
  if not name or name == "" then return nil end
  return M.load(cwd).roles[name]
end

local function has(role, capability)
  return vim.tbl_contains(role.capabilities or {}, capability)
end
M.has = has

local function is_whole_project(scope)
  for _, pattern in ipairs(scope or {}) do
    if pattern == "**" or pattern == "**/*" or pattern == "." then return true end
  end
  return false
end

local function scope_matchers(scope)
  local matchers = {}
  for _, pattern in ipairs(scope or {}) do
    local ok, matcher = pcall(vim.glob.to_lpeg, pattern)
    if ok then table.insert(matchers, matcher) end
  end
  return matchers
end

--- Scope a task actually runs with: the task's own files narrowed to the role
--- scope. A task glob is kept when it lies inside the role scope (it is matched
--- as a path against the role globs, so "src/a/**" fits in "src/**").
--- Returns scope, dropped (task globs outside the role scope).
--- Without task files the role scope is used unchanged.
function M.effective_scope(role, files)
  local role_scope = (role and role.scope) or { "**" }
  if not files or #files == 0 then return role_scope, {} end
  if is_whole_project(role_scope) then return vim.deepcopy(files), {} end
  local matchers = scope_matchers(role_scope)
  local kept, dropped = {}, {}
  for _, pattern in ipairs(files) do
    local inside = false
    for _, matcher in ipairs(matchers) do
      if matcher:match(pattern) then inside = true; break end
    end
    table.insert(inside and kept or dropped, pattern)
  end
  return kept, dropped
end

-- ─── Prompt ─────────────────────────────────────────────────────────────────

--- opts.scope overrides the role scope (task files ∩ role scope).
function M.system_prompt(name, role, opts)
  opts = opts or {}
  local scope = opts.scope or role.scope or {}
  local lines = {
    string.format("Rol asignado: %s (%s).", role.title or name, name),
    role.description or "",
    "",
    "Capacidades permitidas: " .. table.concat(role.capabilities or {}, ", ") .. ".",
  }
  if has(role, "edit") or has(role, "create") or has(role, "delete") then
    table.insert(lines, "Solo puedes modificar archivos dentro de este alcance: " .. table.concat(scope, ", ") .. ".")
    if opts.scope then
      table.insert(lines, "Ese alcance son los archivos de tu tarea: otros agentes pueden estar trabajando en el resto del proyecto.")
    end
  else
    table.insert(lines, "No puedes modificar archivos: tu trabajo es de solo lectura.")
  end
  if not has(role, "git") then
    table.insert(lines, "No crees commits ni ramas; la integración la hace el usuario.")
  end
  table.insert(lines, "Si la tarea requiere cambios fuera de tu alcance o capacidades, no los hagas: descríbelos al final como propuesta para otro rol.")
  return table.concat(lines, "\n")
end

-- ─── Provider translation: Claude Code ──────────────────────────────────────

--- Claude Code permission rules for a role. "Edit(...)" rules cover every
--- built-in file-writing tool (Edit, Write, NotebookEdit), so create/edit share them.
function M.claude_permissions(cwd, name, role, extra)
  local config = M.load(cwd)
  local allow, deny = {}, {}
  local scope = (extra and extra.scope) or role.scope

  if has(role, "edit") or has(role, "create") then
    if is_whole_project(scope) then
      table.insert(allow, "Edit")
    else
      for _, pattern in ipairs(scope or {}) do
        table.insert(allow, "Edit(" .. pattern .. ")")
      end
    end
  else
    table.insert(deny, "Edit")
    table.insert(deny, "Write")
    table.insert(deny, "NotebookEdit")
  end

  if has(role, "execute") then
    table.insert(allow, "Bash")
  else
    if has(role, "test") then
      local commands = vim.list_extend(vim.deepcopy(config.test_commands), (extra and extra.test_commands) or {})
      for _, command in ipairs(commands) do
        if command ~= "" then table.insert(allow, "Bash(" .. command .. ")") end
      end
    end
    if has(role, "delete") then table.insert(allow, "Bash(rm:*)") end
    if has(role, "git") then table.insert(allow, "Bash(git:*)") end
  end

  if not has(role, "git") then
    for _, sub in ipairs({ "commit", "push", "checkout -b", "switch -c", "branch", "rebase", "merge", "reset" }) do
      table.insert(deny, "Bash(git " .. sub .. ":*)")
    end
  end

  vim.list_extend(deny, role.deny or {})
  return { allow = allow, deny = deny }, config.enforcement
end

--- Shell-ready arguments to insert after `claude` (already escaped).
function M.claude_args(cwd, name, extra)
  local role = M.get(cwd, name)
  if not role then return "" end
  local permissions, enforcement = M.claude_permissions(cwd, name, role, extra)
  local args = {
    "--settings", vim.fn.shellescape(vim.json.encode({ permissions = permissions })),
    "--append-system-prompt", vim.fn.shellescape(M.system_prompt(name, role, { scope = extra and extra.scope })),
  }
  if enforcement == "strict" then
    vim.list_extend(args, { "--permission-mode", "dontAsk" })
  end
  return table.concat(args, " ")
end

--- Extra CLI arguments for a provider + role. Returns "" when the provider has
--- no translation yet (it then runs with its normal permissions).
function M.provider_args(provider_name, cwd, name, extra)
  if not name or name == "" then return "" end
  if provider_name == "Claude Code" then return M.claude_args(cwd, name, extra) end
  return ""
end

function M.supports(provider_name)
  return provider_name == "Claude Code"
end

-- ─── Scope check (used after a session ends) ────────────────────────────────

--- Files in `paths` (relative to project root) that fall outside the role scope.
--- `scope` (optional) overrides the role scope, e.g. a task's effective scope.
function M.out_of_scope(cwd, name, paths, scope)
  local role = M.get(cwd, name)
  scope = scope or (role and role.scope)
  if not scope or is_whole_project(scope) then return {} end
  local matchers = scope_matchers(scope)
  local outside = {}
  for _, path in ipairs(paths or {}) do
    local inside = false
    for _, matcher in ipairs(matchers) do
      if matcher:match(path) then inside = true; break end
    end
    if not inside then table.insert(outside, path) end
  end
  return outside
end

-- ─── Display ────────────────────────────────────────────────────────────────

local SHORT = { coordinator = "coord", analyst = "ana", architect = "arch", developer = "dev", auditor = "audit",
  integrator = "integ" }

--- Compact tag for tab labels: role.short, a known abbreviation, or the first 5 chars.
function M.short(cwd, name)
  if not name then return "" end
  local role = M.get(cwd, name)
  return (role and role.short) or SHORT[name] or name:sub(1, 5)
end

--- One-line description of the role a session runs with (agent winbar).
--- `scope` (optional): the effective scope of the session, when narrowed by a task.
function M.statusline(cwd, name, provider_name, scope)
  local icon = require("lenn.icons").task_role or ""
  if not name then return icon .. " sin rol" end
  local role = M.get(cwd, name)
  if not role then return icon .. " " .. name .. " (desconocido)" end
  local text = string.format("%s %s · %s", icon, role.title or name, table.concat(scope or role.scope or {}, " "))
  if provider_name and not M.supports(provider_name) then
    text = text .. " (no aplicado)"
  else
    text = text .. " · " .. M.load(cwd).enforcement
  end
  return text
end

-- ─── Editing agents.json ────────────────────────────────────────────────────

local function write_config(path, data)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local encoded = vim.json.encode(data)
  if vim.fn.executable("jq") == 1 then
    local result = vim.system({ "jq", "." }, { stdin = encoded, text = true }):wait()
    if result.code == 0 then encoded = result.stdout end
  end
  return vim.fn.writefile(vim.split(encoded, "\n", { trimempty = true }), path) == 0
end

local function split_list(text)
  local result = {}
  for item in (text or ""):gmatch("[^,%s]+") do table.insert(result, item) end
  return result
end

--- Add or update one role in <project>/.nvmoon/agents.json, keeping the rest.
function M.save_role(cwd, name, spec)
  local path = M.config_path(cwd)
  local data = read_json(path) or { enforcement = "strict", test_commands = {} }
  data.roles = type(data.roles) == "table" and data.roles or {}
  data.roles[name] = spec
  return write_config(path, data), path
end

--- Step-by-step wizard to create (or redefine) a role.
function M.new_role(cwd)
  cwd = cwd or vim.fn.getcwd()
  vim.ui.input({ prompt = "Role id (e.g. tester, docs): " }, function(name)
    if not name or not name:match("^[%w_-]+$") then
      if name and name ~= "" then vim.notify("Role id: letters, digits, - or _ only", vim.log.levels.WARN) end
      return
    end
    local base = M.get(cwd, name) or {}
    vim.ui.input({ prompt = "Title: ", default = base.title or name }, function(title)
      if title == nil then return end
      vim.ui.input({ prompt = "What does this role do? ", default = base.description or "" }, function(description)
        if description == nil then return end
        vim.ui.input({
          prompt = "Capabilities (" .. table.concat(M.CAPABILITIES, ",") .. "): ",
          default = table.concat(base.capabilities or { "read", "edit", "test" }, ","),
        }, function(caps_text)
          if caps_text == nil then return end
          local capabilities, unknown = {}, {}
          for _, cap in ipairs(split_list(caps_text)) do
            table.insert(vim.tbl_contains(M.CAPABILITIES, cap) and capabilities or unknown, cap)
          end
          if #unknown > 0 then
            vim.notify("Unknown capabilities ignored: " .. table.concat(unknown, ", "), vim.log.levels.WARN)
          end
          vim.ui.input({
            prompt = "Scope globs, relative to project (e.g. src/**,tests/**): ",
            default = table.concat(base.scope or { "**" }, ","),
          }, function(scope_text)
            if scope_text == nil then return end
            local scope = split_list(scope_text)
            if #scope == 0 then scope = { "**" } end
            local spec = { title = title, description = description, capabilities = capabilities, scope = scope }
            if base.short then spec.short = base.short end
            local ok, path = M.save_role(cwd, name, spec)
            if ok then
              vim.notify(string.format("Role '%s' saved in %s", name, path), vim.log.levels.INFO)
            else
              vim.notify("Could not write " .. path, vim.log.levels.ERROR)
            end
          end)
        end)
      end)
    end)
  end)
end

--- List roles; picking one opens agents.json on that role (creating the file if needed).
function M.browse(cwd)
  cwd = cwd or vim.fn.getcwd()
  local items = M.list(cwd)
  table.insert(items, { name = nil })
  vim.ui.select(items, {
    prompt = "Roles (" .. M.config_path(cwd) .. "):",
    format_item = function(entry)
      if not entry.name then return "+ New role…" end
      local role = entry.role
      return string.format("%-6s %-14s %s  [%s]", M.short(cwd, entry.name), role.title or entry.name,
        table.concat(role.capabilities or {}, ","), table.concat(role.scope or {}, " "))
    end,
  }, function(entry)
    if not entry then return end
    if not entry.name then return M.new_role(cwd) end
    local path = M.config_path(cwd)
    if not vim.uv.fs_stat(path) then M.init_config(cwd) else vim.cmd.edit(vim.fn.fnameescape(path)) end
    vim.fn.search('"' .. entry.name .. '"\\s*:', "w")
  end)
end

-- ─── UI helpers ─────────────────────────────────────────────────────────────

--- Pick a role. cb(name|nil, cancelled) — name is nil for "no role".
function M.select(cwd, cb, opts)
  opts = opts or {}
  local items = { { name = nil, label = "Sin rol (sin restricciones)" } }
  for _, entry in ipairs(M.list(cwd)) do
    table.insert(items, {
      name = entry.name,
      label = string.format("%-12s %s  [%s]", entry.role.title or entry.name,
        table.concat(entry.role.capabilities or {}, ","), table.concat(entry.role.scope or {}, " ")),
    })
  end
  vim.ui.select(items, {
    prompt = opts.prompt or "Rol del agente:",
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice then return cb(nil, true) end
    cb(choice.name, false)
  end)
end

--- Write a starter .nvmoon/agents.json in the project root.
function M.init_config(cwd)
  local path = M.config_path(cwd)
  if vim.uv.fs_stat(path) then
    vim.cmd.edit(vim.fn.fnameescape(path))
    return
  end
  local roles = {}
  for name, role in pairs(DEFAULT_ROLES) do
    roles[name] = { capabilities = role.capabilities, scope = role.scope }
  end
  write_config(path, { enforcement = "strict", test_commands = {}, roles = roles })
  vim.cmd.edit(vim.fn.fnameescape(path))
  vim.notify("Created " .. path, vim.log.levels.INFO)
end

vim.api.nvim_create_user_command("AgentRolesInit", function() M.init_config() end,
  { desc = "Create .nvmoon/agents.json in the current project" })

vim.api.nvim_create_user_command("AgentRoles", function() M.browse() end,
  { desc = "List agent roles of the current project" })

vim.api.nvim_create_user_command("AgentRoleNew", function() M.new_role() end,
  { desc = "Create or redefine an agent role (wizard)" })

vim.api.nvim_create_user_command("AgentRoleArgs", function(cmd)
  local name = cmd.args ~= "" and cmd.args or "developer"
  print("claude " .. M.claude_args(nil, name))
end, { nargs = "?", desc = "Show the Claude Code flags for a role",
  complete = function() return vim.tbl_map(function(e) return e.name end, M.list()) end })

return M
