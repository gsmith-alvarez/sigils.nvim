--- sigils/init.lua
--- Plugin entry point and public API. This module owns:
---   - The merged config table
---   - The autocmd group (BufEnter, BufReadPost, BufFilePost, MarkSet, VimLeavePre)
---   - All public-facing functions (set, toggle, delete, next, prev, …)
---   - Project root detection and context switching
---   - Keymap registration
---
--- Dependency graph (no cycles):
---   init  →  state, signs, nav, picker, util
---   nav   →  state, util
---   signs →  state, util
---   picker→  state, util   (init is required lazily inside picker to avoid a cycle)
---   state →  util
---   util  →  (none)

local state = require('sigils.state')
local signs = require('sigils.signs')
local nav = require('sigils.nav')
local picker = require('sigils.picker')
local util = require('sigils.util')

local M = {}

---@type table  merged config (defaults + user opts), populated in M.setup
local config = {}

---@type integer|nil  augroup id; recreated on each setup() call
local augroup = nil

--- Per-buffer-name cache of detected project roots. Keyed by absolute buffer
--- file path so we skip the three-strategy detection on every BufEnter.
--- Invalidated in BufFilePost (file rename) and when a rename changes the dir.
---@type table<string, string>
local buffer_roots = {}

-- ============================================================
-- Default configuration
-- ============================================================

---@class SignConfig
---@field text     string  sign column glyph
---@field hl       string  highlight group name
---@field priority integer extmark priority (higher wins over lower)

---@class SignsConfig
---@field enabled boolean
---@field lower   SignConfig
---@field upper   SignConfig
---@field builtin SignConfig

---@class KeymapEntry  { [1]: string key, [2]: string description }

---@class SigilsConfig
---@field builtin_marks      { enabled: boolean, chars: string[] }  builtin/auto-set marks to render in the gutter (off by default)
---@field cyclic             boolean        wrap at buffer/project edges during next/prev
---@field notify             boolean        show notifications on mark operations
---@field persist            { path: string|nil }
---@field router             { enabled: boolean }
---@field fuzzy_rebake       { enabled: boolean, radius: integer, notify: boolean }
---@field signs              SignsConfig
---@field auto_signcolumn    boolean        widen signcolumn when a git sign plugin is detected
---@field excluded_filetypes string[]
---@field excluded_buftypes  string[]
---@field keymaps            table<string, KeymapEntry>|false
---@field project_roots      { explicit: string[], markers: string[] }
---@field picker             table

local defaults = {
    builtin_marks = { enabled = false, chars = { '.', '^', '[', ']', '<', '>' } }, -- builtin/auto-set marks in gutter (off by default)
    cyclic = true,
    notify = true,

    persist = {
        path = nil, -- auto: stdpath('state')/sigils.json
        async = true, -- non-blocking libuv write (default on; see state.save_now_async)
    },

    router = {
        enabled = true,
        view_restore = true, -- restore saved window topline on sigil jumps
    },

    fuzzy_rebake = {
        enabled = true, -- try to auto-heal drifted sigils on jump
        radius = 50, -- lines to search in each direction
        notify = true, -- inform the user when healing succeeds
    },

    signs = {
        enabled = true,
        lower = { text = '', hl = 'MarkSignHL', priority = 12 },
        upper = { text = '', hl = 'MarkSignUpperHL', priority = 14 },
        numbered = { text = '', hl = 'MarkSignNumHL', priority = 10 },
        builtin = { text = '.', hl = 'MarkSignBuiltinHL', priority = 11 },
    },
    numbered_marks = { enabled = false }, -- render shada 0-9 marks (off by default)

    -- When true, sigils detects whether gitsigns/signify/gitgutter is loaded
    -- and widens signcolumn to 'yes:2' to prevent sign overlap.
    auto_signcolumn = true,

    excluded_filetypes = {},
    excluded_buftypes = {},

    keymaps = {
        set_next = { '<leader>ms', 'Set next available mark' },
        toggle_file = { '<leader>mf', 'Toggle current file in project list' },
        toggle = { '<leader>mt', 'Toggle mark at cursor' },
        annotate = { '<leader>ma', 'Annotate mark at cursor' },
        delete_line = { '<leader>md', 'Delete marks on line' },
        delete_buf = { '<leader>mD', 'Delete all marks in buffer' },
        next = { ']m', 'Next mark' },
        prev = { '[m', 'Previous mark' },
        pick_all = { '<leader>mm', 'Pick all marks' },
        pick_buf = { '<leader>mM', 'Pick buffer marks' },
        restore_selection = { '<leader>mg', 'Restore last visual selection' },
        explorer = { '<leader>mx', 'Explore all marks' },
        preview = { '<leader>mP', 'Preview mark' },
        toggle_signs = { '<leader>mS', 'Toggle sign column display' },
        rebake = { '<leader>mr', 'Rebake stale sigil at cursor' },
    },

    project_roots = {
        explicit = {}, -- absolute paths always treated as project roots
        markers = {}, -- file/dir names that trigger root detection (e.g. '.obsidian')
    },

    picker = {
        backend = 'snacks',
        default_scope = 'all', -- 'buffer' | 'project' | 'all'
        group_by = 'path', -- 'path' | 'file' | 'none'
        sort_by = 'position', -- 'position' | 'alpha' | 'kind'
        show_stale = true,
        show_annotations = true,
        max_path_length = 42,
        max_text_length = 48,
        keymaps = {
            delete = '<C-x>',
            rebake = '<C-r>',
            annotate = '<C-e>',
        },
        include_numbered = false, -- surface 0-9 marks in the picker
        include_builtin = false, -- surface builtin marks in the picker
    },
}

