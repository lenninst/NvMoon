local nf = require("lenn.icons")

return {
  {
    "folke/snacks.nvim",
    priority = 1000,
    lazy = false,
    opts = {
      picker = { enabled = true },
      bigfile = { enabled = true },
      quickfile = { enabled = true },
      -- NvMoon has its own start screen (lua/lenn/start-screen.lua).
      -- Keeping the Snacks dashboard enabled would hide it on startup.
      dashboard = {
        enabled = false,
        preset = {
          header = nf.generic .. "  NvMoon",
        },
        sections = {
          { section = "header" },
          { section = "keys",   gap = 1, padding = 1 },
          { section = "startup" },
        },
      },
      notifier = {
        enabled = true,
        timeout = 3000,
        style = "minimal", -- "compact", "fancy",  "minimal"
        position = "bottom_right",
        top_down = false,
      },
      words = {
        enabled = true,
      },
    },
    keys = {
      { "<leader>ff", function() Snacks.picker.files() end,      desc = "Find files" },
      { "<leader>fg", function() Snacks.picker.grep() end,       desc = "Live grep in project" },
      { "<leader>fw", function() Snacks.picker.grep_word() end,  desc = "Grep word under cursor" },
      { "<leader>fb", function() Snacks.picker.buffers() end,    desc = "Find buffers" },
      { "<leader>fr", function() Snacks.picker.recent() end,     desc = "Recent files" },
      { "<leader>fh", function() Snacks.picker.help() end,       desc = "Help tags" },
    },
  },
}
