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
  state.set_project_root('/tmp')

  state.set_sigil('A', { file = 'src/main.lua', line = 10, note = 'entry', content = 'fn main()' })
  local g = state.get_sigil('A')
  assert(g ~= nil, 'expected sigil A to exist')
  assert(g.file == 'src/main.lua', 'expected file src/main.lua, got ' .. tostring(g.file))
  assert(g.line == 10, 'expected line 10, got ' .. tostring(g.line))
  assert(g.note == 'entry', 'expected note "entry"')
  assert(g.content == 'fn main()', 'expected content "fn main()"')
end)

test('set_sigil ignores lowercase marks to keep local marks volatile', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')

  state.set_sigil('a', { file = 'local.lua', line = 1, note = 'should not persist' })
  assert(state.get_sigil('a') == nil, 'lowercase mark must not be persisted as sigil')
  assert(state.get_all_sigils()['a'] == nil, 'lowercase key must not exist in sigils table')
end)

test('get_sigil returns nil for unset mark', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')
  assert(state.get_sigil('Z') == nil, 'expected nil for unset sigil')
end)

test('delete_sigil removes entry', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')

  state.set_sigil('B', { file = 'foo.lua', line = 1 })
  assert(state.get_sigil('B') ~= nil, 'sigil B should exist')
  state.delete_sigil('B')
  assert(state.get_sigil('B') == nil, 'sigil B should be deleted')
end)

test('delete_sigil ignores lowercase marks', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')

  state.set_sigil('A', { file = 'a.lua', line = 1 })
  state.delete_sigil('a')
  assert(state.get_sigil('A') ~= nil, 'lowercase delete must not affect uppercase sigils')
end)

test('get_all_sigils returns full table', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')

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

  state.set_project_root(test_dir)
  state.set_path(persist_file)
  state.set_sigil('A', { file = 'src/main.lua', line = 42, note = 'Main Loop', content = 'fn main()' })
  state.set_sigil('B', { file = 'lib/util.lua', line = 10, note = nil, content = 'local M = {}' })
  state.save_now()

  state.reset()
  state.set_project_root(test_dir)
  state.set_path(persist_file)
  state.load()

  local a = state.get_sigil('A')
  assert(a ~= nil, 'sigil A should survive roundtrip')
  assert(a.file == 'src/main.lua', 'file mismatch')
  assert(a.line == 42, 'line mismatch')
  assert(a.note == 'Main Loop', 'note mismatch')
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

  state.set_project_root(test_dir)
  state.set_path(persist_file)
  state.set_sigil('A', { file = 'x.lua', line = 1 })
  state.save_now()

  assert(vim.fn.isdirectory(test_dir .. '/.nvim') == 1, '.nvim directory should be created')

  vim.fn.delete(test_dir, 'rf')
end)

