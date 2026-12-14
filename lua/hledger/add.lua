-- :HledgerAdd — ask date, payee, description, account, amount, from-account and
-- tags, then insert the transaction in date order in the target file.
local config = require("hledger.config")
local chart = require("hledger.chart")
local report = require("hledger.report")
local utils = require("hledger.utils")

local M = {}

local CANCEL = {}
local NEW = "+ New…"

local function state_file(name)
  return vim.fn.stdpath("state") .. "/" .. name
end

local function read_lines(path)
  return vim.fn.filereadable(path) == 1 and vim.fn.readfile(path) or {}
end

local function load_state()
  local lines = read_lines(state_file("hledger-add.json"))
  local ok, s = pcall(vim.json.decode, table.concat(lines, "\n"))
  return ok and type(s) == "table" and s or {}
end

local function save_state(s)
  vim.fn.writefile({ vim.json.encode(s) }, state_file("hledger-add.json"))
end

--- "2026-12-07", "12-07" or "07" (missing parts come from the default date).
function M.parse_date(s, default)
  local y, m = default:match("^(%d%d%d%d)%-(%d%d)")
  local parts = vim.split(s, "-", { plain = true })
  if #parts == 3 then
    y, m = parts[1], parts[2]
  elseif #parts == 2 then
    m = parts[1]
  end
  local d = tonumber(parts[#parts])
  if not (d and tonumber(y) and tonumber(m)) then
    return nil
  end
  local date = ("%04d-%02d-%02d"):format(tonumber(y), tonumber(m), d)
  local t = os.time({ year = tonumber(y), month = tonumber(m), day = d, hour = 12 })
  return os.date("%Y-%m-%d", t) == date and date or nil
end

function M.posting(acct, amount, commodity, width)
  local amt = chart.amount(amount)
  return "    " .. acct .. (" "):rep(math.max(2, width - #acct - #amt)) .. amt .. " " .. commodity
end

--- Index (1-based) where a transaction dated `date` goes: before the first later one.
function M.insert_index(lines, date)
  for i, l in ipairs(lines) do
    local d = l:match("^(%d%d%d%d%-%d%d%-%d%d)")
    if d and d > date then
      return i
    end
  end
  return #lines + 1
end

--- Payees: before the first later one (sorted file). Accounts: after the
--- declaration with the longest common prefix (grouped, not sorted).
function M.declare(lines, kind, value)
  local line = kind .. " " .. value
  local at, best = #lines + 1, 0
  for i, l in ipairs(lines) do
    if l:match("^" .. kind .. " ") then
      if kind == "payee" and l > line then
        at = i
        break
      end
      local n = 0
      while n < #l and l:sub(n + 1, n + 1) == line:sub(n + 1, n + 1) do
        n = n + 1
      end
      if kind == "account" and n >= best then
        at, best = i + 1, n
      end
    end
  end
  local out = vim.list_slice(lines)
  table.insert(out, at, line)
  return out
end

function M.target_file(date)
  local f = config.options.add.file
  return type(f) == "function" and f(date) or config.journal()
end

--- First and last posting accounts of the last transaction with this payee.
--- `files` is a list of line lists, oldest first.
function M.last_accounts(files, payee)
  local first, last
  for _, lines in ipairs(files) do
    local i = 1
    while i <= #lines do
      local desc = lines[i]:match("^%d%d%d%d%-%d%d%-%d%d (.-)%s*$")
      if desc and vim.trim(desc:match("^(.-) |") or desc:match("^(.-)  ;") or desc) == payee then
        local accts = {}
        i = i + 1
        while lines[i] and lines[i]:match("^%s+[^%s;]") do
          accts[#accts + 1] = lines[i]:match("^%s+(%S+)")
          i = i + 1
        end
        first, last = accts[1], accts[#accts]
      else
        i = i + 1
      end
    end
  end
  return first, last
end

-- Coroutine helpers ---------------------------------------------------------

local function await(start)
  local co = coroutine.running()
  start(function(...)
    local args = { ... }
    vim.schedule(function()
      coroutine.resume(co, unpack(args))
    end)
  end)
  local res = { coroutine.yield() }
  if res[1] == CANCEL then
    error("cancel", 0)
  end
  return unpack(res)
end

local function input(prompt, default)
  local v = await(function(done)
    vim.ui.input({ prompt = prompt .. ": ", default = default }, function(s)
      done(s == nil and CANCEL or s)
    end)
  end)
  return vim.trim(v)
end

local function select(prompt, default, list)
  local items = (default and default ~= "") and { default } or {}
  for _, v in ipairs(list) do
    if v ~= default then
      items[#items + 1] = v
    end
  end
  items[#items + 1] = NEW
  local v = await(function(done)
    vim.ui.select(items, { prompt = prompt }, function(choice)
      done(choice == nil and CANCEL or choice)
    end)
  end)
  if v == NEW then
    return input(prompt)
  end
  return v
end

local function need(ok, msg)
  if not ok then
    error(msg, 0)
  end
end

-- Declared values from the declarations file, or from hledger when no file is set.
local function list(kind, file)
  if file then
    local out = {}
    for _, l in ipairs(read_lines(vim.fn.expand(file))) do
      local v = l:match("^" .. kind .. " (.+)$")
      if v then
        out[#out + 1] = vim.trim(v:gsub("%s%s+;.*$", ""))
      end
    end
    return out
  end
  local data, err = await(function(done)
    report.run({ kind .. "s" }, done, { raw = true })
  end)
  need(data, err)
  return data
end

local function declare_in(file, kind, value)
  need(utils.update_file(vim.fn.expand(file), function(lines)
    return M.declare(lines, kind, value)
  end))
end

function M._run()
  local o = config.options
  local state = load_state()
  local default_date = state.date or os.date("%Y-%m-%d")
  local date = M.parse_date(input("Date", default_date), default_date)
  need(date, "invalid date")

  local payees = list("payee", o.add.payees_file)
  local payee = select("Payee", nil, payees)
  need(payee ~= "", "payee is required")
  local note = input("Description (optional)")

  local files = await(function(done)
    report.run({ "files" }, done, { raw = true })
  end) or {}
  local contents = {}
  for _, f in ipairs(files) do
    contents[#contents + 1] = read_lines(f)
  end
  local last_to, last_from = M.last_accounts(contents, payee)

  local accounts = list("account", o.add.accounts_file)
  local to = select("Account", last_to, accounts)
  local num, commodity = input("Amount"):gsub(",", ""):match("^(%-?[%d%.]+)%s*(%a*)$")
  num = tonumber(num)
  need(num, "invalid amount")
  commodity = commodity ~= "" and commodity:upper() or config.commodity()
  need(commodity, "no commodity: type one after the amount or set the commodity option")
  local from = select("From account", last_from or state.from, accounts)
  need(to ~= "" and from ~= "", "both accounts are required")
  local tags = input("Tags (optional)")

  local path = M.target_file(date)
  need(path and vim.fn.filereadable(path) == 1, (path or "journal") .. " not found (create it and include it in the journal)")

  if o.add.accounts_file then
    for _, a in ipairs({ to, from }) do
      if not vim.tbl_contains(accounts, a) then
        declare_in(o.add.accounts_file, "account", a)
        accounts[#accounts + 1] = a
      end
    end
  end
  if o.add.payees_file and not vim.tbl_contains(payees, payee) then
    declare_in(o.add.payees_file, "payee", payee)
  end

  local block = {
    date .. " " .. payee .. (note ~= "" and " | " .. note or "") .. (tags ~= "" and "  ; " .. tags or ""),
    M.posting(to, num, commodity, o.add.width),
    M.posting(from, -num, commodity, o.add.width),
  }

  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local at = M.insert_index(lines, date)
  if at > #lines then
    table.insert(block, 1, "") -- append: blank line before
  else
    table.insert(block, "") -- insert: blank line after
  end
  vim.api.nvim_buf_set_lines(buf, at - 1, at - 1, false, block)
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("silent noautocmd write")
  end)

  save_state({ date = date, from = from })
  vim.cmd.edit(vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { at + (block[1] == "" and 1 or 0), 0 })
  vim.cmd("normal! zz")

  report.run(vim.list_extend({ "check" }, o.add.check), function(_, err)
    if err then
      vim.notify(err, vim.log.levels.ERROR, { title = "hledger check" })
    end
  end, { raw = true })
end

function M.run()
  coroutine.wrap(function()
    local ok, err = pcall(M._run)
    if not ok and err ~= "cancel" then
      vim.notify(tostring(err), vim.log.levels.ERROR, { title = "hledger add" })
    end
  end)()
end

return M
