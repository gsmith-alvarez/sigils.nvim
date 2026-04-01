-- tests/nav_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

local function setup_buffer_with_marks()
  local state = require('sigils.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    'line 1', 'line 2', 'line 3', 'line 4', 'line 5',
    'line 6', 'line 7', 'line 8', 'line 9', 'line 10',
  })
  vim.cmd('delmarks a-z')
  -- Set marks: a on line 3, b on line 7
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.cmd('normal! ma')
  vim.api.nvim_win_set_cursor(0, { 7, 0 })
  vim.cmd('normal! mb')
  state.invalidate(bufnr)
  return bufnr
end

test('next jumps to next mark below cursor', function()
  local nav = require('sigils.nav')
  nav.setup({ cyclic = true })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  nav.next(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 3, 'expected line 3, got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('prev jumps to previous mark above cursor', function()
  local nav = require('sigils.nav')
  nav.setup({ cyclic = true })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  nav.prev(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 3, 'expected line 3, got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('next wraps around when cyclic', function()
  local nav = require('sigils.nav')
  nav.setup({ cyclic = true })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 9, 0 })
  nav.next(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 3, 'expected line 3 (wrap), got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('prev wraps around when cyclic', function()
  local nav = require('sigils.nav')
  nav.setup({ cyclic = true })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  nav.prev(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 7, 'expected line 7 (wrap), got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('next does not wrap when cyclic is false', function()
  local nav = require('sigils.nav')
  nav.setup({ cyclic = false })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 9, 0 })
  nav.next(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 9, 'expected line 9 (no wrap), got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('next does nothing when no marks exist', function()
  local state = require('sigils.state')
  state.reset()
  local nav = require('sigils.nav')
  nav.setup({ cyclic = true })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2' })
  vim.cmd('delmarks a-z')
  state.invalidate(bufnr)

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  nav.next(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 1, 'expected line 1 (no marks), got ' .. pos[1])

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('smart_jump jumps to golem mark in same buffer', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/jump.lua'
  local f = io.open(filepath, 'w')
  f:write('line 1\nline 2\nline 3\nline 4\nline 5\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  state.set_golem('A', { file = 'jump.lua', line = 4, content = 'line 4' })
  state.restore_golems(bufnr)

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local result = nav.smart_jump('A')

  assert(result.jumped == true, 'expected jumped=true')
  assert(vim.api.nvim_win_get_cursor(0)[1] == 4, 'expected cursor on line 4')
  assert(result.stale == false, 'expected stale=false')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('smart_jump returns stale=true when content changed', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/stale.lua'
  local f = io.open(filepath, 'w')
  f:write('modified content\nline 2\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  state.set_golem('B', { file = 'stale.lua', line = 1, content = 'original content' })
  state.restore_golems(bufnr)

  local result = nav.smart_jump('B')
  assert(result.jumped == true, 'expected jumped=true')
  assert(result.stale == true, 'expected stale=true since content diverged')

  vim.cmd('delmarks B')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('smart_jump returns stale=false when content matches', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/fresh.lua'
  local f = io.open(filepath, 'w')
  f:write('exact match\nline 2\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  state.set_golem('C', { file = 'fresh.lua', line = 1, content = 'exact match' })
  state.restore_golems(bufnr)

  local result = nav.smart_jump('C')
  assert(result.stale == false, 'expected stale=false')

  vim.cmd('delmarks C')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

print('All nav tests passed')
