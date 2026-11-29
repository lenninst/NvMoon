-- Git worktrees for agent tasks: every dispatched task runs in its own checkout
-- and branch, outside the repository, so agents working in parallel never share
-- files. Integration (merging the branches back) is a separate step.
--
--   <stdpath("data")>/nvmoon-worktrees/<project>/<task-id>    branch nvmoon/<task-id>
--
-- Optional per-project settings in .nvmoon/agents.json (lenn.agent-roles):
--   "worktree": {
--     "setup": ["npm ci"],        -- run inside a NEW worktree before the agent starts
--     "copy":  [".env.local"]     -- untracked files copied from the project (keep them gitignored)
--   }

local M = {}

M.BRANCH_PREFIX = "nvmoon/"

local function git(args, cwd)
  local result = vim.system(vim.list_extend({ "git" }, args), { cwd = cwd, text = true }):wait()
  return result.code == 0, vim.trim(result.stdout or ""), vim.trim(result.stderr or "")
end
M.git = git

local function slug(text)
  return (tostring(text):gsub("[^%w._-]+", "-"):gsub("^-+", ""):gsub("-+$", ""))
end

local function norm(path)
  return path and (vim.fn.fnamemodify(path, ":p"):gsub("/+$", "")) or ""
end

--- Directory holding the worktrees of every project.
function M.base_dir()
  return vim.fs.joinpath(vim.fn.stdpath("data"), "nvmoon-worktrees")
end

function M.repo_root(cwd)
  local ok, out = git({ "rev-parse", "--show-toplevel" }, cwd)
  return ok and out ~= "" and out or nil
end

--- Directory holding the worktrees of the project at `cwd`.
function M.root(cwd)
  return vim.fs.joinpath(M.base_dir(), slug(require("lenn.agent-tasks").project_key(cwd)))
end

function M.branch(task_id) return M.BRANCH_PREFIX .. slug(task_id) end
function M.path(cwd, task_id) return vim.fs.joinpath(M.root(cwd), slug(task_id)) end

--- Uncommitted changes of the main checkout, as `git status --porcelain` lines.
--- A new worktree starts from HEAD, so the agent will not see them.
function M.dirty_files(cwd)
  local ok, out = git({ "status", "--porcelain" }, cwd)
  if not ok or out == "" then return {} end
  return vim.split(out, "\n", { plain = true })
end

--- Worktrees of the repository at `cwd` that NvMoon created:
--- { { path, branch, head } }.
function M.list(cwd)
  local ok, out = git({ "worktree", "list", "--porcelain" }, cwd)
  if not ok then return {} end
  local base, result, current = norm(M.base_dir()), {}, nil
  -- Blocks end with a blank line; the trimmed output lost the last one.
  for line in (out .. "\n\n"):gmatch("([^\n]*)\n") do
    local path = line:match("^worktree (.+)$")
    if path then
      current = { path = path }
    elseif current and line:match("^HEAD ") then
      current.head = line:sub(6)
    elseif current and line:match("^branch ") then
      current.branch = line:sub(8):gsub("^refs/heads/", "")
    elseif line == "" and current then
      if vim.startswith(norm(current.path), base) then table.insert(result, current) end
      current = nil
    end
  end
  return result
end

--- Is `path` a live worktree of the repository at `cwd`?
function M.exists(cwd, path)
  if not path then return false end
  for _, wt in ipairs(M.list(cwd)) do
    if norm(wt.path) == norm(path) then return true end
  end
  return false
end

-- worktree path → project root, kept after a worktree is removed so threads
-- that ran there still belong to their project.
local function index_path() return vim.fs.joinpath(M.base_dir(), "projects.json") end

local function read_index()
  local ok, lines = pcall(vim.fn.readfile, index_path())
  if not ok or not lines then return {} end
  local decoded_ok, value = pcall(vim.json.decode, table.concat(lines, "\n"))
  return decoded_ok and type(value) == "table" and value or {}
