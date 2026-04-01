local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

local config = {}

---@param cfg table
function M.setup(cfg)
  config = cfg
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

return M
