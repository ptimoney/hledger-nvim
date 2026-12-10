-- Pure functions: parsed report data -> { title, lines, hl } for one dashboard panel.
-- hl = { line, col_start, col_end, group } with 1-based line and 0-based byte columns.
local chart = require("hledger.chart")
local config = require("hledger.config")

local M = {}

local dw = vim.fn.strdisplaywidth

local function truncate(s, width)
  if dw(s) <= width then
    return s
  end
  if width <= 1 then
    return ("…"):sub(1, width > 0 and #"…" or 0)
  end
  local n = vim.fn.strchars(s)
  while n > 0 and dw(vim.fn.strcharpart(s, 0, n)) > width - 1 do
    n = n - 1
  end
  return vim.fn.strcharpart(s, 0, n) .. "…"
end

-- `left` padded/truncated so that `left .. right` is exactly `width` wide.
local function fit(left, right, width)
  right = truncate(right, width)
  local room = width - dw(right)
  if room <= 0 then
    return right
  end
  left = truncate(left, room - 1)
  return left .. (" "):rep(width - dw(left) - dw(right)) .. right
end

local function panel(title, lines, hl, extra)
  return vim.tbl_extend("force", { title = title, lines = #lines > 0 and lines or { "none" }, hl = hl or {} }, extra or {})
end

-- Highlight the last occurrence of `text` on line `i`.
local function mark(hl, lines, i, text, group)
  if not text then
    return
  end
  local s, e
  local from = 1
  while true do
    local a, b = lines[i]:find(text, from, true)
    if not a then
      break
    end
    s, e, from = a, b, b + 1
  end
  if s then
    hl[#hl + 1] = { line = i, col_start = s - 1, col_end = e, group = group }
  end
end

local function sign_group(n)
  return n < 0 and "DiagnosticError" or "DiagnosticOk"
end

local function short(account)
  local roots = config.options.roots
  for _, r in pairs(roots) do
    if account:sub(1, #r + 1) == r .. ":" then
      return account:sub(#r + 2)
    end
  end
  return account
end

-- Sum of one commodity over the rows whose account starts with `root`.
local function series(periodic, root, commodity)
  local out = {}
  for i = 1, #periodic.dates do
    local v = 0
    for _, r in ipairs(periodic.rows) do
      if r.account == root or r.account:sub(1, #root + 1) == root .. ":" then
        v = v + ((r.values[i] or {})[commodity] or 0)
      end
    end
    out[i] = v
  end
  return out
end

function M.networth(periodic, commodity, width)
  local values = {}
  for i = 1, #periodic.dates do
    values[i] = (periodic.totals[i] or {})[commodity] or 0
  end
  if #values == 0 then
    return panel("Net worth", {})
  end
  local now, before = values[#values], values[#values - 1]
  local pct = before and chart.pct(now, before)
  local lines = { truncate(("%s %s  %s%s"):format(chart.amount(now), commodity, chart.sparkline(values), pct and ("  " .. pct .. " vs last month") or ""), width) }
  local hl = {}
  if pct then
    mark(hl, lines, 1, pct, sign_group(now - before))
  end
  return panel("Net worth", lines, hl)
end

function M.cashflow(periodic, commodity, width)
  local roots = config.options.roots
  local income = vim.tbl_map(function(v)
    return -v
  end, series(periodic, roots.income, commodity))
  local expenses = series(periodic, roots.expenses, commodity)
  local n = #income
  if n == 0 then
    return panel("Cashflow", {})
  end
  local net = {}
  for i = 1, n do
    net[i] = income[i] - expenses[i]
  end
  local max = math.max(math.abs(income[n]), math.abs(expenses[n]))
  local label_w, num_w = 5, 8
  local bar_w = math.max(1, math.min(20, width - label_w - num_w - 2))
  local function row(label, bar, value)
    return fit(label .. bar, chart.compact(value), math.min(width, label_w + bar_w + num_w + 2))
  end
  local lines = {
    row("in   ", chart.bar(income[n], max, bar_w), income[n]),
    row("out  ", chart.bar(expenses[n], max, bar_w), expenses[n]),
    row("net  ", truncate(chart.sparkline(net), bar_w), net[n]),
  }
  local hl = { { line = 1, col_start = 0, col_end = 3, group = "Comment" }, { line = 2, col_start = 0, col_end = 3, group = "Comment" }, { line = 3, col_start = 0, col_end = 3, group = "Comment" } }
  mark(hl, lines, 3, chart.compact(net[n]), sign_group(net[n]))
  return panel(("Cashflow (%d mo)"):format(n), lines, hl)
end

function M.balances(balances, total, width)
  local lines, hl = {}, {}
  local function add(label, amounts, group)
    local cs = vim.tbl_keys(amounts)
    table.sort(cs)
    for _, c in ipairs(cs) do
      local v = amounts[c]
      if math.abs(v) >= 0.005 then
        local amt = chart.amount(v) .. " " .. c
        if width - dw(amt) < 14 then -- narrow: keep room for the account name
          amt = chart.compact(v) .. " " .. c
        end
        lines[#lines + 1] = fit(label, amt, width)
        if group then
          hl[#hl + 1] = { line = #lines, col_start = 0, col_end = #label, group = group }
        end
        if v < 0 then
          mark(hl, lines, #lines, amt, "DiagnosticError")
        end
      end
    end
  end
  for _, b in ipairs(balances) do
    if b.indent and b.name then -- tree report
      add(("  "):rep(b.indent) .. b.name, b.amounts)
    else
      add(short(b.account), b.amounts)
    end
  end
  if total then
    add("total", total, "Comment")
  end
  return panel("Balances", lines, hl)
end

--- costs: optional { [symbol] = cost in `commodity` } for the gain columns.
function M.holdings(balances, history, commodity, width, top, costs)
  local qty = {}
  for _, b in ipairs(balances) do
    for c, v in pairs(b.amounts) do
      if c ~= commodity then
        qty[c] = (qty[c] or 0) + v
      end
    end
  end
  local rows = {}
  for c, q in pairs(qty) do
    if math.abs(q) > 1e-9 then
      local h = history[c] or {}
      rows[#rows + 1] = { sym = c, qty = q, value = h.last and q * h.last, cost = costs and costs[c] }
    end
  end
  table.sort(rows, function(a, b)
    return (a.value or -math.huge) > (b.value or -math.huge)
  end)
  local lines, hl = {}, {}
  for i, r in ipairs(rows) do
    if top and i > top then
      break
    end
    local q = r.qty == math.floor(r.qty) and ("%d"):format(r.qty) or ("%.4f"):format(r.qty):gsub("0+$", "")
    local gain = r.value and r.cost and r.value - r.cost
    local pct = gain and chart.pct(r.value, r.cost)
    local function right(fmt)
      local value = r.value and fmt(r.value) or "—"
      local g = gain and ((gain >= 0 and "+" or "") .. fmt(gain))
      return g and ("%s  %s  %s"):format(value, g, pct or "") or value, g
    end
    local text, gain_text = right(chart.amount)
    if r.value and width - dw(text) < 14 then -- narrow: keep room for symbol and quantity
      text, gain_text = right(chart.compact)
    end
    lines[#lines + 1] = fit(("%-8s %s"):format(r.sym, q), vim.trim(text), width)
    if gain then
      local group = gain < 0 and "DiagnosticError" or "DiagnosticOk"
      mark(hl, lines, #lines, gain_text, group)
      mark(hl, lines, #lines, pct, group)
    end
  end
  return panel("Holdings", lines, hl)
end

local function first_amount(t)
  local p = t.postings[1]
  if not p then
    return ""
  end
  local c, v = next(p.amounts)
  return c and (chart.amount(v) .. " " .. c) or ""
end

function M.upcoming(transactions, width)
  local lines = {}
  for _, t in ipairs(transactions) do
    lines[#lines + 1] = fit(t.date:sub(6) .. "  " .. t.description, first_amount(t), width)
  end
  return panel("Upcoming", lines, { })
end

function M.spending(this_month, last_month, commodity, width)
  local last = {}
  for _, b in ipairs(last_month) do
    last[b.account] = b.amounts
  end
  local rows = {}
  for _, b in ipairs(this_month) do
    local v = b.amounts[commodity] or 0
    if v > 0 then
      rows[#rows + 1] = { account = b.account, value = v, prev = (last[b.account] or {})[commodity] or 0 }
    end
  end
  table.sort(rows, function(a, b)
    return a.value > b.value
  end)
  local max = rows[1] and rows[1].value or 0
  local lines, hl = {}, {}
  for i = 1, math.min(8, #rows) do
    local r = rows[i]
    local pct = chart.pct(r.value, r.prev)
    local bar_w = math.max(1, math.min(10, width - 30))
    local bar = chart.bar(r.value, max, bar_w)
    local right = bar .. (" "):rep(bar_w - dw(bar)) .. (" %6s %5s"):format(chart.compact(r.value), pct or "")
    lines[#lines + 1] = fit(short(r.account), right, width)
    if pct then
      -- more spending is bad
      mark(hl, lines, #lines, pct, pct:sub(1, 1) == "+" and "DiagnosticError" or "DiagnosticOk")
    end
  end
  return panel("Top spending", lines, hl)
end

function M.recent(transactions, n, width)
  local lines, targets = {}, {}
  for i = #transactions, math.max(1, #transactions - n + 1), -1 do
    local t = transactions[i]
    lines[#lines + 1] = fit(t.date:sub(6) .. "  " .. t.description, first_amount(t), width)
    targets[#targets + 1] = { file = t.file, line = t.line }
  end
  return panel("Recent", lines, {}, { targets = targets })
end

return M
