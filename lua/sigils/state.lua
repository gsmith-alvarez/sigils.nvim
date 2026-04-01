local util = require('sigils.util')

local M = {}

-- Per-buffer mark cache: { [bufnr] = { marks = {}, dirty = true } }
local cache = {}

-- Sigil storage (A-Z only): { ["A"] = { file, line, note?, symbol?, content? }, ... }
local sigils = {}
-- Local annotations (a-z only), persisted per project:
-- { ["<path-or-buf>::a"] = "note" }
local local_annotations = {}
-- Project-scoped file collection (ordered, identity-normalized stable entries)
-- { id, file, line, content, note?, symbol? }
local project_files = {}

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
  project_files = {}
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

---@param path string
---@return string|nil
local function normalize_identity(path)
  if type(path) ~= 'string' or path == '' then
    return nil
  end
  local abs = vim.fn.fnamemodify(path, ':p')
  if project_root and project_root ~= '' then
    local root = vim.fn.fnamemodify(project_root, ':p')
    local prefix = root:sub(-1) == '/' and root or (root .. '/')
    if abs:sub(1, #prefix) == prefix then
      return util.relative_path(abs, root)
    end
  end
  return abs
end

---@param id string
---@return string|nil
local function normalize_stored_identity(id)
  if type(id) ~= 'string' or id == '' then
    return nil
  end
  if vim.startswith(id, '/') then
    return normalize_identity(id)
  end
  if project_root and project_root ~= '' then
    return normalize_identity(project_root .. '/' .. id)
  end
  return id
end

---@param id string
---@return string
local function identity_to_absolute(id)
  if vim.startswith(id, '/') then
    return vim.fn.fnamemodify(id, ':p')
  end
  if project_root and project_root ~= '' then
    return vim.fn.fnamemodify(project_root .. '/' .. id, ':p')
  end
  return vim.fn.fnamemodify(id, ':p')
end

local function find_project_entry_index(id)
  for i, entry in ipairs(project_files) do
    if entry.id == id then
      return i
    end
  end
  return nil
end

local function find_loaded_bufnr_for_path(path)
  local abs_target = vim.fn.fnamemodify(path, ':p')
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
      local name = vim.api.nvim_buf_get_name(bufnr)
      if name ~= '' and vim.fn.fnamemodify(name, ':p') == abs_target then
        return bufnr
      end
    end
  end
  return nil
end

local function build_project_entry(path, bufnr)
  local id = normalize_identity(path)
  if not id then
    return nil
  end

  local abs = identity_to_absolute(id)
  local target_buf = bufnr
  if not target_buf or not vim.api.nvim_buf_is_valid(target_buf) then
    target_buf = find_loaded_bufnr_for_path(abs)
  end

  local line = 1
  local content = nil
  local symbol = nil
  if target_buf and vim.api.nvim_buf_is_valid(target_buf) then
    if target_buf == vim.api.nvim_get_current_buf() then
      line = vim.api.nvim_win_get_cursor(0)[1]
    end
    content = util.get_line_content(target_buf, line)
    local ok_aerial, aerial_mod = pcall(require, 'sigils.aerial')
    if ok_aerial and aerial_mod.is_available() then
      symbol = aerial_mod.get_symbol(target_buf, line)
    end
  end

  return {
    id = id,
    file = id,
    line = line,
    content = content,
    note = nil,
    symbol = symbol,
  }
end

--- Toggle current file identity in project collection
---@param path string
---@param bufnr integer|nil
---@return boolean added true when added, false when removed/no-op
function M.toggle_project_file(path, bufnr)
  local entry = build_project_entry(path, bufnr)
  if not entry then
    return false
  end

  local idx = find_project_entry_index(entry.id)
  if idx then
    table.remove(project_files, idx)
    return false
  end

  table.insert(project_files, entry)
  return true
end

--- Check if file exists in project collection
---@param path string
---@return boolean
function M.is_project_file(path)
  local id = normalize_identity(path)
  if not id then
    return false
  end
  return find_project_entry_index(id) ~= nil
end

--- Get collection identities in stored order
---@return string[]
function M.get_project_file_identities()
  local out = {}
  for _, entry in ipairs(project_files) do
    table.insert(out, entry.id)
  end
  return out
end

--- Get collection as absolute paths in stored order
---@return string[]
function M.get_project_files()
  local out = {}
  for _, entry in ipairs(project_files) do
    table.insert(out, identity_to_absolute(entry.id))
  end
  return out
end

--- Get stable project file entries in stored order
---@return table[]
function M.get_project_entries()
  local out = {}
  for _, entry in ipairs(project_files) do
    table.insert(out, vim.deepcopy(entry))
  end
  return out
end

--- Rehydrate a project entry for a loaded buffer and validate staleness by content.
--- Updates entry content/symbol lazily on BufReadPost.
---@param bufnr integer
---@return { matched: boolean, stale: boolean }|nil
function M.rehydrate_project_entry(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then
    return nil
  end

  local id = normalize_identity(buf_name)
  if not id then
    return nil
  end

  local idx = find_project_entry_index(id)
  if not idx then
    return { matched = false, stale = false }
  end

  local entry = project_files[idx]
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local line = tonumber(entry.line) or 1
  if line < 1 then
    line = 1
  end
  if line > line_count then
    line = line_count
  end

  local current_content = util.get_line_content(bufnr, line)
  local stale = false
  if entry.content and current_content ~= entry.content then
    stale = true
  end

  entry.line = line
  entry.content = current_content

  local ok_aerial, aerial_mod = pcall(require, 'sigils.aerial')
  if ok_aerial and aerial_mod.is_available() then
    entry.symbol = aerial_mod.get_symbol(bufnr, line)
  end

  return { matched = true, stale = stale }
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

-- === Sigil API (A-Z persistence) ===

--- Get a sigil entry for a mark character
---@param char string A-Z mark character
---@return { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }|nil
function M.get_sigil(char)
  if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
    return nil
  end
  return sigils[char]
end

--- Set or update a sigil entry
---@param char string A-Z mark character
---@param data { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }
function M.set_sigil(char, data)
  if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
    return
  end
  if type(data) == 'table' and type(data.file) == 'string' then
    local normalized = normalize_stored_identity(data.file)
    if normalized then
      data.file = normalized
    end
  end
  sigils[char] = data
end

--- Delete a sigil entry
---@param char string A-Z mark character
function M.delete_sigil(char)
  if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
    return
  end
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
  if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
    return
  end
  if not project_root then return end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  -- Get mark position
  local pos = vim.api.nvim_buf_get_mark(bufnr, char)
  if pos[1] == 0 then return end -- mark not set

  local identity = normalize_identity(buf_name)
  if not identity then return end
  local content = util.get_line_content(bufnr, pos[1])

  -- Preserve existing note and symbol if sigil already exists
  local existing = sigils[char]
  local note = existing and existing.note or nil
  local symbol = existing and existing.symbol or nil

  sigils[char] = {
    file = identity,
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

  local identity = normalize_identity(buf_name)
  if not identity then return end
  local line_count = vim.api.nvim_buf_line_count(bufnr)

  for char, sigil in pairs(sigils) do
    if sigil.file == identity then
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
    version = 4,
    sigils = sigils,
    local_annotations = local_annotations,
    project_files = project_files,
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
      project_files = {}

      -- V2+ schema: { version=2, sigils={...}, local_annotations={...} }
      if type(data.sigils) == 'table' then
        for key, value in pairs(data.sigils) do
          if type(key) == 'string' and #key == 1 and util.is_upper(key) then
            if type(value) == 'table' and type(value.file) == 'string' then
              local normalized = normalize_stored_identity(value.file)
              if normalized then
                value.file = normalized
                value.line = tonumber(value.line) or 1
                if value.line < 1 then
                  value.line = 1
                end
                value.note = type(value.note) == 'string' and value.note or nil
                value.symbol = type(value.symbol) == 'string' and value.symbol or nil
                value.content = type(value.content) == 'string' and value.content or nil
                sigils[key] = value
              end
            end
          end
        end
      else
        -- Backward compatibility: legacy schema where top-level keys are sigils
        for key, value in pairs(data) do
          if type(key) == 'string' and #key == 1 and util.is_upper(key) then
            if type(value) == 'table' and type(value.file) == 'string' then
              local normalized = normalize_stored_identity(value.file)
              if normalized then
                value.file = normalized
                value.line = tonumber(value.line) or 1
                if value.line < 1 then
                  value.line = 1
                end
                value.note = type(value.note) == 'string' and value.note or nil
                value.symbol = type(value.symbol) == 'string' and value.symbol or nil
                value.content = type(value.content) == 'string' and value.content or nil
                sigils[key] = value
              end
            end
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

      if type(data.project_files) == 'table' then
        for _, value in ipairs(data.project_files) do
          if type(value) == 'string' then
            -- Backward compatibility: legacy list of identities
            local id = normalize_stored_identity(value)
            if id then
              table.insert(project_files, {
                id = id,
                file = id,
                line = 1,
                content = nil,
                note = nil,
                symbol = nil,
              })
            end
          elseif type(value) == 'table' then
            local raw_id = value.id or value.file
            local id = normalize_stored_identity(raw_id)
            if id then
              table.insert(project_files, {
                id = id,
                file = id,
                line = tonumber(value.line) or 1,
                content = type(value.content) == 'string' and value.content or nil,
                note = type(value.note) == 'string' and value.note or nil,
                symbol = type(value.symbol) == 'string' and value.symbol or nil,
              })
            end
          end
        end
      end
    end
  end
end

return M
