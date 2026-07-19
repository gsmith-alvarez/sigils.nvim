--- sigils/nav.lua
--- All mark-jump logic: next/prev within a buffer, cross-buffer cycling,
--- smart A-Z sigil jumps with stale detection, and the router that intercepts
--- the ' and ` motion keys.
---
--- Key design decisions:
---   - sorted_buffer_marks does NOT call state.invalidate(). The current
---     buffer is already invalidated by init.lua before nav.next/prev is
---     called; invalidating every other buffer on each keypress would force
---     an unnecessary full mark rescan across all open buffers.
---   - The router returns a string for expr=true mappings. For uppercase marks
---     it emits a <cmd>…<CR> sequence to avoid breaking operator-pending mode.
---     For everything else it returns native keys unchanged so Neovim handles
---     counts, operators, and motion types without any interception.
---   - smart_jump does NOT fall back to native A-Z jumps when a sigil is not
---     found. Falling back would silently use Neovim's global mark store,
---     which can point to a file from a completely different project context.

local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

---@type table  full plugin config, set by M.setup
local config = {}

---@param cfg table
function M.setup(cfg)
    config = cfg
end

-- ============================================================
-- Internal helpers
-- ============================================================

--- Collect all letter marks for a buffer and sort them by line number.
--- Does not invalidate the cache — callers are responsible for invalidating
--- before calling this if they need fresh data (init.lua does this for the
--- current buffer in M.next / M.prev).
---@param bufnr      integer
---@param descending boolean  true for prev navigation (highest line first)
---@return { line: integer, col: integer }[]
local function sorted_buffer_marks(bufnr, descending)
    local marks = state.get_marks(bufnr)
    local sorted = vim.iter(pairs(marks))
        :filter(function(char)
            return util.is_letter(char)
        end)
        :map(function(_, data)
            return { line = data.line, col = data.col }
        end)
        :totable()
    table.sort(sorted, function(a, b)
        if descending then
            return a.line > b.line
        end
        return a.line < b.line
    end)
    return sorted
end

--- Return all loaded, named buffers that contain at least one letter mark,
--- sorted by buffer number (ascending) for a stable cross-buffer cycle order.
--- Unnamed/scratch buffers (name == '') are intentionally excluded: they have
--- no persistent identity and are not meaningful navigation destinations.
---@return integer[]
local function loaded_marked_buffers()
    local out = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) then
            local name = vim.api.nvim_buf_get_name(b)
            if name ~= '' and #sorted_buffer_marks(b, false) > 0 then
                table.insert(out, b)
            end
        end
    end
    table.sort(out, function(a, b)
        return a < b
    end)
    return out
end