-- ============================================================
-- Internal helpers
-- ============================================================

--- Show a notification using snacks.nvim if available, otherwise vim.notify.
--- Respects config.notify — when false, all notifications are suppressed.
---@param msg   string
---@param level integer|nil  vim.log.levels constant; defaults to INFO
local function notify(msg, level)
    if not config.notify then
        return
    end
    level = level or vim.log.levels.INFO
    local has_snacks, Snacks = pcall(require, 'snacks')
    if has_snacks and Snacks.notify then
        Snacks.notify(msg, { level = level, timeout = 1500 })
    else
        vim.notify(msg, level)
    end
end

---@param char string  any mark character
local function notify_set(char)
    if util.is_upper(char) then
        notify('Sigil `' .. char .. '` set')
    else
        notify('Mark `' .. char .. '` set')
    end
end

--- Return the next unused a-z mark character in the buffer, or nil if all 26
--- are taken. Scans a→z in alphabetical order.
---@param bufnr integer
---@return string|nil
local function next_available_mark(bufnr)
    local marks = state.get_marks(bufnr)
    for i = 97, 122 do
        local char = string.char(i)
        if not marks[char] then
            return char
        end
    end
    return nil
end

--- Register plugin highlight groups with `default = true` so users can
--- override them in their colorscheme without needing to re-run setup.
local function setup_highlights()
    vim.api.nvim_set_hl(0, 'MarkSignHL', { default = true, link = 'Identifier' })
    vim.api.nvim_set_hl(0, 'MarkSignUpperHL', { default = true, link = 'Identifier' })
    vim.api.nvim_set_hl(0, 'MarkSignBuiltinHL', { default = true, link = 'Comment' })
    vim.api.nvim_set_hl(0, 'MarkSignNumHL', { default = true, link = 'CursorLineNr' })
end

--- Return the absolute path to the shared sigils.json file.
--- All projects share this single file; data is keyed by project root inside it.
--- If the user supplied a custom persist.path it is used (expanded) directly.
---@return string
local function project_persist_path()
    if config.persist.path then
        return vim.fn.expand(config.persist.path)
    end
    return vim.fn.stdpath('state') .. '/sigils.json'
end

-- ============================================================
-- Project root detection
-- ============================================================

