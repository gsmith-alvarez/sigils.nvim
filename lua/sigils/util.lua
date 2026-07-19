--- sigils/util.lua
--- Pure helper functions with no plugin state. Everything here is either a
--- predicate on a single character, a filesystem lookup, or a string
--- manipulation. No side-effects beyond the root_cache below.

local M = {}

-- ============================================================
-- Character classification
-- ============================================================
-- All mark-related character checks use byte comparisons rather than
-- string.match / string.find to keep them branch-free and allocation-free.
-- Neovim calls these on every MarkSet event and on every sign refresh, so
-- the micro-optimisation is worthwhile.

---@param char string  single character
---@return boolean
function M.is_letter(char)
    local b = char:byte()
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
end

---@param char string  single character
---@return boolean
function M.is_upper(char)
    local b = char:byte()
    return b >= 65 and b <= 90
end

---@param char string  single character
---@return boolean
function M.is_lower(char)
    local b = char:byte()
    return b >= 97 and b <= 122
end

-- The subset of builtin Neovim marks that the plugin optionally renders signs
-- for. Only marks listed in config.builtin_marks.chars are shown, and only
-- when config.builtin_marks.enabled is true. This set is just the universe of
-- marks the plugin knows about.
local builtin_mark_set = {
    ['.'] = true, -- last change position
    ['^'] = true, -- last insert position
    ['['] = true, -- start of last change/yank
    [']'] = true, -- end of last change/yank
    ['<'] = true, -- start of last visual selection
    ['>'] = true, -- end of last visual selection
    ["'"] = true, -- position before last jump
    ["`"] = true, -- position before last jump (charwise)
}

---@param char string  single character
---@return boolean
function M.is_builtin(char)
    return builtin_mark_set[char] == true
end
---@param char string  single character
---@return boolean
function M.is_numbered(char)
    local b = char:byte()
    return b >= 48 and b <= 57
end

-- ============================================================
-- Buffer exclusion
-- ============================================================

--- Return true if the buffer should be ignored for sign rendering and mark
--- tracking. Checked before attaching signs and before refreshing, so excluded
--- buffers never get extmarks placed in them.
---@param bufnr  integer
---@param config { excluded_filetypes: string[], excluded_buftypes: string[] }
---@return boolean
function M.is_excluded(bufnr, config)
    local ft = vim.bo[bufnr].filetype
    local bt = vim.bo[bufnr].buftype
    for _, excluded in ipairs(config.excluded_filetypes) do
        if ft == excluded then
            return true
        end
    end
    for _, excluded in ipairs(config.excluded_buftypes) do
        if bt == excluded then
            return true
        end
    end
    return false
end

-- ============================================================
-- Project root detection
-- ============================================================
-- Three independent strategies in priority order (applied by init.lua):
--   1. explicit_root  – user-declared absolute paths
--   2. git_root       – walks up to find .git
--   3. marker_root    – walks up looking for arbitrary marker files/dirs
--
-- Results from git_root are cached by directory. Only successful lookups are
-- stored so that `git init` mid-session is picked up on the next buffer enter
-- without needing to restart Neovim.

---@type table<string, string>  dir → absolute git root
local root_cache = {}