--- Given the current buffer, return the next (step=1) or previous (step=-1)
--- buffer in the sorted list of marked buffers. Respects config.cyclic.
---@param cur_buf integer
---@param step    integer  1 or -1
---@return integer|nil
local function next_marked_buffer(cur_buf, step)
    local buffers = loaded_marked_buffers()
    if #buffers == 0 then
        return nil
    end

    local idx = nil
    for i, b in ipairs(buffers) do
        if b == cur_buf then
            idx = i
            break
        end
    end

    -- Current buffer not in the marked list — jump to the first marked buffer.
    if not idx then
        return buffers[1]
    end

    local i = idx + step
    if i > #buffers then
        return config.cyclic and buffers[1] or nil
    elseif i < 1 then
        return config.cyclic and buffers[#buffers] or nil
    end
    return buffers[i]
end

-- ============================================================
-- Public navigation API
-- ============================================================

--- Jump to the next mark below the cursor in the current buffer.
--- If no mark is below, move to the next marked buffer (wrapping if cyclic)
--- and land on its top-most mark. If still nothing, wrap within the current
--- buffer when cyclic is enabled.
---@param bufnr integer
function M.next(bufnr)
    local cur_line = vim.api.nvim_win_get_cursor(0)[1]
    local sorted = sorted_buffer_marks(bufnr, false)

    for _, m in ipairs(sorted) do
        if m.line > cur_line then
            vim.api.nvim_win_set_cursor(0, { m.line, m.col })
            return
        end
    end

    local target_buf = next_marked_buffer(bufnr, 1)
    if target_buf and target_buf ~= bufnr then
        vim.api.nvim_set_current_buf(target_buf)
        local target_marks = sorted_buffer_marks(target_buf, false)
        if #target_marks > 0 then
            vim.api.nvim_win_set_cursor(0, { target_marks[1].line, target_marks[1].col })
        end
        return
    end

    -- Already in the only marked buffer — wrap to the top mark.
    if config.cyclic and #sorted > 0 then
        vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
    end
end

--- Jump to the previous mark above the cursor in the current buffer.
--- Mirror of M.next: falls back to the previous marked buffer and lands on
--- its bottom-most mark.
---@param bufnr integer
function M.prev(bufnr)
    local cur_line = vim.api.nvim_win_get_cursor(0)[1]
    -- Descending order is load-bearing: the loop returns the nearest mark above
    -- the cursor by stopping at the first m.line < cur_line, and the cyclic
    -- wrap uses sorted[1] to land on the bottom-most mark.
    local sorted = sorted_buffer_marks(bufnr, true) -- descending

    for _, m in ipairs(sorted) do
        if m.line < cur_line then
            vim.api.nvim_win_set_cursor(0, { m.line, m.col })
            return
        end
    end

    local target_buf = next_marked_buffer(bufnr, -1)
    if target_buf and target_buf ~= bufnr then
        vim.api.nvim_set_current_buf(target_buf)
        local target_marks = sorted_buffer_marks(target_buf, true)
        if #target_marks > 0 then
            vim.api.nvim_win_set_cursor(0, { target_marks[1].line, target_marks[1].col })
        end
        return
    end

    if config.cyclic and #sorted > 0 then
        vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
    end
end

-- ============================================================
-- Sigil-aware jump (A-Z marks)
-- ============================================================

--- Jump to a lowercase (a-z) mark in the current buffer only.
--- Returns false if the mark is not in the cache, signalling the router to
--- fall back to the native Neovim jump. Never opens or switches buffers.
---@param char  string   a-z mark character
---@param bufnr integer
---@return boolean  true if the jump was performed
function M.jump_local(char, bufnr)
    if not util.is_lower(char) then
        return false
    end
    state.invalidate(bufnr)
    local marks = state.get_marks(bufnr)
    local mark = marks[char]
    if not mark then
        return false
    end
    vim.api.nvim_win_set_cursor(0, { mark.line, mark.col })
    return true
end

---@class SigilJumpResult
---@field jumped  boolean  whether the jump was attempted
---@field stale   boolean  true if the stored content no longer matches the line
---@field healed  boolean  true if fuzzy rebake recovered the correct line
---@field line    integer  final line landed on (only valid when jumped=true)

--- Perform a sigil-aware jump to an A-Z mark.
---
--- Flow:
---   1. Look up the sigil in persisted state (not Neovim's native mark store).
---   2. Open the file if it isn't the current buffer.
---   3. Jump to the stored line.
---   4. Compare the stored content snapshot to the current line content.
---   5. If stale and fuzzy_rebake is enabled, search outward for the snapshot
---      text, update state + the native mark, and re-jump to the healed line.
---
--- Deliberately does not fall back to Neovim's native A-Z mark when the sigil
--- is not found — that could silently jump to a file from a different project.
---@param char      string        A-Z mark character
---@param jump_type string        "'" (linewise) or "`" (charwise)
---@return SigilJumpResult
function M.smart_jump(char, jump_type, opts)
    opts = opts or {}
    local sigil = state.get_sigil(char)
    if not sigil then
        return { jumped = false, stale = false, healed = false, line = 0 }
    end

    -- Resolve the stored identity (may be root-relative) to an absolute path.
    local root = state.get_project_root()
    local abs_path = sigil.file
    if not vim.startswith(abs_path, '/') then
        abs_path = root and (root .. '/' .. abs_path) or abs_path
    end

    -- Open the file only if it differs from the current buffer.
    local cur_buf_name = vim.api.nvim_buf_get_name(0)
    if vim.fn.fnamemodify(cur_buf_name, ':p') ~= vim.fn.fnamemodify(abs_path, ':p') then
        if opts.jumpless then
            -- keepjumps keeps the destination off the jumplist.
            vim.cmd('keepjumps edit ' .. vim.fn.fnameescape(abs_path))
        else
            vim.cmd('edit ' .. vim.fn.fnameescape(abs_path))
        end
    end
    local bufnr = vim.api.nvim_get_current_buf()
    local line_count = vim.api.nvim_buf_line_count(bufnr)
    local target_line = math.min(sigil.line, line_count)
    -- Charwise jumps (`) restore column; linewise jumps (') always land at col 0.
    local target_col = (jump_type == '`' and sigil.col) or 0

    if target_line >= 1 then
        vim.api.nvim_win_set_cursor(0, { target_line, target_col })
    end

    -- Stale detection: compare the line we landed on to the stored snapshot.
    local stale = false
    local healed = false
    if sigil.content then
        local current_content = util.get_line_content(bufnr, target_line)
        if current_content ~= sigil.content then
            stale = true

            local fr = config.fuzzy_rebake
            if fr and fr.enabled then
                local new_line = util.find_line_by_content(bufnr, sigil.content, target_line, fr.radius or 50)
                if new_line then
                    target_line = new_line
                    stale = false
                    healed = true
                    -- Persist the corrected position so future jumps are accurate.
                    sigil.line = new_line
                    state.set_sigil(char, sigil)
                    state.save()
                    pcall(vim.fn.setpos, "'" .. char, { bufnr, new_line, 0, 0 })
                end
            end
        end
    end

    -- Re-apply cursor in case fuzzy rebake moved the target line.
    vim.api.nvim_win_set_cursor(0, { target_line, target_col })
    -- Restore the saved window viewport so the jump lands on the same topline
    -- it had when the sigil was set. Sigil-only by design (see plan).
    if config.router and config.router.view_restore and sigil.view then
        pcall(vim.fn.winrestview, { topline = sigil.view })
    end

    return { jumped = true, stale = stale, healed = healed, line = target_line }
end

-- ============================================================
-- Router — intercepts ' and ` motion keys
-- ============================================================

--- Entry point for the ' and ` expr mappings. Reads the next character and
--- dispatches:
---   A-Z  → smart_jump via <cmd> (avoids interrupting operator-pending mode)
---   else → native keys returned verbatim (preserves counts, operators, etc.)
---
--- The <cmd> form is used for sigil jumps because returning native keys would
--- require the motion to be synchronous, but we may need to open a file.
--- The tradeoff is that cross-file operator motions (e.g. d'A) are limited by
--- Neovim itself and won't work as text-object targets.
---@param jump_type string  "'" or "`"
---@return string  key sequence for the expr mapping to feed back to Neovim
function M.router(jump_type, opts)
    opts = opts or {}

    local ok, char = pcall(vim.fn.getcharstr)
    if not ok or char == '\27' then
        return ''
    end -- Escape cancels

    local count = vim.v.count > 0 and vim.v.count or ''

    if util.is_upper(char) then
        local jopts = opts.jumpless and '{ jumpless = true }' or '{}'
        return string.format(
            "<cmd>lua require('sigils.nav').execute_smart_jump(%q, %q, %s)<CR>",
            char, jump_type, jopts
        )
    end

    if opts.jumpless then
        -- Perform the jump in Lua (keeps it off the jumplist) and return ''
        -- so the expr map does not re-trigger our own mapping.
        M.jump_builtin(char, jump_type)
        return ''
    end

    -- Pass everything else (a-z, builtins, 0-9, etc.) straight to Neovim.
    return count .. jump_type .. char
end
--- Jump to a builtin / lowercase / numbered mark in the current buffer using
--- Lua (so the jumplist is not touched) and return whether the jump happened.
--- Used by the g'/g` router for jumpless navigation. For plain ' / ` the
--- router falls back to Neovim's native jump instead.
---@param char      string  mark character (a-z, 0-9, builtins, ...)
---@param jump_type string  "'" (linewise) or "`" (charwise)
---@return boolean  true if a jump was performed
function M.jump_builtin(char, jump_type)
    local bufnr = vim.api.nvim_get_current_buf()
    state.invalidate(bufnr)
    local m = state.get_marks(bufnr)[char]
    if m and m.line and m.line > 0 then
        -- Charwise jumps (`) restore column; linewise (') land at col 0.
        vim.api.nvim_win_set_cursor(0, { m.line, (jump_type == '`' and m.col) or 0 })
        return true
    end
    return false
end

--- Wrapper called by the <cmd> string emitted from router(). Handles user
--- notifications for stale / healed sigils and falls back to the native jump
--- engine for lowercase marks when the state cache doesn't have the mark.
function M.execute_smart_jump(char, jump_type, opts)
    opts = opts or {}
    if util.is_upper(char) then
        local result = M.smart_jump(char, jump_type, opts)
        if result.healed and config.fuzzy_rebake and config.fuzzy_rebake.notify then
            vim.notify(
                "Sigil '" .. char .. "' was stale — healed to line " .. result.line .. '.',
                vim.log.levels.INFO,
                { title = 'Sigils' }
            )
        elseif result.stale then
            vim.notify(
                "Sigil '" .. char .. "' is stale. Use rebake (<leader>mr) to update.",
                vim.log.levels.WARN,
                { title = 'Sigils' }
            )
        end
    else
        local bufnr = vim.api.nvim_get_current_buf()
        local success = M.jump_local(char, bufnr)
        if not success then
            -- State cache diverged from reality — fall back to native jump.
            vim.cmd('normal! ' .. jump_type .. char)
        end
    end
end

return M