--- Resolve the project root for a buffer using the three-strategy cascade:
---   1. explicit_root  – user-declared paths in config.project_roots.explicit
---   2. git_root       – walks up to find .git
---   3. marker_root    – walks up looking for config.project_roots.markers
---
--- Results are cached in buffer_roots by file name so subsequent BufEnter
--- events for the same file are O(1). The cache is invalidated on BufFilePost.
---@param bufnr integer
---@return string|nil
local function detect_project_root(bufnr)
    local buf_name = vim.api.nvim_buf_get_name(bufnr)
    if bufnr > 0 and buf_name ~= '' and buffer_roots[buf_name] then
        return buffer_roots[buf_name]
    end

    local project_roots = config.project_roots or {}

    local root = util.explicit_root(bufnr, project_roots.explicit)
    if root then
        if buf_name ~= '' then
            buffer_roots[buf_name] = root
        end
        return root
    end

    root = util.git_root(bufnr)
    if root then
        if buf_name ~= '' then
            buffer_roots[buf_name] = root
        end
        return root
    end

    root = util.marker_root(bufnr, project_roots.markers)
    if root then
        if buf_name ~= '' then
            buffer_roots[buf_name] = root
        end
        return root
    end

    return nil
end

--- Public wrapper used by picker.lua (injected via state.set_buffer_root_detector)
--- and directly by M.annotate to pin saves to the correct context.
---@param bufnr integer
---@return string|nil
function M.detect_buffer_root(bufnr)
    return detect_project_root(bufnr)
end

--- Switch state's active project context when the buffer's root differs from
--- the current one. Saves the outgoing context first to avoid data loss.
--- Returns true if a switch actually occurred.
---@param bufnr integer
---@return boolean  switched
local function switch_project_context(bufnr)
    local new_root = detect_project_root(bufnr)
    if not new_root then
        return false
    end

    local current_root = state.get_project_root()
    if current_root and vim.fn.fnamemodify(current_root, ':p') == vim.fn.fnamemodify(new_root, ':p') then
        return false -- already in the right context
    end

    state.save()
    state.set_project_root(new_root)
    state.load()
    return true
end

-- ============================================================
-- Keymap setup
-- ============================================================

