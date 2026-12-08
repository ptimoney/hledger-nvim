local prices = require("hledger.prices")
local config = require("hledger.config")

local function run_prices()
  local done, summary = false, nil
  prices.run(function(s)
    summary, done = s, true
  end)
  vim.wait(5000, function()
    return done
  end)
  return summary
end

describe("prices.run", function()
  local tmp, real_fetch, notify

  before_each(function()
    tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp, "p")
    real_fetch, notify = prices.fetch, vim.notify
    vim.notify = function() end
  end)

  after_each(function()
    prices.fetch, vim.notify = real_fetch, notify
    vim.fn.delete(tmp, "rf")
  end)

  it("writes converted prices and no FX line", function()
    vim.fn.writefile({
      "commodity 1. VOO  ; ticker: VOO",
      "P 2026-01-01 USD 17.00 MXN",
      "P 2026-01-01 VOO 10,000.00 MXN",
      "",
      "2026-01-01 x",
      "    a  1 VOO @ 500 USD",
      "    b",
    }, tmp .. "/main.journal")
    config.setup({ journal = tmp .. "/main.journal", commodity = "MXN" })
    prices.fetch = function(ticker, cb)
      local q = ({ VOO = { price = 10, currency = "USD" }, ["USDMXN=X"] = { price = 20, currency = "MXN" } })[ticker]
      vim.schedule(function()
        cb(q, q == nil and "unknown" or nil)
      end)
    end
    local s = run_prices()
    local lines = vim.fn.readfile(tmp .. "/main.journal")
    local today = os.date("%Y-%m-%d")
    assert.equal("P " .. today .. " VOO 200.00 MXN", lines[4])
    local usd = 0
    for _, l in ipairs(lines) do
      if l:match("^P %S+ USD") then
        usd = usd + 1
      end
    end
    assert.equal(1, usd)
    assert.same({ "VOO" }, s.updated)
  end)

  it("writes nothing when there are no ticker tags", function()
    vim.fn.writefile({ "2026-01-01 x", "    a  1 MXN", "    b" }, tmp .. "/main.journal")
    config.setup({ journal = tmp .. "/main.journal" })
    local before = vim.fn.readfile(tmp .. "/main.journal")
    local s = run_prices()
    assert.same(before, vim.fn.readfile(tmp .. "/main.journal"))
    assert.same({}, s.updated)
  end)

  it("reports a missing prices file without a Lua error", function()
    vim.fn.writefile({ "commodity 1. VOO  ; ticker: VOO" }, tmp .. "/main.journal")
    config.setup({ journal = tmp .. "/main.journal", commodity = "USD", prices = { file = tmp .. "/nope.journal" } })
    prices.fetch = function(_, cb)
      vim.schedule(function()
        cb({ price = 1, currency = "USD" })
      end)
    end
    local s = run_prices()
    assert.same({ "VOO" }, s.failed)
    assert.equal(0, vim.fn.filereadable(tmp .. "/nope.journal"))
  end)

  it("writes the quote currency when no commodity is known", function()
    vim.fn.writefile({ "commodity 1. VOO  ; ticker: VOO" }, tmp .. "/main.journal")
    config.setup({ journal = tmp .. "/main.journal" })
    prices.fetch = function(_, cb)
      vim.schedule(function()
        cb({ price = 5, currency = "USD" })
      end)
    end
    run_prices()
    assert.equal("P " .. os.date("%Y-%m-%d") .. " VOO 5.00 USD", vim.fn.readfile(tmp .. "/main.journal")[2])
  end)

  it("lists failed tickers and keeps their prices", function()
    vim.fn.writefile({ "commodity 1. VOO  ; ticker: VOO", "P 2026-01-01 VOO 1.00 MXN" }, tmp .. "/main.journal")
    config.setup({ journal = tmp .. "/main.journal" })
    prices.fetch = function(_, cb)
      vim.schedule(function()
        cb(nil, "Not Found")
      end)
    end
    local s = run_prices()
    assert.same({ "VOO" }, s.failed)
    assert.same({ "commodity 1. VOO  ; ticker: VOO", "P 2026-01-01 VOO 1.00 MXN" }, vim.fn.readfile(tmp .. "/main.journal"))
  end)
