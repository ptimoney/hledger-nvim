local config = require("hledger.config")
local panels = require("hledger.panels")
local report = require("hledger.report")

local fixtures = vim.fn.fnamemodify("test/fixtures", ":p")
local function load(name)
  return vim.json.decode(table.concat(vim.fn.readfile(fixtures .. name), "\n"))
end

local function fits(p, width)
  for _, l in ipairs(p.lines) do
    assert.is_true(vim.fn.strdisplaywidth(l) <= width, ("%q is wider than %d"):format(l, width))
  end
end

describe("panels", function()
  before_each(function()
    config.setup({})
  end)

  local function all(width)
    local print_t = report.transactions(load("print.json"))
    return {
      panels.networth(report.periodic(load("networth.json")), "MXN", width),
      panels.cashflow(report.periodic(load("cashflow.json")), "MXN", width),
      panels.balances(report.balances(load("bal.json")), nil, width),
      panels.holdings(report.balances(load("holdings.json")), { VOO = { last = 12000, prev = 11000 } }, "MXN", width),
      panels.upcoming(report.transactions(load("forecast.json")), width),
      panels.spending(report.balances(load("spend_this.json")), report.balances(load("spend_last.json")), "MXN", width),
      panels.recent(print_t, 3, width),
    }
  end

  it("fits every line in the width", function()
    for _, w in ipairs({ 40, 80 }) do
      for _, p in ipairs(all(w)) do
        assert.truthy(p.title)
        fits(p, w)
      end
    end
  end)

  it("shows net worth with a sparkline and change", function()
    local p = panels.networth(report.periodic(load("networth.json")), "MXN", 60)
    assert.truthy(p.lines[1]:match("MXN"))
    assert.truthy(p.lines[1]:match("[▁▂▃▄▅▆▇█]"))
    assert.truthy(p.lines[1]:match("[+-]%d+%%"))
  end)

  it("shows income as positive in cashflow", function()
    local p = panels.cashflow(report.periodic(load("cashflow.json")), "MXN", 60)
    assert.truthy(p.lines[1]:match("^in%s+█") and p.lines[1]:match("%s30%.0k$"))
    assert.truthy(p.lines[2]:match("^out%s+█") and p.lines[2]:match("%s900$"))
  end)

  it("gives one balance line per commodity", function()
    local p = panels.balances(report.balances(load("bal.json")), nil, 60)
    local n = 0
    for _, l in ipairs(p.lines) do
      if l:match("bank:usd") then
        n = n + 1
      end
    end
    assert.equal(2, n)
  end)

  it("shows tree balances with indent and a total", function()
    local j = load("tree.json")
    local p = panels.balances(report.balances(j), report.total(j), 60)
    local has_bank = false
    for _, l in ipairs(p.lines) do
      has_bank = has_bank or l:match("^  bank%s") ~= nil
    end
    assert.is_true(has_bank)
    assert.truthy(p.lines[#p.lines]:match("^total"))
  end)

  it("uses short amounts when the width is narrow", function()
    local j = load("tree.json")
    local p = panels.balances(report.balances(j), report.total(j), 26)
    fits(p, 26)
    assert.truthy(table.concat(p.lines, "\n"):find("k", 1, true))
    local h = panels.holdings(report.balances(load("holdings.json")), { VOO = { last = 12000 } }, "MXN", 20)
    fits(h, 20)
    assert.truthy(h.lines[1]:find("120.0k", 1, true))
  end)

  it("keeps full amounts when there is room", function()
    local j = load("tree.json")
    local p = panels.balances(report.balances(j), report.total(j), 60)
    assert.is_nil(table.concat(p.lines, "\n"):find("%dk"))
  end)

  it("limits holdings to top rows", function()
    local h = report.balances(load("holdings.json"))
    local hist = { VOO = { last = 12000 } }
    assert.equal(1, #panels.holdings(h, hist, "MXN", 60, 1).lines)
    assert.equal(2, #panels.holdings(h, hist, "MXN", 60, 99).lines)
  end)

  it("marks negative balances", function()
    local p = panels.balances(report.balances(load("bal.json")), nil, 60)
    local found = false
    for _, h in ipairs(p.hl) do
      if h.group == "DiagnosticError" and p.lines[h.line]:match("credit:c") then
        found = true
      end
    end
    assert.is_true(found)
  end)

  local function costs()
    local out = {}
    for _, r in ipairs(report.balances(load("cost.json"))) do
      out[r.account] = r.amounts.MXN
    end
    return out
  end

  it("shows holdings value and gain against cost, and none when empty", function()
    local p = panels.holdings(report.balances(load("holdings.json")), { VOO = { last = 12000 } }, "MXN", 60, nil, costs())
    assert.truthy(p.lines[1]:match("^VOO%s+10%s+120,000%.00%s+%+12,000%.00%s+%+11%%$"), p.lines[1])
    assert.same({ "none" }, panels.holdings({}, {}, "MXN", 60).lines)
  end)

  it("colors gains green and losses red", function()
    local p = panels.holdings(report.balances(load("holdings.json")), { VOO = { last = 9000 } }, "MXN", 60, nil, costs())
    assert.truthy(p.lines[1]:find("-18,000.00", 1, true))
    local red = false
    for _, h in ipairs(p.hl) do
      red = red or (h.line == 1 and h.group == "DiagnosticError" and p.lines[1]:sub(h.col_start + 1, h.col_end):find("-", 1, true) ~= nil)
    end
    assert.is_true(red)
  end)

  it("shows no gain for a holding without a price", function()
    local p = panels.holdings(report.balances(load("holdings.json")), { VOO = { last = 12000 } }, "MXN", 60, nil, costs())
    assert.truthy(p.lines[2]:match("^GOLD2%+%s+5%s+—$"), p.lines[2])
  end)

  it("uses short holdings amounts when narrow", function()
    local p = panels.holdings(report.balances(load("holdings.json")), { VOO = { last = 12000 } }, "MXN", 30, nil, costs())
    fits(p, 30)
    assert.truthy(p.lines[1]:find("120.0k", 1, true) and p.lines[1]:find("+12.0k", 1, true), p.lines[1])
  end)

  it("lists upcoming transactions", function()
    local p = panels.upcoming(report.transactions(load("forecast.json")), 60)
    assert.truthy(p.lines[1]:match("^12%-15"))
    assert.same({ "none" }, panels.upcoming({}, 60).lines)
  end)

  it("lists top spending with change against last month", function()
    local p = panels.spending(report.balances(load("spend_this.json")), report.balances(load("spend_last.json")), "MXN", 60)
    assert.truthy(p.lines[1]:match("food"))
    assert.truthy(p.lines[1]:match("%-40%%"))
  end)

  it("aligns spending bars by display width", function()
    local this = {
      { account = "expenses:car", amounts = { MXN = 12200 } },
      { account = "expenses:gifts", amounts = { MXN = 4100 } },
    }
    local p = panels.spending(this, {}, "MXN", 60)
    local function bar_start(l)
      return vim.fn.strdisplaywidth(l:sub(1, l:find("█", 1, true) - 1))
    end
    assert.equal(bar_start(p.lines[1]), bar_start(p.lines[2]))
  end)

  it("lists recent transactions newest first with jump targets", function()
    local p = panels.recent(report.transactions(load("print.json")), 3, 60)
    assert.equal(3, #p.lines)
    assert.equal(3, #p.targets)
    assert.truthy(p.lines[1]:match("^12%-07"))
    assert.truthy(p.targets[1].file:match("sample%.journal$"))
  end)
end)
