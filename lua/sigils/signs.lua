--- sigils/signs.lua
--- Responsible for placing and clearing extmark-based signs in the sign column
--- for all tracked marks (lowercase a-z, uppercase A-Z, and optional builtins).
---
--- Design notes:
---   - A single shared namespace (`sigils_signs`) is used for all extmarks so
---     that a single `nvim_buf_clear_namespace` call wipes everything cleanly.
---   - Buffers are attached lazily on BufEnter via signs.attach(). Once
---     attached, the buffer's on_lines / on_reload callbacks keep signs in sync
---     automatically without needing explicit refresh calls from outside.
---   - `attached_bufs` tracks which buffers have an active nvim_buf_attach so
---     we never double-attach (which would result in duplicate callbacks).
---   - Signs are never placed on excluded filetypes/buftypes (e.g. neo-tree).

local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

--- Single shared extmark namespace for all sign-column marks.
--- Using one namespace means we can clear all of our extmarks atomically
--- without touching extmarks placed by other plugins.
local ns = vim.api.nvim_create_namespace('sigils_signs')

---@type table  config reference set by M.setup; see init.lua defaults
local config = {}

---@type table<integer, true>  set of bufnrs that have been attached
local attached_bufs = {}

-- ============================================================
-- Setup
-- ============================================================

--- Store the plugin config so refresh/attach can read sign styles and
--- exclusion lists. Called once from init.lua during setup().
---@param cfg table  full plugin config table
function M.setup(cfg)
    config = cfg
end

-- ============================================================
-- Refresh
-- ============================================================

--- Recompute and redraw all signs for a buffer.
--- Clears the namespace first so stale signs from deleted marks don't linger.
--- Safe to call redundantly — guards for invalid buffers and disabled signs.
---@param bufnr integer
function M.refresh(bufnr)
    if not config.signs or not config.signs.enabled then
        return
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end
    if util.is_excluded(bufnr, config) then
        return
    end

    -- Wipe all previously placed signs for this buffer in one call.
    vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

    local marks = state.get_marks(bufnr)

    -- Builtin/auto-set marks (`.`, `^`, `[`, `]`, `<`, `>`, `'`, …) render only
    -- when the user opts in via config.builtin_marks.enabled. The char list may
    -- be the new table form `{ enabled, chars }` or the legacy bare-list form
    -- `{ '.', '^', … }` (treated as disabled, for back-compat).
    local builtin_cfg = config.builtin_marks
    local builtin_enabled = type(builtin_cfg) == 'table' and builtin_cfg.enabled or false
    local builtin_chars = (type(builtin_cfg) == 'table' and builtin_cfg.chars) or builtin_cfg or {}
    local builtin_set = {}
    for _, b in ipairs(builtin_chars) do
        builtin_set[b] = true
    end

    for char, data in pairs(marks) do
        local sign_cfg
        if util.is_lower(char) then
            sign_cfg = config.signs.lower
        elseif util.is_upper(char) then
            sign_cfg = config.signs.upper
        elseif util.is_builtin(char) and builtin_enabled and builtin_set[char] then
            -- Only render builtins the user explicitly opted into.
            sign_cfg = config.signs.builtin
        elseif util.is_numbered(char) and config.numbered_marks and config.numbered_marks.enabled then
            sign_cfg = config.signs.numbered
        end

        if sign_cfg and data.line > 0 then
            local line_count = vim.api.nvim_buf_line_count(bufnr)
            -- Clamp to last line in case the buffer shrank since the mark was set.
            local line = math.min(data.line, line_count)
            -- pcall guards against the rare case where the buffer becomes invalid
            -- between the valid-check above and the actual API call.
            pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, line - 1, 0, {
                sign_text = char,
                sign_hl_group = sign_cfg.hl,
                priority = sign_cfg.priority,
            })
        end
    end
end

-- ============================================================
-- Attach
-- ============================================================

--- Attach incremental sign refresh to a buffer via nvim_buf_attach.
--- After the first attach the buffer drives its own sign updates through
--- on_lines (text edits) and on_reload (`:e!` / external changes).
--- on_detach cleans up state so GC'd buffers don't stay in attached_bufs.
---@param bufnr integer
function M.attach(bufnr)
    if attached_bufs[bufnr] then
        return
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end
    if util.is_excluded(bufnr, config) then
        return
    end

    attached_bufs[bufnr] = true

    vim.api.nvim_buf_attach(bufnr, false, {
        on_lines = function(_, buf)
            -- Mark cache is stale after any edit — invalidate so the next
            -- get_marks() call rescans from Neovim's mark store.
            state.invalidate(buf)
            vim.schedule(function()
                M.refresh(buf)
            end)
        end,
        on_reload = function(_, buf)
            -- Buffer was reloaded from disk (e.g. after git checkout or :e!).
            -- Marks may have shifted, so invalidate and redraw.
            state.invalidate(buf)
            vim.schedule(function()
                M.refresh(buf)
            end)
        end,
        on_detach = function(_, buf)
            -- Buffer is being unloaded or deleted. Remove from tracking and clear
            -- the mark cache entry so memory isn't retained for a dead buffer.
            attached_bufs[buf] = nil
            state.clear(buf)
        end,
    })

    M.refresh(bufnr)
end

-- ============================================================
-- Toggle
-- ============================================================

--- Toggle sign column visibility at runtime without restarting the plugin.
--- When re-enabling, all currently attached buffers are refreshed immediately.
--- When disabling, the namespace is cleared in every attached buffer so signs
--- disappear instantly rather than waiting for the next edit event.
function M.toggle()
    config.signs.enabled = not config.signs.enabled
    if config.signs.enabled then
        for bufnr in pairs(attached_bufs) do
            if vim.api.nvim_buf_is_valid(bufnr) then
                state.invalidate(bufnr)
                M.refresh(bufnr)
            end
        end
    else
        for bufnr in pairs(attached_bufs) do
            if vim.api.nvim_buf_is_valid(bufnr) then
                vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
            end
        end
    end
end

return M
