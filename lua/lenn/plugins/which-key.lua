local nf = require("lenn.icons")

return {
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    keys = {
      {
        "<leader>?",
        function()
          require("which-key").show({ global = false })
        end,
        desc = "Which Key: all mappings",
      },
    },
    opts = {
      preset = "modern",
      delay = 300,
      icons = {
        breadcrumb = nf.active,
        separator = nf.arrow_right,
        group = "+",
      },
      win = {
        border = "rounded",
        padding = { 1, 2 },
      },
      layout = {
        width = { min = 20 },
        spacing = 3,
      },
      spec = {
        { "<leader>a", group = "Agents" },
        { "<leader>ap", desc = "Agents: toggle panel" },
        { "<leader>al", desc = "Threads: toggle panel" },
        { "<leader>at", desc = "Agents: new session" },
        { "<leader>ar", desc = "OpenCode: switch thread" },
        { "<leader>ah", desc = "Agents: pass context to another thread" },
        { "<leader>aH", desc = "Agents: handoffs" },
        { "<leader>ac", desc = "Agents: chat con agente persistente" },
        { "<leader>aS", desc = "Agents: tareas programadas" },
        { "<leader>aR", desc = "Agents: roles" },
        { "<leader>aN", desc = "Agents: new role" },
        { "<leader>aI", desc = "Agents: integrate ready tasks" },
        { "<leader>aW", desc = "Agents: task worktrees" },
        { "<leader>b", group = "Buffers" },
        { "<leader>d", group = "Debug" },
        { "<leader>e", group = "Explorer" },
        { "<leader>f", group = "Search" },
        { "<leader>h", group = "Hunk / Harpoon" },
        { "<leader>l", group = "LSP" },
        { "<leader>n", group = "Notes" },
        { "<leader>p", group = "Projects" },
        { "<leader>r", group = "Remote (Distant)" },
        { "<leader>t", group = "Terminal" },
        { "<leader>u", group = "UI" },
        { "<leader>x", group = "Trouble" },
      },
    },
  },
}
