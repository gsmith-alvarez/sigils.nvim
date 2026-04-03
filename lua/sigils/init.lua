local state = require('sigils.state')
local signs = require('sigils.signs')
local nav = require('sigils.nav')
local picker = require('sigils.picker')
local util = require('sigils.util')

local M = {}

local config = {}
local augroup = nil
local buffer_roots = {}
local buffer_paths = {}

local defaults = {
    builtin_marks = {},
    cyclic = true,
    notify = true,
    auto_annotate = false,
    signs = {
        enabled = true,
        lower = { text = '', hl = 'MarkSignHL', priority = 12 },
        upper = { text = '', hl = 'MarkSignUpperHL', priority = 14 },
        builtin = { text = '.', hl = 'MarkSignBuiltinHL', priority = 11 },
    },
    excluded_filetypes = {},
    excluded_buftypes = {},
    keymaps = {
        set_next = { '<leader>ms', 'Set next available mark' },
        toggle_file = { '<leader>mf', 'Toggle current file in project list' },
        toggle = { '<leader>mt', 'Toggle mark at cursor' },
        annotate = { '<leader>ma', 'Annotate mark at cursor' },
        delete_line = { '<leader>md', 'Delete marks on line' },
        delete_buf = { '<leader>mD', 'Delete all marks in buffer' },
        next = { '<leader>m]', 'Next mark' },
        prev = { '<leader>m[', 'Previous mark' },
        pick_all = { '<leader>mm', 'Pick all marks' },
        pick_buf = { '<leader>mM', 'Pick buffer marks' },
        preview = { '<leader>mP', 'Preview mark' },
        toggle_signs = { '<leader>mS', 'Toggle sign column display' },
        rebake = { '<leader>mr', 'Rebake stale sigil at cursor' },
    },
    persist = {
        path = nil, -- auto: <git_root>/.nvim/sigils.json
    },
    project_roots = {
        explicit = {}, -- list of absolute paths to treat as project roots
        markers = {}, -- list of file/dir names to auto-detect project roots (e.g., '.obsidian', 'package.json')
    },
    router = {
        enabled = true,
    },
    fuzzy_rebake = {
        enabled = true,
        radius = 50,
        notify = true,
    },
    picker = {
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
    },
    auto_signcolumn = true,
}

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

local function notify_set(char)
    if util.is_upper(char) then
        notify('Sigil `' .. char .. '` set')
    else
        notify('Mark `' .. char .. '` set')
    end
end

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

local function setup_highlights()
    vim.api.nvim_set_hl(0, 'MarkSignHL', { default = true, link = 'Identifier' })
    vim.api.nvim_set_hl(0, 'MarkSignUpperHL', { default = true, link = 'Identifier' })
    vim.api.nvim_set_hl(0, 'MarkSignBuiltinHL', { default = true, link = 'Comment' })
    vim.api.nvim_set_hl(0, 'MarkSignNumHL', { default = true, link = 'CursorLineNr' })
end

local function project_persist_path(root)
    local persist_path = config.persist.path or (root .. '/.nvim/sigils.json')
    return vim.fn.expand(persist_path)
end

--- Detect project root with priority: explicit > git > markers > getcwd
---@param bufnr integer
---@return string|nil
--- Detect project root with priority: explicit > git > markers > nil
---@param bufnr integer
---@return string|nil
local function detect_project_root(bufnr)
    local buf_name = vim.api.nvim_buf_get_name(bufnr)
    if bufnr > 0 and buf_name ~= '' and buffer_roots[buf_name] then
        return buffer_roots[buf_name]
    end

    local project_roots = config.project_roots or {}
    
    -- Priority 1: Check explicit roots
    local root = util.explicit_root(bufnr, project_roots.explicit)
    if root then
        if buf_name ~= '' then buffer_roots[buf_name] = root end
        return root
    end
    
    -- Priority 2: Check git root
    root = util.git_root(bufnr)
    if root then
        if buf_name ~= '' then buffer_roots[buf_name] = root end
        return root
    end
    
    -- Priority 3: Check marker-based roots
    root = util.marker_root(bufnr, project_roots.markers)
    if root then
        if buf_name ~= '' then buffer_roots[buf_name] = root end
        return root
    end
    
    -- Fallback: current working directory
    return nil
end

--- Public API to detect buffer's project root (for picker, etc.)
---@param bufnr integer
---@return string|nil
function M.detect_buffer_root(bufnr)
    return detect_project_root(bufnr)
end

local function switch_project_context(bufnr)
    local new_root = detect_project_root(bufnr)
    if not new_root then
        return false
    end
    local current_root = state.get_project_root()
    if current_root and vim.fn.fnamemodify(current_root, ':p') == vim.fn.fnamemodify(new_root, ':p') then
        return false
    end

    state.save()
    state.set_project_root(new_root)
    state.set_path(project_persist_path(new_root))
    state.load()
    return true
end

