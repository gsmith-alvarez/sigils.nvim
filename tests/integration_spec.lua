-- tests/integration_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

test('full lifecycle: setup, set a-z, navigate, signs', function()
  pcall(vim.api.nvim_del_augroup_by_name, 'sigils_nvim')
  package.loaded['sigils'] = nil
  package.loaded['sigils.state'] = nil
  package.loaded['sigils.signs'] = nil
  package.loaded['sigils.nav'] = nil
  package.loaded['sigils.picker'] = nil
  package.loaded['sigils.util'] = nil

  local marks = require('sigils')
  marks.setup({
    keymaps = false,
    notify = false,
    cyclic = true,
    signs = {
      enabled = true,
      lower = { text = '', hl = 'MarkSignHL', priority = 12 },
      upper = { text = '', hl = 'MarkSignUpperHL', priority = 14 },
      builtin = { text = '.', hl = 'MarkSignBuiltinHL', priority = 11 },
    },
  })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    'function hello()',
    '  print("hello")',
    'end',
    '',
    'function world()',
    '  print("world")',
    'end',
  })
  vim.cmd('delmarks a-z')

  -- Set marks
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  marks.set_next()
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  marks.set_next()

  -- Verify
  local state = require('sigils.state')
  state.invalidate(bufnr)
  local m = state.get_marks(bufnr)
  assert(m['a'] and m['a'].line == 1, 'mark a should be on line 1')
  assert(m['b'] and m['b'].line == 5, 'mark b should be on line 5')

  -- Navigate
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  marks.next()
  assert(vim.api.nvim_win_get_cursor(0)[1] == 5, 'next should jump to line 5')
  marks.prev()
  assert(vim.api.nvim_win_get_cursor(0)[1] == 1, 'prev should jump to line 1')

  -- Signs
  local ns = vim.api.nvim_create_namespace('sigils_signs')
  marks.refresh()
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  assert(#extmarks >= 2, 'expected at least 2 sign extmarks, got ' .. #extmarks)

  -- Toggle signs off/on
  marks.toggle_signs()
  extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
  assert(#extmarks == 0, 'expected 0 extmarks after toggle off')
  marks.toggle_signs()

  -- Delete
  marks.delete_line()
  state.invalidate(bufnr)
  m = state.get_marks(bufnr)
  assert(m['a'] == nil, 'mark a should be deleted')

  -- Toggle on empty line
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  marks.toggle()
  state.invalidate(bufnr)
  m = state.get_marks(bufnr)
  local found = false
  for char, data in pairs(m) do
    if require('sigils.util').is_lower(char) and data.line == 3 then
      found = true
    end
  end
  assert(found, 'toggle should have placed a mark on line 3')

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('sigil lifecycle: set A-Z mark, persist, reload, restore', function()
  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  local persist_file = test_root .. '/.nvim/sigils.json'

  package.loaded['sigils'] = nil
  package.loaded['sigils.state'] = nil
  package.loaded['sigils.signs'] = nil
  package.loaded['sigils.nav'] = nil
  package.loaded['sigils.picker'] = nil
  package.loaded['sigils.util'] = nil

  local marks = require('sigils')
  marks.setup({
    keymaps = false,
    notify = false,
    persist = { path = persist_file },
  })

  local state = require('sigils.state')
  state.set_project_root(test_root)
  state.set_path(persist_file)

  -- Create a file and set a global mark
  local filepath = test_root .. '/main.lua'
  local f = io.open(filepath, 'w')
  f:write('local M = {}\nfunction M.setup()\n  -- setup\nend\nreturn M\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')

  -- Update and save sigil
  state.update_sigil_from_mark('A', bufnr)
  state.save_now()

  -- Verify sigil
  local g = state.get_sigil('A')
  assert(g ~= nil, 'sigil A should exist')
  assert(g.file == 'main.lua', 'expected relative path main.lua, got ' .. tostring(g.file))
  assert(g.line == 2, 'expected line 2')
  assert(g.content == 'function M.setup()', 'expected content match')

  -- Reset and reload
  vim.cmd('delmarks A')
  state.reset()
  state.set_project_root(test_root)
  state.set_path(persist_file)
  state.load()

  -- Verify sigil survived
  g = state.get_sigil('A')
  assert(g ~= nil, 'sigil A should survive reload')
  assert(g.file == 'main.lua', 'file should survive')
  assert(g.content == 'function M.setup()', 'content should survive')

  -- Restore into buffer
  state.restore_sigils(bufnr)
  local pos = vim.fn.getpos("'A")
  assert(pos[2] == 2, 'restored mark A should be on line 2, got ' .. tostring(pos[2]))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('smart_jump detects stale mark and reports it', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/drift.lua'
  local f = io.open(filepath, 'w')
  f:write('this line changed\nsecond line\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  -- Sigil stored with old content
  state.set_sigil('D', { file = 'drift.lua', line = 1, content = 'original first line' })
  state.restore_sigils(bufnr)

  local result = nav.smart_jump('D')
  assert(result.jumped == true, 'should have jumped')
  assert(result.stale == true, 'should detect stale (content mismatch)')

  vim.cmd('delmarks D')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('project-root isolation across persisted sigils with same relative path', function()
  local root1 = vim.fn.tempname()
  local root2 = vim.fn.tempname()
  vim.fn.mkdir(root1, 'p')
  vim.fn.mkdir(root2, 'p')

  local persist1 = root1 .. '/.nvim/sigils.json'
  local persist2 = root2 .. '/.nvim/sigils.json'
  local file1 = root1 .. '/main.lua'
  local file2 = root2 .. '/main.lua'
  local f1 = io.open(file1, 'w'); f1:write('a1\na2\n'); f1:close()
  local f2 = io.open(file2, 'w'); f2:write('b1\nb2\n'); f2:close()

  package.loaded['sigils'] = nil
  package.loaded['sigils.state'] = nil
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false, persist = { path = persist1 } })
  local state = require('sigils.state')
  state.set_project_root(root1)
  state.set_path(persist1)

  vim.cmd('edit ' .. vim.fn.fnameescape(file1))
  local b1 = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')
  state.update_sigil_from_mark('A', b1)
  state.save_now()

  state.reset()
  state.set_project_root(root2)
  state.set_path(persist2)
  state.load()
  vim.cmd('edit ' .. vim.fn.fnameescape(file2))
  local b2 = vim.api.nvim_get_current_buf()
  vim.cmd('delmarks A')
  state.restore_sigils(b2)
  local pos = vim.fn.getpos("'A")
  assert(pos[2] == 0, 'root2 should not restore root1 sigils')

  state.reset()
  state.set_project_root(root1)
  state.set_path(persist1)
  state.load()
  state.restore_sigils(b1)
  pos = vim.fn.getpos("'A")
  assert(pos[2] == 2, 'root1 should restore its own sigil')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(b1, { force = true })
  vim.api.nvim_buf_delete(b2, { force = true })
  vim.fn.delete(root1, 'rf')
  vim.fn.delete(root2, 'rf')
end)

test('MarkSet autocmd uses structured args.data path', function()
  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  local persist_file = test_root .. '/.nvim/sigils.json'

  package.loaded['sigils'] = nil
  package.loaded['sigils.state'] = nil
  package.loaded['sigils.signs'] = nil
  package.loaded['sigils.nav'] = nil
  package.loaded['sigils.picker'] = nil
  package.loaded['sigils.util'] = nil

  local marks = require('sigils')
  marks.setup({
    keymaps = false,
    notify = false,
    persist = { path = persist_file },
  })

  local state = require('sigils.state')
  state.set_project_root(test_root)

  local filepath = test_root .. '/target.lua'
  local f = io.open(filepath, 'w')
  f:write('first\nsecond\nthird\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')

  -- Simulate the 0.13 MarkSet event carrying structured data.
  vim.api.nvim_exec_autocmds('MarkSet', {
    buffer = bufnr,
    data = { name = 'A', line = 2, col = 0 },
  })
  -- Let the scheduled save/update run.
  vim.wait(100, function() return false end)

  local sigil = state.get_sigil('A')
  assert(sigil ~= nil, 'expected sigil A to be stored via structured path')
  assert(sigil.line == 2, 'expected line 2, got ' .. tostring(sigil.line))
  assert(sigil.file == 'target.lua', 'expected relative file target.lua, got ' .. tostring(sigil.file))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

print('All integration tests passed')
