local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

local config = {}
local pinned_index = 0

---@param cfg table
function M.setup(cfg)
  config = cfg
  pinned_index = 0
end

--- Jump to next mark below cursor in buffer
---@param bufnr integer
function M.next(bufnr)
  local marks = state.get_marks(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  local sorted = {}
  for char, data in pairs(marks) do
    if util.is_letter(char) then
      table.insert(sorted, { line = data.line, col = data.col })
    end
  end
  table.sort(sorted, function(a, b) return a.line < b.line end)

  if #sorted == 0 then return end

  for _, m in ipairs(sorted) do
    if m.line > cur_line then
      vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      return
    end
  end

  if config.cyclic then
    vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
  end
end

--- Jump to previous mark above cursor in buffer
---@param bufnr integer
function M.prev(bufnr)
  local marks = state.get_marks(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  local sorted = {}
  for char, data in pairs(marks) do
    if util.is_letter(char) then
      table.insert(sorted, { line = data.line, col = data.col })
    end
  end
  table.sort(sorted, function(a, b) return a.line > b.line end)

  if #sorted == 0 then return end

  for _, m in ipairs(sorted) do
    if m.line < cur_line then
      vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      return
    end
  end

  if config.cyclic then
    vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
  end
end

--- Smart jump to an A-Z mark via sigil state with stale detection
---@param char string A-Z mark character
---@return { jumped: boolean, stale: boolean }
function M.smart_jump(char)
  local sigil = state.get_sigil(char)
  if not sigil then
    -- Fallback to native mark jump
    pcall(vim.cmd, "normal! '" .. char)
    return { jumped = true, stale = false }
  end

  local root = state.get_project_root()
  local abs_path = root and (root .. '/' .. sigil.file) or sigil.file

  -- Open the file if not already current
  local cur_buf_name = vim.api.nvim_buf_get_name(0)
  if vim.fn.fnamemodify(cur_buf_name, ':p') ~= vim.fn.fnamemodify(abs_path, ':p') then
    vim.cmd('edit ' .. vim.fn.fnameescape(abs_path))
  end

  -- Jump to the line
  local bufnr = vim.api.nvim_get_current_buf()
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local target_line = math.min(sigil.line, line_count)
  if target_line >= 1 then
    vim.api.nvim_win_set_cursor(0, { target_line, 0 })
  end

  -- Check staleness
  local stale = false
  if sigil.content then
    local current_content = util.get_line_content(bufnr, target_line)
    if current_content ~= sigil.content then
      stale = true
    end
  end

  return { jumped = true, stale = stale }
end

local function jump_pinned(step)
  local files = state.get_pinned_files()
  if #files == 0 then
    return false
  end

  if pinned_index <= 0 or pinned_index > #files then
    local cur = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':p')
    for i, path in ipairs(files) do
      if path == cur then
        pinned_index = i
        break
      end
    end
    if pinned_index <= 0 or pinned_index > #files then
      pinned_index = 1
    end
  end

  pinned_index = pinned_index + step
  if pinned_index > #files then
    pinned_index = config.cyclic and 1 or #files
  elseif pinned_index < 1 then
    pinned_index = config.cyclic and #files or 1
  end

  local target = files[pinned_index]
  if target and target ~= '' then
    vim.cmd('edit ' .. vim.fn.fnameescape(target))
    return true
  end
  return false
end

function M.next_pinned()
  return jump_pinned(1)
end

function M.prev_pinned()
  return jump_pinned(-1)
end

return M
