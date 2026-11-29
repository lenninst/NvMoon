local M = {}

local shells = {}

--- Toggle the plain shell terminal for `direction`, created on first use.
function M.toggle_shell(direction)
  local term = shells[direction]
  if not term or (term.bufnr and not vim.api.nvim_buf_is_valid(term.bufnr)) then
    term = require("toggleterm.terminal").Terminal:new({
      direction = direction,
      hidden = true, -- keep it out of smart_toggle / :ToggleTerm counts
      display_name = "shell " .. direction,
      on_exit = function()
        shells[direction] = nil
      end,
    })
    shells[direction] = term
  end
  term:toggle()
end

return {
  {
    "akinsho/toggleterm.nvim",
    version = "*",
    event = "VeryLazy",
    opts = {
      size = function(term)
        if term.direction == "float" then
          return 80
        end
        return 15
      end,
      open_mapping = nil,
      shade_filetypes = {},
      shade_terminals = false,
      start_in_insert = true,
      insert_mappings = true,
      terminal_mappings = true,
      persist_size = true,
      direction = "float",
      float_opts = {
        border = "rounded",
        width = math.floor(vim.o.columns * 0.85),
        height = math.floor(vim.o.lines * 0.85),
        winblend = 0,
      },
      auto_scroll = true,
    },
    keys = {
      -- Dedicated terminals (one per direction). Never use toggleterm's
      -- smart_toggle: agent panels are toggleterm terminals too, so it would
      -- close/reopen those instead of showing a plain shell.
      {
        "<leader>tt",
        function() M.toggle_shell("float") end,
        desc = "Terminal: toggle (float)",
      },
      {
        "<C-\\>",
        function() M.toggle_shell("float") end,
        mode = { "n", "t" },
        desc = "Terminal: toggle (float)",
      },
      {
        "<leader>th",
        function() M.toggle_shell("horizontal") end,
        desc = "Terminal: toggle (horizontal split)",
      },
      -- Vertical panel with several persistent terminals (lenn.term-panel)
      {
        "<leader>tv",
        function() require("lenn.term-panel").toggle() end,
        desc = "Terminal panel: toggle",
      },
      {
        "<leader>tn",
        function() require("lenn.term-panel").new() end,
        desc = "Terminal panel: new terminal",
      },
      {
        "<leader>tx",
        function() require("lenn.term-panel").close_current() end,
        desc = "Terminal panel: close current terminal",
      },
      {
        "<leader>cx",
        function()
          local Terminal = require("toggleterm.terminal").Terminal
          Terminal:new({ cmd = "codex", direction = "float" }):toggle()
        end,
        desc = "Codex: new instance",
      },
    },
  },
}
