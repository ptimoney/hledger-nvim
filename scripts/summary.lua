-- Print the hledger overview as text with ANSI colors, for a dashboard plugin's
-- terminal section. Usage: nvim --clean --headless -l summary.lua '<options json>' [width]
-- Build the command with require("hledger.dashboard").summary_cmd(width).
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)

local ok, err = pcall(function()
  local config = require("hledger.config")
  local dash = require("hledger.dashboard")
  config.setup(vim.json.decode(_G.arg[1] or "{}"))
  local width = tonumber(_G.arg[2]) or 100
  local keys, got, n = config.options.dash.overview, {}, 0
  dash.fetch(keys, function(key)
    return dash.overview_width(key, width)
  end, function(key, panel)
    if not got[key] then
      n = n + 1
    end
    got[key] = panel
  end)
  vim.wait(20000, function()
    return n >= #keys
  end, 20)
  local lines, hls = dash.overview(got, width)
  io.write(table.concat(dash.ansi(lines, hls), "\n"), "\n")
end)
if not ok then
  io.write("hledger summary failed: " .. tostring(err) .. "\n")
end
