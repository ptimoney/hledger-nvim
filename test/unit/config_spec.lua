local config = require("hledger.config")

describe("config", function()
  local tmp, saved_env

  before_each(function()
    tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp, "p")
    saved_env = vim.env.LEDGER_FILE
    vim.env.LEDGER_FILE = nil
    config.setup({})
  end)

  after_each(function()
    vim.env.LEDGER_FILE = saved_env
    vim.fn.delete(tmp, "rf")
  end)

  it("merges options over the defaults", function()
    local o = config.setup({ commodity = "USD", dash = { recent = 3 } })
    assert.equal("USD", o.commodity)
    assert.equal(3, o.dash.recent)
    assert.equal(14, o.dash.upcoming_days)
  end)

  it("has generic defaults", function()
    local o = config.setup({})
    assert.is_nil(o.commodity)
    assert.same({ "ordereddates" }, o.add.check)
  end)

  it("takes the commodity from the option", function()
    config.setup({ commodity = "EUR" })
    assert.equal("EUR", config.commodity())
  end)

  it("takes the commodity from the first commodity directive", function()
    vim.fn.writefile({ "; x", 'commodity 1,000.00 MXN', "commodity 1. VOO" }, tmp .. "/main.journal")
    config.setup({ journal = tmp .. "/main.journal" })
    assert.equal("MXN", config.commodity())
  end)

  it("reads a commodity symbol on the left", function()
    vim.fn.writefile({ "commodity $1,000.00" }, tmp .. "/main.journal")
    config.setup({ journal = tmp .. "/main.journal" })
    assert.equal("$", config.commodity())
  end)

  it("splits a query into hledger args", function()
    assert.same({ "assets", "liabilities", "not:retirement" }, config.args(" assets liabilities  not:retirement "))
  end)

  it("has dash options", function()
    local o = config.setup({})
    assert.equal(2, o.dash.balances.depth)
    assert.equal("assets liabilities", o.dash.balances.query)
    assert.equal(5, o.dash.holdings_top)
    assert.equal(2, o.dash.overview_columns)
    assert.is_nil(o.dashboard)
  end)

  it("uses opts.journal first", function()
    vim.env.LEDGER_FILE = "/env.journal"
    config.setup({ journal = "/x.journal" })
    assert.equal("/x.journal", config.journal(tmp))
  end)

  it("uses $LEDGER_FILE when journal is not set", function()
    vim.env.LEDGER_FILE = "/env.journal"
    assert.equal("/env.journal", config.journal(tmp))
  end)

  it("finds all.journal in cwd", function()
    vim.fn.writefile({}, tmp .. "/all.journal")
    assert.equal(tmp .. "/all.journal", config.journal(tmp))
  end)

  it("returns nil when nothing is found", function()
    assert.is_nil(config.journal(tmp))
  end)
end)
