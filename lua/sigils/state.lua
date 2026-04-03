local util = require('sigils.util')

local M = {}

-- Per-buffer mark cache: { [bufnr] = { marks = {}, dirty = true } }
local cache = {}

-- Project Context Registry: { [root] = { sigils = {}, local_annotations = {}, project_files = {}, persist_path = "" } }
local contexts = {}
local active_root = nil
local save_timer = nil

-- Callback for detecting buffer's project root (set by init.lua)
local detect_buffer_root_fn = nil

--- Register a function to detect buffer's project root
---@param fn function(bufnr: integer): string|nil
function M.set_buffer_root_detector(fn)
  detect_buffer_root_fn = fn
end

--- Detect project root for a buffer using registered detector or fallback
---@param bufnr integer
---@return string|nil
local function detect_buffer_root(bufnr)
  if detect_buffer_root_fn then
    return detect_buffer_root_fn(bufnr)
  end
  -- Fallback to git root if no detector registered
  return util.git_root(bufnr)
end

local function get_context(root)
  root = root or active_root
  if not root then return nil end
  if not contexts[root] then
    contexts[root] = {
      sigils = {},
      local_annotations = {},
      project_files = {},
      persist_path = nil,
    }
  end
  return contexts[root]
end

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
  contexts = {}
  active_root = nil
end

--- Set the path for persistent storage of the active context
---@param path string absolute path to sigils.json
function M.set_path(path)
  local ctx = get_context()
  if ctx then
    ctx.persist_path = path
  end
end

--- Set the project root and switch active context
---@param root string absolute path to project root
function M.set_project_root(root)
  active_root = root
  get_context(root)
end

--- Get the active project root
---@return string|nil
function M.get_project_root()
  return active_root
end

---@param path string
---@return string|nil
local function normalize_identity(path)
  if type(path) ~= 'string' or path == '' then
    return nil
  end
  local abs = vim.fn.fnamemodify(path, ':p')
  if active_root and active_root ~= '' then
    local root = vim.fn.fnamemodify(active_root, ':p')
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
  if active_root and active_root ~= '' then
    return normalize_identity(active_root .. '/' .. id)
  end
  return id
end

---@param id string
---@return string
local function identity_to_absolute(id)
  if vim.startswith(id, '/') then
    return vim.fn.fnamemodify(id, ':p')
  end
  if active_root and active_root ~= '' then
    return vim.fn.fnamemodify(active_root .. '/' .. id, ':p')
  end
  return vim.fn.fnamemodify(id, ':p')
end