local function setup_keymaps(km)
    local map = function(key, fn, desc)
        vim.keymap.set('n', key[1], fn, { desc = key[2] or desc, silent = true })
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
    if km.preview then
        map(km.preview, M.preview)
    end
    if km.toggle_signs then
        map(km.toggle_signs, M.toggle_signs)
    end
    if km.rebake then
        map(km.rebake, M.rebake)
    end

    if config.router and config.router.enabled then
        vim.keymap.set({'n', 'x', 'o'}, "'", function()
            return nav.router("'")
        end, { expr = true, desc = 'Smart mark router (linewise)', silent = true })

        vim.keymap.set({'n', 'x', 'o'}, "`", function()
            return nav.router("`")
        end, { expr = true, desc = 'Smart mark router (charwise)', silent = true })
    end
end

local function setup_autocmds()
    if augroup then
        vim.api.nvim_del_augroup_by_id(augroup)
    end
    augroup = vim.api.nvim_create_augroup('sigils_nvim', { clear = true })

    vim.api.nvim_create_autocmd('BufEnter', {
        group = augroup,
        callback = function(args)
            local switched = switch_project_context(args.buf)
            signs.attach(args.buf)
            if switched then
                vim.schedule(function()
                    state.restore_sigils(args.buf)
                    signs.refresh(args.buf)
                end)
            end
        end,
    })

    vim.api.nvim_create_autocmd('BufReadPost', {
        group = augroup,
        callback = function(args)
            vim.schedule(function()
                if not vim.api.nvim_buf_is_valid(args.buf) then
                    return
                end
                state.restore_sigils(args.buf)
                local result = state.rehydrate_project_entry(args.buf)
                if result and result.matched then
                    if result.stale then
                        state.save()
                        local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(args.buf), ':t')
                        notify('Project entry stale: ' .. name, vim.log.levels.WARN)
                    end
                end
                signs.refresh(args.buf)
            end)
        end,
    })

    vim.api.nvim_create_autocmd('BufFilePost', {
        group = augroup,
        callback = function(args)
            local buf_name = vim.api.nvim_buf_get_name(args.buf)
            if buf_name ~= '' then
                buffer_roots[buf_name] = nil
            end
        end,
    })

    vim.api.nvim_create_autocmd('MarkSet', {
        group = augroup,
        callback = function(args)
            local bufnr = args.buf
            state.invalidate(bufnr)
            -- Refresh signs immediately so gutter updates without delay
            if vim.api.nvim_buf_is_valid(bufnr) then
                signs.refresh(bufnr)
            end
            -- Defer file I/O and sigil updates to avoid blocking
            vim.schedule(function()
                if not vim.api.nvim_buf_is_valid(bufnr) then
                    return
                end
                local buf_name = vim.api.nvim_buf_get_name(bufnr)
                if buf_name ~= '' then
                    local roots_to_save = {}
                    for _, entry in ipairs(vim.fn.getmarklist()) do
                        local char = entry.mark:sub(2)
                        if util.is_upper(char) then
                            local mark_file = vim.fn.fnamemodify(entry.file, ':p')
                            if mark_file == buf_name then
                                local ok, root = state.update_sigil_from_mark(char, bufnr)
                                if ok and root then
                                    roots_to_save[root] = true
                                end
                            end
                        end
                    end
                    -- Save each modified context
                    for root, _ in pairs(roots_to_save) do
                        state.save(nil, root)
                    end
                end
            end)
        end,
    })

    vim.api.nvim_create_autocmd('VimLeavePre', {
        group = augroup,
        callback = function()
            for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
                if vim.api.nvim_buf_is_loaded(bufnr) then
                    local buf_name = vim.api.nvim_buf_get_name(bufnr)
                    if buf_name ~= '' then
                        for _, entry in ipairs(vim.fn.getmarklist()) do
                            local char = entry.mark:sub(2)
                            if util.is_upper(char) then
                                local mark_file = vim.fn.fnamemodify(entry.file, ':p')
                                if mark_file == buf_name then
                                    state.update_sigil_from_mark(char, bufnr)
                                end
                            end
                        end
                    end
                end
            end
            -- Save ALL loaded contexts, not just the active one
            state.save_all_now()
        end,
    })
end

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

-- Public API

function M.set(char)
    if char then
        vim.cmd('normal! m' .. char)
        notify_set(char)
        if util.is_upper(char) then
            local bufnr = vim.api.nvim_get_current_buf()
            local ok, root = state.update_sigil_from_mark(char, bufnr)
            if ok and root then
                state.save(nil, root)
            end
        end
    else
        vim.ui.input({ prompt = 'Mark: ' }, function(input)
            if input and #input == 1 and util.is_letter(input) then
                vim.cmd('normal! m' .. input)
                notify_set(input)
                if util.is_upper(input) then
                    local bufnr = vim.api.nvim_get_current_buf()
                    local ok, root = state.update_sigil_from_mark(input, bufnr)
                    if ok and root then
                        state.save(nil, root)
                    end
                end
            end
        end)
    end
end

function M.set_next()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)

    -- Check if current line already has a mark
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
    -- signs.refresh(bufnr) is already handled by MarkSet autocmd
    notify_set(char)
