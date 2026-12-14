-- :HledgerDash — a floating window with tabs of report panels, filled async.
-- Also builds the overview text for the summary command (scripts/summary.lua).
local config = require("hledger.config")
local panels = require("hledger.panels")
local report = require("hledger.report")

local M = {}

local ns = vim.api.nvim_create_namespace("hledger_dashboard")
local dw = vim.fn.strdisplaywidth

local function pad(s, width)
  return s .. (" "):rep(math.max(0, width - dw(s)))
end

-- Border segment: " Title ────" exactly `width` wide.
local function segment(title, width)
  local t = " " .. title .. " "
  if dw(t) > width then
    t = vim.fn.strcharpart(t, 0, width)
  end
  return t .. ("─"):rep(width - dw(t))
end

--- Lay out panels in boxes. Panel order: the first is full width, the rest go
--- in pairs when width >= 100. Returns lines, highlights (1-based line, 0-based
--- byte cols) and jump targets { [lnum] = { {col_start, col_end, file, line} } }.
function M.layout(list, width, two_from)
  local two = width >= (two_from or 100)
  local rows = { { list[1] } }
  local i = 2
  while i <= #list do
    if two and list[i + 1] then
      rows[#rows + 1] = { list[i], list[i + 1] }
      i = i + 2
    else
      rows[#rows + 1] = { list[i] }
      i = i + 1
    end
  end

  local lw = math.floor((width - 7) / 2) -- left column content width
  local rw = width - 7 - lw
  local lines, hls, targets = {}, {}, {}
  local prev_split = false

  for r, row in ipairs(rows) do
    local split = #row == 2
    -- header line
    local first = r == 1
    local left_c, right_c = first and "╭" or "├", first and "╮" or "┤"
    local header, title_cols
    if split then
      local joint = prev_split and "┼" or "┬"
      local s1, s2 = segment(row[1].title, lw + 2), segment(row[2].title, rw + 2)
      header = left_c .. s1 .. joint .. s2 .. right_c
      title_cols = {
        { #left_c + 1, #left_c + 1 + #row[1].title },
        { #left_c + #s1 + #joint + 1, #left_c + #s1 + #joint + 1 + #row[2].title },
      }
    else
      local seg = segment(row[1].title, width - 2)
      if prev_split then
        -- close the column divider of the previous row
        local pos = lw + 3 -- display column of the divider (0-based)
        local chars = vim.fn.split(seg, "\\zs")
        if chars[pos] == "─" then
          chars[pos] = "┴"
        end
        seg = table.concat(chars)
      end
      header = left_c .. seg .. right_c
      title_cols = { { #left_c + 1, #left_c + 1 + #row[1].title } }
    end
    lines[#lines + 1] = header
    for _, c in ipairs(title_cols) do
      hls[#hls + 1] = { line = #lines, col_start = c[1], col_end = c[2], group = "Title" }
    end

    -- content lines
    local height = 0
    for _, p in ipairs(row) do
      height = math.max(height, #p.lines)
    end
    for k = 1, height do
      local parts = split and { { row[1], lw }, { row[2], rw } } or { { row[1], width - 4 } }
      local line = "│ "
      for n, part in ipairs(parts) do
        local p, w = part[1], part[2]
        local text = p.lines[k] or ""
        if dw(text) > w then
          text = vim.fn.strcharpart(text, 0, w)
        end
        local start = #line
        for _, h in ipairs(p.hl or {}) do
          if h.line == k then
            hls[#hls + 1] = { line = #lines + 1, col_start = start + h.col_start, col_end = start + math.min(h.col_end, #text), group = h.group }
          end
        end
        if p.targets and p.targets[k] then
          local lnum = #lines + 1
          targets[lnum] = targets[lnum] or {}
          table.insert(targets[lnum], { col_start = start, col_end = start + #text, file = p.targets[k].file, line = p.targets[k].line })
        end
        line = line .. pad(text, w) .. (n < #parts and " │ " or " │")
      end
      lines[#lines + 1] = line
    end
    prev_split = split
  end

  -- bottom border
  if prev_split then
    lines[#lines + 1] = "╰" .. ("─"):rep(lw + 2) .. "┴" .. ("─"):rep(rw + 2) .. "╯"
  else
    lines[#lines + 1] = "╰" .. ("─"):rep(width - 2) .. "╯"
  end
  return lines, hls, targets
end

-- Data -----------------------------------------------------------------------

local TITLES = {
  overview = "Overview",
  networth = "Net worth",
  cashflow = "Cashflow",
  balances = "Balances",
  balances_tree = "Balances",
  holdings = "Holdings",
  upcoming = "Upcoming",
  spending = "Top spending",
  recent = "Recent",
}

-- gen: id of the newest fetch; builders: key -> function(width) -> panel, from fetched data
local data = { gen = 0, builders = {} }

local function loading(key)
  return { title = TITLES[key] or key, lines = { "loading…" }, hl = {} }
end

local function month_start(months_back)
  local t = os.date("*t")
  return os.date("%Y-%m-%d", os.time({ year = t.year, month = t.month - months_back, day = 1, hour = 12 }))
end

--- Panel `key` built for `width`, or a loading panel.
function M.panel(key, width)
  local build = data.builders[key]
  return build and build(width) or loading(key)
end

--- Rebuild every fetched panel without running hledger. Returns { [key] = panel }.
function M.rebuild(width)
  local out = {}
  for key in pairs(data.builders) do
    out[key] = M.panel(key, width or 80)
  end
  return out
end

--- Run the hledger calls for `keys`. on_panel(key, panel) gets each panel built
--- for width_fn(key). Results of an older fetch are dropped.
function M.fetch(keys, width_fn, on_panel)
  data.gen = data.gen + 1
  data.builders = {}
  local gen = data.gen
  local o = config.options
  local d, roots, c = o.dash, o.roots, config.commodity()
  local want = {}
  for _, k in ipairs(keys) do
    want[k] = true
  end

  local function set(key, build)
    return function(result, err)
      if gen ~= data.gen then
        return -- result of an older fetch
      end
      data.builders[key] = function(width)
        if err then
          return { title = TITLES[key], lines = { "hledger failed: " .. err }, hl = { { line = 1, col_start = 0, col_end = 14, group = "DiagnosticError" } } }
        end
        local ok, p = pcall(build, result, width)
        return ok and p or { title = TITLES[key], lines = { "error: " .. tostring(p) }, hl = {} }
      end
      on_panel(key, M.panel(key, width_fn(key)))
    end
  end

  if not c then
    for k in pairs(want) do
      set(k)(nil, "no commodity: set the commodity option or add a commodity directive")
    end
    return
  end
  local begin = month_start(d.months - 1)
  local function bal(query, ...)
    return vim.list_extend(vim.list_extend({ "bal" }, config.args(query)), { ... })
  end

  if want.networth then
    report.run(bal(roots.assets .. " " .. roots.liabilities, "--value=end," .. c, "--infer-market-prices", "-M", "-H", "-b", begin, "--depth", "1", "-N"),
      set("networth", function(j, w)
        return panels.networth(report.periodic(j), c, w)
      end))
  end
  if want.cashflow then
    report.run(bal(roots.income .. " " .. roots.expenses, "--value=then," .. c, "--infer-market-prices", "-M", "-b", begin, "--depth", "1", "-N"),
      set("cashflow", function(j, w)
        local p = panels.cashflow(report.periodic(j), c, w)
        p.title = ("Cashflow (%d mo)"):format(#j.prDates)
        return p
      end))
  end
  if want.balances then
    report.run(bal(d.balances.query, "-X", c, "--tree", "--depth", tostring(d.balances.depth)),
      set("balances", function(j, w)
        return panels.balances(report.balances(j), report.total(j), w)
      end))
  end
  if want.balances_tree then -- whole tree, for the balances tab
    report.run(bal(d.balances.query, "-X", c, "--tree"),
      set("balances_tree", function(j, w)
        return panels.balances(report.balances(j), report.total(j), w)
      end))
  end
  if want.holdings then
    report.run(bal(d.holdings, "-N"), function(j, err)
      if err then
        return set("holdings")(nil, err)
      end
      -- cost per commodity in the main commodity, for the gain columns (optional)
      report.run(bal(d.holdings, "-B", "--pivot=comm", "--value=then," .. c, "-N"), function(cj)
        local costs = {}
        for _, r in ipairs(cj and report.balances(cj) or {}) do
          costs[r.account] = r.amounts[c]
        end
        report.run({ "prices" }, set("holdings", function(lines, w)
          return panels.holdings(report.balances(j), require("hledger.prices").history(lines), c, w, nil, costs)
        end), { raw = true })
      end)
    end)
  end
  if want.upcoming then
    local today = os.date("%Y-%m-%d")
    local until_ = os.date("%Y-%m-%d", os.time() + (d.upcoming_days + 1) * 86400)
    report.run({ "print", "--forecast=" .. today .. ".." .. until_, "tag:_generated-transaction" },
      set("upcoming", function(j, w)
        local p = panels.upcoming(report.transactions(j), w)
        p.title = ("Upcoming (%d days)"):format(d.upcoming_days)
        return p
      end))
  end
  if want.spending then
    report.run(bal(roots.expenses, "--depth", "2", "-N", "-p", "last month"), function(last, err)
      if err then
        return set("spending")(nil, err)
      end
      report.run(bal(roots.expenses, "--depth", "2", "-N", "-p", "this month"), set("spending", function(this, w)
        local p = panels.spending(report.balances(this), report.balances(last), c, w)
        p.title = "Top spending (" .. os.date("%b") .. ")"
        return p
      end))
    end)
  end
  if want.recent then
    report.run({ "print", "-b", month_start(2) }, set("recent", function(j, w)
      return panels.recent(report.transactions(j), d.recent, w)
    end))
  end
end

-- Overview ---------------------------------------------------------------------

local OVERVIEW_TWO = 60 -- the overview uses two columns from this width (it must stay small)

--- Content width of each overview panel when laid out at `width`. Same rule as
--- layout(): the first panel is full width, the rest go in pairs; a panel
--- without a partner is full width.
function M.overview_width(key, width)
  local keys = config.options.dash.overview
  local i = 1
  for n, k in ipairs(keys) do
    if k == key then
      i = n
    end
  end
  local lw = math.floor((width - 7) / 2)
  if width < OVERVIEW_TWO or i == 1 or config.options.dash.overview_columns == 1 then
    return width - 4
  end
  local left = i % 2 == 0
  if left and not keys[i + 1] then
    return width - 4
  end
  return left and lw or width - 7 - lw
end

--- Lay out the overview panels (options.dash.overview). Holdings are cut to holdings_top.
function M.overview(by_key, width)
  local list = {}
  for i, key in ipairs(config.options.dash.overview) do
    local p = by_key[key] or loading(key)
    if key == "holdings" and #p.lines > config.options.dash.holdings_top then
      local top = config.options.dash.holdings_top
      p = vim.tbl_extend("force", p, {
        title = "Top holdings",
        lines = vim.list_slice(p.lines, 1, top),
        hl = vim.tbl_filter(function(h)
          return h.line <= top
        end, p.hl),
      })
    end
    list[i] = p
  end
  return M.layout(list, width, config.options.dash.overview_columns == 1 and math.huge or OVERVIEW_TWO)
end

-- Summary command ------------------------------------------------------------

local ANSI = { Title = "1", Comment = "2", DiagnosticOk = "32", DiagnosticError = "31" }

--- Wrap highlight ranges in ANSI escape codes. Overlapping ranges: the first wins.
function M.ansi(lines, hls)
  local by_line = {}
  for _, h in ipairs(hls) do
    if ANSI[h.group] then
      by_line[h.line] = by_line[h.line] or {}
      local list, overlaps = by_line[h.line], false
      for _, o in ipairs(list) do
        overlaps = overlaps or (h.col_start < o.col_end and o.col_start < h.col_end)
      end
      if not overlaps then
        table.insert(list, h)
      end
    end
  end
  local out = {}
  for i, l in ipairs(lines) do
    local list = by_line[i] or {}
    table.sort(list, function(a, b)
      return a.col_start > b.col_start -- right to left keeps byte offsets valid
    end)
    for _, h in ipairs(list) do
      l = l:sub(1, h.col_start) .. "\27[" .. ANSI[h.group] .. "m" .. l:sub(h.col_start + 1, h.col_end) .. "\27[0m" .. l:sub(h.col_end + 1)
    end
    out[i] = l
  end
  return out
end

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")

local function plain(t)
  if type(t) ~= "table" then
    return type(t) ~= "function" and t or nil
  end
  local out = {}
  for k, v in pairs(t) do
    out[k] = plain(v)
  end
  return out
end

--- Shell command that prints the overview (for a dashboard plugin's terminal section).
function M.summary_cmd(width)
  local opts = plain(config.options)
  opts.journal = config.journal()
  return ("nvim --clean --headless -l %s %s %d"):format(
    vim.fn.shellescape(root .. "/scripts/summary.lua"),
    vim.fn.shellescape(vim.json.encode(opts)),
    width or 100
  )
end

-- Float ------------------------------------------------------------------------

local ui = { buf = nil, win = nil, tab = 1, targets = {} }

-- Tabs that show other data than their name: the balances tab shows the whole tree.
local TAB_DATA = { balances = "balances_tree" }

local function label(key)
  return TITLES[key] or key
end

--- Tab bar: " Overview(1)  Balances(2) …"; wraps when wider than `width`.
--- Returns lines and highlights (line, 0-based byte cols).
function M.tabbar(tabs, active, width)
  local lines, hls, cur = {}, {}, " "
  for i, key in ipairs(tabs) do
    local item = (" %s(%d) "):format(label(key), i)
    if dw(cur) + dw(item) > width and cur ~= " " then
      lines[#lines + 1] = cur
      cur = " "
    end
    hls[#hls + 1] = { line = #lines + 1, col_start = #cur, col_end = #cur + #item, group = i == active and "TabLineSel" or "TabLine" }
    cur = cur .. item .. " "
  end
  lines[#lines + 1] = cur
  return lines[1], hls, lines
end

local function is_open()
  return ui.win and vim.api.nvim_win_is_valid(ui.win)
end

local function win_config()
  local width = math.min(120, math.floor(vim.o.columns * 0.85))
  local height = math.max(10, math.floor((vim.o.lines - 2) * 0.8))
  return {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    border = "rounded",
    title = " hledger ",
    title_pos = "center",
    style = "minimal",
  }
end


local function render()
  if not is_open() then
    return
  end
  local width = vim.api.nvim_win_get_width(ui.win)
  local tabs = config.options.dash.tabs
  local _, tab_hls, tab_lines = M.tabbar(tabs, ui.tab, width)
  local lines, hls = vim.list_slice(tab_lines), vim.list_slice(tab_hls)
  lines[#lines + 1] = ""
  local offset = #lines
  local key = tabs[ui.tab]
  ui.targets = {}
  if key == "overview" then
    local w = width - 2
    local by_key = {}
    for _, k in ipairs(config.options.dash.overview) do
      by_key[k] = data.builders[k] and M.panel(k, M.overview_width(k, w)) or nil
    end
    local l, h, t = M.overview(by_key, w)
    for i, s in ipairs(l) do
      lines[offset + i] = " " .. s
    end
    for _, x in ipairs(h) do
      hls[#hls + 1] = { line = offset + x.line, col_start = x.col_start + 1, col_end = x.col_end + 1, group = x.group }
    end
    for lnum, list in pairs(t) do
      ui.targets[offset + lnum] = list
    end
  else
    local p = M.panel(TAB_DATA[key] or key, width - 4)
    lines[#lines + 1] = "  " .. p.title
    hls[#hls + 1] = { line = #lines, col_start = 2, col_end = 2 + #p.title, group = "Title" }
    offset = #lines
    for i, s in ipairs(p.lines) do
      lines[offset + i] = "  " .. s
      if p.targets and p.targets[i] then
        ui.targets[offset + i] = { vim.tbl_extend("force", p.targets[i], { col_start = 0, col_end = #lines[offset + i] }) }
      end
    end
    for _, x in ipairs(p.hl or {}) do
      hls[#hls + 1] = { line = offset + x.line, col_start = x.col_start + 2, col_end = x.col_end + 2, group = x.group }
    end
  end
  lines[#lines + 1] = ""
  local footer = (" <Tab> next  1-%d tab  r refresh  a add  p prices  <CR> open  q close"):format(math.min(9, #tabs))
  lines[#lines + 1] = footer
  hls[#hls + 1] = { line = #lines, col_start = 0, col_end = #footer, group = "Comment" }

  vim.bo[ui.buf].modifiable = true
  vim.api.nvim_buf_set_lines(ui.buf, 0, -1, false, lines)
  vim.bo[ui.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(ui.buf, ns, 0, -1)
  for _, h in ipairs(hls) do
    pcall(vim.api.nvim_buf_set_extmark, ui.buf, ns, h.line - 1, h.col_start, { end_col = h.col_end, hl_group = h.group })
  end
end

local function needed_keys()
  local seen, keys = {}, {}
  local function add(k)
    if not seen[k] then
      seen[k] = true
      keys[#keys + 1] = k
    end
  end
  for _, t in ipairs(config.options.dash.tabs) do
    if t == "overview" then
      vim.tbl_map(add, config.options.dash.overview)
    else
      add(TAB_DATA[t] or t)
    end
  end
  return keys
end

local function refresh()
  M.fetch(needed_keys(), function()
    return 80
  end, function()
    render()
  end)
  render()
end

function M.close()
  if is_open() then
    vim.api.nvim_win_close(ui.win, true)
  end
  ui.win = nil
end

local function jump()
  local pos = vim.api.nvim_win_get_cursor(0)
  for _, t in ipairs(ui.targets[pos[1]] or {}) do
    if pos[2] >= t.col_start and pos[2] < t.col_end and t.file then
      M.close()
      vim.cmd(("edit +%d %s"):format(t.line, vim.fn.fnameescape(t.file)))
      vim.cmd("normal! zz")
      return
    end
  end
end

local function goto_tab(i)
  local n = #config.options.dash.tabs
  ui.tab = ((i - 1) % n) + 1
  render()
  pcall(vim.api.nvim_win_set_cursor, ui.win, { 1, 0 })
end

function M.open()
  if is_open() then
    return vim.api.nvim_set_current_win(ui.win)
  end
  if not config.journal() then
    return vim.notify("no journal found (set journal or $LEDGER_FILE)", vim.log.levels.ERROR, { title = "hledger" })
  end
  if ui.tab > #config.options.dash.tabs then
    ui.tab = 1
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "hledgerdash"
  ui.buf = buf
  ui.win = vim.api.nvim_open_win(buf, true, win_config())
  vim.wo[ui.win].wrap = false
  vim.wo[ui.win].cursorline = false

  local function map(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true })
  end
  for i = 1, math.min(9, #config.options.dash.tabs) do
    map(tostring(i), function()
      goto_tab(i)
    end)
  end
  map("<Tab>", function()
    goto_tab(ui.tab + 1)
  end)
  map("<S-Tab>", function()
    goto_tab(ui.tab - 1)
  end)
  map("r", refresh)
  map("a", function()
    M.close()
    require("hledger.add").run()
  end)
  map("p", function()
    require("hledger.prices").run(function()
      if is_open() then
        refresh()
      end
    end)
  end)
  map("<CR>", jump)
  map("q", M.close)
  map("<Esc>", M.close)

  local group = vim.api.nvim_create_augroup("hledger_dash", { clear = true })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      if is_open() then
        vim.api.nvim_win_set_config(ui.win, win_config())
        render()
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    callback = function()
      ui.win = nil
      vim.api.nvim_clear_autocmds({ group = group })
    end,
  })
  refresh()
end

return M
