local util = require('sigil.util')

local M = {}

-- Per-buffer mark cache: { [bufnr] = { marks = {}, dirty = true } }
local cache = {}

-- Annotation storage: { [relative_path] = { [mark_char] = "text" } }
local annotations = {}

--- Reset all state (for testing)
function M.reset()
  cache = {}
  annotations = {}
end

--- Scan vim for marks in a buffer and return them
---@param bufnr integer
---@return table<string, { line: integer, col: integer, file?: string }>
local function scan_marks(bufnr)
  local marks = {}

  -- Local marks (a-z and builtins)
  for _, char in ipairs(vim.split('abcdefghijklmnopqrstuvwxyz', '')) do
    local pos = vim.api.nvim_buf_get_mark(bufnr, char)
    if pos[1] ~= 0 then
      marks[char] = { line = pos[1], col = pos[2] }
    end
  end

  -- Builtin marks
  for _, char in ipairs({ '.', '^', '<', '>', "'" }) do
    local pos = vim.api.nvim_buf_get_mark(bufnr, char)
    if pos[1] ~= 0 then
      marks[char] = { line = pos[1], col = pos[2] }
    end
  end

  -- Global marks (A-Z) — only include those pointing to this buffer
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  for _, entry in ipairs(vim.fn.getmarklist()) do
    local char = entry.mark:sub(2) -- strip leading '
    if util.is_upper(char) then
      local mark_file = vim.fn.fnamemodify(entry.file, ':p')
      if mark_file == buf_name then
        marks[char] = { line = entry.pos[2], col = entry.pos[3], file = mark_file }
      end
    end
  end

  return marks
end

--- Get marks for a buffer, using cache if clean
---@param bufnr integer
---@return table<string, { line: integer, col: integer, file?: string }>
function M.get_marks(bufnr)
  local entry = cache[bufnr]
  if entry and not entry.dirty then
    return entry.marks
  end

  local marks = scan_marks(bufnr)
  cache[bufnr] = { marks = marks, dirty = false }
  return marks
end

--- Mark a buffer's cache as dirty (will rescan on next get_marks)
---@param bufnr integer
function M.invalidate(bufnr)
  local entry = cache[bufnr]
  if entry then
    entry.dirty = true
  end
end

--- Remove a buffer from the cache entirely
---@param bufnr integer
function M.clear(bufnr)
  cache[bufnr] = nil
end

--- Get annotation text for a mark
---@param mark string mark character
---@param bufnr integer
---@param project_root string|nil
---@return string|nil
function M.get_annotation(mark, bufnr, project_root)
  if not project_root then return nil end
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  local rel = util.relative_path(buf_name, project_root)
  local file_annotations = annotations[rel]
  if not file_annotations then return nil end
  return file_annotations[mark]
end

--- Set annotation text for a mark (nil to delete)
---@param mark string mark character
---@param bufnr integer
---@param text string|nil
---@param project_root string|nil
function M.set_annotation(mark, bufnr, text, project_root)
  if not project_root then return end
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  local rel = util.relative_path(buf_name, project_root)

  if text == nil then
    if annotations[rel] then
      annotations[rel][mark] = nil
      if vim.tbl_isempty(annotations[rel]) then
        annotations[rel] = nil
      end
    end
  else
    if not annotations[rel] then
      annotations[rel] = {}
    end
    annotations[rel][mark] = text
  end
end

--- Save annotations to disk as JSON
---@param project_root string
function M.save(project_root)
  if vim.tbl_isempty(annotations) then return end

  local dir = project_root .. '/.nvim'
  vim.fn.mkdir(dir, 'p')
  local path = dir .. '/mark_annotations.json'
  local json = vim.json.encode(annotations)
  local f = io.open(path, 'w')
  if f then
    f:write(json)
    f:close()
  end
end

--- Load annotations from disk
---@param project_root string
function M.load(project_root)
  local path = project_root .. '/.nvim/mark_annotations.json'
  local f = io.open(path, 'r')
  if not f then return end
  local content = f:read('*a')
  f:close()
  if content and content ~= '' then
    local ok, data = pcall(vim.json.decode, content)
    if ok and type(data) == 'table' then
      annotations = data
    end
  end
end

--- Get the raw annotations table (for picker use)
---@return table
function M.get_annotations()
  return annotations
end

return M
