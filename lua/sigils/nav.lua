local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

local config = {}

---@param cfg table
function M.setup(cfg)
  config = cfg
end

local function sorted_buffer_marks(bufnr, descending)
  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)
  local sorted = {}
  for char, data in pairs(marks) do
    if util.is_letter(char) then
      table.insert(sorted, { line = data.line, col = data.col })
    end
  end
  table.sort(sorted, function(a, b)
    if descending then
      return a.line > b.line
    end
    return a.line < b.line
  end)
  return sorted
end

local function loaded_marked_buffers()
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= '' and #sorted_buffer_marks(b, false) > 0 then
        table.insert(out, b)
      end
    end
  end
  table.sort(out, function(a, b) return a < b end)
  return out
end

local function next_marked_buffer(cur_buf, step)
  local buffers = loaded_marked_buffers()
  if #buffers == 0 then
    return nil
  end

  local idx = nil
  for i, b in ipairs(buffers) do
    if b == cur_buf then
      idx = i
      break
    end
  end
  if not idx then
    return buffers[1]
  end

  local i = idx + step
  if i > #buffers then
    if not config.cyclic then
      return nil
    end
    i = 1
  elseif i < 1 then
    if not config.cyclic then
      return nil
    end
    i = #buffers
  end
  return buffers[i]
end

--- Jump to next mark below cursor, then across loaded marked buffers
---@param bufnr integer
function M.next(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  local sorted = sorted_buffer_marks(bufnr, false)

  for _, m in ipairs(sorted) do
    if m.line > cur_line then
      vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      return
    end
  end

  local target_buf = next_marked_buffer(bufnr, 1)
  if target_buf and target_buf ~= bufnr then
    vim.api.nvim_set_current_buf(target_buf)
    local target_marks = sorted_buffer_marks(target_buf, false)
    if #target_marks > 0 then
      vim.api.nvim_win_set_cursor(0, { target_marks[1].line, target_marks[1].col })
    end
    return
  end

  if config.cyclic and #sorted > 0 then
    vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
  end
end

--- Jump to previous mark above cursor, then across loaded marked buffers
---@param bufnr integer
function M.prev(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  local sorted = sorted_buffer_marks(bufnr, true)

  for _, m in ipairs(sorted) do
    if m.line < cur_line then
      vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      return
    end
  end

  local target_buf = next_marked_buffer(bufnr, -1)
  if target_buf and target_buf ~= bufnr then
    vim.api.nvim_set_current_buf(target_buf)
    local target_marks = sorted_buffer_marks(target_buf, true)
    if #target_marks > 0 then
      vim.api.nvim_win_set_cursor(0, { target_marks[1].line, target_marks[1].col })
    end
    return
  end

  if config.cyclic and #sorted > 0 then
    vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
  end
end

--- Jump to a local mark (a-z) in the current buffer only.
--- This intentionally never opens/switches buffers.
---@param char string
---@param bufnr integer
---@return boolean jumped
function M.jump_local(char, bufnr)
  if not util.is_lower(char) then
    return false
  end

  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)
  local mark = marks[char]
  if not mark then
    return false
  end

  vim.api.nvim_win_set_cursor(0, { mark.line, mark.col })
  return true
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
  local abs_path = sigil.file
  if not vim.startswith(abs_path, '/') then
    abs_path = root and (root .. '/' .. abs_path) or abs_path
  end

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

return M
