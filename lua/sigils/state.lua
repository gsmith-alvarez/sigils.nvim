--- sigils/state.lua
--- Central in-memory store for all plugin state. Nothing in this module does
--- UI, keymaps, or autocmds — it is pure data management plus JSON I/O.
---
--- ## Data model
---
--- ### Contexts
--- State is partitioned by project root. Each root has its own context table:
---
---   contexts[root] = {
---     sigils            = { [char] = SigilEntry },
---     local_annotations = { [key] = string },
---     project_files     = { ProjectEntry, ... },
---     persist_path      = string|nil,
---   }
---
--- Only one root is "active" at a time (`active_root`). init.lua switches the
--- active root on BufEnter when a file belongs to a different project.
---
--- ### Sigils (A-Z)
--- Uppercase marks are stored as SigilEntry tables keyed by their character.
--- File paths are normalised to root-relative when inside the project root,
--- and kept absolute when outside. This makes the JSON portable — copying a
--- project directory keeps sigil paths valid.
---
--- ### Local annotations (a-z)
--- Volatile per-session notes on lowercase marks. Keyed by a composite string
--- "<absolute-file-path>::<mark-char>" so the same letter in two different
--- files is stored independently.
---
--- ### Project files
--- An ordered list of ProjectEntry tables representing the user's explicitly
--- pinned files (toggled via <leader>mf). Stored separately from sigils so
--- a file can be pinned without having any uppercase mark in it.
---
--- ### Mark cache
--- A per-buffer cache of { marks = table, dirty = bool }. Neovim's mark API
--- requires a synchronous call for each mark letter; the cache avoids repeated
--- scans. It is invalidated on every text edit (via signs.lua's on_lines) and
--- on explicit invalidate() calls before navigation.
---
--- ## Persistence
--- All projects share a single JSON file: stdpath('state')/sigils.json.
--- The file is keyed by project root so each root's data is independent:
---   { ["/path/to/project"] = { version, sigils, … }, … }
--- Saves are debounced per-root (200 ms) so rapid mark changes don't hammer
--- the disk. save_now() always writes every in-memory context so no project
--- data is silently dropped when two projects are open in the same session.
--- A final save_all_now() is called on VimLeavePre.

local util = require('sigils.util')

local M = {}

-- ============================================================
-- Type aliases (for documentation; Lua doesn't enforce these)
-- ============================================================

---@class SigilEntry
---@field file    string       root-relative or absolute path
---@field line    integer      1-indexed line number
---@field note    string|nil   user annotation text
---@field symbol  string|nil   treesitter symbol context (reserved)
---@field content string|nil   line text snapshot for stale detection
---@field view    integer|nil   window topline captured when set (view restore on jump)

---@class ProjectEntry
---@field id      string       stable normalised identity (relative or absolute)
---@field file    string       same as id (kept for backwards compat)
---@field line    integer      last known cursor line when file was visited
---@field content string|nil   content of `line` when last rehydrated
---@field note    string|nil   optional user annotation
---@field symbol  string|nil   reserved

---@class Context
---@field sigils            table<string, SigilEntry>
---@field local_annotations table<string, string>
---@field project_files     ProjectEntry[]

-- ============================================================
-- Module-level state
-- ============================================================

--- Per-buffer mark cache.
---@type table<integer, { marks: table<string, { line: integer, col: integer, file?: string }>, dirty: boolean }>
local cache = {}

--- All known project contexts, keyed by absolute root path.
---@type table<string, Context>
local contexts = {}

---@type string|nil  the currently active project root
local active_root = nil

--- Per-root debounce timers. Keyed by root path so saving root A cannot
--- cancel a pending save for root B (a bug that existed with a single timer).
---@type table<string, uv_timer_t>
local save_timers = {}

--- Absolute path to the single shared JSON file for all projects.
--- Set once during setup() via M.set_path(); never changes mid-session.
---@type string|nil
local persist_path = nil

--- When true, debounced saves write via libuv-based writes instead of blocking io.
--- VimLeavePre always flushes synchronously regardless of this flag.
---@type boolean
local persist_async = false

--- Injected by init.lua so state can detect which project root owns a given
--- buffer without importing init.lua (which would create a circular require).
---@type (fun(bufnr: integer): string|nil)|nil
local detect_buffer_root_fn = nil

-- ============================================================
-- Root detector injection
-- ============================================================

--- Register the function init.lua uses to map a buffer to its project root.
--- Called once during setup(). Without this, state falls back to git_root()
--- which cannot see explicit or marker-based roots from the user's config.
---@param fn fun(bufnr: integer): string|nil
function M.set_buffer_root_detector(fn)
    detect_buffer_root_fn = fn
end

---@param bufnr integer
---@return string|nil
local function detect_buffer_root(bufnr)
    if detect_buffer_root_fn then
        return detect_buffer_root_fn(bufnr)
    end
    return util.git_root(bufnr)
end

-- ============================================================
-- Context management
-- ============================================================

--- Return (creating if absent) the context table for the given root.
--- Passing nil uses the active root.
---@param root string|nil
---@return Context|nil
local function get_context(root)
    root = root or active_root
    if not root then
        return nil
    end
    if not contexts[root] then
        contexts[root] = {
            sigils = {},
            local_annotations = {},
            project_files = {},
        }
    end
    return contexts[root]
end

-- ============================================================
-- Identity / path normalisation
-- ============================================================
-- "Identity" is the string used to key sigils and project files in the JSON.
-- Inside the project root it is root-relative; outside it is absolute.
-- This makes the persisted JSON portable when the project is moved as a unit.

--- Convert an absolute path to its stored identity for the active root.
---@param path string  absolute path
---@return string|nil  normalised identity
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

--- Normalise an identity loaded from JSON. Absolute identities are re-
--- normalised (they may have come from a different session's active_root).
--- Relative identities are expanded through the active root and then
--- re-normalised to handle the case where the root itself moved.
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

--- Resolve a stored identity to an absolute filesystem path.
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

-- ============================================================
-- Project file helpers
-- ============================================================

--- Find the index of a ProjectEntry by identity, or nil if absent.
---@param id string
---@return integer|nil
local function find_project_entry_index(id)
    local ctx = get_context()
    if not ctx then
        return nil
    end
    for i, entry in ipairs(ctx.project_files) do
        if entry.id == id then
            return i
        end
    end
    return nil
end

--- Find the bufnr of a loaded buffer whose absolute path matches `path`.
---@param path string  absolute path
---@return integer|nil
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

--- Build a new ProjectEntry for the given path. Captures cursor line and
--- content if the buffer is currently loaded.
---@param path  string
---@param bufnr integer|nil  hint — if nil, a loaded buffer is searched for
---@return ProjectEntry|nil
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

    return { id = id, file = id, line = line, content = content, note = nil }
end

-- ============================================================
-- Reset (testing)
-- ============================================================

--- Wipe all in-memory state and stop pending timers.
--- Only used by the test suite — calling this at runtime will lose unsaved data.
function M.reset()
    for _, timer in pairs(save_timers) do
        timer:stop()
    end
    save_timers = {}
    cache = {}
    contexts = {}
    active_root = nil
    persist_path = nil
end

-- ============================================================
-- Active root API
-- ============================================================

--- Set the path to the shared JSON file that stores all project contexts.
--- Called once during setup(). Changing this mid-session is unsupported.
---@param path string  absolute path to sigils.json
function M.set_path(path)
    persist_path = path
end

--- Enable or disable asynchronous persistence (libuv-based writes).
---@param enabled boolean
function M.set_async(enabled)
    persist_async = enabled == true
end

--- Switch the active project context to `root`, creating it if new.
--- init.lua calls this on BufEnter whenever the project changes.
---@param root string  absolute path to the project root
function M.set_project_root(root)
    active_root = root
    get_context(root) -- ensure the context table exists
end

---@return string|nil
function M.get_project_root()
    return active_root
end

--- Return all roots that have had a context created this session.
---@return string[]
function M.get_all_project_roots()
    return vim.tbl_keys(contexts)
end

-- ============================================================
-- Mark cache API
-- ============================================================

--- Scan Neovim's mark store for all marks in a buffer and return a table
--- keyed by mark character. Results include a-z, A-Z (only those pointing at
--- this buffer), and a small set of builtins.
---@param bufnr integer
---@return table<string, { line: integer, col: integer, file?: string }>
local function scan_marks(bufnr)
    local marks = {}

    -- Lowercase marks: local to the buffer.
    for _, char in ipairs(vim.split('abcdefghijklmnopqrstuvwxyz', '')) do
        local pos = vim.api.nvim_buf_get_mark(bufnr, char)
        if pos[1] ~= 0 then
            marks[char] = { line = pos[1], col = pos[2] }
        end
    end

    -- Builtin marks: also buffer-local.
    for _, char in ipairs({ '.', '^', '[', ']', '<', '>', "'" }) do
        local pos = vim.api.nvim_buf_get_mark(bufnr, char)
        if pos[1] ~= 0 then
            marks[char] = { line = pos[1], col = pos[2] }
        end
    end

    -- Global marks (A-Z): Neovim stores these globally, so filter to only those
    -- that point at this buffer's file.
    local buf_name = vim.api.nvim_buf_get_name(bufnr)
    for _, entry in ipairs(vim.fn.getmarklist()) do
        local char = entry.mark:sub(2) -- strip the leading "'"
        if util.is_upper(char) then
            local mark_file = vim.fn.fnamemodify(entry.file, ':p')
            if mark_file == buf_name then
                marks[char] = { line = entry.pos[2], col = entry.pos[3], file = mark_file }
            end
        end
    end
    -- Numbered marks 0-9 are shada-backed and buffer/file-scoped.
    for digit in ('0123456789'):gmatch('.') do
        local pos = vim.api.nvim_buf_get_mark(bufnr, digit)
        if pos[1] ~= 0 then
            marks[digit] = { line = pos[1], col = pos[2] }
        end
    end

    return marks
end

--- Return marks for a buffer. Uses the cache if clean; rescans if dirty.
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

--- Mark a buffer's cache as dirty. The next get_marks() call will rescan.
--- Called by signs.lua's on_lines callback and before navigation.
---@param bufnr integer
function M.invalidate(bufnr)
    local entry = cache[bufnr]
    if entry then
        entry.dirty = true
    end
end

--- Remove a buffer from the cache entirely.
--- Called by signs.lua's on_detach when a buffer is unloaded.
---@param bufnr integer
function M.clear(bufnr)
    cache[bufnr] = nil
end

-- ============================================================
-- Sigil API (A-Z persistence)
-- ============================================================

--- Return the persisted sigil entry for an uppercase mark, or nil.
---@param char string  A-Z
---@return SigilEntry|nil
function M.get_sigil(char)
    if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
        return nil
    end
    local ctx = get_context()
    return ctx and ctx.sigils[char] or nil
end

--- Store or update a sigil entry. The file path is normalised to the active
--- root's identity format before storage.
---@param char string     A-Z
---@param data SigilEntry
function M.set_sigil(char, data)
    if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
        return
    end
    local ctx = get_context()
    if not ctx then
        return
    end
    if type(data) == 'table' and type(data.file) == 'string' then
        local normalised = normalize_stored_identity(data.file)
        if normalised then
            data.file = normalised
        end
    end
    ctx.sigils[char] = data
end

--- Remove a sigil entry. `root` defaults to the active root but can be
--- specified explicitly when deleting from a non-active context (e.g. picker).
---@param char string      A-Z
---@param root string|nil  project root; defaults to active_root
function M.delete_sigil(char, root)
    if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
        return
    end
    local ctx = get_context(root)
    if ctx then
        ctx.sigils[char] = nil
    end
end

--- Return all sigils for the given root (or active root).
---@param root string|nil
---@return table<string, SigilEntry>
function M.get_all_sigils(root)
    local ctx = get_context(root)
    return ctx and ctx.sigils or {}
end

--- Best-effort symbol resolver for the current cursor location.
--- Gracefully falls back to nil when Aerial is unavailable or returns an
--- unexpected shape. This keeps sigil updates resilient on minimal setups.
---@param bufnr integer
---@param lnum integer
---@return string|nil
local function resolve_symbol(bufnr, lnum)
    local ok, aerial = pcall(require, 'aerial')
    if not ok or type(aerial) ~= 'table' or type(aerial.get_location) ~= 'function' then
        return nil
    end

    local calls = {
        function()
            return aerial.get_location()
        end,
        function()
            return aerial.get_location(bufnr)
        end,
        function()
            return aerial.get_location(bufnr, lnum)
        end,
    }

    for _, fn in ipairs(calls) do
        local called, loc = pcall(fn)
        if called and loc then
            if type(loc) == 'string' and loc ~= '' then
                return loc
            end
            if type(loc) == 'table' then
                if type(loc.name) == 'string' and loc.name ~= '' then
                    return loc.name
                end
                if vim.islist(loc) then
                    for i = #loc, 1, -1 do
                        local node = loc[i]
                        if type(node) == 'table' and type(node.name) == 'string' and node.name ~= '' then
                            return node.name
                        end
                    end
                end
            end
        end
    end

    return nil
end

--- Snapshot a live A-Z mark from Neovim's mark store into the persisted sigil
--- state. Detects which project root owns the buffer (which may differ from
--- the active root when editing files from multiple projects simultaneously)
--- and writes into that root's context. Existing notes are preserved.
---
--- Returns (true, root) if the sigil changed, (false, nil) otherwise.
---@param char  string  A-Z
---@param bufnr integer
---@return boolean changed
---@return string|nil root  the project root the sigil was stored into
function M.update_sigil_from_mark(char, bufnr)
    if type(char) ~= 'string' or #char ~= 1 or not util.is_upper(char) then
        return false, nil
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
        return false, nil
    end

    local buf_name = vim.api.nvim_buf_get_name(bufnr)
    if buf_name == '' then
        return false, nil
    end

    -- Use the buffer's own project root, not the active root. A user can have
    -- two projects open and set sigils in both during the same session.
    local root = detect_buffer_root(bufnr) or active_root
    if not root then
        return false, nil
    end

    local ctx = get_context(root)
    if not ctx then
        return false, nil
    end

    local pos = vim.api.nvim_buf_get_mark(bufnr, char)
    if pos[1] == 0 then
        return false, nil
    end -- mark was not set
    -- Capture the window's top line so a later jump can restore the viewport
    -- (Feature 3 — jumpless view restore). line('w0') is the first visible
    -- line in the current window for this buffer.
    local view = vim.fn.line('w0')

    -- Build the identity for this buffer relative to the sigil's project root.
    local abs_root = vim.fn.fnamemodify(root, ':p')
    local prefix = abs_root:sub(-1) == '/' and abs_root or (abs_root .. '/')
    local abs_buf = vim.fn.fnamemodify(buf_name, ':p')
    local identity = abs_buf:sub(1, #prefix) == prefix and util.relative_path(abs_buf, abs_root) or abs_buf

    local content = util.get_line_content(bufnr, pos[1])
    local existing = ctx.sigils[char]
    local symbol = resolve_symbol(bufnr, pos[1]) or (existing and existing.symbol or nil)

    -- Skip the write if nothing actually changed (avoids unnecessary disk I/O).
    if
        existing
        and existing.file == identity
        and existing.line == pos[1]
        and existing.content == content
        and existing.symbol == symbol
        and existing.view == view
    then
        return false, nil
    end
    ctx.sigils[char] = {
        file = identity,
        line = pos[1],
        note = existing and existing.note or nil, -- preserve the user's note
        symbol = symbol,
        content = content,
        view = view, -- window topline captured when the mark was set
    }
    return true, root
end

--- Restore all sigils for the active root into a buffer by setting Neovim's
--- native mark positions. Called on BufReadPost so that 'A through 'Z work
--- correctly in every file as soon as it loads.
---@param bufnr integer
function M.restore_sigils(bufnr)
    if not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end
    local buf_name = vim.api.nvim_buf_get_name(bufnr)
    if buf_name == '' then
        return
    end

    local root = active_root or util.git_root(bufnr)
    if not root then
        return
    end

    local ctx = get_context(root)
    if not ctx then
        return
    end

    local abs_root = vim.fn.fnamemodify(root, ':p')
    local prefix = abs_root:sub(-1) == '/' and abs_root or (abs_root .. '/')
    local abs_buf = vim.fn.fnamemodify(buf_name, ':p')
    local identity = abs_buf:sub(1, #prefix) == prefix and util.relative_path(abs_buf, abs_root) or abs_buf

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

-- ============================================================
-- Project file list API
-- ============================================================

--- Toggle the current file's presence in the project file list.
--- Returns true when added, false when removed.
---@param path  string
---@param bufnr integer|nil
---@return boolean  added
function M.toggle_project_file(path, bufnr)
    local entry = build_project_entry(path, bufnr)
    if not entry then
        return false
    end

    local ctx = get_context()
    if not ctx then
        return false
    end

    local idx = find_project_entry_index(entry.id)
    if idx then
        table.remove(ctx.project_files, idx)
        return false
    end

    table.insert(ctx.project_files, entry)
    return true
end

---@param path string
---@return boolean
function M.is_project_file(path)
    local id = normalize_identity(path)
    if not id then
        return false
    end
    return find_project_entry_index(id) ~= nil
end

--- Return stable identities in insertion order.
---@return string[]
function M.get_project_file_identities()
    local ctx = get_context()
    if not ctx then
        return {}
    end
    return vim.iter(ctx.project_files)
        :map(function(entry)
            return entry.id
        end)
        :totable()
end

--- Return absolute paths in insertion order.
---@return string[]
function M.get_project_files()
    local ctx = get_context()
    if not ctx then
        return {}
    end
    return vim.iter(ctx.project_files)
        :map(function(entry)
            return identity_to_absolute(entry.id)
        end)
        :totable()
end

--- Return a deep copy of all ProjectEntry tables in insertion order.
---@return ProjectEntry[]
function M.get_project_entries()
    local ctx = get_context()
    if not ctx then
        return {}
    end
    return vim.iter(ctx.project_files)
        :map(function(entry)
            return vim.deepcopy(entry)
        end)
        :totable()
end

--- Update a ProjectEntry when the buffer is read from disk (BufReadPost).
--- Compares the stored content snapshot to the current line to detect staleness.
--- Updates line and content in-place so the picker shows fresh data without
--- a full save/reload cycle.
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
    if not root then
        return nil
    end

    local ctx = get_context(root)
    if not ctx then
        return nil
    end

    local abs_root = vim.fn.fnamemodify(root, ':p')
    local prefix = abs_root:sub(-1) == '/' and abs_root or (abs_root .. '/')
    local abs_buf = vim.fn.fnamemodify(buf_name, ':p')
    local id = abs_buf:sub(1, #prefix) == prefix and util.relative_path(abs_buf, abs_root) or abs_buf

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
    local line = math.max(1, math.min(tonumber(entry.line) or 1, line_count))

    local current_content = util.get_line_content(bufnr, line)
    local stale = entry.content ~= nil and current_content ~= entry.content

    entry.line = line
    entry.content = current_content

    return { matched = true, stale = stale }
end

-- ============================================================
-- Annotation API
-- ============================================================
-- Annotations are freeform text notes attached to any mark (a-z or A-Z).
-- For A-Z they live inside the SigilEntry.note field and are persisted.
-- For a-z they are stored in local_annotations, keyed by a composite string
-- "<absolute-file>::<char>", and are session-only (not written to JSON).

--- Build the local_annotations key for a lowercase mark in a buffer.
---@param mark  string   a-z
---@param bufnr integer
---@return string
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

---@param mark  string   a-z or A-Z
---@param bufnr integer  (ignored for A-Z; required for a-z key derivation)
---@return string|nil
function M.get_annotation(mark, bufnr)
    local ctx = get_context()
    if not ctx then
        return nil
    end
    if util.is_upper(mark) then
        local g = ctx.sigils[mark]
        return g and g.note or nil
    end
    if util.is_lower(mark) then
        return ctx.local_annotations[local_annotation_key(mark, bufnr)]
    end
    return nil
end

---@param mark  string   a-z or A-Z
---@param bufnr integer
---@param text  string|nil  nil removes the annotation
function M.set_annotation(mark, bufnr, text)
    local ctx = get_context()
    if not ctx then
        return
    end
    if util.is_upper(mark) then
        local g = ctx.sigils[mark]
        if g then
            g.note = text
        end
        return
    end
    if util.is_lower(mark) then
        ctx.local_annotations[local_annotation_key(mark, bufnr)] = text
    end
end

---@param mark  string
---@param bufnr integer
function M.delete_annotation(mark, bufnr)
    local ctx = get_context()
    if not ctx then
        return
    end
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

-- ============================================================
-- Persistence — save
-- ============================================================

--- Schedule a debounced save for the given root (or active root).
--- If a timer is already pending for this root it is cancelled and restarted,
--- so rapid mark changes coalesce into a single disk write per 200 ms.
--- Each root has its own independent timer so saves for different projects
--- never interfere with each other. When the timer fires, save_now() writes
--- ALL in-memory contexts so no other project's data is lost.
---@param root string|nil  project root used as timer key (defaults to active_root)
function M.save(root)
    root = root or active_root
    if not root then
        return
    end

    if save_timers[root] then
        save_timers[root]:stop()
        save_timers[root] = nil
    end

    save_timers[root] = vim.defer_fn(function()
        save_timers[root] = nil
        if persist_async then
            M.save_now_async()
        else
            M.save_now()
        end
    end, 200)
end

--- Flush all in-memory contexts to disk immediately, bypassing the debounce.
--- Called on VimLeavePre to ensure nothing is lost on exit.
function M.save_all_now()
    M.save_now()
end

--- Build the JSON-ready payload of all in-memory contexts.
---@return table|nil payload, string|nil err
local function build_payload()
    local payload = {}
    for root, ctx in pairs(contexts) do
        payload[root] = {
            version = 4,
            sigils = ctx.sigils,
            local_annotations = ctx.local_annotations,
            project_files = ctx.project_files,
        }
    end
    local ok, json = pcall(vim.json.encode, payload)
    if not ok then
        return nil, json
    end
    return json, nil
end

--- Write every in-memory project context to the shared sigils.json immediately.
--- The file format is keyed by project root so each project's data is isolated:
---   { ["/path/to/root"] = { version, sigils, local_annotations, project_files } }
--- Creates the parent directory if it doesn't exist.
function M.save_now()
    if not persist_path then
        return
    end

    local dir = vim.fn.fnamemodify(persist_path, ':h')
    if vim.fn.isdirectory(dir) == 0 then
        vim.fn.mkdir(dir, 'p')
    end

    local json = build_payload()
    if not json then
        return
    end

    local f = io.open(persist_path, 'w')
    if f then
        f:write(json)
        f:close()
    end
end

--- Asynchronous variant of save_now(): serialises in-process (cheap) then
--- writes via libuv fs I/O so large payloads never block the main loop.
--- Preferred over spawning `tee` via vim.system (POSIX-only, heavier).
--- Falls back to the synchronous write if libuv is unavailable.
--- Only used for debounced saves; VimLeavePre stays synchronous.
function M.save_now_async()
    if not persist_path then
        return
    end

    local dir = vim.fn.fnamemodify(persist_path, ':h')
    if vim.fn.isdirectory(dir) == 0 then
        vim.fn.mkdir(dir, 'p')
    end

    local json = build_payload()
    if not json then
        return
    end

    local uv = vim.uv
    if not uv then
        M.save_now() -- libuv missing on exotic builds — degrade gracefully
        return
    end

    uv.fs_open(persist_path, 'w', tonumber('644', 8), function(open_err, fd)
        if open_err or not fd then
            vim.schedule(function()
                vim.notify(
                    'sigils.nvim: async save failed: ' .. (open_err or 'no file descriptor'),
                    vim.log.levels.ERROR
                )
            end)
            return
        end
        uv.fs_write(fd, json, 0, function(write_err)
            uv.fs_close(fd, function() end)
            if write_err then
                vim.schedule(function()
                    vim.notify('sigils.nvim: async save write failed: ' .. write_err, vim.log.levels.ERROR)
                end)
            end
        end)
    end)
end

-- ============================================================
-- Persistence — load
-- ============================================================

--- Read the shared sigils.json and populate the active root's context.
---
--- File format (top-level keys are project roots):
---   { ["/path/to/root"] = { version, sigils, local_annotations, project_files } }
---
--- Per-project schema versions handled:
---   v1 (legacy): project entry's top-level keys are sigil characters
---   v2/v3:       { version, sigils, local_annotations, project_files (string[]) }
---   v4 (current):{ version, sigils, local_annotations, project_files (object[]) }
---
--- All file path identities are re-normalised through normalize_stored_identity
--- on load so that relative paths from a moved project are corrected.
--- Malformed entries are silently dropped rather than erroring.
function M.load()
    local ctx = get_context()
    if not ctx then
        return
    end
    if not persist_path then
        return
    end

    local f = io.open(persist_path, 'r')
    if not f then
        return
    end
    local raw = f:read('*a')
    f:close()

    if not raw or raw == '' then
        return
    end

    local ok, data = pcall(vim.json.decode, raw)
    if not ok or type(data) ~= 'table' then
        return
    end

    -- Top-level keys are project roots. Extract this project's entry.
    local root_data = data[active_root]
    if not root_data or type(root_data) ~= 'table' then
        return
    end

    ctx.sigils = {}
    ctx.local_annotations = {}
    ctx.project_files = {}

    -- Helper: validate and insert a sigil entry.
    local function insert_sigil(key, value)
        if type(key) ~= 'string' or #key ~= 1 or not util.is_upper(key) then
            return
        end
        if type(value) ~= 'table' or type(value.file) ~= 'string' then
            return
        end
        local normalised = normalize_stored_identity(value.file)
        if not normalised then
            return
        end
        value.file = normalised
        value.line = math.max(1, tonumber(value.line) or 1)
        value.note = type(value.note) == 'string' and value.note or nil
        value.symbol = type(value.symbol) == 'string' and value.symbol or nil
        value.content = type(value.content) == 'string' and value.content or nil
        ctx.sigils[key] = value
    end

    if type(root_data.sigils) == 'table' then
        -- v2+ schema.
        for key, value in pairs(root_data.sigils) do
            insert_sigil(key, value)
        end
    else
        -- v1 legacy: the project entry itself IS the sigils map.
        for key, value in pairs(root_data) do
            insert_sigil(key, value)
        end
    end

    if type(root_data.local_annotations) == 'table' then
        for key, value in pairs(root_data.local_annotations) do
            if type(key) == 'string' and type(value) == 'string' then
                ctx.local_annotations[key] = value
            end
        end
    end

    if type(root_data.project_files) == 'table' then
        for _, value in ipairs(root_data.project_files) do
            if type(value) == 'string' then
                -- v3 legacy: project_files was a plain string array.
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

return M
