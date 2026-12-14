-- Text charts and number formatting for the dashboard.
local M = {}

local blocks = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

function M.sparkline(values)
  if #values == 0 then
    return ""
  end
  local lo, hi = math.min(unpack(values)), math.max(unpack(values))
  local out = {}
  for i, v in ipairs(values) do
    out[i] = hi == lo and blocks[4] or blocks[math.floor((v - lo) / (hi - lo) * 7 + 0.5) + 1]
  end
  return table.concat(out)
end

function M.bar(value, max, width)
  if max <= 0 or value == 0 then
    return ""
  end
  return ("█"):rep(math.max(1, math.floor(width * math.abs(value) / max)))
end

function M.compact(n)
  local a = math.abs(n)
  local s
  if a >= 1e6 then
    s = ("%.1fM"):format(a / 1e6)
  elseif a >= 1e3 then
    s = ("%.1fk"):format(a / 1e3)
  else
    s = ("%d"):format(math.floor(a + 0.5))
  end
  return (n < 0 and "-" or "") .. s
end

function M.amount(n)
  local int, dec = ("%.2f"):format(math.abs(n)):match("^(%d+)(%.%d+)$")
  int = int:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return (n < 0 and "-" or "") .. int .. dec
end

function M.pct(new, old)
  if old == 0 then
    return nil
  end
  local p = math.floor((new - old) / math.abs(old) * 100 + 0.5)
  return (p >= 0 and "+" or "") .. p .. "%"
end

return M
