-- tests/util_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

-- Mark classification tests
test('is_letter returns true for lowercase', function()
  local util = require('sigils.util')
  assert(util.is_letter('a') == true)
  assert(util.is_letter('z') == true)
end)

test('is_letter returns true for uppercase', function()
  local util = require('sigils.util')
  assert(util.is_letter('A') == true)
  assert(util.is_letter('Z') == true)
end)

test('is_letter returns false for non-letters', function()
  local util = require('sigils.util')
  assert(util.is_letter('.') == false)
  assert(util.is_letter('1') == false)
  assert(util.is_letter('^') == false)
end)

test('is_upper identifies uppercase only', function()
  local util = require('sigils.util')
  assert(util.is_upper('A') == true)
  assert(util.is_upper('Z') == true)
  assert(util.is_upper('a') == false)
  assert(util.is_upper('.') == false)
end)

test('is_lower identifies lowercase only', function()
  local util = require('sigils.util')
  assert(util.is_lower('a') == true)
  assert(util.is_lower('z') == true)
  assert(util.is_lower('A') == false)
  assert(util.is_lower('.') == false)
end)

test('is_builtin identifies builtin marks', function()
  local util = require('sigils.util')
  assert(util.is_builtin('.') == true)
  assert(util.is_builtin('^') == true)
  assert(util.is_builtin('<') == true)
  assert(util.is_builtin('>') == true)
  assert(util.is_builtin("'") == true)
  assert(util.is_builtin('a') == false)
  assert(util.is_builtin('A') == false)
end)

-- Buffer exclusion tests
test('is_excluded returns true for excluded filetype', function()
  local util = require('sigils.util')
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.bo[bufnr].filetype = 'neo-tree'
  local config = {
    excluded_filetypes = { 'neo-tree', 'lazy' },
    excluded_buftypes = {},
  }
  assert(util.is_excluded(bufnr, config) == true)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('is_excluded returns true for excluded buftype', function()
  local util = require('sigils.util')
  -- nvim_create_buf(false, true) creates a scratch buffer with buftype='nofile'
  local bufnr = vim.api.nvim_create_buf(false, true)
  local config = {
    excluded_filetypes = {},
    excluded_buftypes = { 'nofile', 'terminal' },
  }
  assert(util.is_excluded(bufnr, config) == true)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('is_excluded returns false for normal buffer', function()
  local util = require('sigils.util')
  local bufnr = vim.api.nvim_create_buf(true, false)
  local config = {
    excluded_filetypes = { 'neo-tree' },
    excluded_buftypes = { 'nofile' },
  }
  assert(util.is_excluded(bufnr, config) == false)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

-- Git root tests
test('git_root returns string for git repo', function()
  local util = require('sigils.util')
  local root = util.git_root(0)
  assert(type(root) == 'string', 'expected string, got ' .. type(root))
end)

-- Path helpers
test('relative_path strips root prefix', function()
  local util = require('sigils.util')
  local rel = util.relative_path('/home/user/project/lua/foo.lua', '/home/user/project')
  assert(rel == 'lua/foo.lua', 'expected lua/foo.lua, got ' .. tostring(rel))
end)

test('relative_path handles trailing slash', function()
  local util = require('sigils.util')
  local rel = util.relative_path('/home/user/project/lua/foo.lua', '/home/user/project/')
  assert(rel == 'lua/foo.lua', 'expected lua/foo.lua, got ' .. tostring(rel))
end)

test('normalize_path returns absolute path for relative input', function()
  local util = require('sigils.util')
  local abs = util.normalize_path('some_file.txt')
  assert(abs:sub(1, 1) == '/', 'expected absolute path, got ' .. tostring(abs))
  assert(abs:match('some_file%.txt$'), 'expected path to end with some_file.txt, got ' .. tostring(abs))
end)

test('relpath returns relative path inside root', function()
  local util = require('sigils.util')
  local rel = util.relpath('/home/user/project/lua/foo.lua', '/home/user/project')
  assert(rel == 'lua/foo.lua', 'expected lua/foo.lua, got ' .. tostring(rel))
end)

test('relpath returns nil for path outside root', function()
  local util = require('sigils.util')
  local rel = util.relpath('/other/place/foo.lua', '/home/user/project')
  assert(rel == nil, 'expected nil, got ' .. tostring(rel))
end)

test('marker_root finds marker directory upward', function()
  local util = require('sigils.util')
  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. '/sub/deep', 'p')
  vim.fn.mkdir(root .. '/.obsidian', 'p')

  local filepath = root .. '/sub/deep/note.txt'
  local f = io.open(filepath, 'w')
  f:write('hello\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  local found = util.marker_root(bufnr, { '.obsidian' })
  assert(found == root, 'expected root ' .. root .. ', got ' .. tostring(found))

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(root, 'rf')
end)

test('marker_root returns nil when no marker exists', function()
  local util = require('sigils.util')
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')

  local filepath = root .. '/plain.txt'
  local f = io.open(filepath, 'w')
  f:write('hello\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  local found = util.marker_root(bufnr, { '.definitely-not-here-sigils' })
  assert(found == nil, 'expected nil, got ' .. tostring(found))

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(root, 'rf')
end)

test('get_line_content returns line text', function()
  local util = require('sigils.util')
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'first line', 'second line', 'third line' })

  assert(util.get_line_content(bufnr, 1) == 'first line', 'expected "first line"')
  assert(util.get_line_content(bufnr, 2) == 'second line', 'expected "second line"')
  assert(util.get_line_content(bufnr, 3) == 'third line', 'expected "third line"')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_line_content returns nil for out-of-range line', function()
  local util = require('sigils.util')
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'one', 'two' })

  assert(util.get_line_content(bufnr, 999) == nil, 'expected nil for line 999')
  assert(util.get_line_content(bufnr, 0) == nil, 'expected nil for line 0')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_line_content returns nil for invalid buffer', function()
  local util = require('sigils.util')
  assert(util.get_line_content(99999, 1) == nil, 'expected nil for invalid bufnr')
end)

print('All util tests passed')
