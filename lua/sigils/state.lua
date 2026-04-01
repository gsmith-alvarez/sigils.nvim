local util = require('sigils.util')

local M = {}

-- Per-buffer mark cache: { [bufnr] = { marks = {}, dirty = true } }
local cache = {}

-- Golem storage (A-Z only): { ["A"] = { file, line, note?, symbol?, content? }, ... }
local golems = {}

-- Project root for relative path computation
local project_root = nil

-- Configured path for persistence file
local persist_path = nil

--- Reset all state (for testing)
function M.reset()
  cache = {}
  golems = {}
end

--- Set the path for persistent storage
---@param path string absolute path to sigils.json
function M.set_path(path)
  persist_path = path
end

--- Set the project root for relative path computation
---@param root string absolute path to project root
function M.set_project_root(root)
  project_root = root
end

--- Get the project root
---@return string|nil
function M.get_project_root()
  return project_root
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

-- === Golem API (A-Z persistence) ===

--- Get a golem entry for a mark character
---@param char string A-Z mark character
---@return { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }|nil
function M.get_golem(char)
  return golems[char]
end

--- Set or update a golem entry
---@param char string A-Z mark character
---@param data { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }
function M.set_golem(char, data)
  golems[char] = data
end

--- Delete a golem entry
---@param char string A-Z mark character
function M.delete_golem(char)
  golems[char] = nil
end

--- Get all golem entries
---@return table<string, { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }>
function M.get_all_golems()
  return golems
end

--- Build a golem entry from a live A-Z mark in a buffer
---@param char string A-Z mark character
---@param bufnr integer buffer where the mark is set
function M.update_golem_from_mark(char, bufnr)
  if not project_root then return end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  -- Get mark position
  local pos = vim.api.nvim_buf_get_mark(bufnr, char)
  if pos[1] == 0 then return end -- mark not set

  local rel_path = util.relative_path(buf_name, project_root)
  local content = util.get_line_content(bufnr, pos[1])

  -- Preserve existing note and symbol if golem already exists
  local existing = golems[char]
  local note = existing and existing.note or nil
  local symbol = existing and existing.symbol or nil

  golems[char] = {
    file = rel_path,
    line = pos[1],
    note = note,
    symbol = symbol,
    content = content,
  }

  -- Query aerial for symbol context (graceful if not available)
  local ok_aerial, aerial_mod = pcall(require, 'sigils.aerial')
  if ok_aerial and aerial_mod.is_available() then
    local sym = aerial_mod.get_symbol(bufnr, pos[1])
    if sym then
      golems[char].symbol = sym
      -- Default note to symbol name if no note exists
      if not golems[char].note then
        golems[char].note = sym
      end
    end
  end
end

--- Restore golem marks into a buffer if its file matches any golem
---@param bufnr integer
function M.restore_golems(bufnr)
  if not project_root then return end
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  local rel_path = util.relative_path(buf_name, project_root)
  local line_count = vim.api.nvim_buf_line_count(bufnr)

  for char, golem in pairs(golems) do
    if golem.file == rel_path then
      local target_line = math.min(golem.line, line_count)
      if target_line >= 1 then
        pcall(vim.fn.setpos, "'" .. char, { bufnr, target_line, 0, 0 })
      end
    end
  end
end

-- === Annotation API (bridges both golem and volatile marks) ===

--- Get annotation for a mark
---@param mark string mark character
---@param bufnr integer (unused for A-Z, kept for API compat)
---@return string|nil
function M.get_annotation(mark, bufnr)
  if util.is_upper(mark) then
    local g = golems[mark]
    return g and g.note or nil
  end
  -- a-z marks: no persistent annotations in V2
  return nil
end

--- Set annotation for a mark
---@param mark string mark character
---@param bufnr integer (unused for A-Z, kept for API compat)
---@param text string|nil
function M.set_annotation(mark, bufnr, text)
  if util.is_upper(mark) then
    local g = golems[mark]
    if g then
      g.note = text
    end
  end
  -- a-z marks: no persistent annotations in V2
end

-- === Persistence ===

--- Save golems to disk as JSON
---@param path string|nil override path (defaults to persist_path)
function M.save(path)
  path = path or persist_path
  if not path then return end

  local dir = vim.fn.fnamemodify(path, ':h')
  vim.fn.mkdir(dir, 'p')

  local ok, json = pcall(vim.json.encode, golems)
  if not ok then return end

  local f = io.open(path, 'w')
  if f then
    f:write(json)
    f:close()
  end
end

--- Load golems from disk
---@param path string|nil override path (defaults to persist_path)
function M.load(path)
  path = path or persist_path
  if not path then return end

  local f = io.open(path, 'r')
  if not f then return end
  local content = f:read('*a')
  f:close()

  if content and content ~= '' then
    local ok, data = pcall(vim.json.decode, content)
    if ok and type(data) == 'table' then
      -- Validate schema: keys should be single uppercase chars
      -- If keys are file paths (V1 format), ignore
      for key, _ in pairs(data) do
        if type(key) == 'string' and #key == 1 and util.is_upper(key) then
          golems[key] = data[key]
        end
      end
    end
  end
end

return M
