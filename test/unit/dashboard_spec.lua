local config = require("hledger.config")
local dashboard = require("hledger.dashboard")

local function p(title, n)
  local lines = {}
  for i = 1, n do
    lines[i] = title:lower() .. " line " .. i
  end
  return { title = title, lines = lines, hl = { { line = 1, col_start = 0, col_end = 2, group = "Comment" } } }
end

local function sample()
  local r = p("Recent", 2)
  r.targets = { { file = "/x.journal", line = 10 }, { file = "/x.journal", line = 20 } }
  return { p("Net worth", 1), p("Cashflow", 3), p("Balances", 5), p("Holdings", 2), p("Upcoming", 1), p("Spending", 2), r }
end

describe("dashboard", function()
  before_each(function()
    config.setup({})
  end)

  describe("layout", function()
    it("makes every line exactly the width in two columns", function()
      local lines = dashboard.layout(sample(), 120)
      for _, l in ipairs(lines) do
        assert.equal(120, vim.fn.strdisplaywidth(l), l)
      end
      assert.truthy(lines[1]:match("^╭ Net worth"))
      assert.truthy(table.concat(lines, "\n"):match("┬"))
      assert.truthy(lines[#lines]:match("╯$"))
    end)

    it("uses one column below 100 columns", function()
      local lines = dashboard.layout(sample(), 80)
      for _, l in ipairs(lines) do
        assert.equal(80, vim.fn.strdisplaywidth(l), l)
      end
      assert.is_nil(table.concat(lines, "\n"):match("┬"))
    end)

    it("moves panel highlights to buffer positions", function()
      local lines, hls = dashboard.layout(sample(), 80)
      local h = hls[1]
      assert.equal("Title", h.group) -- header title first
      local found = false
      for _, x in ipairs(hls) do
        if x.group == "Comment" and lines[x.line]:sub(x.col_start + 1, x.col_end) == "ne" then
          found = true
        end
      end
      assert.is_true(found)
    end)

    it("maps recent lines to jump targets", function()
      local lines, _, targets = dashboard.layout(sample(), 120)
      local n = 0
      for lnum, list in pairs(targets) do
        for _, t in ipairs(list) do
          n = n + 1
          assert.truthy(lines[lnum]:sub(t.col_start + 1, t.col_end):match("^recent line"))
        end
      end
      assert.equal(2, n)
    end)
  end)

end)

describe("dashboard fetch", function()
  local report = require("hledger.report")
  local real_run, calls

  before_each(function()
    config.setup({ journal = vim.fn.fnamemodify("test/fixtures/sample.journal", ":p"), commodity = "MXN" })
    real_run, calls = report.run, {}
    report.run = function(args, cb)
      calls[#calls + 1] = { args = args, cb = cb }
    end
  end)

  after_each(function()
    report.run = real_run
    dashboard.close()
  end)

  local function call_for(from, pred)
    for i = from, #calls do
      if pred(calls[i].args) then
        return calls[i]
      end
    end
  end
  local function is_recent(a)
    return a[1] == "print" and a[2] == "-b"
  end
  local function tx(desc)
    return { { tdate = "2026-12-01", tdescription = desc, tpostings = {}, tsourcepos = { { sourceName = "/f", sourceLine = 1 } } } }
  end
  local function width()
    return 60
  end

  it("drops results from an older fetch", function()
    local got = {}
    dashboard.fetch({ "recent" }, width, function(key, p)
      got[key] = p
    end)
    local old = call_for(1, is_recent)
    local n = #calls
    dashboard.fetch({ "recent" }, width, function(key, p)
      got[key] = p
    end)
    call_for(n + 1, is_recent).cb(tx("NEW"))
    old.cb(tx("OLD"))
    assert.truthy(got.recent.lines[1]:find("NEW", 1, true))
  end)

  it("rebuilds from cache without hledger", function()
    dashboard.fetch({ "recent" }, width, function() end)
    call_for(1, is_recent).cb(tx("KEEP"))
    local n = #calls
    local panels = dashboard.rebuild()
    assert.equal(n, #calls)
    assert.truthy(panels.recent.lines[1]:find("KEEP", 1, true))
  end)

  it("passes the balances query as separate args", function()
    config.setup({ journal = "/x.journal", commodity = "MXN", dash = { balances = { query = "assets not:retirement", depth = 2 } } })
    dashboard.fetch({ "balances" }, width, function() end)
    local c = call_for(1, function(a)
      return a[1] == "bal"
    end)
    assert.same({ "bal", "assets", "not:retirement", "-X", "MXN", "--tree", "--depth", "2" }, vim.list_slice(c.args, 1, 8))
  end)

  it("uses two columns in the overview from 60 columns", function()
    local lines = dashboard.overview({}, 60)
    assert.truthy(table.concat(lines, "\n"):find("┬", 1, true))
    for _, l in ipairs(lines) do
      assert.equal(60, vim.fn.strdisplaywidth(l))
    end
  end)

  it("gives a panel without a partner the full width", function()
    config.setup({ dash = { overview = { "networth", "balances" } } })
    assert.equal(56, dashboard.overview_width("balances", 60))
    config.setup({ dash = { overview = { "networth", "balances", "holdings" } } })
    assert.equal(26, dashboard.overview_width("balances", 60))
    assert.equal(27, dashboard.overview_width("holdings", 60))
    config.setup({ dash = { overview = { "networth", "balances", "holdings", "recent" } } })
    assert.equal(56, dashboard.overview_width("recent", 60))
  end)

  it("stacks the overview panels with overview_columns = 1", function()
    config.setup({ dash = { overview = { "networth", "balances", "holdings" }, overview_columns = 1 } })
    local lines = dashboard.overview({}, 100)
    assert.is_nil(table.concat(lines, "\n"):find("┬", 1, true))
    assert.equal(96, dashboard.overview_width("holdings", 100))
    assert.equal(96, dashboard.overview_width("balances", 100))
  end)

  it("fetches holdings cost per commodity", function()
    dashboard.fetch({ "holdings" }, width, function() end)
    calls[1].cb({ {}, {} }) -- quantities
    local found = false
    for _, c in ipairs(calls) do
      found = found or (vim.tbl_contains(c.args, "--pivot=comm") and vim.tbl_contains(c.args, "-B"))
    end
    assert.is_true(found)
  end)

  it("shows loading for panels not fetched yet in the overview", function()
    local lines = dashboard.overview({ networth = { title = "Net worth", lines = { "x" }, hl = {} } }, 80)
    assert.truthy(table.concat(lines, "\n"):find("loading…", 1, true))
  end)

  describe("float", function()
    local function floats()
      return #vim.tbl_filter(function(w)
        return vim.api.nvim_win_get_config(w).relative ~= ""
      end, vim.api.nvim_list_wins())
    end

    it("opens one float even when called twice", function()
      dashboard.open()
      dashboard.open()
      assert.equal(1, floats())
    end)

    it("re-renders on resize without hledger", function()
      dashboard.open()
      local n = #calls
      vim.api.nvim_exec_autocmds("VimResized", {})
      assert.equal(n, #calls)
      assert.equal(1, floats())
    end)

    it("switches tab with a number key", function()
      dashboard.open()
      vim.api.nvim_feedkeys("2", "x", false)
      local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
      assert.truthy(text:find("\n  Balances", 1, false) or text:find("\nBalances", 1, false))
    end)

    it("fetches the whole balances tree for the balances tab", function()
      dashboard.open()
      local depths = {}
      for _, c in ipairs(calls) do
        if c.args[1] == "bal" and vim.tbl_contains(c.args, "--tree") then
          depths[#depths + 1] = vim.tbl_contains(c.args, "--depth")
        end
      end
      table.sort(depths, function(a, b)
        return tostring(a) < tostring(b)
      end)
      assert.same({ false, true }, depths) -- one full tree (tab), one with depth (overview)
    end)

    it("scrolls natively with <C-d>", function()
      dashboard.open()
      vim.api.nvim_feedkeys("2", "x", false)
      for _, c in ipairs(calls) do
        if c.args[1] == "bal" and vim.tbl_contains(c.args, "--tree") and not vim.tbl_contains(c.args, "--depth") then
          local rows = {}
          for i = 1, 200 do
            rows[i] = { "assets:a" .. i, "a" .. i, 1, { { acommodity = "MXN", aquantity = { floatingPoint = i } } } }
          end
          c.cb({ rows, {} })
        end
      end
      vim.api.nvim_feedkeys(vim.keycode("<C-d>"), "x", false)
      assert.is_true(vim.fn.line("w0") > 1)
    end)

    it("closes with q", function()
      dashboard.open()
      vim.api.nvim_feedkeys("q", "x", false)
      assert.equal(0, floats())
    end)
  end)

  describe("tabbar", function()
    it("labels tabs with numbers and marks the active one", function()
      local line, hls = dashboard.tabbar({ "overview", "balances" }, 2, 80)
      assert.truthy(line:find("Overview(1)", 1, true))
      assert.truthy(line:find("Balances(2)", 1, true))
      local sel
      for _, h in ipairs(hls) do
        if h.group == "TabLineSel" then
          sel = line:sub(h.col_start + 1, h.col_end)
        end
      end
      assert.truthy(sel:find("Balances", 1, true))
    end)
  end)
end)

describe("dashboard summary", function()
  it("wraps highlights in ANSI codes", function()
    local out = dashboard.ansi({ "ab cd" }, {
      { line = 1, col_start = 0, col_end = 2, group = "DiagnosticError" },
      { line = 1, col_start = 3, col_end = 5, group = "Title" },
    })
    assert.same({ "\27[31mab\27[0m \27[1mcd\27[0m" }, out)
  end)

  local function run(opts)
    config.setup(opts)
    local out = vim.fn.system(dashboard.summary_cmd(100))
    return out:gsub("\27%[[%d;]*m", ""), vim.v.shell_error
  end

  it("prints the overview", function()
    local out, code = run({ journal = vim.fn.fnamemodify("test/fixtures/sample.journal", ":p"), commodity = "MXN" })
    assert.equal(0, code)
    assert.truthy(out:find("╭ Net worth", 1, true), out)
  end)

  it("exits 0 and shows the error when hledger fails", function()
    local out, code = run({ journal = "/nonexistent.journal", commodity = "MXN" })
    assert.equal(0, code)
    assert.truthy(out:find("hledger failed", 1, true), out)
  end)
end)
