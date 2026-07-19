--- sigils/health.lua
--- `:checkhealth sigils` — runtime checks (optional deps, persist path).

local M = {}

local function persist_report()
    local path = vim.fn.stdpath('state') .. '/sigils.json'
    local dir = vim.fn.fnamemodify(path, ':h')
    if vim.fn.isdirectory(dir) == 0 then
        local ok = pcall(vim.fn.mkdir, dir, 'p')
        if not ok then
            vim.health.error('Cannot create default state directory: ' .. dir)
            return
        end
    end
    local w = vim.fn.filewritable(dir)
    if w == 2 then
        vim.health.ok('Default persist directory is writable: `' .. dir .. '`')
    elseif w == 1 then
        vim.health.warn('Default persist directory may be read-only: `' .. dir .. '`')
    else
        vim.health.warn('Could not verify writability of: `' .. dir .. '`')
    end
    vim.health.info('Default sigils file: `' .. path .. '` (override with `persist.path` in setup)')
end

function M.check()
    vim.health.start('sigils.nvim')

    if vim.fn.has('nvim-0.13') == 1 then
        vim.health.ok('Neovim version >= 0.13')
    else
        vim.health.error('sigils.nvim requires Neovim 0.13 or newer')
    end

    local has_snacks = pcall(require, 'snacks')
    if has_snacks then
        vim.health.ok('`snacks.nvim` is installed (picker UI and optional notifications)')
    else
        vim.health.warn(
            '`snacks.nvim` is not installed — `:lua require("snacks")` failed. '
                .. 'The picker falls back to `vim.ui.select`; notifications use `vim.notify`.'
        )
    end

    if vim.fn.exists(':Gitsigns') == 2 then
        vim.health.ok('`gitsigns.nvim` is active — `auto_signcolumn` can widen the sign column when enabled')
    else
        vim.health.info('`gitsigns.nvim` not active (optional — only affects `auto_signcolumn` heuristics)')
    end

    -- Report how the plugin was installed (vim.pack.get lists managed plugins).
    local installed_via_pack = false
    for _, p in ipairs(vim.pack.get()) do
        local name = (p.spec and p.spec.name) or ''
        if name:find('sigils', 1, true) then
            installed_via_pack = true
            local rev = p.rev and (' @ ' .. p.rev:sub(1, 8)) or ''
            vim.health.ok('Installed via vim.pack (`' .. name .. '`' .. rev .. ')')
            break
        end
    end
    if not installed_via_pack then
        vim.health.info('Not managed by vim.pack (manual rtp or another plugin manager)')
    end

    persist_report()
end

return M
