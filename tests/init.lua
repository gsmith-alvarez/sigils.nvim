-- tests/init.lua
-- Minimal test harness for nvim --headless (no plenary)
vim.g.loaded_node_provider = 0
vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_perl_provider = 0

vim.cmd('set shortmess+=F')

local temp_dir = vim.fn.tempname()
vim.fn.mkdir(temp_dir, 'p')

vim.opt.directory = temp_dir
vim.opt.swapfile = false
vim.opt.backup = false
vim.opt.writebackup = false
vim.opt.shadafile = 'NONE'
vim.opt.undofile = false

-- Add plugin to rtp
vim.opt.rtp:append('.')

-- Cleanup on exit
vim.api.nvim_create_autocmd('VimLeavePre', {
  callback = function()
    vim.fn.delete(temp_dir, 'rf')
  end,
})
