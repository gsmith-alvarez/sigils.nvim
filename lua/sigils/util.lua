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

local root_cache = {}

--- Get git root for a buffer
---@param bufnr integer
---@return string|nil
function M.git_root(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' then
    return vim.fs.root(vim.fn.getcwd(), '.git')
  end
  local dir = vim.fn.fnamemodify(name, ':p:h')
  if root_cache[dir] then
    return root_cache[dir]
  end
  local root = vim.fs.root(bufnr, '.git')
  root_cache[dir] = root
  return root
end

--- Check if a path is under an explicit project root
---@param bufnr integer
---@param explicit_roots table list of absolute paths
---@return string|nil root path if found
function M.explicit_root(bufnr, explicit_roots)
  if not explicit_roots or #explicit_roots == 0 then
    return nil
  end

  local buf_path = vim.api.nvim_buf_get_name(bufnr)
  
  -- If buffer has no filename, check from current working directory
  if buf_path == '' then
    buf_path = vim.fn.getcwd()
  end

  buf_path = vim.fn.fnamemodify(buf_path, ':p')

  for _, root in ipairs(explicit_roots) do
    local root_expanded = vim.fn.fnamemodify(root, ':p')
    if root_expanded:sub(-1) ~= '/' then
      root_expanded = root_expanded .. '/'
    end
    if buf_path:sub(1, #root_expanded) == root_expanded then
      return root_expanded:sub(1, -2)
    end
  end

  return nil
end

--- Find project root by scanning for marker files/directories
---@param bufnr integer
---@param markers table list of file/directory names to search for
---@return string|nil root path if found
function M.marker_root(bufnr, markers)
  if not markers or #markers == 0 then
    return nil
  end

  local buf_path = vim.api.nvim_buf_get_name(bufnr)
  
  -- If buffer has no filename, check from current working directory
  if buf_path == '' then
    buf_path = vim.fn.getcwd()
  end

  buf_path = vim.fn.fnamemodify(buf_path, ':p')
  local dir = vim.fn.fnamemodify(buf_path, ':h')

  local max_iterations = 20
  local iterations = 0

  while dir ~= '/' and iterations < max_iterations do
    for _, marker in ipairs(markers) do
      local candidate = dir .. '/' .. marker
      if vim.fn.isdirectory(candidate) == 1 or vim.fn.filereadable(candidate) == 1 then
        return dir
      end
    end
    dir = vim.fn.fnamemodify(dir, ':h')
    iterations = iterations + 1
  end

  return nil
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

--- Search for a specific line content within a radius around a starting line.
---@param bufnr integer
---@param content string
---@param start_line integer
---@param radius integer
---@return integer|nil line_number 1-indexed
function M.find_line_by_content(bufnr, content, start_line, radius)
  if not vim.api.nvim_buf_is_valid(bufnr) or not content or content == '' then
    return nil
  end

  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local min_line = math.max(1, start_line - radius)
  local max_line = math.min(line_count, start_line + radius)

  -- Get all lines in the range
  local lines = vim.api.nvim_buf_get_lines(bufnr, min_line - 1, max_line, false)

  -- Search outward from start_line
  -- local_start is the index in the 'lines' table corresponding to start_line
  local local_start = start_line - min_line + 1

  -- Check start_line first
  if lines[local_start] == content then
    return start_line
  end

  -- Search neighbors
  for i = 1, radius do
    -- check line above
    local up_idx = local_start - i
    if up_idx >= 1 and lines[up_idx] == content then
      return min_line + up_idx - 1
    end

    -- check line below
    local down_idx = local_start + i
    if down_idx <= #lines and lines[down_idx] == content then
      return min_line + down_idx - 1
    end
  end

  return nil
end

return M