local function find_project_entry_index(id)
  local ctx = get_context()
  if not ctx then return nil end
  for i, entry in ipairs(ctx.project_files) do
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
  if target_buf and vim.api.nvim_buf_is_valid(target_buf) then
    if target_buf == vim.api.nvim_get_current_buf() then
      line = vim.api.nvim_win_get_cursor(0)[1]
    end
    content = util.get_line_content(target_buf, line)
  end

  return {
    id = id,
    file = id,
    line = line,
    content = content,
    note = nil,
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

  local ctx = get_context()
  if not ctx then return false end

  local idx = find_project_entry_index(entry.id)
  if idx then
    table.remove(ctx.project_files, idx)
    return false
  end

  table.insert(ctx.project_files, entry)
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
  local ctx = get_context()
  if not ctx then return {} end
  local out = {}
  for _, entry in ipairs(ctx.project_files) do
    table.insert(out, entry.id)
  end
  return out
end

--- Get collection as absolute paths in stored order
---@return string[]
function M.get_project_files()
  local ctx = get_context()
  if not ctx then return {} end
  local out = {}
  for _, entry in ipairs(ctx.project_files) do
    table.insert(out, identity_to_absolute(entry.id))
  end
  return out
end

--- Get stable project file entries in stored order
---@return table[]
function M.get_project_entries()
  local ctx = get_context()
  if not ctx then return {} end
  local out = {}
  for _, entry in ipairs(ctx.project_files) do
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

  local root = active_root or util.git_root(bufnr)
  if not root then return nil end

  local ctx = get_context(root)
  if not ctx then return nil end

  local abs_root = vim.fn.fnamemodify(root, ':p')
  local prefix = abs_root:sub(-1) == '/' and abs_root or (abs_root .. '/')
  local abs_buf = vim.fn.fnamemodify(buf_name, ':p')

  local id
  if abs_buf:sub(1, #prefix) == prefix then
    id = util.relative_path(abs_buf, abs_root)
  else
    id = abs_buf
  end

  local idx = nil
  for i, entry in ipairs(ctx.project_files) do
    if entry.id == id then
      idx = i
      break
    end
  end
  if not idx then
    return { matched = false, stale = false }
  end

  local entry = ctx.project_files[idx]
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
  local ctx = get_context()
  return ctx and ctx.sigils[char] or nil
end

--- Set or update a sigil entry
---@param char string A-Z mark character
---@param data { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }
function M.set_sigil(char, data)
  if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
    return
  end
  local ctx = get_context()
  if not ctx then return end

  if type(data) == 'table' and type(data.file) == 'string' then
    local normalized = normalize_stored_identity(data.file)
    if normalized then
      data.file = normalized
    end
  end
  ctx.sigils[char] = data
end

--- Delete a sigil entry
---@param char string A-Z mark character
---@param root string|nil project root (defaults to active)
function M.delete_sigil(char, root)
  if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
    return
  end
  local ctx = get_context(root)
  if ctx then
    ctx.sigils[char] = nil
  end
end

--- Get all project roots currently in the registry
---@return string[]
function M.get_all_project_roots()
  return vim.tbl_keys(contexts)
end

--- Get all sigil entries for a specific root (defaults to active)
---@param root? string
---@return table<string, { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }>
function M.get_all_sigils(root)
  local ctx = get_context(root)
  return ctx and ctx.sigils or {}
end

--- Build a sigil entry from a live A-Z mark in a buffer
---@param char string A-Z mark character
---@param bufnr integer buffer where the mark is set
---@return boolean changed true if state was updated
---@return string|nil root the project root where the sigil was stored
function M.update_sigil_from_mark(char, bufnr)
  if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
    return false, nil
  end
  
  if not vim.api.nvim_buf_is_valid(bufnr) then return false, nil end
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return false, nil end

  -- Detect the correct project root for THIS buffer, not the active context
  local root = detect_buffer_root(bufnr) or active_root
  if not root then return false, nil end

  local ctx = get_context(root)
  if not ctx then return false, nil end
  
  -- Ensure this context has a persist path
  if not ctx.persist_path then
    ctx.persist_path = root .. '/.nvim/sigils.json'
  end

  -- Get mark position
  local pos = vim.api.nvim_buf_get_mark(bufnr, char)
  if pos[1] == 0 then return false, nil end -- mark not set

  local abs_root = vim.fn.fnamemodify(root, ':p')
  local prefix = abs_root:sub(-1) == '/' and abs_root or (abs_root .. '/')
  local abs_buf = vim.fn.fnamemodify(buf_name, ':p')
  
  local identity
  if abs_buf:sub(1, #prefix) == prefix then
    identity = util.relative_path(abs_buf, abs_root)
  else
    identity = abs_buf
  end

  local content = util.get_line_content(bufnr, pos[1])

  -- Preserve existing note if sigil already exists
  local existing = ctx.sigils[char]
  
  -- Check if anything changed
  if existing and existing.file == identity and existing.line == pos[1] and existing.content == content then
    return false, nil
  end

  local note = existing and existing.note or nil

  ctx.sigils[char] = {
    file = identity,
    line = pos[1],
    note = note,
    content = content,
  }
  return true, root
end

--- Restore sigil marks into a buffer if its file matches any sigil
---@param bufnr integer
function M.restore_sigils(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  local root = active_root or util.git_root(bufnr)
  if not root then return end

  local ctx = get_context(root)
  if not ctx then return end

  local abs_root = vim.fn.fnamemodify(root, ':p')
  local prefix = abs_root:sub(-1) == '/' and abs_root or (abs_root .. '/')
  local abs_buf = vim.fn.fnamemodify(buf_name, ':p')
  
  local identity
  if abs_buf:sub(1, #prefix) == prefix then
    identity = util.relative_path(abs_buf, abs_root)
  else
    identity = abs_buf
  end

  local line_count = vim.api.nvim_buf_line_count(bufnr)

  for char, sigil in pairs(ctx.sigils) do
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
  local ctx = get_context()
  if not ctx then return nil end

  if util.is_upper(mark) then
    local g = ctx.sigils[mark]
    return g and g.note or nil
  end
  if util.is_lower(mark) then
    return ctx.local_annotations[local_annotation_key(mark, bufnr)]
  end
  return nil
end

--- Set annotation for a mark
---@param mark string mark character
---@param bufnr integer (unused for A-Z, kept for API compat)
---@param text string|nil
function M.set_annotation(mark, bufnr, text)
  local ctx = get_context()
  if not ctx then return end

  if util.is_upper(mark) then
    local g = ctx.sigils[mark]
    if g then
      g.note = text
    end
    return
  end
  if util.is_lower(mark) then
    local key = local_annotation_key(mark, bufnr)
    ctx.local_annotations[key] = text
  end
end

--- Delete annotation for a mark
---@param mark string
---@param bufnr integer
function M.delete_annotation(mark, bufnr)
  local ctx = get_context()
  if not ctx then return end

  if util.is_upper(mark) then
    local g = ctx.sigils[mark]
    if g then
      g.note = nil
    end
    return
  end
  if util.is_lower(mark) then
    ctx.local_annotations[local_annotation_key(mark, bufnr)] = nil
  end
end

-- === Persistence ===

--- Save sigils and local annotations to disk as JSON.
--- This operation is debounced by default to avoid excessive disk I/O.
---@param path string|nil override path (defaults to context persist_path)
---@param root string|nil specific root to save (defaults to active)
function M.save(path, root)
  if save_timer then
    save_timer:stop()
    save_timer = nil
  end

  save_timer = vim.defer_fn(function()
    save_timer = nil
    M.save_now(path, root)
  end, 200)
end

--- Save all loaded contexts that have persist paths
function M.save_all_now()
  for root, ctx in pairs(contexts) do
    if ctx.persist_path then
      M.save_now(nil, root)
    end
  end
end

--- Immediate save without debouncing
---@param path string|nil
---@param root string|nil specific root to save (defaults to active)
function M.save_now(path, root)
  local ctx = get_context(root)
  if not ctx then 
    return 
  end

  path = path or ctx.persist_path
  if not path then 
    return 
  end

  local dir = vim.fn.fnamemodify(path, ':h')
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, 'p')
  end

  local payload = {
    version = 4,
    sigils = ctx.sigils,
    local_annotations = ctx.local_annotations,
    project_files = ctx.project_files,
  }

  local ok, json = pcall(vim.json.encode, payload)
  if not ok then 
    return 
  end

  local f = io.open(path, 'w')
  if f then
    f:write(json)
    f:close()
  end
end

--- Load sigils and local annotations from disk
---@param path string|nil override path (defaults to context persist_path)
function M.load(path)
  local ctx = get_context()
  if not ctx then 
    return 
  end

  path = path or ctx.persist_path
  if not path then 
    return 
  end

  local f = io.open(path, 'r')
  if not f then 
    return 
  end
  local content = f:read('*a')
  f:close()

  if content and content ~= '' then
    local ok, data = pcall(vim.json.decode, content)
    if ok and type(data) == 'table' then
      ctx.sigils = {}
      ctx.local_annotations = {}
      ctx.project_files = {}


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
                ctx.sigils[key] = value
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
                ctx.sigils[key] = value
              end
            end
          end
        end
      end

      if type(data.local_annotations) == 'table' then
        for key, value in pairs(data.local_annotations) do
          if type(key) == 'string' and type(value) == 'string' then
            ctx.local_annotations[key] = value
          end
        end
      end

      if type(data.project_files) == 'table' then
        for _, value in ipairs(data.project_files) do
          if type(value) == 'string' then
            -- Backward compatibility: legacy list of identities
            local id = normalize_stored_identity(value)
            if id then
              table.insert(ctx.project_files, {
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
              table.insert(ctx.project_files, {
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