test('load handles missing file gracefully', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')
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

  state.set_project_root(test_dir)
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

test('update_sigil_from_mark keeps absolute file path when outside project root', function()
  local state = require('sigils.state')
  state.reset()

  local project_root = vim.fn.tempname()
  vim.fn.mkdir(project_root, 'p')
  state.set_project_root(project_root)

  local external_root = vim.fn.tempname()
  vim.fn.mkdir(external_root, 'p')
  local filepath = external_root .. '/outside.lua'
  local f = io.open(filepath, 'w')
  f:write('alpha\nbeta\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mQ')

  state.update_sigil_from_mark('Q', bufnr)
  local g = state.get_sigil('Q')
  assert(g ~= nil, 'sigil Q should exist')
  assert(vim.startswith(g.file, '/'), 'file should remain absolute when outside root')
  assert(vim.fn.fnamemodify(g.file, ':p') == vim.fn.fnamemodify(filepath, ':p'), 'absolute path mismatch')

  vim.cmd('delmarks Q')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(project_root, 'rf')
  vim.fn.delete(external_root, 'rf')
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

test('restore_sigils is isolated by project root relative paths', function()
  local state = require('sigils.state')
  state.reset()

  local root1 = vim.fn.tempname()
  local root2 = vim.fn.tempname()
  vim.fn.mkdir(root1, 'p')
  vim.fn.mkdir(root2, 'p')

  local file1 = root1 .. '/main.lua'
  local file2 = root2 .. '/main.lua'
  local f1 = io.open(file1, 'w'); f1:write('r1\nr1\n'); f1:close()
  local f2 = io.open(file2, 'w'); f2:write('r2\nr2\n'); f2:close()

  state.set_project_root(root1)
  state.set_sigil('A', { file = 'main.lua', line = 2, content = 'r1' })

  vim.cmd('edit ' .. vim.fn.fnameescape(file2))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.cmd('delmarks A')
  state.restore_sigils(bufnr)

  local pos = vim.fn.getpos("'A")
  assert(pos[2] == 0, 'sigil from root1 must not restore into root2 file')

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(root1, 'rf')
  vim.fn.delete(root2, 'rf')
end)

test('get_annotation returns sigil note for A-Z', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')

  state.set_sigil('A', { file = 'x.lua', line = 1, note = 'the entry point' })

  local bufnr = vim.api.nvim_create_buf(true, false)
  local text = state.get_annotation('A', bufnr)
  assert(text == 'the entry point', 'expected "the entry point", got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('set_annotation updates sigil note for A-Z', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')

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
  state.set_project_root('/tmp')

  local bufnr = vim.api.nvim_create_buf(true, false)
  state.set_annotation('a', bufnr, 'local note')
  assert(state.get_annotation('a', bufnr) == 'local note', 'expected local note for a-z mark')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('local a-z annotation is removed when set to nil', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')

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

  state.set_project_root(test_dir)
  vim.cmd('edit ' .. vim.fn.fnameescape(local_file))
  local bufnr = vim.api.nvim_get_current_buf()

  state.set_path(persist_file)
  state.set_annotation('a', bufnr, 'keep me')
  state.set_sigil('A', { file = 'notes.lua', line = 1, note = 'sigil note' })
  state.save_now()

  state.reset()
  state.set_project_root(test_dir)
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

test('project file list stores relative paths inside project root', function()
  local state = require('sigils.state')
  state.reset()

  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  state.set_project_root(root)

  local file = root .. '/src/main.lua'
  vim.fn.mkdir(root .. '/src', 'p')
  local f = io.open(file, 'w')
  f:write('x\n')
  f:close()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.cmd('edit ' .. vim.fn.fnameescape(file))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })

  local added = state.toggle_project_file(file, bufnr)
  assert(added == true, 'first toggle should add file')
  local ids = state.get_project_file_identities()
  assert(#ids == 1 and ids[1] == 'src/main.lua', 'expected root-relative identity')
  local entries = state.get_project_entries()
  assert(entries[1].id == 'src/main.lua', 'entry id should be stable identity')
  assert(entries[1].file == 'src/main.lua', 'entry file should match identity')
  assert(type(entries[1].line) == 'number', 'entry line should be present')
  assert(entries[1].content ~= nil, 'entry content should be captured')
  assert(state.is_project_file(file), 'file should be in project list')

  local removed = state.toggle_project_file(file, bufnr)
  assert(removed == false, 'second toggle should remove file')
  assert(#state.get_project_file_identities() == 0, 'project list should be empty')

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(root, 'rf')
end)

test('project file list keeps absolute paths outside project root', function()
  local state = require('sigils.state')
  state.reset()

  local root = vim.fn.tempname()
  local outside = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  vim.fn.mkdir(outside, 'p')
  state.set_project_root(root)

  local file = outside .. '/other.lua'
  local f = io.open(file, 'w')
  f:write('y\n')
  f:close()

  state.toggle_project_file(file)
  local ids = state.get_project_file_identities()
  assert(#ids == 1 and vim.startswith(ids[1], '/'), 'expected absolute identity')
  local files = state.get_project_files()
  assert(vim.fn.fnamemodify(files[1], ':p') == vim.fn.fnamemodify(file, ':p'), 'absolute file resolution mismatch')

  vim.fn.delete(root, 'rf')
  vim.fn.delete(outside, 'rf')
end)

test('project file list survives save/load roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. '/src', 'p')
  state.set_project_root(root)
  state.set_path(root .. '/.nvim/sigils.json')

  local file = root .. '/src/keep.lua'
  local f = io.open(file, 'w')
  f:write('z\n')
  f:close()

  state.toggle_project_file(file)
  state.save_now()

  state.reset()
  state.set_project_root(root)
  state.set_path(root .. '/.nvim/sigils.json')
  state.load()

  local ids = state.get_project_file_identities()
  assert(#ids == 1 and ids[1] == 'src/keep.lua', 'project list identity should persist')
  local entries = state.get_project_entries()
  assert(entries[1].id == 'src/keep.lua', 'entry id should persist')
  assert(entries[1].file == 'src/keep.lua', 'entry file should persist')
  assert(type(entries[1].line) == 'number', 'entry line should persist')
  assert(state.is_project_file(file), 'project file should persist')

  vim.fn.delete(root, 'rf')
end)

test('load migrates legacy project_files string identities to stable entries', function()
  local state = require('sigils.state')
  state.reset()

  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. '/.nvim', 'p')
  vim.fn.mkdir(root .. '/src', 'p')
  local file = root .. '/src/legacy.lua'
  local f = io.open(file, 'w'); f:write('legacy\n'); f:close()
  local persist = root .. '/.nvim/sigils.json'

  local raw = vim.json.encode({ [root] = { version = 3, project_files = { 'src/legacy.lua' } } })
  local out = io.open(persist, 'w')
  out:write(raw)
  out:close()

  state.set_project_root(root)
  state.set_path(persist)
  state.load()

  local entries = state.get_project_entries()
  assert(#entries == 1, 'expected one migrated entry')
  assert(entries[1].id == 'src/legacy.lua', 'migrated id mismatch')
  assert(entries[1].file == 'src/legacy.lua', 'migrated file mismatch')
  assert(entries[1].line == 1, 'migrated line should default to 1')
  assert(entries[1].content == nil, 'migrated content should default nil')

  vim.fn.delete(root, 'rf')
end)

test('rehydrate_project_entry updates content and reports stale mismatch', function()
  local state = require('sigils.state')
  state.reset()

  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  state.set_project_root(root)

  local file = root .. '/rehydrate.lua'
  local f = io.open(file, 'w')
  f:write('old line\nnext\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(file))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  state.toggle_project_file(file, bufnr)

  local entries = state.get_project_entries()
  assert(entries[1].content == 'old line', 'initial content should be captured')

  vim.api.nvim_buf_set_lines(bufnr, 0, 1, false, { 'new line' })
  local result = state.rehydrate_project_entry(bufnr)
  assert(result and result.matched == true, 'rehydrate should match entry')
  assert(result.stale == true, 'rehydrate should detect stale content')

  entries = state.get_project_entries()
  assert(entries[1].content == 'new line', 'rehydrate should update stored content')

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(root, 'rf')
end)

test('set_sigil normalizes file identity by project root', function()
  local state = require('sigils.state')
  state.reset()

  local root = vim.fn.tempname()
  local outside = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  vim.fn.mkdir(outside, 'p')
  state.set_project_root(root)

  local inside_file = root .. '/lua/mod.lua'
  vim.fn.mkdir(root .. '/lua', 'p')
  local fi = io.open(inside_file, 'w'); fi:write('x\n'); fi:close()
  local outside_file = outside .. '/ext.lua'
  local fo = io.open(outside_file, 'w'); fo:write('y\n'); fo:close()

  state.set_sigil('A', { file = inside_file, line = 1 })
  state.set_sigil('B', { file = outside_file, line = 1 })

  local a = state.get_sigil('A')
  local b = state.get_sigil('B')
  assert(a.file == 'lua/mod.lua', 'inside-root sigil file should be relative')
  assert(vim.startswith(b.file, '/'), 'outside-root sigil file should be absolute')

  vim.fn.delete(root, 'rf')
  vim.fn.delete(outside, 'rf')
end)

test('load normalizes mixed legacy identities to current project root', function()
  local state = require('sigils.state')
  state.reset()

  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. '/.nvim', 'p')
  vim.fn.mkdir(root .. '/src', 'p')
  local persist = root .. '/.nvim/sigils.json'
  local inside = root .. '/src/app.lua'
  local f = io.open(inside, 'w'); f:write('z\n'); f:close()

  local raw = vim.json.encode({
    [root] = { version = 3, sigils = { A = { file = inside, line = 1 } }, project_files = { inside } }
  })
  local out = io.open(persist, 'w')
  out:write(raw)
  out:close()

  state.set_project_root(root)
  state.set_path(persist)
  state.load()

  local a = state.get_sigil('A')
  assert(a.file == 'src/app.lua', 'loaded sigil file should normalize to relative')
  local ids = state.get_project_file_identities()
  assert(#ids == 1 and ids[1] == 'src/app.lua', 'loaded project file identity should normalize to relative')

  vim.fn.delete(root, 'rf')
end)

test('load drops invalid sigil entries with bad shape', function()
  local state = require('sigils.state')
  state.reset()

  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. '/.nvim', 'p')
  local persist = root .. '/.nvim/sigils.json'
  local raw = vim.json.encode({
    [root] = { version = 4, sigils = { A = { line = 'bad' }, B = { file = 'x.lua', line = 2 } } }
  })
  local out = io.open(persist, 'w')
  out:write(raw)
  out:close()

  state.set_project_root(root)
  state.set_path(persist)
  state.load()

  assert(state.get_sigil('A') == nil, 'invalid sigil A should be dropped')
  assert(state.get_sigil('B') ~= nil, 'valid-ish sigil B should be kept')

  vim.fn.delete(root, 'rf')
end)

test('content field survives save/load roundtrip', function()
  local state = require('sigils.state')
  state.reset()
  state.set_project_root('/tmp')

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'

  state.set_path(persist_file)
  state.set_sigil('A', { file = 'x.lua', line = 1, content = 'fn main() {' })
  state.save_now()

  state.reset()
  state.set_project_root('/tmp')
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
  assert(g.symbol == nil, 'symbol should be nil as it was removed')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('update_sigil_from_mark stores symbol when aerial is available', function()
  local state = require('sigils.state')
  state.reset()

  package.loaded['aerial'] = {
    get_location = function()
      return {
        { name = 'module' },
        { name = 'setup' },
      }
    end,
  }

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/symbol.lua'
  local f = io.open(filepath, 'w')
  f:write('local M = {}\nfunction M.setup() end\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')

  state.update_sigil_from_mark('A', bufnr)
  local g = state.get_sigil('A')
  assert(g.symbol == 'setup', 'expected symbol "setup", got ' .. tostring(g.symbol))

  package.loaded['aerial'] = nil
  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('save_now_async writes JSON via libuv (no tee process)', function()
  local state = require('sigils.state')
  state.reset()

  -- Capture error notifications so we can assert the async write did not fail.
  local errors = {}
  local orig_notify = vim.notify
  vim.notify = function(msg, level)
    if level == vim.log.levels.ERROR then errors[#errors + 1] = msg end
  end

  local tmp_dir = vim.fn.tempname()
  local tmp = tmp_dir .. '/sigils.json'
  state.set_path(tmp)
  state.set_project_root('/tmp/sigils_async_test')
  state.set_sigil('A', { file = 'init.lua', line = 10, note = 'async' })

  state.save_now_async()
  -- fs_open truncates the file immediately; wait until libuv fs_write has
  -- landed non-empty content rather than merely file existence.
  local ok = vim.wait(2000, function()
    return vim.fn.getfsize(tmp) > 0
  end, 50)
  assert(ok, 'expected async save to write file within timeout')

  local f = io.open(tmp, 'r')
  assert(f ~= nil, 'expected file to be readable')
  local data = vim.json.decode(f:read('*a'))
  f:close()
  assert(data['/tmp/sigils_async_test'] ~= nil, 'expected root key in payload')
  assert(data['/tmp/sigils_async_test'].sigils.A.line == 10, 'expected line 10')
  assert(data['/tmp/sigils_async_test'].sigils.A.note == 'async', 'expected note preserved')
  assert(#errors == 0, 'unexpected async save error: ' .. table.concat(errors, '; '))

  vim.notify = orig_notify
  state.reset()
  vim.fn.delete(tmp_dir, 'rf')
end)

test('save_now_async falls back to synchronous write when libuv is unavailable', function()
  local state = require('sigils.state')
  state.reset()

  local tmp_dir = vim.fn.tempname()
  local tmp = tmp_dir .. '/sigils.json'
  state.set_path(tmp)
  state.set_project_root('/tmp/sigils_async_fallback')
  state.set_sigil('B', { file = 'init.lua', line = 5, note = 'fallback' })

  local real_uv = vim.uv
  vim.uv = nil -- simulate an exotic Neovim build without libuv bindings
  state.save_now_async()
  vim.uv = real_uv

  assert(vim.fn.filereadable(tmp) == 1, 'expected synchronous fallback to write file')
  local f = io.open(tmp, 'r')
  assert(f ~= nil, 'expected file to be readable')
  local data = vim.json.decode(f:read('*a'))
  f:close()
  assert(data['/tmp/sigils_async_fallback'].sigils.B.line == 5, 'expected line 5')

  state.reset()
  vim.fn.delete(tmp_dir, 'rf')
end)

print('All state tests passed')
