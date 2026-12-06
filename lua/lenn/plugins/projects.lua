return {
  {
    "coffebar/neovim-project",
    lazy = false,
    priority = 999,
    dependencies = {
      "nvim-lua/plenary.nvim",
      "folke/snacks.nvim",
      "Shatur/neovim-session-manager",
    },
    opts = {
      projects = {
        "~/dev/*",
        "~/*",
      },
      discovery = {
        enabled = true,
        patterns = { ".git", ".hg", ".svn", "package.json", "go.mod", "Cargo.toml", "pyproject.toml", ".project" },
      },
      picker = {
        type = "snacks",
      },
      -- Never restore the last session (or the current directory's session)
      -- on startup. Neovim must always open empty and show the start screen;
      -- sessions are loaded only when the user picks a project explicitly.
      last_session_on_startup = false,
      dashboard_mode = true,
    },
    keys = {
      { "<leader>p",  "<cmd>NeovimProjectDiscover<cr>", desc = "Projects: recent" },
      { "<leader>po", "<cmd>NeovimProjectDiscover<cr>", desc = "Projects: open project" },
      { "<leader>pr", "<cmd>NeovimProjectHistory<cr>",  desc = "Projects: history" },
    },
  },
}