end

local function remember(path, project)
  local index = read_index()
  index[norm(path)] = project
  vim.fn.mkdir(M.base_dir(), "p")
  pcall(vim.fn.writefile, { vim.json.encode(index) }, index_path())
end

--- Create the worktree of a task, or reuse it if it is still there.
--- Returns { path, branch, base, base_branch, reused } or nil, err.
function M.create(cwd, task_id)
  local root = M.repo_root(cwd)
  if not root then return nil, "not a git repository: " .. tostring(cwd) end
  local has_head, head = git({ "rev-parse", "--verify", "HEAD" }, root)
  if not has_head then return nil, "the repository has no commits yet" end
  local _, base_branch = git({ "rev-parse", "--abbrev-ref", "HEAD" }, root)
  local path, branch = M.path(cwd, task_id), M.branch(task_id)

  if M.exists(root, path) then
    local _, base = git({ "merge-base", "HEAD", branch }, root)
    return { path = path, branch = branch, base = base ~= "" and base or head, base_branch = base_branch, reused = true }
  end

  git({ "worktree", "prune" }, root) -- forget worktrees whose directory was deleted by hand
  if vim.uv.fs_stat(path) then
    return nil, "directory already exists and is not a worktree: " .. path
  end
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local branch_exists = git({ "rev-parse", "--verify", "--quiet", "refs/heads/" .. branch }, root)
  local args = branch_exists and { "worktree", "add", path, branch }
    or { "worktree", "add", "-b", branch, path, head }
  local ok, _, err = git(args, root)
  if not ok then return nil, err end
  remember(path, root)
  local base = head
  if branch_exists then
    local _, merge_base = git({ "merge-base", "HEAD", branch }, root)
    if merge_base ~= "" then base = merge_base end
  end
  return { path = path, branch = branch, base = base, base_branch = base_branch, created_at = os.time() }
end

--- Copy `worktree.copy` files and run `worktree.setup` commands in a new
--- worktree. cb(ok, err) on the main loop.
function M.prepare(cwd, wt, cb)
  local config = require("lenn.agent-roles").load(cwd).worktree or {}
  local root = M.repo_root(cwd) or cwd
  for _, rel in ipairs(config.copy or {}) do
    local src = vim.fs.joinpath(root, rel)
    if vim.uv.fs_stat(src) then
      local dst = vim.fs.joinpath(wt.path, rel)
      vim.fn.mkdir(vim.fs.dirname(dst), "p")
      vim.system({ "cp", "-a", src, dst }):wait()
    end
  end

  local commands = config.setup or {}
  local index = 0
  local function step()
    index = index + 1
    local command = commands[index]
    if not command then return cb(true) end
    vim.notify("Worktree setup: " .. command, vim.log.levels.INFO)
    vim.system({ vim.o.shell, vim.o.shellcmdflag, command }, { cwd = wt.path, text = true }, function(result)
      vim.schedule(function()
        if result.code ~= 0 then
          local reason = vim.trim(result.stderr or ""):sub(-300)
          return cb(false, command .. " (exit " .. result.code .. ")" .. (reason ~= "" and (": " .. reason) or ""))
        end
        step()
      end)
    end)
  end
  step()
end

--- Commit everything the agent left in the worktree. `exclude` paths (the
--- worktree.copy files) are never committed. Returns true, sha (nil when there
--- was nothing to commit) or false, err.
function M.commit(path, message, exclude)
  local ok, _, err = git({ "add", "-A" }, path)
  if not ok then return false, err end
  for _, rel in ipairs(exclude or {}) do
    git({ "reset", "-q", "--", rel }, path)
  end
  local has_staged = not git({ "diff", "--cached", "--quiet" }, path)
  if not has_staged then return true, nil end
  ok, _, err = git({ "commit", "-q", "--no-verify", "-m", message }, path)
  if not ok then
    -- No identity configured: commit as NvMoon rather than losing the work.
    ok, _, err = git({ "-c", "user.name=NvMoon", "-c", "user.email=nvmoon@localhost",
      "commit", "-q", "--no-verify", "-m", message }, path)
    if not ok then return false, err end
  end
  local _, sha = git({ "rev-parse", "HEAD" }, path)
  return true, sha