--- Walk up from the buffer's directory until a .git directory is found.
--- Returns nil if no git repo encloses the buffer.
---@param bufnr integer
---@return string|nil
function M.git_root(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name == '' then
        -- Unnamed buffer: try from cwd instead.
        return vim.fs.root(vim.fn.getcwd(), '.git')
    end
    local dir = vim.fn.fnamemodify(name, ':p:h')
    if root_cache[dir] then
        return root_cache[dir]
    end
    local root = vim.fs.root(bufnr, '.git')
    if root then
        root_cache[dir] = root
    end
    -- nil is intentionally not cached — see module note above.
    return root
end

--- Drop a cached git root entry. Called by init.lua's BufFilePost autocmd
--- when a buffer is renamed so the old directory mapping doesn't persist.
--- Pass nil to wipe the entire cache (used in tests / full state reset).
---@param dir string|nil  absolute directory path, or nil to clear all
function M.clear_root_cache(dir)
    if dir then
        root_cache[dir] = nil
    else
        root_cache = {}
    end
end

--- Return the first explicit root path that contains the buffer's file.
--- Paths are normalised to absolute with a trailing slash for prefix matching,
--- then the trailing slash is stripped before returning so callers always
--- receive a clean directory path.
---@param bufnr         integer
---@param explicit_roots string[]  list of absolute paths declared in config
---@return string|nil
function M.explicit_root(bufnr, explicit_roots)
    if not explicit_roots or #explicit_roots == 0 then
        return nil
    end

    local buf_path = vim.api.nvim_buf_get_name(bufnr)
    if buf_path == '' then
        buf_path = vim.fn.getcwd()
    end
    buf_path = vim.fn.fnamemodify(buf_path, ':p')

    for _, root in ipairs(explicit_roots) do
        local root_expanded = vim.fn.fnamemodify(root, ':p')
        -- Ensure trailing slash so /foo doesn't match /foobar.
        if root_expanded:sub(-1) ~= '/' then
            root_expanded = root_expanded .. '/'
        end
        if buf_path:sub(1, #root_expanded) == root_expanded then
            return root_expanded:sub(1, -2) -- strip trailing slash
        end
    end

    return nil
end

--- Walk up from the buffer's directory looking for any of the given marker
--- names (files or directories). Uses vim.fs.find (0.13) with upward search,
--- which handles symlink cycles and deep paths safely.
---@param bufnr   integer
---@param markers string[]  file/dir names to search for (e.g. '.obsidian')
---@return string|nil  the directory containing the first marker found
function M.marker_root(bufnr, markers)
    if not markers or #markers == 0 then
        return nil
    end

    local buf_path = vim.api.nvim_buf_get_name(bufnr)
    if buf_path == '' then
        buf_path = vim.fn.getcwd()
    end
    buf_path = vim.fn.fnamemodify(buf_path, ':p')
    local dir = vim.fn.fnamemodify(buf_path, ':h')

    local found = vim.fs.find(markers, { upward = true, path = dir, limit = 1 })
    if found and found[1] then
        return vim.fs.dirname(found[1])
    end
    return nil
end

-- ============================================================
-- Path helpers
-- ============================================================

--- Return the canonical absolute form of `path`.
--- NOTE: vim.fs.abspath does NOT resolve '.'/'..' segments or strip trailing
--- slashes the way fnamemodify(path, ':p') does, so identity normalisation in
--- state.lua deliberately keeps using fnamemodify. This helper is for call
--- sites that only need "absolute, cwd-resolved" semantics.
---@param path string
---@return string
function M.normalize_path(path)
    return vim.fs.abspath(path)
end

--- Return `target` relative to `root`, or nil if target is not under root.
--- Thin wrapper over vim.fs.relpath (0.13). Argument order follows
--- vim.fs.relpath(base, target).
---@param target string  absolute path
---@param root   string  absolute directory
---@return string|nil
function M.relpath(target, root)
    return vim.fs.relpath(root, target)
end

--- Strip the root prefix from an absolute path to produce a root-relative
--- path. If the path does not start with root, it is returned unchanged.
--- The root argument may or may not have a trailing slash — both are handled.
---@param absolute string
---@param root     string
---@return string
function M.relative_path(absolute, root)
    if root:sub(-1) == '/' then
        root = root:sub(1, -2)
    end
    if absolute:sub(1, #root) == root then
        -- +2 skips the root itself and the separating slash.
        return absolute:sub(#root + 2)
    end
    return absolute
end

-- ============================================================
-- Buffer content helpers
-- ============================================================

--- Return the raw text of a 1-indexed line from a loaded buffer, or nil if
--- the line is out of range. Used to snapshot content for stale detection.
---@param bufnr integer
---@param line  integer  1-indexed
---@return string|nil
function M.get_line_content(bufnr, line)
    if not vim.api.nvim_buf_is_valid(bufnr) then
        return nil
    end
    local count = vim.api.nvim_buf_line_count(bufnr)
    if line < 1 or line > count then
        return nil
    end
    local lines = vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)
    return lines[1]
end

--- Fuzzy-find a line whose text exactly matches `content` within `radius`
--- lines of `start_line`. Searches outward from the starting line — nearest
--- match wins. This is the core of the fuzzy-rebake algorithm used when a
--- sigil's stored line has drifted due to edits above it.
---
--- Exact string match only — no fuzzy scoring. The assumption is that the
--- stored content snapshot is distinctive enough within the search window.
---@param bufnr      integer
---@param content    string   exact text to find (trimming is the caller's job)
---@param start_line integer  1-indexed centre of search window
---@param radius     integer  lines to search in each direction
---@return integer|nil  1-indexed line number of first match, or nil
function M.find_line_by_content(bufnr, content, start_line, radius)
    if not vim.api.nvim_buf_is_valid(bufnr) or not content or content == '' then
        return nil
    end

    local line_count = vim.api.nvim_buf_line_count(bufnr)
    local min_line = math.max(1, start_line - radius)
    local max_line = math.min(line_count, start_line + radius)

    -- Fetch the whole window in one API call to avoid per-line overhead.
    local lines = vim.api.nvim_buf_get_lines(bufnr, min_line - 1, max_line, false)

    -- local_start: index into `lines` that corresponds to start_line.
    local local_start = start_line - min_line + 1

    if lines[local_start] == content then
        return start_line
    end

    -- Alternate above/below so the returned line is always the closest match.
    for i = 1, radius do
        local up_idx = local_start - i
        if up_idx >= 1 and lines[up_idx] == content then
            return min_line + up_idx - 1
        end
        local down_idx = local_start + i
        if down_idx <= #lines and lines[down_idx] == content then
            return min_line + down_idx - 1
        end
    end

    return nil
end

return M
