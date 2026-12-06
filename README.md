<!--
  "fix: problemas con workspace solucionado, queda pendinte solucionar errores de neotree
   o cambiar el explorer para crear otro, :)"
  — Sí, el workspace funciona. No, no usé debug, usé fe y oración.
    neo-tree, te viene el recuento pronto. 🌙
-->

<div align="center">

# 🌙 NvMoon

> A modern, workspace-driven Neovim configuration with AI integration.

[![Neovim](https://img.shields.io/badge/Neovim-0.10+-green?style=for-the-badge&logo=neovim&logoColor=white)](https://neovim.io)
[![Lua](https://img.shields.io/badge/Lua-5.1-blue?style=for-the-badge&logo=lua&logoColor=white)](https://www.lua.org)
[![LazyVim](https://img.shields.io/badge/Plugin%20Mgr-lazy.nvim-orange?style=for-the-badge)](https://github.com/folke/lazy.nvim)
[![Catppuccin](https://img.shields.io/badge/Theme-Catppuccin%20Mocha-pink?style=for-the-badge)](https://github.com/catppuccin/neovim)

</div>

---

## ✨ Preview

<div align="center">

### Full Workspace — All Panels

![Workspace 3 — Full](resources/fullmode.png)

*Agent panels, file explorer, editor buffers, and planner — everything in one view.*

</div>

---

## 🚀 Quick Start

```sh
mvim              # open in the current directory
mvim <dir>        # open and show neo-tree at <dir>
mvim <file>       # open a file
```

`mvim` is an alias: `NVIM_APPNAME=NvMoon nvim` (defined in `~/.zshrc`).

> When opening with `mvim <dir>`, the neo-tree cursor starts on **line 1 (the root node = the directory)**.
> Move down with `j` to a file before pressing `<CR>`; on the root node `<CR>` only expands/collapses.

---

## 🖼️ Workspace Gallery

NvMoon features **4 workspace modes** that let you switch the entire layout to match your current focus, similar to pages in DaVinci Resolve. The agent terminal is **preserved across mode switches**.

<div align="center">

| **Agent Mode** | **Edit Mode** |
|:---:|:---:|
| Agent panels take full priority with minimal distractions. | Editor-first layout with compact agent reference. |
| ![Workspace 1 — Agent](resources/agentmode.png) | ![Workspace 2 — Edit](resources/editmode.png) |
| **Full Mode** | **Plan Mode** |
| All panels visible — the default workspace. | Dedicated requirements planning with elicitation tab. |
| ![Workspace 3 — Full](resources/fullmode.png) | ![Workspace 4 — Plan](resources/plannermode.png) |
| **Tasks Panel** | **Threads Panel** |
| Create, assign, and track tasks across multiple agents. | Browse, create, and manage agent sessions across projects. |
| ![Tasks Panel](resources/taskpanels.png) | ![Threads Panel](resources/threadspanel.png) |
| **Agent Chats** | |
| Chat with persistent agents 1:1 or in group channels. | |
| ![Agent Chats](resources/nvmoonBot.png) | |

</div>

Switch workspaces with `space w` or cycle through modes with `space w w`. Current mode is shown in the status line (lualine).

---

## Index

- [Group quick reference](#group-quick-reference)
- [Global](#global)
- [Windows and panes](#windows-and-panes)
- [Text movement](#text-movement)
- [Indentation and selection](#indentation-and-selection)
- [Buffers](#buffers)
- [Search / Files](#search--files)
- [Explorer](#explorer)
- [Projects](#projects)
- [Notes (Norg)](#notes-norg)
- [Requirements](#requirements)
- [Workspaces](#workspaces)
- [LSP](#lsp)
- [Diagnostics and lists (Trouble)](#diagnostics-and-lists-trouble)
- [Git](#git)
- [Hunks (buffer-local)](#hunks-buffer-local)
- [Harpoon](#harpoon)
- [Agent Context](#agent-context)
- [AI, Codex and Terminal](#ai-codex-and-terminal)
- [Tasks Panel](#tasks-panel)
- [Threads Panel](#threads-panel)
- [Agent Chats (persistent agents & channels)](#agent-chats-persistent-agents--channels)
- [Remote (Distant)](#remote-distant)
- [Debug](#debug)
- [Start Screen](#start-screen)
- [Flash](#flash)
- [UI / Colors](#ui--colors)
- [Pane Picker](#pane-picker)
- [Focus Frame](#focus-frame)
- [Completion](#completion)
- [Mappings inside neo-tree](#mappings-inside-neo-tree)
- [Inherited plugin mappings](#inherited-plugin-mappings)
- [Migration from the old scheme](#migration-from-the-old-scheme)

---

## Group quick reference

`leader` = `space`. Press `space ?` to see this same table inside Neovim.

| Key | Group | Contents |
|-----|-------|----------|
| `space a` | Agents | OpenCode, Codex, Claude Code, threads, shared panel, agent chats |
| `space b` | Buffers | cycle, jump, close, sort |
| `space d` | Debug | breakpoints, dap-view, python tests |
| `space e` | Explorer | neo-tree, wayfinder |
| `space f` | Search | snacks picker |
| `space g` | Git | neogit |
| `space h` | Hunks / Harpoon | gitsigns + harpoon marks |
| `space l` | LSP | code actions, format, hover, symbols |
| `space n` | Notes | neorg, journal, table of contents |
| `space p` | Projects | neovim-project |
| `space w` | Workspaces | workspace modes (agent, edit, full, plan) |
| `space y` | Requirements | requirements workspace, planning panel |
| `space r` | Remote | distant.nvim |
| `space t` | Terminal | toggleterm |
| `space u` | UI | color picker |
| `space x` | Trouble | diagnostics, symbols, loclist, qflist |
| `Ctrl-a` | Agent Context | compose prompt with @mentions (in agent terminals) |

---

## Global

| Mapping | Description | Mode |
|---------|-------------|------|
| `space w` | Write file | normal |
| `space q` | Quit / close window | normal |
| `space Q` | Quit Neovim with confirmation (lists unsaved files and running agents) | normal |
| `space ?` | Which Key (all mappings) | normal |
| `g y` | Copy to system clipboard (`+` register) | normal, visual |
| `g p` | Paste from system clipboard | normal, visual |
| `[ q` | Previous error (quickfix) | normal |
| `] q` | Next error (quickfix) | normal |

---

## Windows and panes

| Mapping | Description | Mode |
|---------|-------------|------|
| `C-h` `C-j` `C-k` `C-l` | Window left / down / up / right | normal |
| `C-w` then `h` `j` `k` `l` | Move to the neighboring window in that direction | normal, terminal |
| `C-h` `C-j` `C-k` `C-l` | Same, jumping to normal from the terminal | terminal |
| `Alt-Up` `Alt-Down` `Alt-Left` `Alt-Right` | Move between windows without leaving insert | insert |
| `C-Up` / `C-Down` | Decrease / increase window height | normal |
| `C-Left` / `C-Right` | Decrease / increase window width | normal |
| `Alt-m` | Minimize / restore the current workspace panel | normal |
| `Alt-q` | Pick a window by number (tmux-style overlay) | normal, insert, terminal |
| `space w q` | Pick a window by number (alias of `Alt-q`) | normal |

---

## Text movement

| Mapping | Description | Mode |
|---------|-------------|------|
| `Alt-j` | Move the line **down** and re-indent | normal, insert |
| `Alt-k` | Move the line **up** and re-indent | normal, insert |
| `Alt-j` / `Alt-k` | Move the visual block down / up | visual |

---

## Indentation and selection

| Mapping | Description | Mode |
|---------|-------------|------|
| `<` | Indent keeping the selection | visual |
| `>` | Dedent keeping the selection | visual |

---

## Buffers

| Mapping | Description |
|---------|-------------|
| `space b b` | Previous buffer |
| `space b n` | Next buffer |
| `space b j` | Jump to a buffer (list) |
| `space b e` | Pick which buffer to close |
| `space b h` | Close all buffers to the left |
| `space b l` | Close all buffers to the right |
| `space b L` | Sort by language |
| `space b D` | Sort by directory |
| `space b W` | Save **without** formatting (`noautocmd w`) |
| `Shift-h` / `Shift-l` | Previous / next buffer |

> The empty `[No Name]` startup buffer is automatically hidden from the bar.

---

## Search / Files

| Mapping | Description |
|---------|-------------|
| `space f f` | Find files |
| `space f g` | Live grep in the project |
| `space f w` | Grep the word under the cursor |
| `space f b` | Search across buffers |
| `space f r` | Recent files |
| `space f h` | Help tags |

---

## Explorer

| Mapping | Description |
|---------|-------------|
| `space e` | Open / close neo-tree |
| `space e f` | Wayfinder (find file by name in the tree) |

neo-tree sits on the **right**, width 30, and follows the current file.
The top selector has three sources: `Files`, `Buffers`, `Git` (also with `<` / `>`).

The **status line** (lualine) shows clickable icons for each explorer source next to the explorer icon. Click an icon to switch the panel to that source in place, or click the explorer icon to toggle neo-tree.

---

## Projects

| Mapping | Description |
|---------|-------------|
| `space p` | Recent projects |
| `space p o` | Open project (Zed-like) |
| `space p r` | Project history |

Detects projects in `~/dev/*` and `~/*` via `.git`, `.hg`, `.svn`, `package.json`, `go.mod`, `Cargo.toml`, `pyproject.toml`, `.project`.

Sessions are **never restored automatically** on startup: Neovim always opens
empty on the start screen (or opens the files you pass as arguments). Pick a
project with `space p` to load its saved session; a project without a session
starts fresh.

---

## Notes (Norg)

`neorg` with the `norg` treesitter parser (installed from luarocks into
`stdpath("data")/lazy-rocks`). The default workspace is `~/notes`, with
`index.norg` as its root note; journals are flat files in `~/notes/journal/`.

| Mapping | Description |
|---------|-------------|
| `space n n` | New note in the workspace |
| `space n j` | Today's journal entry |
| `space n y` | Yesterday's journal entry |
| `space n t` | Insert / update the table of contents |
| `space n w` | Open the `notes` workspace |
| `space n i` | Open `~/notes/index.norg` |

Default `neorg` keybinds are kept under `<LocalLeader>` (`\ t d` marks a TODO
as done, `\ t p` pending, `\ t u` undone, `\ t h` on hold, `\ t c` cancelled,
`\ n n` new note). Concealer is on with the `diamond` icon preset; `norg`
buffers enable wrap, linebreak and spell.

---

## Requirements

Dedicated workspace for requirements planning and documentation, stored in
`~/requirements/`. Supports both markdown (`.md`) and norg (`.norg`) formats.
The `requirements-engineer` Agent Skill guides the planning process: eliciting
functional (RF) and non-functional (RNF) requirements, defining acceptance
criteria, and breaking down requirements into tasks with traceable prefixes
like `[RF001]`.

| Mapping | Description |
|---------|-------------|
| `space y r` | Open the requirements workspace |
| `space y n` | Create a new requirement file |
| `space y i` | Open `~/requirements/index.norg` |
| `space y p` | Open the Requirements Panel (sidebar, right) |
| `space y f` | Open the Requirements Panel (floating) |

The Requirements Panel opens as a **right sidebar** by default (next to the file explorer), or as a **floating window** using `space y f`. Inside the panel, press `F` to toggle between sidebar and float modes. It has three tabs: **Requirements** (list and manage `.md`/`.norg` files), **Tasks** (view tasks linked to requirements via `[RF001]`/`[RNF001]` prefixes), and **References** (attached PDF, Word, or text files). Use `Tab` to switch tabs, `<CR>` to open or toggle items, `n` to create a new file, `A` to attach a reference, and `q` to close.

---

## Workspaces

Workspace modes let you switch the entire layout to match your current focus,
similar to pages in DaVinci Resolve. Each mode shows only the panels relevant
to that workflow, and the agent terminal is **preserved across mode switches** —
the same provider panel moves to the new position instead of creating a new one.

| Mapping | Description |
|---------|-------------|
| `space w` | Workspace menu |
| `space w w` | Cycle to the next workspace mode |
| `space w 1` | Workspace 1 — Agent mode |
| `space w 2` | Workspace 2 — Edit mode |
| `space w 3` | Workspace 3 — Full mode |
| `space w 4` | Workspace 4 — Plan mode |
| `space w s` | Select workspace mode (visual picker) |

The current workspace mode is shown in the **status line** (lualine). Click the
mode indicator to open the mode picker.

### Workspace 1 — Agent
Shows only the agent panels (threads, skills, keymaps, agent) and the file
explorer. All editor buffers are minimized so the agent work takes full priority.

### Workspace 2 — Edit
Editor buffers take priority. The file explorer stays open on the left, and the
agent panel appears as a split below the explorer. Ideal for coding with a
compact agent reference in the corner.

### Workspace 3 — Full
All panels are visible: agent panels on the left, explorer, editor buffers, and
the planner panel as a horizontal split below the buffers. The default mode.

### Workspace 4 — Plan
Dedicated to requirements planning. Shows the requirements panel with the
**Requirements Elicitation** tab (based on Sommerville Ch. 4), the planner
panel for creating planning documents, and the agent panel for ideas. All editor
buffers are minimized.

### Planner Panel
The planner panel (shown in Plan and Full modes) lets you create planning
documents for your project. Select an option and press `<CR>`:
- **Markdown format (.md)** — creates a standard markdown planner file.
- **Norg format (.norg)** — creates a norg planner file.

Planner files are stored in `~/requirements/planners/` and include sections for
project overview, goals, scope, milestones, risks, resources, and timeline.

### Panel minimize / restore
Press `Alt-m` in any workspace panel (Threads, Skills, Keymaps, Agent, Requirements) to minimize it to a compact bar. Press `Alt-m` again to restore it to full size. Minimized panels free space for the remaining panels, which expand automatically. Closing a panel with `:q` breaks the layout; re-selecting the same workspace mode rebuilds it from scratch.

### Dynamic panel sizing
Panel widths are computed dynamically based on the available screen space. Each workspace mode defines a column order (e.g. agent mode: Threads → Agent → Explorer); fixed-size panels are set first, and the remaining columns are distributed among the flexible panels.

---

## Agent Context

Inspired by Zed's "add context" popover, Agent Context lets you compose prompts
with rich context for any active agent. Inside an agent terminal, press `Ctrl-a`
to open a compose floating window. Type `@` (or press `Ctrl-a` again) to open
the context picker popover.

### Context providers

| Provider | Description |
|----------|-------------|
| **Files & Directories** | Attach files or entire directories as context. |
| **Symbols** | Pick functions, classes, or other treesitter nodes to include. |
| **Threads** | Reference a saved agent thread's transcript. |
| **Image** | Attach an image file for vision-capable models. |
| **Selection** | Include the current visual selection from the editor. |
| **Branch Diff** | Attach the current branch diff as context. |
| **Agent chats** | Attach the conversation of a persistent agent (1:1) or of a channel (`@Chat:<name>` / `@Chat:#channel`). |
| **Audio** | Record a voice note or attach an audio file; it is transcribed locally (whisper.cpp / openai-whisper) and the text goes into the prompt. |

After selecting a context item, it appears as an `@mention` in the compose
window. Press `Ctrl-s` to send the composed prompt to the active agent.

You can also use the `:AgentCompose` command from normal mode to open the
compose window for the active agent.

---

## Start Screen

When Neovim opens with no file, instead of an empty buffer you get a centered,
read-only start screen with quick actions:

| Key | Action |
|-----|--------|
| `e` | Open explorer |
| `f` | Find file |
| `n` | New file |
| `r` | Recent files |
| `p` | Open project |

Press `i` to start writing in a new buffer directly. The menu items are
highlighted and clickable; the cursor starts on the first item so you can also
press `<CR>` to activate it.

---

## LSP

| Mapping | Description |
|---------|-------------|
| `space l a` | Code action |
| `space l i` | Hover documentation |
| `space l f` | Format buffer (conform, with LSP fallback) |
| `space l l` | Run CodeLens |
| `space l S` | Document symbols |
| `space l s` | Workspace symbols |
| `space l o` | Outline (aerial) |
| `space l j` | Next diagnostic |
| `space l k` | Previous diagnostic |
| `space l d` | Buffer diagnostics → loclist |
| `space l q` | Buffer diagnostics → quickfix |

**Servers installed by mason:** `lua_ls`, `ts_ls`, `eslint`, `lemminx` (XML), `basedpyright`, `ruff`, `rust-analyzer`, `csharp-language-server`.

**Formatters:** stylua, prettier, ruff, csharpier (automatic on save).

---

## Diagnostics and lists (Trouble)

| Mapping | Description |
|---------|-------------|
| `space x x` | Diagnostics (all) |
| `space x X` | Diagnostics (buffer) |
| `space x s` | Document symbols |
| `space x d` | LSP definitions |
| `space x r` | LSP references |
| `space x l` | Location list |
| `space x q` | Quickfix list |

---

## Git (Neogit)

| Mapping | Description |
|---------|-------------|
| `space g g` | Repository status |
| `space g c` | Commit |
| `space g p` | Push |
| `space g l` | Pull |

Neogit opens in a new tab (`kind = "tab"`) and integrates with `diffview`.

---

## Hunks (buffer-local)

Only exist in buffers inside a git repository.

| Mapping | Description |
|---------|-------------|
| `space h s` | Stage hunk |
| `space h r` | Reset hunk |
| `space h u` | Undo stage hunk |
| `space h p` | Preview hunk |
| `space h b` | Blame the current line (full) |
| `space h B` | Toggle inline line blame |
| `space h d` | Diff this file |
| `] c` / `[ c` | Next / previous hunk |

---

## Harpoon

| Mapping | Description |
|---------|-------------|
| `space h a` | Add the current file to the list |
| `space h m` | Open the quick menu for the list |
| `space h 1` … `space h 4` | Jump to harpoon file 1–4 |

---

## AI, Codex and Terminal

**OpenCode**

| Mapping | Description |
|---------|-------------|
| `space a` | Ask with `@this:` context |
| `space a o` | Ask without context |
| `space a m` | Select model |
| `space a a` | Select agent |
| `space a n` | Add context (`@`) |
| `space a s` | General menu |
| `space a p` | Toggle the shared Agents panel (prompts for an agent if none is open) |
| `space a l` | Toggle the saved threads panel |
| `space a t` | Create a session after choosing OpenCode, Codex, or Claude Code |
| `space a r` | Pick a saved OpenCode thread |

In any agent terminal, press `Ctrl-n` to create another session and choose its agent. The Agent panel shows a persistent `Providers` tab and one tab for each active task or thread in the current project. When an agent process exits, its terminal output remains visible; an In progress task keeps its tab so you can review the result before verifying it, and files changed by that task open in editor buffers with the most recently modified file focused. `<Tab>` advances one tab per press and wraps back to Providers; holding it does not race through the tab list. The tabs show numbers while Tab is held and briefly after release; press a number to jump directly to that tab. `<S-Tab>` moves backward. `Ctrl-g` returns to Providers without stopping the current agent, and `<CR>` opens the selected tab. In the Threads panel, select a project with `j`/`k` and press `+` to choose an agent and create a session there; `r` refreshes, and `l` or `<CR>` on a thread opens it. On a project row, `l` expands the project and `<CR>` toggles it. Press `<Tab>` to switch between Threads and Tasks. Tasks shows local tasks saved under Neovim's data directory and open GitHub issues for the selected project's `origin`; use `+` to add a local task and enter optional acceptance criteria and a verification command. Press `>` to assign it to an agent; the task moves to In progress, and `o` reopens its linked thread. Press `v` to run its verification command (exit code 0 passes); tasks without a command use a manual pass/fail prompt. Use `x` to mark complete, `f` to mark failed, `a` to archive, or `u` to restore to Pending. Use `[`/`]` to change project.

**Terminal (toggleterm)**

| Mapping | Description |
|---------|-------------|
| `space t` | Toggle floating terminal |
| `space t h` | Terminal in a horizontal split |
| `space t v` | Terminal in a vertical split |

---

## Tasks Panel

> **⚠️ Under Development** — The Tasks Panel is currently a work in progress. Some features may be incomplete or contain bugs. Expect occasional issues while this module is being refined.

<div align="center">

![Tasks Panel](resources/taskpanels.png)

*Create, assign, and track tasks across multiple agents.*

</div>

The Tasks Panel provides a centralized view for managing local tasks and GitHub issues across your projects. It integrates with the agent system, allowing you to dispatch tasks to multiple AI agents simultaneously.

### Task States

Each task moves through a lifecycle of states:

| State | Description |
|-------|-------------|
| **Pending** | Task is created and waiting to be assigned to an agent. |
| **In Progress** | Task has been assigned to an agent and is actively being worked on. |
| **Terminated** | Task has been completed successfully and verified. |
| **Failed** | Task verification failed or was manually marked as failed. |

### Creating Tasks

- Press `+` in the Tasks tab to create a new local task.
- You can optionally define **acceptance criteria** and a **verification command** for each task.
- Tasks are saved under Neovim's data directory, organized by project.

### Assigning Tasks to Agents

- Press `>` on a pending task to assign it to an agent.
- The task automatically moves to **In Progress**.
- You can assign **multiple tasks to different agents** at the same time, enabling parallel work.
- Press `o` on an in-progress task to reopen its linked agent thread.

### Verifying and Completing Tasks

- Press `v` to run the task's verification command (exit code 0 means pass).
- Tasks without a verification command will prompt for a manual pass/fail decision.
- Press `x` to mark a task as **Terminated** (complete).
- Press `f` to mark a task as **Failed**.
- Press `a` to archive a task, or `u` to restore an archived task back to **Pending**.
- Press `F` to set the files a task owns and `B` to set the tasks it depends on (see [File Ownership and Dependencies](#file-ownership-and-dependencies)).

### Agent Roles and Permissions

Each task can carry a **role** (`coordinator`, `analyst`, `architect`, `developer`, `auditor`) that defines what the agent may do (**capabilities**) and where it may write (**scope**).

- The role is chosen when creating a task with `+`; press `R` to change it on an existing task.
- When a task with a role is dispatched to **Claude Code** in a new thread, the role is enforced by Claude Code itself (`--settings` permissions, `--append-system-prompt`, `--permission-mode dontAsk`). Writes outside the scope and unallowed commands are denied.
- Other providers (and already-running sessions) receive the role in the prompt only; a warning reminds you it is not enforced.

Roles are configured per project in `.nvmoon/agents.json` (merged over the defaults):

```json
{
  "enforcement": "strict",
  "test_commands": ["npm test"],
  "roles": {
    "analyst":   { "capabilities": ["read", "edit", "test"], "scope": ["src/services/**", "tests/**"] },
    "architect": { "capabilities": ["read", "create", "edit"], "scope": ["src/interfaces/**", "config/**"] }
  }
}
```

- `enforcement`: `strict` denies anything not allowed; `ask` lets Claude Code prompt you instead.
- `test_commands`: commands allowed for roles with `test` but without `execute` (the task's verification command is added automatically).
- Capabilities: `read`, `create`, `edit`, `delete`, `execute`, `test`, `git`, `review`. Without `git`, commits, pushes and branch changes are denied.

**Which role is running?** Agent tabs show a role badge (`[dev] Fix login`), and the right side of the agent winbar shows the selected session's role, scope and enforcement (`󰀄 Analista · src/services/** · strict`). `(no aplicado)` means the provider received the role in the prompt only; `sin rol` means no restrictions.

| Command / Key | Description |
|---------|-------------|
| `space a R` / `:AgentRoles` | List roles; pick one to open it in `agents.json`, or create a new one |
| `space a N` / `:AgentRoleNew` | Wizard: id, title, description, capabilities, scope → saved to `agents.json` |
| `:AgentRolesInit` | Create (or open) `.nvmoon/agents.json` in the current project |
| `:AgentRoleArgs [role]` | Show the Claude Code flags generated for a role |

### File Ownership and Dependencies

When several agents work on the same project at once, give each task the files it owns so they do not step on each other.

- **Files** (`F`, or the last prompt of `+`): globs relative to the project root, e.g. `lua/lenn/agent-roles.lua, tests/**`. On dispatch the agent's scope becomes the task files **narrowed to the role scope**: with Claude Code only those paths get `Edit(...)` permission, and every provider is told in the prompt which files are its own. Task globs outside the role scope are ignored with a warning; if none is left, the task is not dispatched. Without files the role scope applies unchanged.
- **Dependencies** (`B`): pick the tasks that must be **completed** before this one (select a task to toggle it, `✓ Done` to finish). The task shows `after: …` while they are pending. Dispatching a blocked task asks whether to wait or launch anyway.

### Task Worktrees

Every task dispatched to a new thread runs in its **own git worktree and branch**, so agents working in parallel never share files:

```
~/.local/share/<nvim appname>/nvmoon-worktrees/<project>/<task-id>    branch nvmoon/<task-id>
```

- The worktree starts from the project's `HEAD`. If the main checkout has uncommitted changes you are warned first: the agent will not see them.
- The agent tab stays in your project (tabs, roles and tasks use the project), but the agent process, `v` verification and the change review run in the worktree. Re-dispatching or `o` on the task resumes in the same worktree.
- A new task can only be sent to a session already running in **its** worktree; other sessions work in a different checkout.
- Threads that ran in a worktree are listed under their project.
- `space a W` / `:AgentWorktrees` lists the worktrees of the project: open, copy path, or delete (worktree + branch).
- Projects that are not git repositories (or have no commits yet) cannot dispatch tasks.

**When the agent finishes**, NvMoon commits everything it left in the worktree (`nvmoon: <task title>`, git hooks skipped, `worktree.copy` files excluded) and moves the task to **Ready to integrate**. The task shows its branch and how many files changed; files outside the task scope (task files ∩ role scope) are listed in red and reported with a warning. This happens when the agent session exits, when `v` verification passes, or on demand with `C` (commit now and mark ready, while the agent keeps running). A task with a worktree reaches **Completed** only after its branch is integrated. Tasks that depend on it stay blocked until then.

### Integrating Task Branches

Ready branches are merged by an **integrator agent** (role `integrator`), never by hand:

1. Press `I` in the Tasks panel, `space a I`, or run `:AgentIntegrate`.
2. Pick the tasks to integrate (all ready ones are selected; `Conflict` tasks from a previous run can be retried) and the agent (Claude Code enforces the role).
3. The tasks move to **Integrating** and the agent runs in the **main checkout**: it merges each `nvmoon/<id>` branch into the current branch (dependencies first) with `git merge --no-ff`, resolves conflicts keeping the intent of both tasks, runs each task's verification command, aborts a merge it cannot resolve, and writes a report to `.nvmoon/integrations/<timestamp>.md`.
4. When you close that session, NvMoon checks which branches are now contained in `HEAD`: those tasks become **Completed** and their worktree and branch are removed; the others become **Conflict** and keep their worktree.

The `integrator` role may edit everything, run git and the tasks' verification commands, but `git push`, `reset --hard`, `rebase`, `clean`, `switch`, `checkout -b`, deleting branches and `git worktree` are denied (any role can add such rules with a `deny` list in `agents.json`). If Neovim closes during an integration, `:AgentIntegrate` offers to check its result. Integrating with uncommitted changes in the project asks first, since git will not merge over them.

Optional setup per project in `.nvmoon/agents.json`:

```json
"worktree": {
  "setup": ["npm ci"],
  "copy": [".env.local"]
}
```

`setup` commands run in a new worktree before the agent starts; `copy` brings untracked files from the project (keep them gitignored so they are never committed).

### GitHub Issues Integration

The Tasks Panel also displays open GitHub issues for the selected project's `origin` branch, letting you track and manage remote issues alongside local tasks.

### Navigation

- Use `Tab` to switch between the **Threads** and **Tasks** views.
- Use `[` / `]` to switch between projects.
- Use `j` / `k` to navigate the task list, and `<CR>` to toggle or open items.

---

## Threads Panel

> **⚠️ Under Development** — The Threads Panel is currently a work in progress. Some features may be incomplete or contain bugs. Expect occasional issues while this module is being refined.

<div align="center">

![Threads Panel](resources/threadspanel.png)

*Browse, create, and manage agent sessions across your projects.*

</div>

The Threads Panel lets you browse all saved agent threads organized by project. Use it to revisit previous conversations, create new sessions, and switch between Threads and Tasks views seamlessly.

### Browsing Threads

- Use `j` / `k` to navigate the list of projects and their threads.
- Press `l` on a project row to expand it and see its threads.
- Press `<CR>` on a project row to toggle expand/collapse.
- Press `l` or `<CR>` on a thread to open it in the agent panel.
- Press `r` to refresh the thread list.

### Creating New Sessions

- Press `+` on a project to choose an agent and create a new session there.
- The new session opens immediately in the agent panel.

### Switching Views

- Press `<Tab>` to switch between the **Threads** and **Tasks** views within the same panel.
- Use `[` / `]` to switch between projects.

### Agent Panel Tabs

The agent panel (opened via `space a p`) shows a persistent **Providers** tab and one tab for each active thread or task in the current project:

- `<Tab>` advances one tab per press and wraps back to Providers.
- `<S-Tab>` moves backward.
- While `Tab` is held, numbers appear on each tab — press a number to jump directly to that tab.
- `Ctrl-g` returns to the Providers tab without stopping the current agent.
- `<CR>` opens the selected tab.

### Handoffs (thread summaries)

A **handoff** compresses a thread into a structured summary (Objetivo, Estado actual, Decisiones, Archivos, Pendiente, Advertencias) so another thread — any provider — can continue the work without the full transcript.

**Pass context between threads, any provider → any provider:**

| Key / Command | Description |
|---------------|-------------|
| `Alt-h` (inside any agent terminal) | Pass **this** thread's context to another thread |
| `space a h` / `:AgentTransfer` | Same, from anywhere: uses the active session (or lets you pick a thread) |
| `S` (Threads view, on a thread) | Same, with the thread under the cursor as source |

Flow: source thread → pick target (**an open session** of any provider, **a new thread** of any provider, or just save) → optional instruction → the thread is summarized (or its saved summary reused) → delivered. Open sessions receive it as a pasted message; new threads start with it as their first prompt. Fresh sessions that don't know their thread id yet are matched to the newest saved thread of the same provider and project.

| Key / Command | Description |
|---------------|-------------|
| `space a H` / `H` (Threads panel) | Browse the project's handoffs: continue in new thread, send to active session, edit, delete |
| `:AgentHandoff` | Summarize the thread of the current agent terminal, or pick any saved thread |
| `:AgentHandoffs` | Same as `H` |
| `Ctrl-a` → **Handoffs** | Attach a handoff as `@Handoff:<title>` in the compose float |

- Summaries are generated with `claude -p --model haiku --tools "" --no-session-persistence`: no tools, and the summarizer run does not appear as a thread. If it is unavailable or fails, the most recent part of the transcript is stored uncompressed (`method: raw`).
- Long threads keep the first user message (the original goal) plus as many recent messages as fit.
- Handoffs are stored per project in `.nvmoon/handoffs/<timestamp>-<title>.md`, with frontmatter pointing to the source thread. They are plain Markdown: edit them before handing them over if needed.
---

## Agent Chats (persistent agents & channels)

<div align="center">

![Agent Chats](resources/nvmoonBot.png)

*A messenger inside Neovim: talk to your own specialized agents one by one or put them together in a group.*

</div>

Besides coding-agent threads, NvMoon has **persistent agents**: agents with their own identity, memory, chat history and scheduled tasks, per project. You create them for a purpose (a reviewer, a researcher, a reading buddy…), chat with them like contacts, and group them into **channels** where they talk to you and to each other.

### Persistent agents

- Each agent has a **SOUL.md** (who it is, how it behaves) and a **MEMORY.md** (what it remembers between conversations). Both live in `<project>/.nvmoon/persistent-agents/<name>/` (channels in `.nvmoon/channels/<name>/`) and are plain Markdown you can edit.
- Agents run headless on **Claude Code**, **Codex** or **OpenCode**, resuming one session per agent. Switch provider/model at any time (`M` in the chat or the **modelos** button).
- Permissions are restricted: they can read the project, edit only their own memory, and run the shell commands you allow-list (`c`). Non-Claude providers save memories through a `<memoria>…</memoria>` block that NvMoon appends to MEMORY.md.
- **Scheduled tasks**: give an agent recurring prompts (daily summary, check the build, …) with `t` or `:AgentSchedule`.

### Channels (group chats)

A channel (`#name`) groups several agents with a shared purpose:

- `@agent question` → only the mentioned agents answer.
- No mention → every member takes a turn, in order, reading what the previous ones said; an agent with nothing to add stays silent.
- An agent that mentions another member hands the turn to it, so agents can consult each other. A round stops after a few turns so they don't talk in circles.
- Each member has its own session per channel but shares its SOUL.md and MEMORY.md, so what it learns in the group stays with it.

### Sharing context

- In any chat, `<C-a>` attaches context: files, threads, handoffs, images, audio notes, **or the conversation of another agent or channel**.
- From coding-agent terminals, the **Agent chats** provider of [Agent Context](#agent-context) brings a chat or channel into a Claude Code / Codex / OpenCode session, and threads/handoffs can be attached to a persistent agent the same way.

### Opening the messenger

In **Plan mode** (`space w 4`) the messenger is the center of the layout: contacts on the left, conversation in the middle, plan panel on the right. It also opens on its own:

| Key / Command | Description |
|---------------|-------------|
| `space a c` / `:AgentChat [name]` | Chat with a persistent agent |
| `space a S` / `:AgentSchedule [name]` | Scheduled tasks of an agent |
| `:Agents` | Pick an agent (or create one) and open its chat |
| `:AgentChats` | Messenger (contacts + conversation) in a new tab |
| `:AgentNew [name]` | Create a persistent agent |
| `:AgentChannel [name]` | Open a channel; without a name, create one |
| `:AgentModel [name]` | Change an agent's provider / model |
| `:AgentDelete [name]` | Delete an agent |

**Contacts list**

| Key | Action |
|-----|--------|
| `<CR>` / `l` / click | Open chat |
| `/` | Search agent or channel |
| `+` | New agent or channel |
| `n` / `A` · `C` | New agent · new channel |
| `t` | Scheduled tasks (agent) / add agent (channel) |
| `d` | Delete agent / channel |
| `<Tab>` | Go to the conversation |
| `r` | Refresh |

**Conversation**

| Key | Action |
|-----|--------|
| `<CR>` | Send (in the input) |
| `<C-j>` | New line |
| `<C-a>` / `<C-x>` | Attach context / remove the last attachment |
| `<C-k>` | Jump from input to conversation |
| `i` | Write |
| `M` | Change provider / model |
| `x` | Cancel the current answer (or the channel round) |
| `R` | New session (memory is kept) |
| `s` · `m` · `c` · `t` | Edit SOUL.md · MEMORY.md · allowed commands · scheduled tasks (1:1 chat) |
| `a` · `g` · `e` | Add agent · manage members · purpose (channel) |
| `q` | Close / back to contacts |

---

## Remote (Distant)

| Mapping | Description |
|---------|-------------|
| `space r m` | Connect over SSH |
| `space r o` | Open a remote path |
| `space r d` | Disconnect |
| `space r s` | Open a remote shell |

---

## Debug

| Mapping | Description |
|---------|-------------|
| `space d r` | Run / continue |
| `space d s` | Step over |
| `space d i` | Step into |
| `space d o` | Step out |
| `space d t` | Terminate |
| `space d b` | Toggle breakpoint |
| `space d v` | Toggle dap-view |
| `space d p` | Debug the current python test method |
| `F5` | Run / continue (alias of `space d r`) |

Debuggers configured: `debugpy` (Python) and `netcoredbg` (C#).

---

## Flash

| Mapping | Description | Mode |
|---------|-------------|------|
| `s` | Flash jump | normal, visual, operator |
| `S` | Flash jump via treesitter | normal, visual, operator |
| `r` | Flash remote | operator |
| `R` | Treesitter search | operator, visual |

---

## UI / Colors

UI icons use Nerd Font glyphs from `lua/lenn/icons.lua`. Custom agent icons are
accepted only from that approved glyph set; other characters fall back to the
default Nerd Font icon.

| Mapping | Description |
|---------|-------------|
| `space u c` | Color picker (minty) |
| `space u s` | Color shades (minty) |

---

## Completion

| Mapping | Description | Mode |
|---------|-------------|------|
| `Tab` / `Shift-Tab` | Accept / dismiss suggestion | insert |
| `Enter` | Accept suggestion | insert |

`blink.cmp` with `lsp`, `path`, `snippets`, `buffer` sources, auto documentation and signature help enabled.

---

## Mappings inside neo-tree

| Mapping | Description |
|---------|-------------|
| `<CR>` | Open |
| `space` | Expand / collapse node |
| `a` / `A` | New file / new directory |
| `d` | Delete |
| `r` | Rename |
| `c` / `m` | Copy to another destination / move |
| `y` / `x` / `p` | Copy / cut / paste |
| `C-r` | Clear the internal clipboard |
| `C` / `z` | Close node / close all |
| `R` | Refresh |
| `q` | Close the window |
| `?` | neo-tree help |
| `<` / `>` | Previous / next source |
| `s` / `S` / `t` | Open in vsplit / split / new tab |
| `w` | Open with window picker |
| `P` / `l` | Preview / focus preview |
| `C-f` / `C-b` | Scroll the preview |
| `e` | Auto-expand width |

---

## Inherited plugin mappings

Useful to know what is "inherited" so you do not break it by accident.

**Comment.nvim** — `gcc` current line · `gbc` block · `gc` line · `gco` below · `gcO` above · `gcA` at end · `gb` block (visual)

**Neovim / default LSP**

| Mapping | Description |
|---------|-------------|
| `g r n` | Rename symbol |
| `g r a` | Code action |
| `g r r` | References |
| `g r i` | Implementation |
| `g r t` | Type definition |
| `g r x` | Run CodeLens |
| `g x` | Open path / URL under the cursor |
| `] d` / `[ d` | Next / previous diagnostic |
| `[%` / `]%` | Previous / next block |
| `[b` / `]b` | Previous / next buffer |
| `[l` / `]l` | Previous / next loclist |

**Trouble (internal)** — `q` close · `r` rename · `p` preview · `<CR>` jump · `x`/`X` diagnostics · `f`/`F` filter

---

## Pane Picker

Press `Alt-q` (or `space w q`) to show a tmux-style numbered overlay on all
windows. Press the corresponding number to jump directly to that window. Works
in normal, insert, and terminal modes.

---

## Focus Frame

A subtle rounded highlight is drawn around the currently focused window, making
it easy to see where your cursor is at a glance. Toggle with `:FocusFrameToggle`.

---

## Migration from the old scheme

The `<leader>` namespaces were reorganized so that every prefix has exactly one
meaning. These are the keys that moved:

| Old | New | Reason |
|-----|-----|--------|
| `space f s` | `space f w` | words vs. search symmetry |
| `space f o` | `space f r` | `r` for recent |
| `space f p` | `space p o` | projects left the search group |
| `space o` | `space p o` | projects left the global namespace |
| `space u f` | `space e f` | wayfinder belongs to the explorer |
| `space c l` | `space x d` / `space x r` | trouble owns the `x` prefix |
| `space c p` | `space u c` | colors moved out of the codex prefix |
| `space c s` | `space u s` | colors moved out of the codex prefix |
| `space h h` | `space h m` | `h m` = harpoon menu |
| `space 1`…`space 4` | `space h 1`…`space h 4` | harpoon marks live under `h` |
| `space t b` | `space h B` | inline blame belongs with hunks |
| `space l w` | removed | duplicated `space l q` |
| `F1` / `F2` / `F3` | `space d i` / `space d s` / `space d o` | `F1` is `:help`; step keys under the debug prefix |
| `space d c` / `space d o` / `space d d` / `space d s` | `space r m` / `space r o` / `space r d` / `space r s` | distant moved to the `r` (remote) prefix |
| `space d p r` | `space d p` | flat debug prefix |

Everything else kept its key. No duplicate mappings remain (verified with
`nvim_get_keymap` across the `n v x s o i` modes).

---

## Structure

```
init.lua
lazy-lock.json
lua/lenn/
├── lazy.lua            # lazy.nvim setup
├── core/
│   ├── init.lua
│   ├── options.lua     # options, diagnostics, colorscheme
│   └── keymaps.lua     # global + LSP mappings
├── agent-workspace.lua # workspace modes, agent panel, planner
├── requirements-panel.lua # requirements panel with tabs
├── start-screen.lua    # start screen for empty buffers
├── pane-picker.lua     # tmux-style window picker
├── focus-frame.lua     # focused-window highlight frame
├── explorer.lua        # neo-tree helpers (sources, highlights, lualine)
├── icons.lua           # Nerd Font icon definitions
├── agent-context/      # Zed-style context picker for agents
│   ├── init.lua        # popover, category list, setup
│   ├── compose.lua     # compose float with @mentions
│   ├── popover.lua     # category selection popover
│   ├── resolve.lua     # mention resolution
│   ├── transcripts.lua # thread transcript handling
│   └── providers/      # context providers
│       ├── files.lua
│       ├── symbols.lua
│       ├── threads.lua
│       ├── image.lua
│       ├── selection.lua
│       └── branch_diff.lua
└── plugins/
    ├── init.lua        # plugin registration
    ├── neotree.lua  bufferline.lua  lualine.lua  snacks.lua
    ├── which-key.lua  projects.lua  noice.lua   ui.lua
    ├── lsp.lua        completion.lua treesitter.lua formatting.lua
    ├── git.lua        neogit.lua    trouble.lua  wayfinder.lua
    ├── codex.lua      distant.lua   minty.lua    dap.lua
    ├── dap-python.lua  aerial.lua   autopairs.lua flash.lua
    ├── harpoon.lua    mason-tools.lua  neorg.lua
    ├── edgy.lua       # explorer sidebar (neo-tree wrapper)
```
