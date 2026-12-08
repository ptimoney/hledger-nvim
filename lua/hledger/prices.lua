-- :HledgerPrices — fetch market prices for commodities with a `ticker:` tag and
-- write them as P lines. Market FX rates are never written to the file.
local chart = require("hledger.chart")
local config = require("hledger.config")
local report = require("hledger.report")
local utils = require("hledger.utils")

local M = {}

local URL = "https://query1.finance.yahoo.com/v8/finance/chart/%s?range=1d&interval=1d"

local function unquote(s)
  return (s:gsub('^"(.*)"$', "%1"))
end

local function quote(sym)
  return sym:match("^%a+$") and sym or ('"' .. sym .. '"')
end

-- date, symbol, price, commodity of a P line
local function parse_p(line)
  local date, sym, num, c = line:match('^P%s+(%d%d%d%d%-%d%d%-%d%d)%s+("?[^"%s]+"?)%s+([%d,%.%-]+)%s+(%S+)')
  if date then
    return date, unquote(sym), tonumber((num:gsub(",", ""))), unquote(c)
  end
end

--- { [commodity] = ticker } from `commodity … SYM  ; … ticker: T` lines.
function M.tickers(lines)
  local out = {}
  for _, l in ipairs(lines) do
    if l:match("^commodity%s") then
      local decl, comment = l:match("^commodity%s+(.-)%s*;(.*)$")
      local ticker = comment and comment:match("ticker:%s*([^,%s]+)")
      if ticker then
        local sym = decl:match('"([^"]+)"%s*$') or decl:match("(%a[%w_]*)%s*$")
        if sym then
          out[sym] = ticker
        end
      end
    end
  end
  return out
end

--- Yahoo chart JSON -> { price, currency } or nil, err.
function M.parse_quote(body)
  local ok, data = pcall(vim.json.decode, body or "")
  if not ok or type(data) ~= "table" or type(data.chart) ~= "table" then
    return nil, "bad response"
  end
  local result = data.chart.result
  local meta = type(result) == "table" and result[1] and result[1].meta
  if type(meta) ~= "table" or type(meta.regularMarketPrice) ~= "number" then
    local e = data.chart.error
    return nil, type(e) == "table" and (e.description or e.code) or "no price"
  end
  return { price = meta.regularMarketPrice, currency = meta.currency }
end

function M.last_commodity(lines, sym)
  local found
  for _, l in ipairs(lines) do
    local _, s, _, c = parse_p(l)
    if s == sym then
      found = c
    end
  end
  return found
end

--- { [symbol] = { last, prev } } from P lines (file or `hledger prices` output), in date order.
function M.history(lines)
  local out = {}
  for _, l in ipairs(lines) do
    local _, s, n = parse_p(l)
    if s and n then
      out[s] = { last = n, prev = out[s] and out[s].last or nil }
    end
  end
  return out
end

