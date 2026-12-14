local M = {}

-- Constants for window sizing
M.WINDOW_WIDTH_PERCENT = 0.9
M.WINDOW_HEIGHT_PERCENT = 0.8
M.LIST_WIDTH_PERCENT = 0.4
M.RESERVED_PROMPT_LINES = 5
M.PREVIEW_MAX_LINES = 100
M.FOLD_INDICATOR_WIDTH = 4

-- Helper: Set multiple window options at once
function M.set_win_options(win, options)
  for key, value in pairs(options) do
    vim.api.nvim_set_option_value(key, value, { win = win })
  end
end

-- Helper: Calculate depth from display string
function M.get_depth(display)
  local depth = 0
  
  -- Count leading spaces (groups of 4)
  local spaces = display:match("^( *)")
  depth = depth + math.floor(#spaces / 4)
  
  -- Count tree structure box-drawing characters
  -- These are multi-byte UTF-8 characters, so we can't use simple gsub
  -- Count occurrences of each tree character
  for _ in display:gmatch("├") do depth = depth + 1 end
  for _ in display:gmatch("└") do depth = depth + 1 end
  for _ in display:gmatch("│") do depth = depth + 1 end
  
  return depth
end

-- Helper: Fuzzy matching - returns match result and character positions
function M.fuzzy_match(str, pattern)
  if pattern == "" then
    return true, {}
  end
  
  local pattern_idx = 1
  local str_idx = 1
  local pattern_len = #pattern
  local str_len = #str
  local positions = {}
  
  while pattern_idx <= pattern_len and str_idx <= str_len do
    if str:sub(str_idx, str_idx):lower() == pattern:sub(pattern_idx, pattern_idx):lower() then
      table.insert(positions, str_idx - 1) -- 0-indexed for nvim highlight
      pattern_idx = pattern_idx + 1
    end
    str_idx = str_idx + 1
  end
  
  return pattern_idx > pattern_len, positions
end

--- Change a file through its buffer, so an open buffer never gets out of sync.
--- `fn(lines) -> lines`. Returns true, or false and a message. Refuses when the
--- file is open with unsaved changes, so neither those nor the update are lost.
function M.update_file(path, fn)
  if vim.fn.filereadable(path) ~= 1 then
    return false, path .. " not found"
  end
  local buf = vim.fn.bufnr(path)
  if buf > 0 and vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
    return false, vim.fn.fnamemodify(path, ":t") .. " has unsaved changes; save it first"
  end
  local loaded = buf > 0 and vim.api.nvim_buf_is_loaded(buf)
  buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, fn(vim.api.nvim_buf_get_lines(buf, 0, -1, false)))
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("silent noautocmd write")
  end)
  if not loaded then
    vim.api.nvim_buf_delete(buf, { unload = true })
  end
  return true
end

-- Helper: Detect filetype for preview
function M.detect_filetype(path)
  local ft = vim.filetype.match({ filename = path })
  if not ft and (path:match("%.journal$") or path:match("%.hledger$")) then
    ft = "hledger"
  end
  return ft
end

return M