--- Register all normal-mode keymaps from the config.keymaps table.
--- Each entry is { key_string, description }. A nil entry means "don't map".
--- The router (' and `) is registered separately as expr mappings so it can
--- return different key sequences depending on which mark character follows.
---@param km table  config.keymaps
local function setup_keymaps(km)
    local function map(key, fn)
        vim.keymap.set('n', key[1], fn, { desc = key[2], silent = true })
    end

    if km.set_next then
        map(km.set_next, M.set_next)
    end
    if km.toggle_file then
        map(km.toggle_file, M.toggle_file)
    end
    if km.toggle then
        map(km.toggle, M.toggle)
    end
    if km.annotate then
        map(km.annotate, M.annotate)
    end
    if km.delete_line then
        map(km.delete_line, M.delete_line)
    end
    if km.delete_buf then
        map(km.delete_buf, M.delete_buf)
    end
    if km.next then
        map(km.next, M.next)
    end
    if km.prev then
        map(km.prev, M.prev)
    end
    if km.preview then
        map(km.preview, M.preview)
    end
    if km.toggle_signs then
        map(km.toggle_signs, M.toggle_signs)
    end
    if km.rebake then
        map(km.rebake, M.rebake)
    end
    if km.restore_selection then
        map(km.restore_selection, M.restore_selection)
    end
    if km.explorer then
        map(km.explorer, function()
            M.marks_explorer()
        end)
    end

    if km.pick_all then
        map(km.pick_all, function()
            M.pick({ scope = 'all' })
        end)
    end
    if km.pick_buf then
        map(km.pick_buf, function()
            M.pick({ scope = 'buffer' })
        end)
    end

    if config.router and config.router.enabled then
        -- expr = true: the function returns a key string Neovim feeds back into
        -- the input stream. This preserves operator-pending mode for a-z jumps.
        vim.keymap.set({ 'n', 'x', 'o' }, "'", function()
            return nav.router("'")
        end, { expr = true, desc = 'Smart mark router (linewise)', silent = true })

        vim.keymap.set({ 'n', 'x', 'o' }, '`', function()
            return nav.router('`')
        end, { expr = true, desc = 'Smart mark router (charwise)', silent = true })
        -- Jumpless routing: g'/g` jump without touching the jumplist.
        -- Uppercase sigils still use the smart jumpless jump; every other
        -- mark falls back to Neovim's native jumpless behaviour.
        vim.keymap.set({ 'n', 'x', 'o' }, "g'", function()
            return nav.router("'", { jumpless = true })
        end, { expr = true, desc = 'Smart jumpless jump (linewise)', silent = true })
        vim.keymap.set({ 'n', 'x', 'o' }, 'g`', function()
            return nav.router('`', { jumpless = true })
        end, { expr = true, desc = 'Smart jumpless jump (charwise)', silent = true })
    end
end

-- ============================================================
-- Autocmd setup
-- ============================================================

local function setup_autocmds()
    -- Tear down any previous augroup so setup() is idempotent.
    if augroup then
        vim.api.nvim_del_augroup_by_id(augroup)
    end
    augroup = vim.api.nvim_create_augroup('sigils_nvim', { clear = true })

    -- BufEnter: switch project context when crossing into a different root,
    -- attach sign listeners, and restore sigil marks if the context switched.
    vim.api.nvim_create_autocmd('BufEnter', {
        group = augroup,
        callback = function(args)
            local switched = switch_project_context(args.buf)
            signs.attach(args.buf)
            if switched then
                -- Defer so the buffer is fully entered before we set marks.
                vim.schedule(function()
                    state.restore_sigils(args.buf)
                    signs.refresh(args.buf)
                end)
            end
        end,
    })

    -- BufReadPost: fired after a buffer is populated from disk. Restore sigil
    -- marks (they may have been cleared by the read) and rehydrate the project
    -- file entry's content snapshot for staleness tracking.
    vim.api.nvim_create_autocmd('BufReadPost', {
        group = augroup,
        callback = function(args)
            vim.schedule(function()
                if not vim.api.nvim_buf_is_valid(args.buf) then
                    return
                end
                state.restore_sigils(args.buf)
                local result = state.rehydrate_project_entry(args.buf)
                if result and result.matched and result.stale then
                    state.save()
                    local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(args.buf), ':t')
                    notify('Project entry stale: ' .. name, vim.log.levels.WARN)
                end
                signs.refresh(args.buf)
            end)
        end,
    })

    -- BufFilePost: fired when a buffer is renamed (`:file`, `:saveas`, etc.).
    -- Invalidate both the per-buffer-name root cache in this module and the
    -- directory-level git root cache in util so the renamed file is re-probed.
    vim.api.nvim_create_autocmd('BufFilePost', {
        group = augroup,
        callback = function(args)
            local buf_name = vim.api.nvim_buf_get_name(args.buf)
            if buf_name ~= '' then
                buffer_roots[buf_name] = nil
                util.clear_root_cache(vim.fn.fnamemodify(buf_name, ':p:h'))
            end
        end,
    })

    -- MarkSet: fired by Neovim whenever a mark is set (but NOT on delmarks).
    -- Neovim 0.13 provides structured args.data = { name, line, col }, which
    -- lets us skip the O(n) getmarklist() scan entirely.
    -- Two-phase response:
    --   1. Synchronous: invalidate cache + refresh signs immediately so the
    --      gutter updates without a perceptible lag.
    --   2. For A-Z marks: update sigil state and schedule a debounced save.
    --      File I/O is deferred so it never blocks the mark-set keystroke.
    vim.api.nvim_create_autocmd('MarkSet', {
        group = augroup,
        callback = function(args)
            local bufnr = args.buf
            state.invalidate(bufnr)
            if vim.api.nvim_buf_is_valid(bufnr) then
                signs.refresh(bufnr)
            end

            -- Structured data path (0.13+): we know exactly which mark moved.
            if args.data and args.data.name then
                local char = args.data.name
                if util.is_upper(char) then
                    vim.schedule(function()
                        if not vim.api.nvim_buf_is_valid(bufnr) then
                            return
                        end
                        local changed, root = state.update_sigil_from_mark(char, bufnr)
                        if changed and root then
                            state.save(root)
                        end
                    end)
                end
                return
            end

            -- Fallback: scan the global mark list to find A-Z marks in this
            -- buffer (kept for older builds without args.data).
            vim.schedule(function()
                if not vim.api.nvim_buf_is_valid(bufnr) then
                    return
                end
                local buf_name = vim.api.nvim_buf_get_name(bufnr)
                if buf_name == '' then
                    return
                end

                -- Collect the set of roots that need saving to avoid
                -- redundant saves when multiple A-Z marks are set at once.
                local roots_to_save = {}
                for _, entry in ipairs(vim.fn.getmarklist()) do
                    local char = entry.mark:sub(2) -- strip leading "'"
                    local mark_file = vim.fn.fnamemodify(entry.file, ':p')
                    if util.is_upper(char) and mark_file == buf_name then
                        local changed, root = state.update_sigil_from_mark(char, bufnr)
                        if changed and root then
                            roots_to_save[root] = true
                        end
                    end
                end

                for root in pairs(roots_to_save) do
                    state.save(root)
                end
            end)
        end,
    })

    -- VimLeavePre: final flush before Neovim exits. Snapshot every loaded A-Z
    -- mark and then immediately write all contexts, bypassing the debounce
    -- timer. This handles the case where a debounce timer was still pending.
    vim.api.nvim_create_autocmd('VimLeavePre', {
        group = augroup,
        callback = function()
            for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
                if vim.api.nvim_buf_is_loaded(bufnr) then
                    local buf_name = vim.api.nvim_buf_get_name(bufnr)
                    if buf_name ~= '' then
                        for _, entry in ipairs(vim.fn.getmarklist()) do
                            local char = entry.mark:sub(2)
                            local mark_file = vim.fn.fnamemodify(entry.file, ':p')
                            if util.is_upper(char) and mark_file == buf_name then
                                state.update_sigil_from_mark(char, bufnr)
                            end
                        end
                    end
                end
            end
            state.save_all_now()
        end,
    })