--- Set the price of `sym` on `date`. Replaces a P line with the same date and
--- symbol; else inserts after the last P line of a ticker symbol; else appends.
function M.update(lines, date, sym, price, commodity, ticker_syms)
  local line = ("P %s %s %s %s"):format(date, quote(sym), chart.amount(price), commodity)
  local out, after = vim.list_slice(lines), nil
  for i, l in ipairs(out) do
    local d, s = parse_p(l)
    if d == date and s == sym then
      out[i] = line
      return out
    end
    if s and ticker_syms[s] then
      after = i
    end
  end
  table.insert(out, (after or #out) + 1, line)
  return out
end

--- Fetch one quote; cb(quote|nil, err) on the main loop.
function M.fetch(ticker, cb)
  local url = URL:format(vim.uri_encode and vim.uri_encode(ticker) or ticker)
  local ok, err = pcall(vim.system, { "curl", "-sfL", "-m", "15", "-A", "Mozilla/5.0", url }, { text = true }, function(r)
    vim.schedule(function()
      if r.code ~= 0 then
        return cb(nil, "curl exit " .. r.code)
      end
      cb(M.parse_quote(r.stdout))
    end)
  end)
  if not ok then
    cb(nil, tostring(err))
  end
end

-- Fetch all tickers in parallel; done({ [ticker] = quote|{err=} }).
local function fetch_all(tickers, done)
  local res, left = {}, 0
  for t in pairs(tickers) do
    left = left + 1
    res[t] = false
  end
  if left == 0 then
    return done(res)
  end
  for t in pairs(res) do
    M.fetch(t, function(q, err)
      res[t] = q or { err = err or "failed" }
      left = left - 1
      if left == 0 then
        done(res)
      end
    end)
  end
end

local function read_all(files)
  local all = {}
  for _, f in ipairs(files) do
    vim.list_extend(all, vim.fn.filereadable(f) == 1 and vim.fn.readfile(f) or {})
  end
  return all
end

--- :HledgerPrices. cb(summary) with summary = { updated, failed, manual } (symbol lists).
function M.run(cb)
  cb = cb or function() end
  local o = config.options
  report.run({ "files" }, function(files, err)
    if not files then
      vim.notify(err, vim.log.levels.ERROR, { title = "hledger prices" })
      return cb({ updated = {}, failed = {}, manual = {} })
    end
    local all = read_all(files)
    local tickers = M.tickers(all)
    local syms = vim.tbl_keys(tickers)
    table.sort(syms)
    if #syms == 0 then
      vim.notify("no ticker: tags found on commodity declarations", vim.log.levels.WARN, { title = "hledger prices" })
      return cb({ updated = {}, failed = {}, manual = {} })
    end

    local wanted = {}
    for _, s in ipairs(syms) do
      wanted[tickers[s]] = true
    end
    fetch_all(wanted, function(quotes)
      -- second round: FX pairs for quotes not in the target commodity (in memory only)
      local target, pairs_needed = {}, {}
      for _, s in ipairs(syms) do
        local q = quotes[tickers[s]]
        local main = config.commodity()
        target[s] = M.last_commodity(all, s) or (main ~= s and main) or q.currency
        if q.price and q.currency and q.currency ~= target[s] then
          pairs_needed[q.currency .. target[s] .. "=X"] = true
        end
      end
      fetch_all(pairs_needed, function(fx)
        local file = vim.fn.expand(o.prices.file or config.journal())
        local lines = vim.fn.filereadable(file) == 1 and vim.fn.readfile(file) or nil
        local is_ticker, summary = {}, { updated = {}, failed = {}, manual = {} }
        for _, s in ipairs(syms) do
          is_ticker[s] = true
        end
        local today = os.date("%Y-%m-%d")
        for _, s in ipairs(syms) do
          local q = quotes[tickers[s]]
          local price = q.price
          if price and q.currency and q.currency ~= target[s] then
            local r = fx[q.currency .. target[s] .. "=X"]
            price = r and r.price and price * r.price or nil
          end
          if price and lines then
            lines = M.update(lines, today, s, price, target[s], is_ticker)
            table.insert(summary.updated, s)
          else
            table.insert(summary.failed, s)
          end
        end
        local write_err = not lines and (file .. " not found") or nil
        if lines and #summary.updated > 0 then
          local ok, e = utils.update_file(file, function()
            return lines
          end)
          if not ok then
            write_err = e
            vim.list_extend(summary.failed, summary.updated)
            summary.updated = {}
          end
        end
        if write_err then
          vim.notify(write_err, vim.log.levels.ERROR, { title = "hledger prices" })
        end
        report.run(vim.list_extend({ "bal" }, vim.list_extend(config.args(o.dash.holdings), { "-N" })), function(data)
          local seen = {}
          for _, row in ipairs(data and report.balances(data) or {}) do
            for c in pairs(row.amounts) do
              if not tickers[c] and c ~= config.commodity() and not seen[c] then
                seen[c] = true
                table.insert(summary.manual, c)
              end
            end
          end
          table.sort(summary.manual)
          local msg = ("updated %d"):format(#summary.updated)
          if #summary.failed > 0 then
            msg = msg .. ", failed: " .. table.concat(summary.failed, ", ")
          end
          if #summary.manual > 0 then
            msg = msg .. ", manual: " .. table.concat(summary.manual, ", ")
          end
          vim.notify(msg, #summary.failed > 0 and vim.log.levels.WARN or vim.log.levels.INFO, { title = "hledger prices" })
          cb(summary)
        end)
      end)
    end)
  end, { raw = true })
end

return M
