local M = {}

--- Check if char is a letter (a-z or A-Z)
---@param char string single character
---@return boolean
function M.is_letter(char)
  local b = char:byte()
  return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
end

--- Check if char is uppercase (A-Z)
---@param char string
---@return boolean
function M.is_upper(char)
  local b = char:byte()
  return b >= 65 and b <= 90
end

--- Check if char is lowercase (a-z)
---@param char string
---@return boolean
function M.is_lower(char)
  local b = char:byte()
  return b >= 97 and b <= 122
end

local builtin_marks = {
  ['.'] = true,
  ['^'] = true,
  ['<'] = true,
  ['>'] = true,
  ["'"] = true,
}

--- Check if char is a builtin mark
---@param char string
---@return boolean
function M.is_builtin(char)
  return builtin_marks[char] == true
end

--- Check if a buffer should be excluded based on filetype/buftype
---@param bufnr integer
---@param config table with excluded_filetypes and excluded_buftypes
---@return boolean
function M.is_excluded(bufnr, config)
  local ft = vim.bo[bufnr].filetype
  local bt = vim.bo[bufnr].buftype
  for _, excluded in ipairs(config.excluded_filetypes) do
    if ft == excluded then return true end
  end
  for _, excluded in ipairs(config.excluded_buftypes) do
    if bt == excluded then return true end
  end
  return false
end

--- Get git root for a buffer
---@param bufnr integer
---@return string|nil
function M.git_root(bufnr)
  return vim.fs.root(bufnr, '.git')
end

--- Get relative path from an absolute path and root
---@param absolute string
---@param root string
---@return string
function M.relative_path(absolute, root)
  if root:sub(-1) == '/' then
    root = root:sub(1, -2)
  end
  if absolute:sub(1, #root) == root then
    return absolute:sub(#root + 2)
  end
  return absolute
end

--- Get the text content of a specific line in a buffer
---@param bufnr integer
---@param line integer 1-indexed line number
---@return string|nil
function M.get_line_content(bufnr, line)
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local count = vim.api.nvim_buf_line_count(bufnr)
  if line < 1 or line > count then return nil end
  local lines = vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)
  return lines[1]
end

return M
