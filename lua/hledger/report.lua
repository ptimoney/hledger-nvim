-- Run hledger reports async and turn their JSON into plain Lua tables.
local config = require("hledger.config")

local M = {}

local function first_line(s)
  return (vim.split(vim.trim(s or ""), "\n")[1] or "")
end

--- One useful line from hledger's stderr. Errors with a source excerpt start
--- with "hledger: Error: <file>:<line>:"; the message is after the excerpt.
function M.error_message(stderr)
  local lines = vim.split(vim.trim(stderr or ""), "\n")
  local head = (lines[1] or ""):gsub("^hledger: Error: ", "")
  local file, lnum = head:match("^(.-):(%d+)[-:]?[%d:-]*$") -- file:12: or file:1-3: or file:12:5:
  if not file then
    return head
  end
  for i = 2, #lines do
    if lines[i] ~= "" and not lines[i]:match("^%s*%d*%s*|") then
      local para = {}
      while lines[i] and lines[i] ~= "" do -- the message paragraph
        para[#para + 1] = vim.trim(lines[i])
        i = i + 1
      end
      return ("%s:%s: %s"):format(vim.fn.fnamemodify(file, ":t"), lnum, table.concat(para, " "))
    end
  end
  return head
end

--- Run `hledger -f <journal> <args> -O json` and call cb(data, err) on the main loop.
--- With opts.raw, no -O json is added and data is the list of stdout lines.
function M.run(args, cb, opts)
  opts = opts or {}
  local journal = config.journal()
  if not journal then
    return cb(nil, "no journal found")
  end
  local cmd = vim.list_extend({ "hledger", "-f", journal }, args)
  if not opts.raw then
    vim.list_extend(cmd, { "-O", "json" })
  end
  local ok, err = pcall(vim.system, cmd, { text = true }, function(r)
    vim.schedule(function()
      if r.code ~= 0 then
        local msg = M.error_message(r.stderr)
        return cb(nil, msg ~= "" and msg or ("exit " .. r.code))
      end
      if opts.raw then
        return cb(vim.split(r.stdout, "\n", { trimempty = true }))
      end
      local dok, data = pcall(vim.json.decode, r.stdout)
      if not dok then
        return cb(nil, "bad JSON from hledger")
      end
      cb(data)
    end)
  end)
  if not ok then
    cb(nil, tostring(err):match("ENOENT") and "hledger not found" or first_line(tostring(err)))
  end
end

function M.amounts(list)
  local out = {}
  for _, a in ipairs(list or {}) do
    out[a.acommodity] = (out[a.acommodity] or 0) + a.aquantity.floatingPoint
  end
  return out
end

-- `bal -O json`: { rows, total }, row = { name, display name, indent, amounts }
function M.balances(json)
  local out = {}
  for _, row in ipairs(json[1] or {}) do
    out[#out + 1] = { account = row[1], name = row[2], indent = row[3], amounts = M.amounts(row[4]) }
  end
  return out
end

function M.total(json)
  return M.amounts(json[2])
end

-- `bal -M -O json`: { prDates, prRows, prTotals }
function M.periodic(json)
  local out = { dates = {}, rows = {}, totals = {} }
  for _, d in ipairs(json.prDates or {}) do
    out.dates[#out.dates + 1] = d[1].contents
  end
  for _, r in ipairs(json.prRows or {}) do
    local values = {}
    for i, a in ipairs(r.prrAmounts) do
      values[i] = M.amounts(a)
    end
    out.rows[#out.rows + 1] = { account = r.prrName, values = values }
  end
  for i, a in ipairs(json.prTotals and json.prTotals.prrAmounts or {}) do
    out.totals[i] = M.amounts(a)
  end
  return out
end

-- `print -O json`
function M.transactions(json)
  local out = {}
  for _, t in ipairs(json or {}) do
    local postings = {}
    for _, p in ipairs(t.tpostings) do
      postings[#postings + 1] = { account = p.paccount, amounts = M.amounts(p.pamount) }
    end
    local pos = t.tsourcepos and t.tsourcepos[1] or {}
    out[#out + 1] = {
      date = t.tdate,
      description = t.tdescription,
      postings = postings,
      file = pos.sourceName,
      line = pos.sourceLine,
    }
  end
  return out
end

return M