end

--- Rehydrate sigil marks and project file entries for buffers that were
--- already loaded before setup() ran (e.g. files passed on the command line,
--- or setup() called late via a plugin manager event).
local function rehydrate_loaded_buffers()
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
            local name = vim.api.nvim_buf_get_name(bufnr)
            if name ~= '' then
                state.restore_sigils(bufnr)
                local result = state.rehydrate_project_entry(bufnr)
                if result and result.matched then
                    state.save()
                end
                signs.refresh(bufnr)
            end
        end
    end
end

-- ============================================================
-- Public API
-- ============================================================

--- Set a specific mark character at the cursor, or prompt for one.
--- For A-Z marks, also snapshots the sigil and schedules a save.
---@param char string|nil  mark character; nil triggers vim.ui.input prompt
function M.set(char)
    if char then
        vim.cmd('normal! m' .. char)
        notify_set(char)
        if util.is_upper(char) then
            local bufnr = vim.api.nvim_get_current_buf()
            local changed, root = state.update_sigil_from_mark(char, bufnr)
            if changed and root then
                state.save(root)
            end
        end
    else
        vim.ui.input({ prompt = 'Mark: ' }, function(input)
            if input and #input == 1 and util.is_letter(input) then
                vim.cmd('normal! m' .. input)
                notify_set(input)
                if util.is_upper(input) then
                    local bufnr = vim.api.nvim_get_current_buf()
                    local changed, root = state.update_sigil_from_mark(input, bufnr)
                    if changed and root then
                        state.save(root)
                    end
                end
            end
        end)
    end
end

--- Auto-assign the next available a-z mark at the cursor. Refuses if the
--- current line already has a mark (one mark per line enforced).
function M.set_next()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    local cur_line = vim.api.nvim_win_get_cursor(0)[1]
    local marks = state.get_marks(bufnr)

    for char, data in pairs(marks) do
        if util.is_letter(char) and data.line == cur_line then
            notify('Line already has a mark `' .. char .. '`', vim.log.levels.WARN)
            return
        end
    end

    local char = next_available_mark(bufnr)
    if not char then
        notify('No available marks (a-z all used)', vim.log.levels.WARN)
        return
    end
    vim.cmd('normal! m' .. char)
    -- signs.refresh is handled by the MarkSet autocmd above.
    notify_set(char)
