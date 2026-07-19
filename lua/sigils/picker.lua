--- sigils/picker.lua
--- Collects mark data and presents it in an interactive picker UI.
---
--- ## Architecture
---
--- The picker is split into two layers:
---
---   1. Data layer  — M.get_items() collects and normalises all marks across
---      the requested scope into a flat list of PickerItem tables. This is
---      backend-agnostic and can be called independently (e.g. for testing).
---
---   2. Backend layer — each backend receives the item list and is responsible
---      for all UI concerns: display formatting, filtering, keymaps, and
---      jump-on-confirm. Two backends ship: 'snacks' (default) and 'builtin'
---      (vim.ui.select fallback). Custom backends can be registered via
---      M.register_backend().
---
--- ## Circular require
---
--- picker.lua is required by init.lua. It also needs init.lua's
--- detect_buffer_root() to resolve per-buffer project roots for local marks.
--- To avoid the circular dependency the reference is acquired lazily via
--- get_sigils_init() on the first M.get_items() call — by that point the
--- init module table is fully populated.
---
--- ## Item schema (PickerItem)
---
---   mark             string   single mark character
---   line             integer  1-indexed line in the file
---   col              integer  0-indexed column
---   file             string   stored identity (relative or absolute)
---   abs_file         string   absolute resolved path
---   bufnr            integer|nil  bufnr if the file is loaded, else nil
---   text             string   current line text ('' if file not loaded)
---   annotation       string|nil
---   stale            boolean  true when text ≠ stored content snapshot
---   is_sigil         boolean  true for A-Z, false for a-z
---   kind             string   'sigil' | 'local'
---   loaded           boolean  whether the file is in a loaded buffer
---   symbol           string|nil  reserved for treesitter context
---   original_content string|nil  stored snapshot (sigils only)
---   project_root     string|nil

local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

-- ============================================================
-- Config
-- ============================================================

---@class PickerConfig
---@field backend          string    'snacks' | 'builtin' | custom name
---@field default_scope    string    'buffer' | 'project' | 'all'
---@field group_by         string    'path' | 'file' | 'none'
---@field sort_by          string    'position' | 'alpha' | 'kind'
---@field show_stale       boolean
---@field show_annotations boolean
---@field max_path_length  integer   chars before path is truncated in headers
---@field max_text_length  integer   chars for the middle annotation/content column
---@field keymaps          { delete: string, rebake: string, annotate: string }

---@type PickerConfig
local config = {
    backend = 'snacks',
    default_scope = 'all',
    group_by = 'path',
    sort_by = 'position',
    show_stale = true,
    show_annotations = true,
    max_path_length = 42,
    max_text_length = 48,
    keymaps = {
        delete = '<C-x>',
        rebake = '<C-r>',
        annotate = '<C-e>',
    },
    include_builtin = false,
    include_numbered = false,
}

---@type table<string, { open: fun(opts: table) }>
local backends = {}

---@param cfg PickerConfig
function M.setup(cfg)
    config = vim.tbl_deep_extend('force', config, cfg or {})
end

--- Register a custom picker backend. The backend must provide an `open(opts)`
--- function. `opts` contains: items (PickerItem[]), scope (string), and
--- confirm (fun(picker, entry)) for jump-on-select.
---@param name    string
---@param backend { open: fun(opts: table) }
function M.register_backend(name, backend)
    backends[name] = backend
end

-- ============================================================
-- Lazy init reference (circular require guard)
-- ============================================================

-- The top-level sigils module is required lazily so this file can be loaded
-- by init.lua without causing a circular dependency. By the time get_items()
-- is called the module is fully initialised.
---@type table|nil
local sigils_init = nil

---@return table|nil
local function get_sigils_init()
    if not sigils_init then
        pcall(function()
            sigils_init = require('sigils')
        end)
    end
    return sigils_init
end

-- ============================================================
-- Shared jump logic
-- ============================================================

