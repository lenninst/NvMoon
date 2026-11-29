-- Integration of task branches by an "integrator" agent.
--
--   ready tasks (status ready_to_integrate, or conflict from a previous run)
--     → :AgentIntegrate / I in the Tasks panel: pick tasks, pick a provider
--     → tasks become "integrating"; an agent with role `integrator` runs in the
--       MAIN checkout and merges each branch nvmoon/<id> into the current branch,
--       resolving conflicts and running each task's verification command
--     → when that session ends, NvMoon checks which branches are now contained
--       in HEAD: those tasks are completed and their worktree + branch removed;
--       the rest become "conflict" and keep their worktree.
--
-- The integrator writes a report in <project>/.nvmoon/integrations/<timestamp>.md.

local M = {}

local INTEGRABLE = { ready_to_integrate = true, conflict = true }

local function tasks() return require("lenn.agent-tasks") end
local function worktree() return require("lenn.agent-worktree") end

local function root_of(cwd)
  return worktree().repo_root(cwd) or cwd
end

--- Tasks waiting for integration (ready or failed in a previous integration).
function M.ready(cwd)
  return vim.tbl_filter(function(t)
    return INTEGRABLE[t.status] and t.worktree and t.worktree.branch ~= nil
  end, tasks().local_tasks(cwd))
end

function M.integrating(cwd)
  return vim.tbl_filter(function(t) return t.status == "integrating" end, tasks().local_tasks(cwd))
end

--- Dependencies first (a task is merged after the tasks it depends on).
function M.order(list)
  local by_id, done, result = {}, {}, {}
  for _, t in ipairs(list) do by_id[t.id] = t end
  local function visit(t, stack)
    if done[t.id] or stack[t.id] then return end
    stack[t.id] = true
    for _, dep in ipairs(t.depends_on or {}) do
      if by_id[dep] then visit(by_id[dep], stack) end
    end
    done[t.id] = true
    table.insert(result, t)
  end
  for _, t in ipairs(list) do visit(t, {}) end
  return result
end

local function current_branch(cwd)
  local _, branch = worktree().git({ "rev-parse", "--abbrev-ref", "HEAD" }, root_of(cwd))
  return branch
end

local function report_path(cwd)
  return vim.fs.joinpath(require("lenn.agent-roles").project_root(cwd), ".nvmoon", "integrations",
    os.date("%Y%m%d-%H%M%S") .. ".md")
end

function M.prompt(cwd, list, report)
  local branch = current_branch(cwd)
  local lines = {
    "Eres el INTEGRADOR de este proyecto. Integra en la rama actual (" .. branch .. ") las ramas de estas tareas,",
    "en este orden (las dependencias van primero):",
    "",
  }
  for i, t in ipairs(list) do
    table.insert(lines, string.format("%d. Rama %s — tarea “%s”", i, t.worktree.branch, t.title or t.id))
    if t.acceptance_criteria and t.acceptance_criteria ~= "" then
      table.insert(lines, "   Criterios de aceptación: " .. t.acceptance_criteria)
    end
    if t.body and t.body ~= "" then table.insert(lines, "   Detalles: " .. t.body:gsub("\n", " "):sub(1, 400)) end
    if t.files and #t.files > 0 then table.insert(lines, "   Archivos de la tarea: " .. table.concat(t.files, ", ")) end
    if t.changes and t.changes.files then
      table.insert(lines, "   Archivos que cambió: " .. table.concat(t.changes.files, ", "))
    end
    if t.verification_command and t.verification_command ~= "" then
      table.insert(lines, "   Verificación: `" .. t.verification_command .. "`")
    end
    if t.status == "conflict" then
      table.insert(lines, "   (Ya falló una integración anterior: revisa el informe previo en .nvmoon/integrations/.)")
    end
  end
  vim.list_extend(lines, {
    "",
    "Para cada rama, en orden:",
    "1. `git merge --no-ff --no-edit <rama>`.",
    "2. Si hay conflictos, resuélvelos conservando la intención de AMBAS partes (usa los criterios de cada tarea),",
    "   luego `git add` de los archivos resueltos y `git commit --no-edit`.",
    "3. Ejecuta la verificación de esa tarea. Si falla por culpa de la integración, corrígelo en un commit aparte",
    "   `fix(integración): …`.",
    "4. Si un conflicto no tiene una solución clara, o la verificación no se arregla sin rehacer la tarea:",
    "   `git merge --abort` (o `git revert -m 1 HEAD` si ya hiciste el commit del merge) y sigue con la siguiente.",
    "",
    "Reglas: no hagas push, no borres ramas ni worktrees, no uses reset --hard, rebase, clean ni force,",
    "y no cambies de rama. No modifiques nada que no haga falta para integrar.",
    "",
    "Al terminar escribe un informe en Markdown en " .. report .. " con, para cada rama:",
    "integrada sí/no, conflictos y cómo los resolviste, y el resultado de las verificaciones.",
    "Después dile al usuario que puede cerrar esta sesión: NvMoon comprobará qué ramas quedaron integradas",
    "y limpiará sus worktrees.",
  })
  return table.concat(lines, "\n")