end

--- Files the worktree branch changed since `base` (committed work only).
function M.changed_files(path, base)
  local ok, out = git({ "diff", "--name-only", (base or "HEAD") .. "..HEAD" }, path)
  if not ok or out == "" then return {} end
  return vim.split(out, "\n", { plain = true })
end

--- Remove a worktree; opts.branch also deletes its branch (opts.force for unmerged work).
function M.remove(cwd, path, opts)
  opts = opts or {}
  local root = M.repo_root(cwd) or cwd
  local branch
  for _, wt in ipairs(M.list(root)) do
    if norm(wt.path) == norm(path) then branch = wt.branch end
  end
  local args = { "worktree", "remove", path }
  if opts.force then table.insert(args, 3, "--force") end
  local ok, _, err = git(args, root)
  if not ok then return false, err end
  if opts.branch and branch then
    ok, _, err = git({ "branch", opts.force and "-D" or "-d", branch }, root)
    if not ok then return false, err end
  end
  return true
end

local project_cache = {}

--- Main project of a path that may be one of our worktrees (else the path itself).
function M.project_of(path)
  if not path or path == "" then return path end
  if not vim.startswith(norm(path), norm(M.base_dir())) then return path end
  if project_cache[path] then return project_cache[path] end
  local project = read_index()[norm(path)]
  if not project and vim.uv.fs_stat(path) then
    local ok, common = git({ "rev-parse", "--path-format=absolute", "--git-common-dir" }, path)
    if ok and common ~= "" then project = vim.fs.dirname(common) end
  end
  project = project or path
  project_cache[path] = project
  return project
end

function M.is_worktree(path)
  return path ~= nil and M.project_of(path) ~= path
end

-- ─── :AgentWorktrees ────────────────────────────────────────────────────────

function M.browse(cwd)
  cwd = cwd or vim.fn.getcwd()
  local list = M.list(cwd)
  if #list == 0 then
    return vim.notify("No agent worktrees for " .. vim.fn.fnamemodify(cwd, ":t"), vim.log.levels.INFO)
  end
  vim.ui.select(list, {
    prompt = "Agent worktrees:",
    format_item = function(wt)
      local ok, count = git({ "rev-list", "--count", "HEAD.." .. (wt.branch or "HEAD") }, cwd)
      return string.format("%s  (%s commits)  %s", wt.branch or "?", ok and count or "?", wt.path)
    end,
  }, function(wt)
    if not wt then return end
    vim.ui.select({ "Abrir carpeta", "Copiar ruta", "Borrar worktree y rama" }, { prompt = wt.branch or wt.path },
      function(action)
        if action == "Abrir carpeta" then
          vim.cmd.edit(vim.fn.fnameescape(wt.path))
        elseif action == "Copiar ruta" then
          vim.fn.setreg("+", wt.path)
          vim.notify("Copied " .. wt.path, vim.log.levels.INFO)
        elseif action and action:match("^Borrar") then
          if vim.fn.confirm("Delete " .. wt.path .. " and branch " .. tostring(wt.branch)
            .. "?\nUnmerged work in it is lost.", "&Yes\n&No", 2) ~= 1 then return end
          local ok, err = M.remove(cwd, wt.path, { branch = true, force = true })
          vim.notify(ok and ("Removed " .. wt.path) or ("Could not remove: " .. tostring(err)),
            ok and vim.log.levels.INFO or vim.log.levels.ERROR)
        end
      end)
  end)
end

vim.api.nvim_create_user_command("AgentWorktrees", function() M.browse() end,
  { desc = "List agent task worktrees: open, copy path, delete" })

return M