--- Navigate to a PickerItem: switch to its buffer (or open the file) and
--- place the cursor at the stored line/col. Used by every backend's confirm
--- handler so jump behaviour is consistent regardless of which backend is
--- active.
---@param m PickerItem
local function jump_to_item(m)
    if not m then
        return
    end
    if m.bufnr and vim.api.nvim_buf_is_valid(m.bufnr) then
        vim.api.nvim_set_current_buf(m.bufnr)
    else
        vim.cmd('edit ' .. vim.fn.fnameescape(m.abs_file or m.file))
    end
    vim.api.nvim_win_set_cursor(0, { m.line, m.col })
end

-- ============================================================
-- Internal predicates and display helpers
-- ============================================================

---@param item table
---@return boolean
local function is_sigil_item(item)
    return item ~= nil and item.is_sigil == true
end

--- Return 'sigil' or 'mark' for use in prompt strings.
---@param item table
---@return string
local function item_label(item)
    return is_sigil_item(item) and 'sigil' or 'mark'
end

--- Return the path string to display for an item. Sigils already store a
--- normalised identity; local marks need root-relative conversion.
---@param item table
---@return string
local function item_display_path(item)
    if is_sigil_item(item) then
        return item.file
    end
    local root = state.get_project_root()
    if root and item.file and item.file ~= '' then
        local abs = item.abs_file or vim.fn.fnamemodify(item.file, ':p')
        local rel = util.relative_path(abs, root)
        if rel and rel ~= '' then
            return rel
        end
    end
    return item.file
end

--- Split a path into its parent directory and filename components.
--- Normalises backslashes for cross-platform safety. Returns ('/', path)
--- when there is no directory component.
---@param path string
---@return string dir, string file
local function split_path(path)
    local p = (path or ''):gsub('\\', '/')
    local dir = vim.fn.fnamemodify(p, ':h')
    local file = vim.fn.fnamemodify(p, ':t')
    if dir == '.' or dir == '' then
        dir = '/'
    end
    if file == '' then
        file = p
    end
    return dir, file
end

--- Count items by category for the picker title bar.
---@param items table[]
---@return { total: integer, local_marks: integer, sigils: integer, stale: integer }
local function count_items(items)
    local counts = { total = 0, local_marks = 0, sigils = 0, stale = 0, builtin = 0, numbered = 0 }
    for _, item in ipairs(items) do
        counts.total = counts.total + 1
        if is_sigil_item(item) then
            counts.sigils = counts.sigils + 1
            if item.stale then
                counts.stale = counts.stale + 1
            end
        elseif item.kind == 'builtin' then
            counts.builtin = counts.builtin + 1
        elseif item.kind == 'numbered' then
            counts.numbered = counts.numbered + 1
        else
            counts.local_marks = counts.local_marks + 1
        end
    end
    return counts
end

-- ============================================================
-- Text rendering helpers
-- ============================================================

-- Forward declaration needed because middle_column() and truncate_text()
-- refer to each other and Lua requires locals to be declared before use.
local truncate_text

--- Truncate `text` to `max_chars` display characters, appending '…' if cut.
--- Uses vim.fn.strchars / strcharpart to handle multibyte correctly.
---@param text      string
---@param max_chars integer
---@return string
function truncate_text(text, max_chars)
    if not text or text == '' then
        return ''
    end
    if vim.fn.strchars(text) <= max_chars then
        return text
    end
    return vim.fn.strcharpart(text, 0, math.max(0, max_chars - 1)) .. '…'
end