end

--- After the integrator session: completed / conflict per task, cleanup.
function M.finalize(cwd, ids)
  local wt = worktree()
  local root = root_of(cwd)
  local merged, pending, notes = 0, 0, {}
  if wt.git({ "rev-parse", "-q", "--verify", "MERGE_HEAD" }, root) then
    table.insert(notes, "a merge is still in progress in " .. root .. " (resolve or `git merge --abort`)")
  end
  for _, id in ipairs(ids) do
    local t = tasks().find(cwd, id)
    if t and t.worktree and t.worktree.branch then
      local is_merged = wt.git({ "merge-base", "--is-ancestor", t.worktree.branch, "HEAD" }, root)
      if is_merged then
        merged = merged + 1
        local removed, err = true, nil
        if t.worktree.path and wt.exists(cwd, t.worktree.path) then
          removed, err = wt.remove(cwd, t.worktree.path, { branch = true, force = true })
        else
          wt.git({ "branch", "-d", t.worktree.branch }, root)
        end
        if not removed then table.insert(notes, "could not remove " .. t.worktree.path .. ": " .. tostring(err)) end
        tasks().update_local(cwd, id, { status = "completed", integrated_at = os.time() })
      else
        pending = pending + 1
        tasks().update_local(cwd, id, { status = "conflict" })
      end
    end
  end
  pcall(function() require("lenn.agent-workspace").refresh_tasks(cwd) end)
  local msg = string.format("Integration: %d task%s completed", merged, merged == 1 and "" or "s")
  if pending > 0 then msg = msg .. string.format(", %d not integrated (Conflict, kept their worktree)", pending) end
  vim.notify(msg, pending > 0 and vim.log.levels.WARN or vim.log.levels.INFO)
  for _, note in ipairs(notes) do vim.notify("Integration: " .. note, vim.log.levels.WARN) end
end

