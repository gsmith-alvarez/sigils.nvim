-- tests/state_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

-- Cache tests
test('get_marks returns table for valid buffer', function()
  local state = require('sigil.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')

  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table', 'expected table')
  assert(marks['a'] ~= nil, 'expected mark a to exist')
  assert(marks['a'].line == 2, 'expected line 2, got ' .. tostring(marks['a'].line))

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_marks returns empty table for buffer with no marks', function()
  local state = require('sigil.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })
  vim.cmd('delmarks a-z')

  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table', 'expected table')
  local letter_count = 0
  for char, _ in pairs(marks) do
    if require('sigil.util').is_letter(char) then
      letter_count = letter_count + 1
    end
  end
  assert(letter_count == 0, 'expected no letter marks, got ' .. letter_count)

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('invalidate causes rescan on next get_marks', function()
  local state = require('sigil.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })

  vim.cmd('delmarks a-z')
  local marks1 = state.get_marks(bufnr)
  local count1 = 0
  for char, _ in pairs(marks1) do
    if require('sigil.util').is_letter(char) then count1 = count1 + 1 end
  end

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')

  -- Without invalidate, cache is stale
  local marks_stale = state.get_marks(bufnr)
  local count_stale = 0
  for char, _ in pairs(marks_stale) do
    if require('sigil.util').is_letter(char) then count_stale = count_stale + 1 end
  end
  assert(count_stale == count1, 'cache should still be stale')

  -- After invalidate, rescan picks up the new mark
  state.invalidate(bufnr)
  local marks2 = state.get_marks(bufnr)
  assert(marks2['a'] ~= nil, 'expected mark a after invalidate')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('clear removes buffer from cache', function()
  local state = require('sigil.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })

  state.get_marks(bufnr)
  state.clear(bufnr)

  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

-- Annotation tests
test('set_annotation and get_annotation roundtrip', function()
  local state = require('sigil.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_project/foo.lua')

  state.set_annotation('a', bufnr, 'entry point', '/tmp/test_project')
  local text = state.get_annotation('a', bufnr, '/tmp/test_project')
  assert(text == 'entry point', 'expected "entry point", got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_annotation returns nil when no annotation exists', function()
  local state = require('sigil.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_project/bar.lua')

  local text = state.get_annotation('z', bufnr, '/tmp/test_project')
  assert(text == nil, 'expected nil')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('set_annotation with nil text deletes annotation', function()
  local state = require('sigil.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_project/baz.lua')

  state.set_annotation('a', bufnr, 'note', '/tmp/test_project')
  state.set_annotation('a', bufnr, nil, '/tmp/test_project')
  local text = state.get_annotation('a', bufnr, '/tmp/test_project')
  assert(text == nil, 'expected nil after delete')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

-- Persistence tests
test('save and load annotations roundtrip', function()
  local state = require('sigil.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  vim.fn.mkdir(test_dir .. '/.nvim', 'p')

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, test_dir .. '/src/main.lua')

  state.set_annotation('a', bufnr, 'main entry', test_dir)
  state.save(test_dir)

  state.reset()
  state.load(test_dir)

  local text = state.get_annotation('a', bufnr, test_dir)
  assert(text == 'main entry', 'expected "main entry" after reload, got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_dir, 'rf')
end)

print('All state tests passed')
