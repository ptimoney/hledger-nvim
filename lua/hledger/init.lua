local M = {}
local lsp = require("hledger.lsp")
local ui = require("hledger.ui")
local commands = require("hledger.commands")

function M.setup(opts)
  opts = opts or {}

  -- Setup LSP
  lsp.setup(opts)

  -- Reports, quick add and prices
  local config = require("hledger.config")
  config.setup({
    journal = opts.journal,
    commodity = opts.commodity,
    roots = opts.roots,
    dash = opts.dash,
    add = opts.add,
    prices = opts.prices,
  })
  vim.api.nvim_create_user_command("HledgerDash", function()
    require("hledger.dashboard").open()
  end, {})
  vim.api.nvim_create_user_command("HledgerAdd", function()
    require("hledger.add").run()
  end, {})
  vim.api.nvim_create_user_command("HledgerPrices", function()
    require("hledger.prices").run()
  end, {})

  -- Create User Commands
  vim.api.nvim_create_user_command("HledgerGraph", ui.show_workspace_graph, {})
  vim.api.nvim_create_user_command("HledgerToggleInlayHints", commands.toggle_inlay_hints, {})
  vim.api.nvim_create_user_command("HledgerToggleCodeLens", commands.toggle_code_lens, {})
  vim.api.nvim_create_user_command("HledgerToggleValidation", commands.toggle_validation, {})

  -- Setup keybinding
  -- Default to "<leader>hg", can be customized or disabled with false
  local keymap = opts.keymap
  if keymap == nil then
    keymap = "<leader>hg"
  end

  if keymap then
    vim.keymap.set("n", keymap, ui.show_workspace_graph, {
      desc = "Show hledger workspace graph",
      silent = true
    })
  end
end

-- Expose statusline function for lualine/statusline integration
M.statusline = commands.statusline
M.status = commands.status

return M
