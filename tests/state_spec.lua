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

-- === Cache tests (unchanged from V1) ===

test('get_marks returns table for valid buffer', function()
  local state = require('sigils.state')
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
  local state = require('sigils.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })
  vim.cmd('delmarks a-z')

  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table', 'expected table')
  local letter_count = 0
  for char, _ in pairs(marks) do
    if require('sigils.util').is_letter(char) then
      letter_count = letter_count + 1
    end
  end
  assert(letter_count == 0, 'expected no letter marks, got ' .. letter_count)

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('invalidate causes rescan on next get_marks', function()
  local state = require('sigils.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')

  local marks1 = state.get_marks(bufnr)
  assert(marks1['a'] ~= nil, 'expected mark a')

  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.cmd('normal! mb')

  local marks2 = state.get_marks(bufnr)
  assert(marks2['b'] == nil, 'cache should be stale, b should not appear yet')

  state.invalidate(bufnr)
  local marks3 = state.get_marks(bufnr)
  assert(marks3['b'] ~= nil, 'after invalidate, b should appear')

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('clear removes buffer from cache', function()
  local state = require('sigils.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })

  state.get_marks(bufnr)
  state.clear(bufnr)
  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table', 'get_marks should still return a table after clear')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

-- === Sigil tests ===

test('set_sigil and get_sigil roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  state.set_sigil('A', { file = 'src/main.lua', line = 10, note = 'entry', symbol = nil, content = 'fn main()' })
  local g = state.get_sigil('A')
  assert(g ~= nil, 'expected sigil A to exist')
  assert(g.file == 'src/main.lua', 'expected file src/main.lua, got ' .. tostring(g.file))
  assert(g.line == 10, 'expected line 10, got ' .. tostring(g.line))
  assert(g.note == 'entry', 'expected note "entry"')
  assert(g.content == 'fn main()', 'expected content "fn main()"')
end)

test('get_sigil returns nil for unset mark', function()
  local state = require('sigils.state')
  state.reset()
  assert(state.get_sigil('Z') == nil, 'expected nil for unset sigil')
end)

test('delete_sigil removes entry', function()
  local state = require('sigils.state')
  state.reset()

  state.set_sigil('B', { file = 'foo.lua', line = 1 })
  assert(state.get_sigil('B') ~= nil, 'sigil B should exist')
  state.delete_sigil('B')
  assert(state.get_sigil('B') == nil, 'sigil B should be deleted')
end)

test('get_all_sigils returns full table', function()
  local state = require('sigils.state')
  state.reset()

  state.set_sigil('A', { file = 'a.lua', line = 1 })
  state.set_sigil('C', { file = 'c.lua', line = 5 })

  local all = state.get_all_sigils()
  assert(all['A'] ~= nil, 'expected sigil A')
  assert(all['C'] ~= nil, 'expected sigil C')
  assert(all['B'] == nil, 'expected no sigil B')
end)

test('save and load sigils roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'

  state.set_path(persist_file)
  state.set_sigil('A', { file = 'src/main.lua', line = 42, note = 'Main Loop', symbol = 'run', content = 'fn main()' })
  state.set_sigil('B', { file = 'lib/util.lua', line = 10, note = nil, symbol = nil, content = 'local M = {}' })
  state.save()

  state.reset()
  state.set_path(persist_file)
  state.load()

  local a = state.get_sigil('A')
  assert(a ~= nil, 'sigil A should survive roundtrip')
  assert(a.file == 'src/main.lua', 'file mismatch')
  assert(a.line == 42, 'line mismatch')
  assert(a.note == 'Main Loop', 'note mismatch')
  assert(a.symbol == 'run', 'symbol mismatch')
  assert(a.content == 'fn main()', 'content mismatch')

  local b = state.get_sigil('B')
  assert(b ~= nil, 'sigil B should survive roundtrip')
  assert(b.note == nil, 'B note should be nil')

  vim.fn.delete(test_dir, 'rf')
end)

test('save creates .nvim directory', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'

  state.set_path(persist_file)
  state.set_sigil('A', { file = 'x.lua', line = 1 })
  state.save()

  assert(vim.fn.isdirectory(test_dir .. '/.nvim') == 1, '.nvim directory should be created')

  vim.fn.delete(test_dir, 'rf')
end)

test('load handles missing file gracefully', function()
  local state = require('sigils.state')
  state.reset()
  state.set_path('/tmp/nonexistent_dir_12345/sigils.json')
  state.load() -- should not error
  assert(state.get_sigil('A') == nil, 'no sigils after loading missing file')
end)

test('load handles malformed JSON gracefully', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  vim.fn.mkdir(test_dir, 'p')
  local path = test_dir .. '/sigils.json'
  local f = io.open(path, 'w')
  f:write('this is not json {{{')
  f:close()

  state.set_path(path)
  state.load() -- should not error
  assert(state.get_sigil('A') == nil, 'no sigils after loading malformed JSON')

  vim.fn.delete(test_dir, 'rf')
end)

test('update_sigil_from_mark snapshots mark and content', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root .. '/src', 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/src/app.lua'
  local f = io.open(filepath, 'w')
  f:write('local M = {}\nfunction M.run()\n  print("hi")\nend\nreturn M\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')

  state.update_sigil_from_mark('A', bufnr)

  local g = state.get_sigil('A')
  assert(g ~= nil, 'sigil A should exist')
  assert(g.file == 'src/app.lua', 'expected relative path src/app.lua, got ' .. tostring(g.file))
  assert(g.line == 2, 'expected line 2, got ' .. tostring(g.line))
  assert(g.content == 'function M.run()', 'expected content "function M.run()", got ' .. tostring(g.content))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('update_sigil_from_mark preserves existing note', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  -- Pre-set a sigil with a note
  state.set_sigil('A', { file = 'foo.lua', line = 1, note = 'Important spot', content = 'old content' })

  local filepath = test_root .. '/foo.lua'
  local f = io.open(filepath, 'w')
  f:write('new content\nsecond line\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! mA')

  state.update_sigil_from_mark('A', bufnr)

  local g = state.get_sigil('A')
  assert(g.note == 'Important spot', 'note should be preserved, got ' .. tostring(g.note))
  assert(g.content == 'new content', 'content should be updated')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('restore_sigils sets vim marks', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/target.lua'
  local f = io.open(filepath, 'w')
  f:write('line 1\nline 2\nline 3\nline 4\nline 5\n')
  f:close()

  state.set_sigil('A', { file = 'target.lua', line = 3, content = 'line 3' })

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  vim.cmd('delmarks A')
  state.restore_sigils(bufnr)

  local pos = vim.fn.getpos("'A")
  assert(pos[2] == 3, 'mark A should be on line 3, got ' .. tostring(pos[2]))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('get_annotation returns sigil note for A-Z', function()
  local state = require('sigils.state')
  state.reset()

  state.set_sigil('A', { file = 'x.lua', line = 1, note = 'the entry point' })

  local bufnr = vim.api.nvim_create_buf(true, false)
  local text = state.get_annotation('A', bufnr)
  assert(text == 'the entry point', 'expected "the entry point", got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('set_annotation updates sigil note for A-Z', function()
  local state = require('sigils.state')
  state.reset()

  state.set_sigil('A', { file = 'x.lua', line = 1, note = nil })

  local bufnr = vim.api.nvim_create_buf(true, false)
  state.set_annotation('A', bufnr, 'new note')

  local g = state.get_sigil('A')
  assert(g.note == 'new note', 'expected "new note", got ' .. tostring(g.note))

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('set_annotation stores volatile a-z mark annotation in-session', function()
  local state = require('sigils.state')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  state.set_annotation('a', bufnr, 'local note')
  assert(state.get_annotation('a', bufnr) == 'local note', 'expected local note for a-z mark')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('local a-z annotation is removed when set to nil', function()
  local state = require('sigils.state')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  state.set_annotation('a', bufnr, 'local note')
  state.set_annotation('a', bufnr, nil)
  assert(state.get_annotation('a', bufnr) == nil, 'expected nil after clearing local annotation')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('local a-z annotation survives save/load roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'
  local local_file = test_dir .. '/notes.lua'
  vim.fn.mkdir(test_dir, 'p')
  local f = io.open(local_file, 'w')
  f:write('line 1\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(local_file))
  local bufnr = vim.api.nvim_get_current_buf()

  state.set_path(persist_file)
  state.set_annotation('a', bufnr, 'keep me')
  state.set_sigil('A', { file = 'notes.lua', line = 1, note = 'sigil note' })
  state.save()

  state.reset()
  state.set_path(persist_file)
  vim.cmd('edit ' .. vim.fn.fnameescape(local_file))
  local bufnr2 = vim.api.nvim_get_current_buf()
  state.load()

  assert(state.get_annotation('a', bufnr2) == 'keep me', 'local annotation should persist')
  local g = state.get_sigil('A')
  assert(g and g.note == 'sigil note', 'sigil data should persist too')

  vim.api.nvim_buf_delete(bufnr2, { force = true })
  vim.fn.delete(test_dir, 'rf')
end)

test('pinned files survive save/load roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'
  vim.fn.mkdir(test_dir, 'p')

  local file1 = test_dir .. '/a.lua'
  local file2 = test_dir .. '/b.lua'
  local f1 = io.open(file1, 'w'); f1:write('a\n'); f1:close()
  local f2 = io.open(file2, 'w'); f2:write('b\n'); f2:close()

  state.set_path(persist_file)
  state.toggle_pinned_file(file1)
  state.toggle_pinned_file(file2)
  state.save()

  state.reset()
  state.set_path(persist_file)
  state.load()

  local pinned = state.get_pinned_files()
  assert(#pinned == 2, 'expected 2 pinned files')
  assert(state.is_pinned_file(file1), 'file1 should be pinned')
  assert(state.is_pinned_file(file2), 'file2 should be pinned')

  vim.fn.delete(test_dir, 'rf')
end)

test('content field survives save/load roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'

  state.set_path(persist_file)
  state.set_sigil('A', { file = 'x.lua', line = 1, content = 'fn main() {' })
  state.save()

  state.reset()
  state.set_path(persist_file)
  state.load()

  local g = state.get_sigil('A')
  assert(g.content == 'fn main() {', 'content should survive roundtrip')

  vim.fn.delete(test_dir, 'rf')
end)

test('update_sigil_from_mark sets symbol to nil when aerial unavailable', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/nosymbol.lua'
  local f = io.open(filepath, 'w')
  f:write('local x = 1\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! mA')

  state.update_sigil_from_mark('A', bufnr)
  local g = state.get_sigil('A')
  assert(g.symbol == nil, 'symbol should be nil without aerial')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

print('All state tests passed')
