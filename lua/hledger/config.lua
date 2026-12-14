local M = {}

M.defaults = {
  journal = nil, -- nil: $LEDGER_FILE, then main.journal / all.journal / .hledger.journal in cwd
  commodity = nil, -- value reports and new prices use this; nil: first `commodity` directive in the journal
  roots = { assets = "assets", liabilities = "liabilities", income = "income", expenses = "expenses" },
  dash = {
    tabs = { "overview", "balances", "holdings", "upcoming", "recent", "spending", "cashflow" },
    overview = { "networth", "balances", "holdings" }, -- panels in the overview tab and summary
    holdings = "assets:invest", -- account query for holdings
    holdings_top = 5, -- holdings rows in the overview
    overview_columns = 2, -- 1: stack the overview panels; 2: pair them side by side
    balances = { query = "assets liabilities", depth = 2 },
    recent = 10,
    upcoming_days = 14,
    months = 12,
  },
  add = {
    file = nil, -- function(date) -> path; nil: the journal
    payees_file = nil, -- nil: list from `hledger payees`, do not declare
    accounts_file = nil,
    width = 51,
    check = { "ordereddates" }, -- `hledger check` names run after adding
  },
  prices = { file = nil }, -- nil: the journal
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  return M.options
end

--- "assets liabilities not:x" -> { "assets", "liabilities", "not:x" }
function M.args(query)
  return vim.split(query, "%s+", { trimempty = true })
end

function M.journal(cwd)
  if M.options.journal then
    return vim.fn.expand(M.options.journal)
  end
  if vim.env.LEDGER_FILE and vim.env.LEDGER_FILE ~= "" then
    return vim.fn.expand(vim.env.LEDGER_FILE)
  end
  cwd = cwd or vim.fn.getcwd()
  for _, name in ipairs({ "main.journal", "all.journal", ".hledger.journal" }) do
    local p = cwd .. "/" .. name
    if vim.fn.filereadable(p) == 1 then
      return p
    end
  end
end

--- The main commodity: the option, else the first `commodity` directive of the journal file.
function M.commodity()
  if M.options.commodity then
    return M.options.commodity
  end
  local j = M.journal()
  for _, l in ipairs(j and vim.fn.filereadable(j) == 1 and vim.fn.readfile(j) or {}) do
    local decl = l:match("^commodity%s+([^;]-)%s*$") or l:match("^commodity%s+(.-)%s+;")
    if decl then
      return decl:match('"([^"]+)"') or decl:match("^[%d%.,%s-]*([^%d%.,%s-][^%s%d]*)") or decl:match("([^%d%.,%s-]+)$")
    end
  end
end

return M
