local config = require("hledger.config")
local report = require("hledger.report")

local fixtures = vim.fn.fnamemodify("test/fixtures", ":p")

local function load(name)
  return vim.json.decode(table.concat(vim.fn.readfile(fixtures .. name), "\n"))
end

describe("report", function()
  it("parses balances with one entry per account and all commodities", function()
    local rows = report.balances(load("bal.json"))
    local usd
    for _, r in ipairs(rows) do
      if r.account == "assets:bank:usd" then
        usd = r
      end
    end
    assert.is_not_nil(usd)
    assert.is_not_nil(usd.amounts.USD)
    assert.is_not_nil(usd.amounts.MXN)
  end)

  it("keeps display name and indent for tree balances", function()
    local rows = report.balances(load("tree.json"))
    local bank
    for _, r in ipairs(rows) do
      if r.account == "assets:bank" then
        bank = r
      end
    end
    assert.equal("bank", bank.name)
    assert.equal(1, bank.indent)
  end)

  it("reads the report total", function()
    assert.equal("number", type(report.total(load("tree.json")).MXN))
  end)

  it("parses periodic reports", function()
    local p = report.periodic(load("monthly.json"))
    assert.same({ "2026-10-01", "2026-11-01", "2026-12-01" }, p.dates)
    assert.equal(3, #p.totals)
    local food
    for _, r in ipairs(p.rows) do
      if r.account == "expenses:food" then
        food = r
      end
    end
    assert.equal(1200, food.values[1].MXN)
  end)

  it("parses transactions with source positions", function()
    local t = report.transactions(load("print.json"))
    assert.truthy(t[1].file:match("sample%.journal$"))
    assert.equal("number", type(t[1].line))
    assert.equal("Opening", t[1].description)
    assert.equal("assets:bank:a", t[1].postings[1].account)
  end)

  it("sums amounts by commodity", function()
    local a = report.amounts({
      { acommodity = "MXN", aquantity = { floatingPoint = 1 } },
      { acommodity = "MXN", aquantity = { floatingPoint = 2 } },
      { acommodity = "USD", aquantity = { floatingPoint = 5 } },
    })
    assert.same({ MXN = 3, USD = 5 }, a)
  end)

  it("picks the message line from an hledger error with a source excerpt", function()
    local stderr = table.concat({
      "hledger: Error: /x/sample.journal:15:",
      "15 | 2026-10-01 Opening",
      "   |            ^^^^^^^",
      "",
      "Strict payee checking is enabled, and",
      'payee "Opening" has not been declared.',
    }, "\n")
    assert.equal(
      'sample.journal:15: Strict payee checking is enabled, and payee "Opening" has not been declared.',
      report.error_message(stderr)
    )
  end)

  it("reads errors with a line range", function()
    local stderr = "hledger: Error: /x/2026.journal:1-3:\n1 | 2026-01-01 x\n\nThis transaction is unbalanced."
    assert.equal("2026.journal:1: This transaction is unbalanced.", report.error_message(stderr))
  end)

  it("strips the prefix from a one-line hledger error", function()
    assert.equal('data file "/n.journal" was not found.', report.error_message('hledger: Error: data file "/n.journal" was not found.\nPlease create it'))
  end)

  it("reports an error when hledger fails", function()
    config.setup({ journal = "/nonexistent.journal" })
    local done, data, err = false, nil, nil
    report.run({ "bal" }, function(d, e)
      data, err, done = d, e, true
    end)
    vim.wait(5000, function()
      return done
    end)
    assert.is_true(done)
    assert.is_nil(data)
    assert.truthy(err and #err > 0)
  end)

  it("returns decoded json on success", function()
    config.setup({ journal = fixtures .. "sample.journal" })
    local done, data = false, nil
    report.run({ "bal", "assets", "-N" }, function(d)
      data, done = d, true
    end)
    vim.wait(5000, function()
      return done
    end)
    assert.equal("table", type(data))
  end)

  it("returns stdout lines when raw", function()
    config.setup({ journal = fixtures .. "sample.journal" })
    local done, data = false, nil
    report.run({ "prices" }, function(d)
      data, done = d, true
    end, { raw = true })
    vim.wait(5000, function()
      return done
    end)
    assert.truthy(data[1]:match("^P "))
  end)
end)

describe("fixtures", function()
  it("hold no personal paths", function()
    for _, f in ipairs(vim.fn.glob("test/fixtures/*", false, true)) do
      assert.is_nil(table.concat(vim.fn.readfile(f), "\n"):find("/Users/", 1, true), f)
    end
  end)
end)