end)

describe("prices", function()
  describe("tickers", function()
    it("reads ticker tags from commodity declarations", function()
      local t = prices.tickers({
        "commodity 1000. VOO  ; lots: AVERAGE, ticker: VOO.MX",
        'commodity 1000. "GOLD2+"  ; lots: AVERAGE',
        'commodity 1000. "FUNO11"  ; ticker: FUNO11.MX',
        "commodity 1,000.00 MXN",
      })
      assert.same({ VOO = "VOO.MX", FUNO11 = "FUNO11.MX" }, t)
    end)
  end)

  describe("parse_quote", function()
    it("reads price and currency", function()
      local q = prices.parse_quote(
        '{"chart":{"result":[{"meta":{"regularMarketPrice":36.71,"currency":"MXN"}}],"error":null}}'
      )
      assert.same({ price = 36.71, currency = "MXN" }, q)
    end)
    it("returns nil for non-JSON", function()
      local q, err = prices.parse_quote("<html>")
      assert.is_nil(q)
      assert.truthy(err)
    end)
    it("returns nil for a chart error", function()
      assert.is_nil(prices.parse_quote('{"chart":{"result":null,"error":{"code":"Not Found"}}}'))
    end)
  end)

  describe("last_commodity", function()
    it("returns the commodity of the newest P line for the symbol", function()
      local lines = { "P 2026-01-01 VOO 600.00 USD", 'P 2026-02-01 "VOO" 13,000.00 MXN', "P 2026-03-01 F 238 MXN" }
      assert.equal("MXN", prices.last_commodity(lines, "VOO"))
      assert.is_nil(prices.last_commodity(lines, "PLTR"))
    end)
  end)

  describe("history", function()
    it("returns the last and previous price per symbol", function()
      local h = prices.history({ "P 2026-12-01 VOO 13,295.00 MXN", "P 2026-12-08 VOO 13,268.89 MXN", 'P 2026-12-08 "FUNO11" 36.80 MXN' })
      assert.same({ last = 13268.89, prev = 13295 }, h.VOO)
      assert.same({ last = 36.80 }, h.FUNO11)
    end)
  end)

  describe("update", function()
    it("replaces the price for the same symbol and date", function()
      local out = prices.update({ 'P 2026-12-08 "FUNO11" 36.80 MXN', "x" }, "2026-12-08", "FUNO11", 36.71, "MXN", { FUNO11 = true })
      assert.same({ 'P 2026-12-08 "FUNO11" 36.71 MXN', "x" }, out)
    end)
    it("inserts after the last ticker P line, leaving FX lines alone", function()
      local lines = { "P 2026-12-01 USD 17.90 MXN", "P 2026-12-08 VOO 13,295.00 MXN", "", "; end" }
      local out = prices.update(lines, "2026-12-09", "VOO", 13268.89, "MXN", { VOO = true })
      assert.same({ "P 2026-12-01 USD 17.90 MXN", "P 2026-12-08 VOO 13,295.00 MXN", "P 2026-12-09 VOO 13,268.89 MXN", "", "; end" }, out)
    end)
    it("appends when there is no ticker P line", function()
      local out = prices.update({ "; prices" }, "2026-12-09", "VOO", 1, "MXN", { VOO = true })
      assert.same({ "; prices", "P 2026-12-09 VOO 1.00 MXN" }, out)
    end)
    it("quotes symbols with non-letters", function()
      local out = prices.update({}, "2026-12-09", "GOLD2+", 1.5, "MXN", {})
      assert.same({ 'P 2026-12-09 "GOLD2+" 1.50 MXN' }, out)
    end)
  end)
end)