local function pick_tasks(list, cb)
  local selected = {}
  for _, t in ipairs(list) do selected[t.id] = true end
  local function show()
    local items = { { done = true, label = "✓ Integrar las marcadas" } }
    for _, t in ipairs(list) do
      table.insert(items, { task = t, label = string.format("[%s] %s  (%s, %d files)", selected[t.id] and "x" or " ",
        t.title or t.id, t.worktree.branch, t.changes and t.changes.files and #t.changes.files or 0) })
    end
    vim.ui.select(items, { prompt = "Tareas a integrar:", format_item = function(i) return i.label end },
      function(item)
        if not item then return cb(nil) end
        if item.done then
          local chosen = vim.tbl_filter(function(t) return selected[t.id] end, list)
          return cb(#chosen > 0 and chosen or nil)
        end
        selected[item.task.id] = not selected[item.task.id]
        vim.schedule(show)
      end)
  end
  show()
end

local function pick_provider(cb)
  local providers = vim.deepcopy(require("lenn.agent-workspace").get_providers())
  table.sort(providers, function(a, b) return (a.name == "Claude Code") and b.name ~= "Claude Code" end)
  vim.ui.select(providers, {
    prompt = "Integrator agent (roles are enforced on Claude Code only):",
    format_item = function(p) return string.format("%s %s", p.icon or "", p.name) end,
  }, cb)
end

local function start(cwd, list, provider)
  list = M.order(list)
  local report = report_path(cwd)
  vim.fn.mkdir(vim.fs.dirname(report), "p")
  local ids, commands = {}, {}
  for _, t in ipairs(list) do
    table.insert(ids, t.id)
    tasks().update_local(cwd, t.id, { status = "integrating" })
    if t.verification_command and t.verification_command ~= "" then
      table.insert(commands, t.verification_command)
    end
  end
  pcall(function() require("lenn.agent-workspace").refresh_tasks(cwd) end)
  local text = M.prompt(cwd, list, report)
  local roles = require("lenn.agent-roles")
  if not roles.supports(provider.name) then
    text = roles.system_prompt("integrator", roles.get(cwd, "integrator")) .. "\n\n" .. text
  end
  require("lenn.agent-workspace").start_thread_with_prompt(provider.name, cwd, text, {
    role = "integrator",
    task_title = "Integrar " .. #list .. " tarea" .. (#list == 1 and "" or "s"),
    tab_id = "integrate:" .. os.time(),
    test_commands = commands,
    on_finish = function()
      M.finalize(cwd, ids)
      if vim.uv.fs_stat(report) then
        vim.notify("Integration report: " .. vim.fn.fnamemodify(report, ":~:."), vim.log.levels.INFO)
      end
    end,
  })
end

--- :AgentIntegrate — integrate ready task branches with an integrator agent.
function M.integrate(cwd)
  cwd = cwd or vim.fn.getcwd()
  local stuck = M.integrating(cwd)
  if #stuck > 0 then
    -- A previous integrator session ended without NvMoon noticing (e.g. Neovim was closed).
    return vim.ui.select({ "Comprobar el resultado de la integración anterior", "Cancelar" }, {
      prompt = #stuck .. " tarea(s) siguen en Integrating:",
    }, function(choice)
      if choice and choice:match("^Comprobar") then
        M.finalize(cwd, vim.tbl_map(function(t) return t.id end, stuck))
      end
    end)
  end
  local list = M.ready(cwd)
  if #list == 0 then
    return vim.notify("No tasks ready to integrate (they get there when their agent finishes, or with C)",
      vim.log.levels.INFO)
  end
  local function go()
    pick_tasks(list, function(chosen)
      if not chosen then return end
      local branch = current_branch(cwd)
      local other_base = vim.tbl_filter(function(t)
        return t.worktree.base_branch and t.worktree.base_branch ~= branch
      end, chosen)
      if #other_base > 0 then
        vim.notify(string.format("%d task(s) started from another branch (%s); they will be merged into %s",
          #other_base, other_base[1].worktree.base_branch, branch), vim.log.levels.WARN)
      end
      pick_provider(function(provider)
        if provider then start(cwd, chosen, provider) end
      end)
    end)
  end
  local dirty = worktree().dirty_files(cwd)
  if #dirty == 0 then return go() end
  vim.ui.select({ "Continuar", "Cancelar" }, {
    prompt = string.format("El proyecto tiene %d cambio%s sin commit; git no hará merge sobre esos archivos:",
      #dirty, #dirty == 1 and "" or "s"),
  }, function(choice) if choice == "Continuar" then go() end end)
end

vim.api.nvim_create_user_command("AgentIntegrate", function() M.integrate() end,
  { desc = "Integrate ready task branches with an integrator agent" })

return M