--- Build the middle column of a picker row: annotation (if any) followed by
--- symbol or raw line content. Returns a list of { text, hl } chunks and the
--- total character width consumed.
---
--- Priority: annotation > symbol > trimmed line content > em-dash placeholder.
---@param item      table    PickerItem
---@param max_chars integer  available width
---@return { text: string, hl: string }[], integer
local function middle_column(item, max_chars)
    local chunks = {}
    local used = 0
    max_chars = max_chars or config.max_text_length

    local function append(text, hl)
        local remaining = max_chars - used
        if remaining <= 0 then
            return
        end
        local value = truncate_text(text, remaining)
        if value == '' then
            return
        end
        table.insert(chunks, { text = value, hl = hl or 'Comment' })
        used = used + vim.fn.strchars(value)
    end

    if config.show_annotations and item.annotation and item.annotation ~= '' then
        append('✎ ' .. item.annotation, 'String')
    end

    local secondary, secondary_hl
    if item.symbol and item.symbol ~= '' then
        secondary = 'ƒ ' .. item.symbol
        secondary_hl = 'Function'
    elseif item.text and item.text ~= '' then
        secondary = vim.trim(item.text)
        secondary_hl = 'Comment'
    end

    if secondary and used < max_chars then
        if used > 0 then
            append('  ', 'Comment')
        end
        append(secondary, secondary_hl)
    end

    if used == 0 then
        append('—', 'Comment')
    end

    return chunks, used
end