end

--- Toggle a lowercase mark on the current line: if marks exist, delete them;
--- if the line is clean, set the next available mark.
--- Only operates on a-z marks — uppercase sigils are not toggled this way.
function M.toggle()
    local bufnr = vim.api.nvim_get_current_buf()
    local cur_line = vim.api.nvim_win_get_cursor(0)[1]
    local marks = state.get_marks(bufnr)

    local marks_on_line = {}
    for char, data in pairs(marks) do
        if util.is_lower(char) and data.line == cur_line then
            table.insert(marks_on_line, char)
        end
    end

    if #marks_on_line > 0 then
        for _, char in ipairs(marks_on_line) do
            vim.cmd('delmarks ' .. char)
        end
        -- delmarks does NOT fire MarkSet, so we must invalidate and refresh manually.
        state.invalidate(bufnr)
        signs.refresh(bufnr)
        notify('Marks deleted from line ' .. cur_line)
    else
        M.set_next()
    end
end

--- Delete a specific mark character. For A-Z also removes the sigil entry.
---@param char string  a-z or A-Z
function M.delete(char)
    if not char or not util.is_letter(char) then
        return
    end
    local bufnr = vim.api.nvim_get_current_buf()
    vim.cmd('delmarks ' .. char)
    if util.is_upper(char) then
        state.delete_sigil(char)
        state.save()
    end
    state.invalidate(bufnr)
    signs.refresh(bufnr)
    notify('Mark `' .. char .. '` deleted', vim.log.levels.WARN)
end

--- Delete all letter marks on the current line. Removes sigil entries for any
--- A-Z marks and schedules a save.
function M.delete_line()
    local bufnr = vim.api.nvim_get_current_buf()
    local cur_line = vim.api.nvim_win_get_cursor(0)[1]
    state.invalidate(bufnr)
    local marks = state.get_marks(bufnr)
    for char, data in pairs(marks) do
        if util.is_letter(char) and data.line == cur_line then
            vim.cmd('delmarks ' .. char)
            if util.is_upper(char) then
                state.delete_sigil(char)
            end
        end
    end
    state.save()
    state.invalidate(bufnr)
    signs.refresh(bufnr)
end

--- Delete all letter marks (a-z and A-Z) in the current buffer.
--- Sigil entries for any A-Z marks that point to this buffer are also removed
--- from persisted state and a save is scheduled.
function M.delete_buf()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    local marks = state.get_marks(bufnr)
    for char, _ in pairs(marks) do
        if util.is_letter(char) then
            vim.cmd('delmarks ' .. char)
            if util.is_upper(char) then
                state.delete_sigil(char)
            end
        end
    end
    state.save()
    state.invalidate(bufnr)
    signs.refresh(bufnr)
    notify('All buffer marks deleted', vim.log.levels.WARN)
end

--- Jump to the next mark (]m). Invalidates the cache first so navigation
--- reflects any marks set since the last refresh.
function M.next()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    nav.next(bufnr)
end

