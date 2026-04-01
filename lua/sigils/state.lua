local util = require('sigils.util')

local M = {}

-- Per-buffer mark cache: { [bufnr] = { marks = {}, dirty = true } }
local cache = {}

-- Persisted marks storage: { ["/abs/path"] = [{ char, line, col, annotation? }, ...] }
local persisted = {}

-- Configured path for persistence file (set by M.set_path)
local persist_path = nil

--- Reset all state (for testing)
function M.reset()
  cache = {}
  persisted = {}
end

--- Set the path for persistent storage (called from setup)
---@param path string absolute path to marks JSON file
function M.set_path(path)
  persist_path = path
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
---@return string|nil
function M.get_annotation(mark, bufnr)
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return nil end
  local entries = persisted[buf_name]
  if not entries then return nil end
  for _, entry in ipairs(entries) do
    if entry.char == mark then
      return entry.annotation
    end
  end
  return nil
end

--- Set annotation text for a mark (nil to delete)
---@param mark string mark character
---@param bufnr integer
---@param text string|nil
function M.set_annotation(mark, bufnr, text)
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  -- Ensure there's a slot for this file
  if not persisted[buf_name] then
    M.update_persisted(bufnr)
  end

  local entries = persisted[buf_name] or {}
  local found = false
  for _, entry in ipairs(entries) do
    if entry.char == mark then
      entry.annotation = text
      found = true
      break
    end
  end

  -- If the mark isn't in persisted yet, add an entry
  if not found and text ~= nil then
    local pos = vim.api.nvim_buf_get_mark(bufnr, mark)
    local line = pos[1] ~= 0 and pos[1] or 0
    local col = pos[1] ~= 0 and pos[2] or 0
    table.insert(entries, { char = mark, line = line, col = col, annotation = text })
  end

  persisted[buf_name] = entries
end

--- Save all persisted marks to disk as JSON
---@param path string|nil override path (defaults to persist_path)
function M.save(path)
  path = path or persist_path
  if not path then return end

  local dir = vim.fn.fnamemodify(path, ':h')
  vim.fn.mkdir(dir, 'p')

  local ok, json = pcall(vim.json.encode, persisted)
  if not ok then return end

  local f = io.open(path, 'w')
  if f then
    f:write(json)
    f:close()
  end
end

--- Load marks from disk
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
      persisted = data
    end
  end
end

--- Snapshot current live marks (with annotations) for a buffer into persisted table
---@param bufnr integer
function M.update_persisted(bufnr)
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  -- Build a lookup of existing annotations for this file
  local ann_by_char = {}
  if persisted[buf_name] then
    for _, entry in ipairs(persisted[buf_name]) do
      if entry.annotation then
        ann_by_char[entry.char] = entry.annotation
      end
    end
  end

  -- Read live marks
  local marks = M.get_marks(bufnr)
  local entries = {}
  for char, data in pairs(marks) do
    if util.is_lower(char) or util.is_upper(char) then
      local entry = { char = char, line = data.line, col = data.col }
      if ann_by_char[char] then
        entry.annotation = ann_by_char[char]
      end
      table.insert(entries, entry)
    end
  end

  -- Sort by line for human-readability of the JSON
  table.sort(entries, function(a, b) return a.line < b.line end)

  if #entries > 0 then
    persisted[buf_name] = entries
  else
    persisted[buf_name] = nil
  end
end

--- Restore persisted marks for a buffer (called on BufReadPost)
---@param bufnr integer
function M.restore(bufnr)
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  local entries = persisted[buf_name]
  if not entries then return end

  local line_count = vim.api.nvim_buf_line_count(bufnr)

  for _, entry in ipairs(entries) do
    -- Clamp to current line count to avoid out-of-range errors
    if entry.line >= 1 and entry.line <= line_count then
      if util.is_lower(entry.char) then
        pcall(vim.api.nvim_buf_set_mark, bufnr, entry.char, entry.line, entry.col, {})
      elseif util.is_upper(entry.char) then
        -- Global marks must use setpos
        pcall(vim.fn.setpos, "'" .. entry.char, { bufnr, entry.line, entry.col + 1, 0 })
      end
    end
  end

  -- Force rescan on next get_marks
  cache[bufnr] = nil
end

--- Get the raw persisted table (for picker use)
---@return table
function M.get_annotations()
  return persisted
end

return M