end

function M.toggle()
    local bufnr = vim.api.nvim_get_current_buf()
    local cursor = vim.api.nvim_win_get_cursor(0)
    local cur_line = cursor[1]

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
        -- signs.refresh(bufnr) is already handled by MarkSet autocmd (if we were setting, but for delete it might not fire)
        -- Actually MarkSet only fires when a mark is SET. delmarks does NOT fire MarkSet.
        state.invalidate(bufnr)
        signs.refresh(bufnr)
        notify('Marks deleted from line ' .. cur_line)
    else
        M.set_next()
    end
end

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

function M.delete_buf()
    vim.cmd('delmarks a-z')
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    signs.refresh(bufnr)
    notify('All buffer marks deleted', vim.log.levels.WARN)
end

function M.next()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    nav.next(bufnr)
end

function M.prev()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    nav.prev(bufnr)
end

function M.annotate(char)
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    local marks = state.get_marks(bufnr)
    local buf_root = detect_project_root(bufnr)

    local function do_annotate(mark_char)
        if util.is_upper(mark_char) and not state.get_sigil(mark_char) then
            state.update_sigil_from_mark(mark_char, bufnr)
        end
        local current = state.get_annotation(mark_char, bufnr)
        vim.ui.input({
            prompt = 'Annotation for mark ' .. mark_char .. ': ',
            default = current or '',
        }, function(text)
            if text ~= nil then
                if text == '' then
                    text = nil
                end
                state.set_annotation(mark_char, bufnr, text)
                -- Save to the buffer's project root context
                if buf_root then
                    state.save(nil, buf_root)
                else
                    state.save()
                end
                if text then
                    notify('Annotation set for mark `' .. mark_char .. '`')
                else
                    notify('Annotation removed for mark `' .. mark_char .. '`')
                end
            end
        end)
    end

    if char then
        do_annotate(char)
    else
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
            return
        elseif #on_line > 1 then
            local preferred = nil
            for _, m in ipairs(on_line) do
                if util.is_upper(m) then
                    preferred = m
                    break
                end
            end
            do_annotate(preferred or on_line[1])
            return
        end

        vim.ui.input({ prompt = 'Mark to annotate: ' }, function(input)
            if input and #input == 1 and util.is_letter(input) then
                do_annotate(input)
            end
        end)
    end
end

function M.pick(opts)
    picker.open(opts or {})
end

M.picker = picker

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
    local width = 60
    local height = #content
    vim.api.nvim_open_win(float_buf, true, {
        relative = 'cursor',
        row = 1,
        col = 0,
        width = width,
        height = height,
        style = 'minimal',
        border = 'rounded',
    })

    vim.keymap.set('n', 'q', '<cmd>close<CR>', { buffer = float_buf, silent = true })
    vim.keymap.set('n', '<Esc>', '<cmd>close<CR>', { buffer = float_buf, silent = true })
end

function M.refresh()
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    signs.refresh(bufnr)
end

function M.toggle_signs()
    signs.toggle()
end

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

function M.rebake()
    vim.ui.input({ prompt = 'Sigil to rebake: ' }, function(input)
        if input and #input == 1 and util.is_upper(input) then
            local bufnr = vim.api.nvim_get_current_buf()
            vim.cmd('normal! m' .. input)
            local ok, root = state.update_sigil_from_mark(input, bufnr)
            if ok and root then
                state.save(nil, root)
            end
            signs.refresh(bufnr)
            notify('Sigil `' .. input .. '` rebaked')
        end
    end)
end

function M.setup(opts)
    opts = opts or {}
    config = vim.tbl_deep_extend('force', defaults, opts)

    state.reset()
    
    -- Register buffer root detector so state can detect correct project for sigils
    state.set_buffer_root_detector(detect_project_root)

    signs.setup(config)
    nav.setup(config)
    picker.setup(config.picker)

    setup_highlights()

    -- Auto-detect git gutter and adjust sign column if needed
    if config.auto_signcolumn then
        local has_gitsigns = pcall(require, 'gitsigns')
        local has_signify = vim.fn.exists(':SignifyToggle') == 2
        local has_gitgutter = vim.fn.exists(':GitGutterToggle') == 2

        if has_gitsigns or has_signify or has_gitgutter then
            vim.opt.signcolumn = 'yes:2'
        end
    end

    -- Detect project root: try all loaded buffers first, then empty buffer, then getcwd
    local root = nil
    
    -- First, try to find a root from any loaded buffer (other than 0)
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
    
    -- If no loaded buffer matched, try buffer 0 and getcwd
    if not root then
        root = detect_project_root(0) or vim.fn.getcwd()
    end
    
    state.set_project_root(root)

    -- Configure persistence
    local persist_path = project_persist_path(root)
    state.set_path(persist_path)
    state.load()

    setup_autocmds()
    rehydrate_loaded_buffers()

    if config.keymaps ~= false then
        setup_keymaps(config.keymaps)
    end
end

return M
