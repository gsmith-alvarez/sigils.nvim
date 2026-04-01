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

test('smart_jump jumps to sigil mark in same buffer', function()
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

  state.set_sigil('A', { file = 'jump.lua', line = 4, content = 'line 4' })
  state.restore_sigils(bufnr)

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

  state.set_sigil('B', { file = 'stale.lua', line = 1, content = 'original content' })
  state.restore_sigils(bufnr)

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

  state.set_sigil('C', { file = 'fresh.lua', line = 1, content = 'exact match' })
  state.restore_sigils(bufnr)

  local result = nav.smart_jump('C')
  assert(result.stale == false, 'expected stale=false')

  vim.cmd('delmarks C')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('smart_jump handles absolute sigil file paths without prefixing project root', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local external_root = vim.fn.tempname()
  vim.fn.mkdir(external_root, 'p')
  local external_file = external_root .. '/utils.lua'
  local f = io.open(external_file, 'w')
  f:write('line 1\nline 2\nline 3\n')
  f:close()

  state.set_sigil('Z', { file = external_file, line = 2, content = 'line 2' })
  local result = nav.smart_jump('Z')

  assert(result.jumped == true, 'expected jumped=true')
  assert(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':p') == vim.fn.fnamemodify(external_file, ':p'),
    'should open absolute sigil path directly')
  assert(vim.api.nvim_win_get_cursor(0)[1] == 2, 'expected cursor on line 2')
  assert(result.stale == false, 'expected stale=false')

  vim.cmd('delmarks Z')
  vim.api.nvim_buf_delete(vim.api.nvim_get_current_buf(), { force = true })
  vim.fn.delete(test_root, 'rf')
  vim.fn.delete(external_root, 'rf')
end)

test('jump_local only jumps within current buffer for lowercase marks', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()
  nav.setup({ cyclic = true })

  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  local f1 = root .. '/jl1.lua'
  local f2 = root .. '/jl2.lua'
  local a = io.open(f1, 'w'); a:write('one\ntwo\nthree\n'); a:close()
  local b = io.open(f2, 'w'); b:write('alpha\nbeta\ngamma\n'); b:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(f1))
  local b1 = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')
  state.invalidate(b1)

  vim.cmd('edit ' .. vim.fn.fnameescape(f2))
  local b2 = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local moved = nav.jump_local('a', b2)
  assert(moved == false, 'should not jump to mark from another buffer')
  assert(vim.api.nvim_get_current_buf() == b2, 'buffer should remain current')

  vim.cmd('buffer ' .. b1)
  moved = nav.jump_local('a', b1)
  assert(moved == true, 'should jump to local mark in current buffer')
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 2, 'expected jump to line 2 in current buffer')

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(b1, { force = true })
  vim.api.nvim_buf_delete(b2, { force = true })
  vim.fn.delete(root, 'rf')
end)

test('next jumps to first mark in next loaded marked buffer at end', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()
  nav.setup({ cyclic = true })

  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  local f1 = root .. '/b1.lua'
  local f2 = root .. '/b2.lua'
  local a = io.open(f1, 'w'); a:write('one\ntwo\nthree\n'); a:close()
  local b = io.open(f2, 'w'); b:write('a\nb\nc\nd\n'); b:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(f1))
  local b1 = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.cmd('normal! ma')
  state.invalidate(b1)

  vim.cmd('edit ' .. vim.fn.fnameescape(f2))
  local b2 = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mb')
  state.invalidate(b2)

  vim.cmd('buffer ' .. b1)
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  nav.next(b1)

  assert(vim.api.nvim_get_current_buf() == b2, 'expected jump to next loaded marked buffer')
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 2, 'expected first mark in new buffer (line 2), got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(b1, { force = true })
  vim.api.nvim_buf_delete(b2, { force = true })
  vim.fn.delete(root, 'rf')
end)

test('prev jumps to last mark in previous loaded marked buffer at top', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()
  nav.setup({ cyclic = true })

  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  local f1 = root .. '/x1.lua'
  local f2 = root .. '/x2.lua'
  local a = io.open(f1, 'w'); a:write('one\ntwo\nthree\nfour\n'); a:close()
  local b = io.open(f2, 'w'); b:write('a\nb\nc\n'); b:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(f1))
  local b1 = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  vim.cmd('normal! ma')
  state.invalidate(b1)

  vim.cmd('edit ' .. vim.fn.fnameescape(f2))
  local b2 = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! mb')
  state.invalidate(b2)

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  nav.prev(b2)

  assert(vim.api.nvim_get_current_buf() == b1, 'expected jump to previous loaded marked buffer')
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 4, 'expected last mark in previous buffer (line 4), got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(b1, { force = true })
  vim.api.nvim_buf_delete(b2, { force = true })
  vim.fn.delete(root, 'rf')
end)

print('All nav tests passed')
