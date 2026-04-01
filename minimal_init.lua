-- minimal_init.lua

-- Set the leader key FIRST (Space is the modern standard)
vim.g.mapleader = ' '
vim.g.maplocalleader = ' ' -- Good practice to set both

-- Disable netrw to prevent packpath errors
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

-- Ignore default config and data directories
vim.opt.packpath = {}
vim.opt.runtimepath:append('.')

-- Load the plugin
require('sigils').setup()

-- Set a test keymap or command
vim.keymap.set('n', '<leader>t', function()
    print('Plugin loaded!')
end)
