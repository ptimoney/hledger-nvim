# hledger-nvim

[hledger](https://hledger.org/) plain text accounting support for Neovim &mdash; powered by the [hledger language server](https://github.com/ptimoney/hledger-lsp).

Automatic LSP setup, workspace graph visualization, and full IDE features including completion, validation, formatting, navigation, and inlay hints.

Also available for [VS Code](https://marketplace.visualstudio.com/items?itemName=patrickt.hledger-lsp-vscode).

## Features

All features are provided by the [hledger-lsp](https://github.com/ptimoney/hledger-lsp) language server. This plugin handles setup and provides Neovim-specific UI:

- **LSP Integration** &mdash; automatic `hledger-lsp` configuration via Neovim's built-in LSP client
- **Completion** &mdash; accounts, payees, commodities, tags, and context-aware suggestions
- **Validation** &mdash; 15+ configurable rules (balance, undeclared items, date ordering, etc.)
- **Formatting** &mdash; decimal-point alignment, commodity formatting, configurable indentation
- **Navigation** &mdash; go to definition, find references, document/workspace symbols
- **Inlay Hints** &mdash; inferred amounts, running balances, and cost conversions
- **External Edits** &mdash; changes to included journals made outside Neovim (scripts, imports, `git pull`) refresh diagnostics without `:LspRestart` ([details](#external-file-changes))
- **Workspace Graph** &mdash; `:HledgerGraph` floating window with fuzzy filtering and file preview

These use the `hledger` CLI directly (not the language server):

- **Dashboard** &mdash; `:HledgerDash`: a floating window with tabs for an overview, balances, holdings, upcoming forecast, recent transactions, top spending and cashflow, with text charts; plus a summary command for start screens ([details](#dashboard-quick-add-and-prices))
- **Quick Add** &mdash; `:HledgerAdd`: prompt for a transaction and insert it in date order
- **Prices** &mdash; `:HledgerPrices`: fetch market prices for commodities with a `ticker:` tag

## Prerequisites

Install the [hledger-lsp](https://github.com/ptimoney/hledger-lsp) language server:

```bash
npm install -g hledger-lsp
```

Verify it is in your PATH: `hledger-lsp --version`

## Installation

### lazy.nvim

```lua
{
  "ptimoney/hledger-nvim",
  ft = { "hledger", "journal" },
  config = function(_, opts)
    require("hledger").setup(opts)
  end,
}
```

### Filetype detection

`*.journal` and `*.hledger` map to the `hledger` filetype (Neovim's own default
for `*.journal` is `ledger`). Outside lazy.nvim, load the plugin eagerly or
register the filetype yourself so it applies before your first journal opens:

```lua
vim.filetype.add({
  extension = { journal = "hledger", hledger = "hledger" },
})
```

To keep journals on the `ledger` filetype instead, point the server at it:

```lua
vim.lsp.config("hledger_lsp", { filetypes = { "hledger", "journal", "ledger" } })
```

### Without setup()

The server config ships as `lsp/hledger_lsp.lua` on the runtimepath, so you can
skip `setup()` and enable it yourself:

```lua
vim.lsp.enable("hledger_lsp")
```

Drop the `ft = { ... }` lazy-loading if you do &mdash; the plugin must be on the
runtimepath when this runs. Overrides go in `after/lsp/hledger_lsp.lua`.
`:HledgerGraph`, the toggle commands, and the keymap need `setup()`.

## Configuration

The `setup` function accepts a table with the following keys:

- `cmd`: (table) The command to start the LSP server. Defaults to
`{ "hledger-lsp", "--stdio" }`.
- `lsp_opts`: (table) Options merged into `vim.lsp.config("hledger_lsp", ...)`.
Use this to set `on_attach`, `capabilities`, and `settings`.
- `keymap`: (string|false) Keybinding for `:HledgerGraph`. Defaults to
`"<leader>hg"`. Set to `false` to disable the default keybinding.

### Example Configuration

```lua
{
  "ptimoney/hledger-nvim",
  ft = { "hledger", "journal" },
  opts = {
    -- Keymap for :HledgerGraph (default: "<leader>hg")
    -- Set to false to disable, or customize to your preference
    keymap = "<leader>hg",  -- or false to disable, or "<C-g>" etc.

    lsp_opts = {
      settings = {
        hledgerLanguageServer = {
          inlayHints = {
            showRunningBalances = true,
          },
          validation = {
            undeclaredAccounts = true,
          },
        },
      },
    },
  },
  config = function(_, opts)
    require("hledger").setup(opts)
  end,
}
```

For a complete list of available settings (validation, formatting, completion, etc.), see the [language server configuration guide](https://github.com/ptimoney/hledger-lsp#configuration).

### Default Settings Reference

<details>
<summary>Full configuration with all defaults (click to expand)</summary>

```lua
{
  "ptimoney/hledger-nvim",
  ft = { "hledger", "journal" },
  opts = {
    -- Keymap configuration
    keymap = "<leader>hg",  -- Default: opens workspace graph with <leader>hg
                            -- Set to false to disable default keybinding

    lsp_opts = {
      settings = {
        hledgerLanguageServer = {
          validation = {
            balance = true,
            missingAmounts = true,
            undeclaredAccounts = true,
            undeclaredPayees = false,
            undeclaredCommodities = true,
            undeclaredTags = false,
            dateOrdering = true,
            balanceAssertions = true,
            emptyTransactions = true,
            invalidDates = true,
            futureDates = true,
            emptyDescriptions = true,
            formatMismatch = true,
            includeFiles = true,
            circularIncludes = true,
            markAllUndeclaredInstances = true,
          },

          -- Severity levels for undeclared items
          --   "error" | "warning" | "information" | "hint"
          severity = {
            undeclaredAccounts = "warning",
            undeclaredPayees = "warning",
            undeclaredCommodities = "warning",
            undeclaredTags = "information",
          },

          -- Include directive behavior
          include = {
            followIncludes = true,
            maxDepth = 10,
          },

          -- Workspace settings
          workspace = {
            enabled = true,
            eagerParsing = true,
            autoDetectRoot = true,
          },

          -- Completion filtering (only show declared items)
          completion = {
            onlyDeclaredAccounts = true,
            onlyDeclaredPayees = true,
            onlyDeclaredCommodities = true,
            onlyDeclaredTags = true,
          },

          -- Formatting options
          formatting = {
            indentation = 4,
            maxCommodityWidth = 4,
            maxAmountIntegerWidth = 12,
            maxAmountDecimalWidth = 3,
            minSpacing = 2,
            decimalAlignColumn = 52,
            assertionDecimalAlignColumn = 70,
            signPosition = "after-symbol",
            showPositivesSign = false,
          },

          -- Inlay hints (showRunningBalances is off by default as
          --              otherwise it can be very busy)
          inlayHints = {
            showInferredAmounts = true,
            showRunningBalances = false,
            showCostConversions = true,
          },

          -- Code lens (default to false)
          codeLens = {
            showTransactionCounts = false,
          },

          -- General settings
          maxNumberOfProblems = 1000,
          hledgerPath = "hledger",  -- Path to hledger executable
        },
      },
    },
  },
  config = function(_, opts)
    require("hledger").setup(opts)
  end,
}
```

</details>

## External File Changes

With hledger-lsp 0.8.0 or newer, editing an included journal outside Neovim
(appending an `account` directive from a shell, an import script, `git pull`)
updates diagnostics in your open buffers automatically &mdash; no `:LspRestart`.
The server asks Neovim to watch the journal files via
`workspace/didChangeWatchedFiles`, which works only if the client advertises
dynamic registration for it:

| Platform | Works out of the box? |
|----------|------------------------|
| macOS, Windows | Yes &mdash; Neovim enables it by default. |
| Linux / BSD with `inotifywait` | Yes &mdash; Neovim leaves it off on these platforms, so this plugin turns it on for `hledger_lsp` only when `inotifywait` is on your PATH. |
| Linux / BSD without `inotifywait` | No &mdash; install [inotify-tools](https://github.com/inotify-tools/inotify-tools) (e.g. `apt install inotify-tools`, `dnf install inotify-tools`, `pacman -S inotify-tools`) and restart Neovim. |

Without it, external edits still show up the next time you open or edit the
affected file, or after `:LspRestart`.

To force it on without `inotifywait` (Neovim falls back to a slower
directory-polling watcher), or to turn it off, set the capability yourself:

```lua
require("hledger").setup({
  lsp_opts = {
    capabilities = {
      workspace = { didChangeWatchedFiles = { dynamicRegistration = true } }, -- or false
    },
  },
})
```

`:checkhealth vim.lsp` shows the active file-watching backend.

## Commands and Keybindings

### Commands

| Command | Description |
|---------|-------------|
| `:HledgerGraph` | Open the workspace graph in a floating window |
| `:HledgerDash` | Open the dashboard float |
| `:HledgerAdd` | Add a transaction |
| `:HledgerPrices` | Fetch prices for commodities with a `ticker:` tag |

### Default Keybindings

| Key | Description |
|-----|-------------|
| `<leader>hg` | Open workspace graph (customizable via `keymap` option) |

### Workspace Graph Window

| Key | Action |
|-----|--------|
| `Enter` | Open selected file |
| `/` | Filter files (fuzzy search) |
| `za` | Toggle fold |
| `q` / `Esc` | Close window |

## Dashboard, Quick Add and Prices

These need `hledger` (2.0+) on PATH, and `curl` for prices. All calls run in
the background, so Neovim does not wait for them.

### Options

Pass these to `setup()` next to the LSP options. Defaults:

```lua
{
  journal = nil,      -- nil: $LEDGER_FILE, then main.journal / all.journal / .hledger.journal in cwd
  commodity = nil,    -- main commodity for values and prices; nil: first `commodity` directive
  roots = { assets = "assets", liabilities = "liabilities", income = "income", expenses = "expenses" },
  dash = {
    tabs = { "overview", "balances", "holdings", "upcoming", "recent", "spending", "cashflow" },
    overview = { "networth", "balances", "holdings" }, -- panels in the overview tab and summary
    holdings = "assets:invest",  -- account query for holdings
    holdings_top = 5,            -- holdings rows in the overview
    overview_columns = 2,        -- 1: stack the overview panels; 2: pair them side by side
    balances = { query = "assets liabilities", depth = 2 }, -- shown with -X <commodity> --tree
    recent = 10,                 -- number of recent transactions
    upcoming_days = 14,          -- forecast window for periodic (~) transactions
    months = 12,                 -- months in the net worth and cashflow charts
  },
  add = {
    file = nil,           -- function(date) -> path of the file to insert into; nil: the journal
    payees_file = nil,    -- file with `payee` declarations; new payees are added here
    accounts_file = nil,  -- file with `account` declarations; new accounts are added here
    width = 51,           -- column where amounts end
    check = { "ordereddates" }, -- `hledger check` names run after adding
  },
  prices = { file = nil }, -- file for new P lines; nil: the journal
}
```

### Dashboard keys

| Key | Action |
|-----|--------|
| `1`-`9`, `Tab`, `S-Tab` | Change tab |
| `r` | Refresh |
| `a` | `:HledgerAdd` |
| `p` | `:HledgerPrices`, then refresh |
| `Enter` | On a recent transaction: open it in the journal |
| `q`, `Esc` | Close |

### Summary on a start screen

`require("hledger.dashboard").summary_cmd(width)` returns a shell command that
prints the overview with colors. Any start screen that shows command output can
use it. Example with the [Snacks](https://github.com/folke/snacks.nvim) dashboard:

```lua
sections = {
  { section = "terminal", cmd = require("hledger.dashboard").summary_cmd(100), width = 100, height = 14, ttl = 5 * 60 },
},
```

### Quick add

Asks for date (`2026-12-07`, `12-07` or `07`), payee, description, account,
amount (`1,234.50` or `12 USD`), from account and tags. Account defaults come
from the last transaction with the same payee. The pickers use
`vim.ui.select`, so a picker plugin that replaces it (Snacks, Telescope,
fzf-lua, dressing) works. Choose `+ New…` to type a new value.

### Prices

Tag a commodity declaration with its [Yahoo Finance](https://finance.yahoo.com) symbol:

```journal
; US listing, quoted in USD
commodity 1. VOO      ; ticker: VOO
; Mexican listing (.MX suffix), quoted in MXN
commodity 1. FUNO11   ; ticker: FUNO11.MX
```

`:HledgerPrices` writes one `P` line per commodity per day (it replaces the
line for today when you run it again). The price is written in the commodity
of the newest existing `P` line for that commodity, else in `commodity`. When
the quote is in another currency, it is converted with the market rate in
memory only. Market exchange rates are never written to your files.

## Requirements

- Neovim >= 0.11 (for `vim.lsp.config()` / `vim.lsp.enable()`)
- [hledger-lsp](https://github.com/ptimoney/hledger-lsp) installed and in PATH (0.8.0+ for [external file changes](#external-file-changes))
- Linux/BSD only, optional: `inotifywait` from inotify-tools, for [external file changes](#external-file-changes)

## Related Projects

| Project | Description |
|---------|-------------|
| [hledger-lsp](https://github.com/ptimoney/hledger-lsp) | Language server powering this plugin |
| [hledger-vscode](https://github.com/ptimoney/hledger-vscode) | VS Code extension with the same language server |
| [hledger](https://hledger.org/) | The plain text accounting tool |

## Contributing

Found a bug or have a feature request?

- **Plugin issues** (Neovim UI, setup, keybindings): [hledger-nvim issues](https://github.com/ptimoney/hledger-nvim/issues)
- **Server issues** (parsing, validation, formatting, completion): [hledger-lsp issues](https://github.com/ptimoney/hledger-lsp/issues)

Contributions are welcome &mdash; please feel free to submit a Pull Request.

## License

MIT