--- Jump to the previous mark ([m).
function M.prev()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    nav.prev(bufnr)
end

--- Add or edit an annotation for a mark. Accepts an optional explicit char;
--- otherwise auto-detects the mark on the current line (prefers uppercase).
--- When multiple marks share a line, uppercase is chosen first; if still
--- ambiguous, falls back to a prompt.
---@param char string|nil  explicit mark character, or nil to auto-detect
function M.annotate(char)
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    local marks = state.get_marks(bufnr)
    local buf_root = detect_project_root(bufnr)

    local function do_annotate(mark_char)
        -- Ensure the sigil entry exists before annotating (may not if the
        -- A-Z mark was set before this session started).
        if util.is_upper(mark_char) and not state.get_sigil(mark_char) then
            state.update_sigil_from_mark(mark_char, bufnr)
        end
        local current = state.get_annotation(mark_char, bufnr)
        vim.ui.input({
            prompt = 'Annotation for mark ' .. mark_char .. ': ',
            default = current or '',
        }, function(text)
            if text == nil then
                return
            end -- user cancelled
            text = text == '' and nil or text
            state.set_annotation(mark_char, bufnr, text)
            if buf_root then
                state.save(buf_root)
            else
                state.save()
            end
            if text then
                notify('Annotation set for mark `' .. mark_char .. '`')
            else
                notify('Annotation removed for mark `' .. mark_char .. '`')
            end
        end)
    end

    if char then
        do_annotate(char)
        return
    end

    local cur_line = vim.api.nvim_win_get_cursor(0)[1]
    local on_line = {}
    for mark_char, data in pairs(marks) do
        if util.is_letter(mark_char) and data.line == cur_line then
            table.insert(on_line, mark_char)
        end
    end

    table.sort(on_line)
    if #on_line == 1 then
        do_annotate(on_line[1])
    elseif #on_line > 1 then
        -- Prefer uppercase so the persistent note lands on the sigil.
        local preferred = nil
        for _, m in ipairs(on_line) do
            if util.is_upper(m) then
                preferred = m
                break
            end
        end
        do_annotate(preferred or on_line[1])
    else
        vim.ui.input({ prompt = 'Mark to annotate: ' }, function(input)
            if input and #input == 1 and util.is_letter(input) then
                do_annotate(input)
            end
        end)
    end
end

---@param opts? table  forwarded to picker.open
function M.pick(opts)
    picker.open(opts or {})
end
--- Open the mark explorer for the current buffer (or an explicit scope).
--- Lists every mark kind — local, sigils, builtins, and numbered — with
--- quick delete (see :SigilsMarks for the picker keymaps).
---@param scope? string  forwarded to picker.open (defaults to 'explorer')
function M.marks_explorer(scope)
    picker.open({ scope = scope or 'explorer' })
end

--- Direct access to the picker module for advanced usage.
M.picker = picker

--- Show a floating preview of the mark on the current line: surrounding
--- context lines + annotation if present. q / <Esc> close the float.
function M.preview()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    local marks = state.get_marks(bufnr)
    local cur_line = vim.api.nvim_win_get_cursor(0)[1]

    local mark_char = nil
    for char, data in pairs(marks) do
        if util.is_letter(char) and data.line == cur_line then
            mark_char = char
            break
        end
    end

    if not mark_char then
        notify('No mark on current line', vim.log.levels.WARN)
        return
    end

    local data = marks[mark_char]
    local lines = vim.api.nvim_buf_get_lines(bufnr, math.max(0, data.line - 6), data.line + 5, false)
    local annotation = state.get_annotation(mark_char, bufnr)

    local content = { 'Mark `' .. mark_char .. '` — line ' .. data.line }
    if annotation then
        table.insert(content, 'Annotation: ' .. annotation)
    end
    table.insert(content, string.rep('─', 40))
    for _, line in ipairs(lines) do
        table.insert(content, line)
    end

    local float_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(float_buf, 0, -1, false, content)
    vim.api.nvim_open_win(float_buf, true, {
        relative = 'cursor',
        row = 1,
        col = 0,
        width = 60,
        height = #content,
        style = 'minimal',
        border = 'rounded',
        footer = ' mark ' .. mark_char .. (annotation and ' · annotated' or '') .. ' ',
        footer_pos = 'center',
    })
    vim.keymap.set('n', 'q', '<cmd>close<CR>', { buf = float_buf, silent = true })
    vim.keymap.set('n', '<Esc>', '<cmd>close<CR>', { buf = float_buf, silent = true })
end

--- Force-refresh signs for the current buffer (useful after external changes).
function M.refresh()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    signs.refresh(bufnr)
end

--- Toggle sign column visibility for all attached buffers.
function M.toggle_signs()
    signs.toggle()
end
--- Re-select the last visual selection (mirrors native |gv|) and benefit from
--- the '< '>' signs sigils now renders. Delegates to native gv.
function M.restore_selection()
    vim.cmd('normal! gv')
end

--- Add or remove the current buffer's file from the persistent project file list.
function M.toggle_file()
    local path = vim.api.nvim_buf_get_name(0)
    if path == '' then
        notify('Cannot toggle unnamed buffer', vim.log.levels.WARN)
        return
    end
    local bufnr = vim.api.nvim_get_current_buf()
    local added = state.toggle_project_file(path, bufnr)
    state.save()
    if added then
        notify('Added to project list: ' .. vim.fn.fnamemodify(path, ':t'))
    else
        notify('Removed from project list: ' .. vim.fn.fnamemodify(path, ':t'))
    end
end

--- Manually re-snapshot an A-Z sigil at the current cursor position.
--- Use this when the content at the sigil's stored line has changed and fuzzy
--- rebake cannot find a match (i.e. the line is gone, not just shifted).
function M.rebake()
    vim.ui.input({ prompt = 'Sigil to rebake: ' }, function(input)
        if input and #input == 1 and util.is_upper(input) then
            local bufnr = vim.api.nvim_get_current_buf()
            vim.cmd('normal! m' .. input)
            local changed, root = state.update_sigil_from_mark(input, bufnr)
            if changed and root then
                state.save(root)
            end
            signs.refresh(bufnr)
            notify('Sigil `' .. input .. '` rebaked')
        end
    end)
end

-- ============================================================
-- Setup
-- ============================================================

--- Initialise the plugin. Safe to call multiple times (autocmds are torn down
--- and recreated, state is reset). All options are optional — `opts = {}` gives
--- the full default experience.
---@param opts SigilsConfig|nil
function M.setup(opts)
    opts = opts or {}
    config = vim.tbl_deep_extend('force', defaults, opts)

    state.reset()

    -- Inject the root detector so state.update_sigil_from_mark can resolve
    -- buffer roots without importing this module (circular require guard).
    state.set_buffer_root_detector(detect_project_root)

    signs.setup(config)
    nav.setup(config)
    picker.setup(config.picker)

    setup_highlights()

    -- Widen signcolumn when a git sign plugin is present so our signs and
    -- theirs don't overlap in the same column slot.
    if config.auto_signcolumn then
        local has_gitsigns = vim.fn.exists(':Gitsigns') == 2
        local has_signify = vim.fn.exists(':SignifyToggle') == 2
        local has_gitgutter = vim.fn.exists(':GitGutterToggle') == 2
        if has_gitsigns or has_signify or has_gitgutter then
            vim.opt.signcolumn = 'yes:2'
        end
    end

    -- Initial root detection: scan loaded buffers first (covers the common
    -- case where setup() is called after files are opened via lazy loading),
    -- then fall back to buffer 0 / cwd.
    local root = nil
    for bufnr = 1, vim.fn.bufnr('$') do
        if vim.api.nvim_buf_is_valid(bufnr) then
            local buf_name = vim.api.nvim_buf_get_name(bufnr)
            if buf_name ~= '' then
                root = detect_project_root(bufnr)
                if root then
                    break
                end
            end
        end
    end
    if not root then
        root = detect_project_root(0) or vim.fn.getcwd()
    end

    state.set_project_root(root)
    state.set_path(project_persist_path())
    state.set_async(config.persist and config.persist.async == true)
    state.load()

    setup_autocmds()
    rehydrate_loaded_buffers()
    -- Mark explorer + delmarks wrapper + selection-restore commands.
    vim.api.nvim_create_user_command('SigilsMarks', function(o)
        M.marks_explorer((o.args ~= '' and o.args) or nil)
    end, { nargs = '*', desc = 'sigils: explore all marks (incl. builtin + numbered)' })

    vim.api.nvim_create_user_command('SigilsDelmarks', function(o)
        vim.cmd('delmarks ' .. (o.args ~= '' and o.args or ''))
    end, { nargs = '*', desc = 'sigils: delete marks (wrapper around :delmarks)' })

    vim.api.nvim_create_user_command('SigilsRestoreSelection', function()
        M.restore_selection()
    end, { desc = 'sigils: re-select last visual selection (gv)' })

    if config.keymaps ~= false then
        setup_keymaps(type(config.keymaps) == 'table' and config.keymaps or defaults.keymaps)
    end
end

return M