--- Shorten a path for display in a header. Replaces the home directory with
--- '~' and, if still too long, shows left…right with equal halves.
---@param path      string
---@param max_chars integer
---@return string
local function compact_path(path, max_chars)
    if not path or path == '' then
        return ''
    end

    local p = path:gsub('\\', '/')
    local home = vim.uv.os_homedir()
    if home and home ~= '' then
        local home_p = home:gsub('\\', '/')
        if p:sub(1, #home_p) == home_p then
            p = '~' .. p:sub(#home_p + 1)
        end
    end

    local len = vim.fn.strchars(p)
    if len <= max_chars then
        return p
    end

    -- Ellipsis in the middle preserves both the root prefix and filename.
    local keep_left = math.max(8, math.floor((max_chars - 1) * 0.5))
    local keep_right = math.max(8, max_chars - keep_left - 1)
    local left = vim.fn.strcharpart(p, 0, keep_left)
    local right = vim.fn.strcharpart(p, math.max(0, len - keep_right), keep_right)
    return left .. '…' .. right
end

-- ============================================================
-- In-picker actions
-- ============================================================

--- Remove a mark from Neovim's mark store and from persisted state.
--- Uses save_now (not save) so the deletion is reflected immediately rather
--- than waiting for the debounce timer.
---@param item table  PickerItem
local function delete_item(item)
    if not item or not item.mark then
        return
    end
    if util.is_numbered(item.mark) then
        -- Numbered marks 0-9 are shada-backed; delmarks removes them.
        pcall(vim.cmd, 'delmarks ' .. item.mark)
    elseif util.is_upper(item.mark) then
        pcall(vim.fn.setpos, "'" .. item.mark, { 0, 0, 0, 0 })
        state.delete_sigil(item.mark, item.project_root)
        state.save_now()
    elseif util.is_lower(item.mark) then
        pcall(vim.cmd, 'delmarks ' .. item.mark)
    else
        -- Builtin marks ('. '^ [ ] < > ') cannot be deleted via delmarks.
        vim.notify('Builtin marks cannot be deleted', vim.log.levels.WARN)
        return
    end
    if item.bufnr then
        state.invalidate(item.bufnr)
    end
end

--- Re-snapshot a sigil at its stored line position (force-refresh).
--- Opens the file if it isn't already loaded, sets the native mark, and
--- immediately persists. Invalidates the buffer cache so signs update.
---@param item table  PickerItem; must be a sigil item
local function rebake_item(item)
    if not item or not is_sigil_item(item) then
        vim.notify('Rebake only applies to uppercase sigils', vim.log.levels.WARN)
        return
    end

    local bufnr = item.bufnr
    if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
        vim.cmd('edit ' .. vim.fn.fnameescape(item.file))
        bufnr = vim.api.nvim_get_current_buf()
    end

    if not vim.api.nvim_buf_is_valid(bufnr) then
        vim.notify('Unable to rebake sigil `' .. item.mark .. '`', vim.log.levels.ERROR)
        return
    end

    local line = math.max(1, item.line)
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    vim.cmd('normal! m' .. item.mark)
    local changed, root = state.update_sigil_from_mark(item.mark, bufnr)
    if changed then
        state.save_now()
    end
    state.invalidate(bufnr)
end

-- ============================================================
-- Data layer
-- ============================================================

---@class PickerItem
---@field mark             string
---@field line             integer
---@field col              integer
---@field file             string
---@field abs_file         string
---@field bufnr            integer|nil
---@field text             string
---@field annotation       string|nil
---@field stale            boolean
---@field is_sigil         boolean
---@field kind             string
---@field loaded           boolean
---@field symbol           string|nil
---@field original_content string|nil
---@field project_root     string|nil

--- Build the flat list of PickerItems for the given scope and filter options.
---
--- Scope semantics:
---   'buffer'  — only the current buffer (or opts.bufnr)
---   'project' — all loaded buffers under the active project root
---   'all'     — every loaded buffer
---
--- Sigils are read from persisted state (not from Neovim's mark store) so
--- unloaded files still appear. Stale detection is only applied when the
--- file is currently loaded.
---@param opts? { scope?: string, bufnr?: integer, include_local?: boolean, include_sigils?: boolean, project_root?: string }
---@return PickerItem[]
function M.get_items(opts)
    opts = opts or {}
    local scope = opts.scope or config.default_scope
    local incl_local = opts.include_local ~= false
    -- The explorer scope surfaces every mark kind for the current buffer.
    local incl_builtin = opts.include_builtin or config.include_builtin or scope == 'explorer'
    local incl_numbered = opts.include_numbered or config.include_numbered or scope == 'explorer'
    local incl_sigils = opts.include_sigils ~= false
    local items = {}

    -- Build the buffer list for the requested scope.
    local buffers = {}
    if scope == 'buffer' then
        buffers = { opts.bufnr or vim.api.nvim_get_current_buf() }
    elseif scope == 'project' then
        local root = opts.project_root or state.get_project_root() or util.git_root(0)
        if root then
            local norm_root = vim.fn.fnamemodify(root, ':p')
            for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
                if vim.api.nvim_buf_is_loaded(bufnr) then
                    local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ':p')
                    if name:sub(1, #norm_root) == norm_root then
                        table.insert(buffers, bufnr)
                    end
                end
            end
        end
    elseif scope == 'all' then
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_loaded(bufnr) then
                table.insert(buffers, bufnr)
            end
        end
    elseif scope == 'explorer' then
        -- Explorer lists every mark in one buffer: builtins + numbered + local + sigils.
        buffers = { opts.bufnr or vim.api.nvim_get_current_buf() }
    end

    -- Local marks (a-z): buffer-local, no persistence.
    if incl_local then
        local init = get_sigils_init()
        for _, bufnr in ipairs(buffers) do
            local marks = state.get_marks(bufnr)
            local buf_name = vim.api.nvim_buf_get_name(bufnr)
            local line_count = vim.api.nvim_buf_line_count(bufnr)

            -- Prefer the full root detector; fall back to git only.
            local buf_root = (init and init.detect_buffer_root) and init.detect_buffer_root(bufnr)
                or util.git_root(bufnr)

            for char, data in pairs(marks) do
                if util.is_lower(char) then
                    local line_text = ''
                    if data.line >= 1 and data.line <= line_count then
                        local lines = vim.api.nvim_buf_get_lines(bufnr, data.line - 1, data.line, false)
                        line_text = lines[1] or ''
                    end
                    table.insert(items, {
                        mark = char,
                        line = data.line,
                        col = data.col,
                        file = buf_name,
                        abs_file = vim.fn.fnamemodify(buf_name, ':p'),
                        bufnr = bufnr,
                        text = line_text,
                        annotation = state.get_annotation(char, bufnr),
                        stale = false, -- local marks have no content snapshot
                        is_sigil = false,
                        kind = 'local',
                        loaded = true,
                        project_root = buf_root,
                    })
                elseif (incl_builtin or scope == 'explorer') and util.is_builtin(char) then
                    -- Builtin marks ('. '^ [ ] < > ') are buffer-local and
                    -- read-only in the picker (delmarks does not support them).
                    local line_text = ''
                    if data.line >= 1 and data.line <= line_count then
                        local lines = vim.api.nvim_buf_get_lines(bufnr, data.line - 1, data.line, false)
                        line_text = lines[1] or ''
                    end
                    table.insert(items, {
                        mark = char,
                        line = data.line,
                        col = data.col,
                        file = buf_name,
                        abs_file = vim.fn.fnamemodify(buf_name, ':p'),
                        bufnr = bufnr,
                        text = line_text,
                        annotation = nil,
                        stale = false,
                        is_sigil = false,
                        kind = 'builtin',
                        loaded = true,
                        project_root = buf_root,
                        read_only = true,
                    })
                elseif (incl_numbered or scope == 'explorer') and util.is_numbered(char) then
                    -- Numbered marks 0-9 are shada-backed and deletable.
                    local line_text = ''
                    if data.line >= 1 and data.line <= line_count then
                        local lines = vim.api.nvim_buf_get_lines(bufnr, data.line - 1, data.line, false)
                        line_text = lines[1] or ''
                    end
                    table.insert(items, {
                        mark = char,
                        line = data.line,
                        col = data.col,
                        file = buf_name,
                        abs_file = vim.fn.fnamemodify(buf_name, ':p'),
                        bufnr = bufnr,
                        text = line_text,
                        annotation = nil,
                        stale = false,
                        is_sigil = false,
                        kind = 'numbered',
                        loaded = true,
                        project_root = buf_root,
                    })
                end
            end
        end
    end

    -- Sigils (A-Z): from persisted state; may include unloaded files.
    if incl_sigils then
        -- 'all' scope shows sigils from every known root; other scopes use only
        -- the active root so sigils from other projects don't leak in.
        local roots = (scope == 'all') and state.get_all_project_roots() or { state.get_project_root() }

        for _, root in ipairs(roots) do
            if root then
                for char, sigil in pairs(state.get_all_sigils(root)) do
                    -- Resolve to absolute path for buffer lookup and jump.
                    local abs_path = sigil.file
                    if sigil.file and sigil.file:sub(1, 1) ~= '/' then
                        abs_path = root .. '/' .. sigil.file
                    end
                    abs_path = vim.fn.fnamemodify(abs_path, ':p')

                    -- Find the buffer if the file is loaded (needed for live staleness check).
                    local sigil_bufnr = nil
                    for _, b in ipairs(vim.api.nvim_list_bufs()) do
                        if
                            vim.api.nvim_buf_is_loaded(b)
                            and vim.fn.fnamemodify(vim.api.nvim_buf_get_name(b), ':p') == abs_path
                        then
                            sigil_bufnr = b
                            break
                        end
                    end

                    -- Stale check: compare stored content snapshot to current line.
                    -- Only possible when the file is loaded; unloaded files are
                    -- shown without a stale flag.
                    local line_text = ''
                    local stale = false
                    if sigil_bufnr then
                        local lc = vim.api.nvim_buf_line_count(sigil_bufnr)
                        if sigil.line >= 1 and sigil.line <= lc then
                            local lines = vim.api.nvim_buf_get_lines(sigil_bufnr, sigil.line - 1, sigil.line, false)
                            line_text = lines[1] or ''
                        end
                        if sigil.content and line_text ~= sigil.content then
                            stale = true
                        end
                    end

                    table.insert(items, {
                        mark = char,
                        line = sigil.line,
                        col = 0,
                        file = sigil.file,
                        abs_file = abs_path,
                        bufnr = sigil_bufnr,
                        text = line_text,
                        annotation = sigil.note,
                        stale = stale,
                        is_sigil = true,
                        kind = 'sigil',
                        loaded = sigil_bufnr ~= nil,
                        symbol = sigil.symbol,
                        original_content = sigil.content,
                        project_root = root,
                    })
                end
            end
        end
    end

    -- Sort the merged list.
    if config.sort_by == 'position' then
        table.sort(items, function(a, b)
            if a.file ~= b.file then
                return a.file < b.file
            end
            return a.line < b.line
        end)
    elseif config.sort_by == 'alpha' then
        table.sort(items, function(a, b)
            return a.mark < b.mark
        end)
    elseif config.sort_by == 'kind' then
        table.sort(items, function(a, b)
            if a.kind ~= b.kind then
                return a.kind < b.kind
            end
            return a.mark < b.mark
        end)
    end

    return items
end

-- ============================================================
-- Snacks backend
-- ============================================================
-- The snacks backend turns the flat PickerItem list into a two-level grouped
-- tree (dir → file → marks) and passes it to Snacks.picker() as a static
-- item list. Snacks handles fuzzy filtering; we populate `text` and `search`
-- fields with all searchable content so the matcher sees mark char, annotation,
-- file path, and line content together.
--
-- Entry types:
--   header entries  — is_header=true, selectable=false; used for dir/file labels
--   mark entries    — carry a `sigil_data` field pointing at the PickerItem

backends.snacks = {
    open = function(opts)
        local has_snacks, Snacks = pcall(require, 'snacks')
        if not has_snacks then
            vim.notify('sigils.nvim: snacks.nvim required for snacks backend', vim.log.levels.WARN)
            return
        end

        local items = opts.items
        local counts = count_items(items)

        -- When multiple projects are shown, add a project-level header tier and
        -- reduce the middle column width to compensate for the extra indentation.
        local projects = {}
        for _, item in ipairs(items) do
            if item.project_root then
                projects[item.project_root] = true
            end
        end
        local multi_project = vim.tbl_count(projects) > 1
        local middle_width = multi_project and math.max(24, config.max_text_length - 8) or config.max_text_length

        -- Flat list of display entries (headers + mark rows) built by process_items.
        ---@type table[]
        local entries = {}

        --- Group `subset` by dir→file (or file) and append header + mark rows
        --- to `entries`. `level` controls the indent depth.
        local function process_items(subset, level)
            local indent = string.rep('  ', level or 0)
            local grouped = {}

            if config.group_by ~= 'none' then
                for _, item in ipairs(subset) do
                    local dir, file = split_path(item_display_path(item))
                    if config.group_by == 'path' then
                        grouped[dir] = grouped[dir] or {}
                        grouped[dir][file] = grouped[dir][file] or {}
                        table.insert(grouped[dir][file], item)
                    else
                        grouped[file] = grouped[file] or {}
                        table.insert(grouped[file], item)
                    end
                end

                local keys = vim.tbl_keys(grouped)
                table.sort(keys)

                for _, key in ipairs(keys) do
                    table.insert(entries, {
                        text = string.format('%s▸ %s', indent, compact_path(key, config.max_path_length + 20)),
                        is_header = true,
                    })
                    if config.group_by == 'path' then
                        local files = vim.tbl_keys(grouped[key])
                        table.sort(files)
                        for _, file in ipairs(files) do
                            table.insert(entries, {
                                text = string.format('%s  • %s', indent, compact_path(file, config.max_path_length)),
                                is_header = true,
                            })
                            for _, item in ipairs(grouped[key][file]) do
                                table.insert(entries, { item = item, indent = indent .. '    ' })
                            end
                        end
                    else
                        for _, item in ipairs(grouped[key]) do
                            table.insert(entries, { item = item, indent = indent .. '  ' })
                        end
                    end
                end
            else
                for _, item in ipairs(subset) do
                    table.insert(entries, { item = item, indent = indent })
                end
            end
        end

        if multi_project then
            -- Group by project root first, then delegate to process_items per project.
            local by_project = {}
            for _, item in ipairs(items) do
                local root = item.project_root or 'Unknown'
                by_project[root] = by_project[root] or {}
                table.insert(by_project[root], item)
            end
            local roots = vim.tbl_keys(by_project)
            table.sort(roots)
            for _, root in ipairs(roots) do
                local project_name = vim.fn.fnamemodify(root, ':t')
                if project_name == '' then
                    project_name = root
                end
                table.insert(entries, {
                    text = string.format('󱉭 Project: %s', project_name),
                    is_header = true,
                    hl = 'Title',
                })
                process_items(by_project[root], 1)
            end
        else
            process_items(items, 0)
        end

        -- Convert our internal entries into the flat table Snacks.picker() expects.
        -- Snacks requires each item to have a non-empty `text` field.
        local final_entries = {}
        for _, entry in ipairs(entries) do
            local d = entry.item
            local raw_text = entry.text or (d and (d.text or d.annotation or d.mark))
            local text = tostring(raw_text or ' ')
            if text == '' then
                text = ' '
            end

            local safe = {
                text = text,
                word = text,
                is_header = not not entry.is_header,
                selectable = not entry.is_header,
                indent = tostring(entry.indent or ''),
                hl = entry.hl,
                -- Flat fields Snacks uses for sorting / display ordering.
                mark = d and tostring(d.mark or '') or '',
                annotation = d and tostring(d.annotation or '') or '',
                symbol = d and tostring(d.symbol or '') or '',
                stale = d and d.stale or false,
                line = d and d.line or 0,
                col = d and d.col or 0,
                bufnr = d and d.bufnr,
                sigil_data = d,
            }

            if d then
                safe.file = tostring(d.abs_file or d.file or '')
                safe.path = safe.file
                safe.pos = { tonumber(d.line) or 1, tonumber(d.col) or 0 }
                -- Combine all searchable fields into `text`/`search` so Snacks fuzzy
                -- matching sees the mark character, content, path, and annotation.
                safe.text = string.format('[%s] %s %s %s', safe.mark, text, safe.file, safe.annotation)
                safe.search = safe.text
                safe.icon = is_sigil_item(d) and '◆' or '●'
                safe.mid_chunks, safe.mid_used = middle_column(d, middle_width)
                safe.state_label = (config.show_stale and d.stale) and 'stale'
                    or (is_sigil_item(d) and 'sigil' or 'local')
            else
                safe.file = ''
                safe.path = ''
                safe.pos = { 1, 0 }
                safe.state_label = ''
                safe.search = text
            end

            table.insert(final_entries, safe)
        end

        Snacks.picker({
            source = 'sigils',
            title = string.format(
                'Marks (%d total · %d local · %d sigils · %d stale)',
                counts.total,
                counts.local_marks,
                counts.sigils,
                counts.stale
            ),
            items = final_entries,

            --- Row formatter: returns a list of { text, hl } highlight chunks.
            --- Header rows render as a single styled string.
            --- Mark rows render as:  indent | icon mark | middle column | L<line> | state
            format = function(entry)
                if entry.is_header then
                    return { { entry.text, entry.hl or 'Directory' } }
                end
                if not entry.sigil_data then
                    return { { entry.text } }
                end

                local d = entry.sigil_data
                local is_sigil = is_sigil_item(d)
                local is_stale = d.stale == true and config.show_stale
                local icon_hl = is_stale and 'DiagnosticWarn' or (is_sigil and 'DiagnosticInfo' or 'Comment')
                local state_hl = icon_hl

                local row = {
                    { entry.indent or '' },
                    { (entry.icon or '•') .. ' ', icon_hl },
                    { tostring(d.mark), 'Identifier' },
                    { '  ' },
                }

                -- Middle column: pad to fixed width so the right column aligns.
                local used = 0
                for _, chunk in ipairs(entry.mid_chunks or {}) do
                    table.insert(row, { chunk.text, chunk.hl })
                    used = used + vim.fn.strchars(chunk.text)
                end
                local pad = math.max(0, middle_width - used)
                if pad > 0 then
                    table.insert(row, { string.rep(' ', pad), 'Comment' })
                end

                table.insert(row, { '  ' })
                table.insert(row, { string.format('L%-4d ', d.line), 'LineNr' })
                table.insert(row, { entry.state_label or '', state_hl })

                return row
            end,

            confirm = function(picker, entry)
                if picker and picker.close then
                    picker:close()
                end
                if entry and entry.sigil_data then
                    jump_to_item(entry.sigil_data)
                end
            end,

            actions = {
                delete_mark = function(picker, entry)
                    if entry and entry.sigil_data then
                        delete_item(entry.sigil_data)
                        picker:close()
                        M.open({ scope = opts.scope })
                    end
                end,
                rebake_mark = function(picker, entry)
                    if entry and entry.sigil_data then
                        rebake_item(entry.sigil_data)
                        picker:close()
                        M.open({ scope = opts.scope })
                    end
                end,
                edit_annotation = function(picker, entry)
                    if entry and entry.sigil_data then
                        local m = entry.sigil_data
                        picker:close()
                        vim.ui.input(
                            { prompt = 'Annotation for ' .. item_label(m) .. ' ' .. m.mark .. ': ' },
                            function(text)
                                if text == nil then
                                    return
                                end
                                state.set_annotation(m.mark, m.bufnr, text == '' and nil or text)
                                state.save_now()
                                M.open({ scope = opts.scope })
                            end
                        )
                    end
                end,
            },

            win = {
                input = {
                    keys = {
                        [config.keymaps.delete] = { 'delete_mark', mode = { 'n', 'i' } },
                        [config.keymaps.annotate] = { 'edit_annotation', mode = { 'n', 'i' } },
                        [config.keymaps.rebake] = { 'rebake_mark', mode = { 'n', 'i' } },
                    },
                },
            },
        })
    end,
}

-- ============================================================
-- Builtin backend (no external dependencies)
-- ============================================================
-- Uses vim.ui.select for environments without snacks.nvim. Formatting is
-- intentionally minimal; it relies on opts.confirm for the jump so the same
-- jump_to_item path is used.

backends.builtin = {
    open = function(opts)
        local items = opts.items
        if #items == 0 then
            vim.notify('No marks found', vim.log.levels.INFO)
            return
        end

        local labels = {}
        for _, item in ipairs(items) do
            local label = string.format('[%s] %s:%d', item.mark, item_display_path(item), item.line)
            if item.annotation then
                label = label .. ' - ' .. item.annotation
            elseif item.text and item.text ~= '' then
                label = label .. ' - ' .. vim.trim(item.text)
            end
            table.insert(labels, label)
        end

        vim.ui.select(labels, {
            prompt = 'Select Mark:',
            format_item = function(item)
                return item
            end,
        }, function(_, idx)
            if idx then
                opts.confirm(nil, { sigil_data = items[idx] })
            end
        end)
    end,
}

-- ============================================================
-- Public API
-- ============================================================

--- Open the picker for the given scope and backend.
---@param opts? { scope?: string, backend?: string, include_local?: boolean, include_sigils?: boolean }
function M.open(opts)
    opts = opts or {}
    local backend_name = opts.backend or config.backend
    local backend = backends[backend_name]

    if not backend then
        vim.notify('sigils.nvim: picker backend `' .. backend_name .. '` not found', vim.log.levels.ERROR)
        return
    end

    local scope = opts.scope or config.default_scope
    local items = M.get_items({
        scope = scope,
        include_local = opts.include_local,
        include_sigils = opts.include_sigils,
    })

    backend.open({
        items = items,
        scope = scope,
        confirm = function(picker, entry)
            if picker and picker.close then
                picker:close()
            end
            if entry and entry.sigil_data then
                jump_to_item(entry.sigil_data)
            end
        end,
    })
end

-- Convenience shorthands.
function M.open_buffer()
    M.open({ scope = 'buffer' })
end
function M.open_project()
    M.open({ scope = 'project' })
end
function M.open_sigils()
    M.open({ include_local = false, include_sigils = true })
end
function M.open_local()
    M.open({ include_local = true, include_sigils = false })
end

--- Alias for backwards compatibility.
---@param opts? table
function M.marks(opts)
    M.open(opts)
end

--- Alias so callers that stored a reference to the old name still work.
M.build_items = M.get_items

return M
