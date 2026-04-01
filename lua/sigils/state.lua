local util = require('sigils.util')

local M = {}

-- Per-buffer mark cache: { [bufnr] = { marks = {}, dirty = true } }
local cache = {}

-- Sigil storage (A-Z only): { ["A"] = { file, line, note?, symbol?, content? }, ... }
local sigils = {}
-- Local annotations (a-z only), persisted per project:
-- { ["<path-or-buf>::a"] = "note" }
local local_annotations = {}
-- Pinned file collection (ordered absolute paths)
local pinned_files = {}

-- Project root for relative path computation
local project_root = nil

-- Configured path for persistence file
local persist_path = nil

local function local_annotation_key(mark, bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return 'buf:0::' .. mark
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name and name ~= '' then
    return vim.fn.fnamemodify(name, ':p') .. '::' .. mark
  end
  return 'buf:' .. tostring(bufnr) .. '::' .. mark
end

--- Reset all state (for testing)
function M.reset()
  cache = {}
  sigils = {}
  local_annotations = {}
  pinned_files = {}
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

local function normalize_path(path)
  if not path or path == '' then
    return nil
  end
  return vim.fn.fnamemodify(path, ':p')
end

--- Toggle file in pinned collection
---@param path string
---@return boolean pinned true when added, false when removed
function M.toggle_pinned_file(path)
  local normalized = normalize_path(path)
  if not normalized then
    return false
  end

  for i, entry in ipairs(pinned_files) do
    if entry == normalized then
      table.remove(pinned_files, i)
      return false
    end
  end

  table.insert(pinned_files, normalized)
  return true
end

--- Check if file is pinned
---@param path string
---@return boolean
function M.is_pinned_file(path)
  local normalized = normalize_path(path)
  if not normalized then
    return false
  end
  for _, entry in ipairs(pinned_files) do
    if entry == normalized then
      return true
    end
  end
  return false
end

--- Get pinned files in order
---@return string[]
function M.get_pinned_files()
  local out = {}
  for _, path in ipairs(pinned_files) do
    table.insert(out, path)
  end
  return out
end

-- === Sigil API (A-Z persistence) ===

--- Get a sigil entry for a mark character
---@param char string A-Z mark character
---@return { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }|nil
function M.get_sigil(char)
  return sigils[char]
end

--- Set or update a sigil entry
---@param char string A-Z mark character
---@param data { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }
function M.set_sigil(char, data)
  sigils[char] = data
end

--- Delete a sigil entry
---@param char string A-Z mark character
function M.delete_sigil(char)
  sigils[char] = nil
end

--- Get all sigil entries
---@return table<string, { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }>
function M.get_all_sigils()
  return sigils
end

--- Build a sigil entry from a live A-Z mark in a buffer
---@param char string A-Z mark character
---@param bufnr integer buffer where the mark is set
function M.update_sigil_from_mark(char, bufnr)
  if not project_root then return end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  -- Get mark position
  local pos = vim.api.nvim_buf_get_mark(bufnr, char)
  if pos[1] == 0 then return end -- mark not set

  local rel_path = util.relative_path(buf_name, project_root)
  local content = util.get_line_content(bufnr, pos[1])

  -- Preserve existing note and symbol if sigil already exists
  local existing = sigils[char]
  local note = existing and existing.note or nil
  local symbol = existing and existing.symbol or nil

  sigils[char] = {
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
      sigils[char].symbol = sym
      -- Default note to symbol name if no note exists
      if not sigils[char].note then
        sigils[char].note = sym
      end
    end
  end
end

--- Restore sigil marks into a buffer if its file matches any sigil
---@param bufnr integer
function M.restore_sigils(bufnr)
  if not project_root then return end
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  local rel_path = util.relative_path(buf_name, project_root)
  local line_count = vim.api.nvim_buf_line_count(bufnr)

  for char, sigil in pairs(sigils) do
    if sigil.file == rel_path then
      local target_line = math.min(sigil.line, line_count)
      if target_line >= 1 then
        pcall(vim.fn.setpos, "'" .. char, { bufnr, target_line, 0, 0 })
      end
    end
  end
end

-- === Annotation API (bridges both sigil and volatile marks) ===

--- Get annotation for a mark
---@param mark string mark character
---@param bufnr integer (unused for A-Z, kept for API compat)
---@return string|nil
function M.get_annotation(mark, bufnr)
  if util.is_upper(mark) then
    local g = sigils[mark]
    return g and g.note or nil
  end
  if util.is_lower(mark) then
    return local_annotations[local_annotation_key(mark, bufnr)]
  end
  return nil
end

--- Set annotation for a mark
---@param mark string mark character
---@param bufnr integer (unused for A-Z, kept for API compat)
---@param text string|nil
function M.set_annotation(mark, bufnr, text)
  if util.is_upper(mark) then
    local g = sigils[mark]
    if g then
      g.note = text
    end
    return
  end
  if util.is_lower(mark) then
    local key = local_annotation_key(mark, bufnr)
    local_annotations[key] = text
  end
end

--- Delete annotation for a mark
---@param mark string
---@param bufnr integer
function M.delete_annotation(mark, bufnr)
  if util.is_upper(mark) then
    local g = sigils[mark]
    if g then
      g.note = nil
    end
    return
  end
  if util.is_lower(mark) then
    local_annotations[local_annotation_key(mark, bufnr)] = nil
  end
end

-- === Persistence ===

--- Save sigils and local annotations to disk as JSON
---@param path string|nil override path (defaults to persist_path)
function M.save(path)
  path = path or persist_path
  if not path then return end

  local dir = vim.fn.fnamemodify(path, ':h')
  vim.fn.mkdir(dir, 'p')

  local payload = {
    version = 3,
    sigils = sigils,
    local_annotations = local_annotations,
    pinned_files = pinned_files,
  }

  local ok, json = pcall(vim.json.encode, payload)
  if not ok then return end

  local f = io.open(path, 'w')
  if f then
    f:write(json)
    f:close()
  end
end

--- Load sigils and local annotations from disk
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
      sigils = {}
      local_annotations = {}
      pinned_files = {}

      -- V2+ schema: { version=2, sigils={...}, local_annotations={...} }
      if type(data.sigils) == 'table' then
        for key, value in pairs(data.sigils) do
          if type(key) == 'string' and #key == 1 and util.is_upper(key) then
            sigils[key] = value
          end
        end
      else
        -- Backward compatibility: legacy schema where top-level keys are sigils
        for key, value in pairs(data) do
          if type(key) == 'string' and #key == 1 and util.is_upper(key) then
            sigils[key] = value
          end
        end
      end

      if type(data.local_annotations) == 'table' then
        for key, value in pairs(data.local_annotations) do
          if type(key) == 'string' and type(value) == 'string' then
            local_annotations[key] = value
          end
        end
      end

      if type(data.pinned_files) == 'table' then
        for _, value in ipairs(data.pinned_files) do
          if type(value) == 'string' then
            local normalized = normalize_path(value)
            if normalized then
              table.insert(pinned_files, normalized)
            end
          end
        end
      end
    end
  end
end

return M
