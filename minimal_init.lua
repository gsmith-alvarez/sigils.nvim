-- minimal_init.lua
-- Ignore default config and data directories
vim.opt.packpath = {}
vim.opt.runtimepath:append('.')

-- Load the plugin
require('sigils').setup()

-- Set a test keymap or command
vim.keymap.set('n', '<leader>t', function()
    print('Plugin loaded!')
end)
