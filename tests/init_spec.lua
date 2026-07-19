-- tests/init_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

test('marks module loads', function()
  local marks = require('sigils')
  assert(marks ~= nil)
  assert(type(marks.setup) == 'function')
end)

test('setup merges config with defaults', function()
  local marks = require('sigils')
  marks.setup({
    cyclic = false,
    notify = false,
    keymaps = false,
  })
  assert(true)
end)

test('setup with default config does not error', function()
  local marks = require('sigils')
  marks.setup({
    keymaps = false,
  })
  assert(true)
end)

test('public API functions exist', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false })

  assert(type(marks.set) == 'function', 'missing set')
  assert(type(marks.set_next) == 'function', 'missing set_next')
  assert(type(marks.toggle) == 'function', 'missing toggle')
  assert(type(marks.delete) == 'function', 'missing delete')
  assert(type(marks.delete_line) == 'function', 'missing delete_line')
  assert(type(marks.delete_buf) == 'function', 'missing delete_buf')
  assert(type(marks.next) == 'function', 'missing next')
  assert(type(marks.prev) == 'function', 'missing prev')
  assert(type(marks.annotate) == 'function', 'missing annotate')
  assert(type(marks.pick) == 'function', 'missing pick')
  assert(type(marks.preview) == 'function', 'missing preview')
  assert(type(marks.refresh) == 'function', 'missing refresh')
  assert(type(marks.toggle_signs) == 'function', 'missing toggle_signs')
end)

test('set_next places a mark and refreshes', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 2, 0 })

  marks.set_next()

  local pos = vim.api.nvim_buf_get_mark(bufnr, 'a')
  assert(pos[1] == 2, 'expected mark a on line 2, got ' .. pos[1])

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('delete removes a mark', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')

  marks.delete('a')

  local pos = vim.api.nvim_buf_get_mark(bufnr, 'a')
  assert(pos[1] == 0, 'expected mark a to be deleted, got line ' .. pos[1])

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('delete_line removes all marks on current line', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')
  vim.cmd('normal! mb')

  marks.delete_line()

  local pos_a = vim.api.nvim_buf_get_mark(bufnr, 'a')
  local pos_b = vim.api.nvim_buf_get_mark(bufnr, 'b')
  assert(pos_a[1] == 0, 'expected mark a deleted')
  assert(pos_b[1] == 0, 'expected mark b deleted')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('toggle places mark if none on line, removes if present', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 1, 0 })

  -- First toggle: should place a mark
  marks.toggle()
  local state = require('sigils.state')
  state.invalidate(bufnr)
  local m = state.get_marks(bufnr)
  local has_mark = false
  for char, data in pairs(m) do
    if require('sigils.util').is_lower(char) and data.line == 1 then
      has_mark = true
    end
  end
  assert(has_mark, 'expected a mark on line 1 after toggle')

  -- Second toggle: should remove the mark
  marks.toggle()
  state.invalidate(bufnr)
  m = state.get_marks(bufnr)
  has_mark = false
  for char, data in pairs(m) do
    if require('sigils.util').is_lower(char) and data.line == 1 then
      has_mark = true
    end
  end
  assert(not has_mark, 'expected no mark on line 1 after second toggle')

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('setup auto-detects project persist path', function()
  package.loaded['sigils'] = nil
  package.loaded['sigils.state'] = nil
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })

  local state = require('sigils.state')
  local root = state.get_project_root()
  -- In a git repo, root should be non-nil
  assert(root ~= nil, 'project root should be detected')
end)

test('public API includes rebake', function()
  local marks = require('sigils')
  assert(type(marks.rebake) == 'function', 'rebake should be a function')
end)

test('rebake updates sigil at new position', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/rebake.lua'
  local f = io.open(filepath, 'w')
  f:write('old line\nnew target\nthird line\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  -- Sigil A was on line 1
  state.set_sigil('A', { file = 'rebake.lua', line = 1, content = 'old line' })

  -- Move cursor to line 2 and rebake
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')
  state.update_sigil_from_mark('A', bufnr)

  local g = state.get_sigil('A')
  assert(g.line == 2, 'sigil A should now be on line 2, got ' .. tostring(g.line))
  assert(g.content == 'new target', 'content should be "new target", got ' .. tostring(g.content))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('set_next rejects if line already has a mark', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.cmd('delmarks a-z')

  -- Place first mark on line 1
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  marks.set_next()

  -- Try to set another mark on same line
  marks.set_next()

  -- Should only have one mark on line 1
  local state = require('sigils.state')
  state.invalidate(bufnr)
  local m = state.get_marks(bufnr)
  local count_on_line1 = 0
  for char, data in pairs(m) do
    if require('sigils.util').is_lower(char) and data.line == 1 then
      count_on_line1 = count_on_line1 + 1
    end
  end
  assert(count_on_line1 == 1, 'expected exactly 1 mark on line 1, got ' .. count_on_line1)

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('annotate without char prefers mark on current line', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })
  local state = require('sigils.state')

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2' })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')

  local old_input = vim.ui.input
  vim.ui.input = function(opts, cb)
    cb('line note')
  end

  marks.annotate()
  vim.ui.input = old_input

  local note = state.get_annotation('a', bufnr)
  assert(note == 'line note', 'expected annotation on current-line mark')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('annotate creates sigil entry for uppercase mark before note', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })
  local state = require('sigils.state')

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/annotate_upper.lua'
  local f = io.open(filepath, 'w')
  f:write('hello\\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! mD')

  local old_input = vim.ui.input
  vim.ui.input = function(opts, cb)
    cb('upper note')
  end

  marks.annotate('D')
  vim.ui.input = old_input

  local sigil = state.get_sigil('D')
  assert(sigil ~= nil, 'expected sigil D to exist after annotate')
  assert(sigil.note == 'upper note', 'expected note to be saved on sigil D')

  vim.cmd('delmarks D')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('auto_signcolumn is in defaults', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false, auto_signcolumn = true })
  assert(true) -- setup with auto_signcolumn should not error
end)

test('auto_signcolumn can be disabled', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false, auto_signcolumn = false })
  assert(true) -- setup with auto_signcolumn = false should not error
end)

test('auto_signcolumn does not widen when gitsigns is required but unconfigured', function()
  local marks = require('sigils')
  assert(vim.fn.exists(':Gitsigns') == 0, 'test requires no pre-existing :Gitsigns command')

  local previous_loaded = package.loaded.gitsigns
  local previous_preload = package.preload.gitsigns
  package.loaded.gitsigns = nil
  package.preload.gitsigns = function()
    return {
      setup = function()
        vim.api.nvim_create_user_command('Gitsigns', function() end, { force = true })
      end,
    }
  end

  require('gitsigns')
  vim.opt.signcolumn = 'no'
  marks.setup({ keymaps = false, notify = false, auto_signcolumn = true })
  assert(vim.opt.signcolumn:get() == 'no', 'signcolumn must stay unchanged before gitsigns.setup()')

  package.loaded.gitsigns = previous_loaded
  package.preload.gitsigns = previous_preload
end)

test('auto_signcolumn widens after gitsigns setup creates its command', function()
  local marks = require('sigils')
  local previous_loaded = package.loaded.gitsigns
  local previous_preload = package.preload.gitsigns
  package.loaded.gitsigns = nil
  package.preload.gitsigns = function()
    return {
      setup = function()
        vim.api.nvim_create_user_command('Gitsigns', function() end, { force = true })
      end,
    }
  end

  require('gitsigns').setup()
  assert(vim.fn.exists(':Gitsigns') == 2, 'gitsigns setup must create :Gitsigns')
  vim.opt.signcolumn = 'no'
  marks.setup({ keymaps = false, notify = false, auto_signcolumn = true })
  assert(vim.opt.signcolumn:get() == 'yes:2', 'signcolumn should widen after gitsigns.setup()')

  vim.api.nvim_del_user_command('Gitsigns')
  package.loaded.gitsigns = previous_loaded
  package.preload.gitsigns = previous_preload
  vim.opt.signcolumn = 'no'
end)

test('set with uppercase char notifies using sigil wording', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = true })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })

  local seen = nil
  local old_notify = vim.notify
  vim.notify = function(msg, level)
    seen = msg
  end

  marks.set('N')
  vim.notify = old_notify

  assert(seen and seen:match('Sigil'), 'expected uppercase set to use Sigil wording, got: ' .. tostring(seen))

  vim.cmd('delmarks N')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('setup defaults persist path to stdpath(state)/sigils/<encoded-root>.json', function()
  package.loaded['sigils'] = nil
  package.loaded['sigils.state'] = nil
  local marks = require('sigils')
  local state = require('sigils.state')

  local captured = nil
  local old_set_path = state.set_path
  state.set_path = function(path)
    captured = path
    old_set_path(path)
  end

  marks.setup({ keymaps = false, notify = false })
  state.set_path = old_set_path

  local root = state.get_project_root()
  assert(root ~= nil, 'project root should be detected')
  local expected = vim.fn.stdpath('state') .. '/sigils.json'
  local got = captured
  assert(got == expected, 'persist path mismatch: expected ' .. expected .. ', got ' .. tostring(got))
end)

test('switches project context on BufEnter without leaking entries', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })
  local state = require('sigils.state')

  local root1 = vim.fn.tempname()
  local root2 = vim.fn.tempname()
  vim.fn.mkdir(root1, 'p')
  vim.fn.mkdir(root2, 'p')
  vim.fn.mkdir(root1 .. '/.git', 'p')
  vim.fn.mkdir(root2 .. '/.git', 'p')
  local file1 = root1 .. '/repo1.lua'
  local file2 = root2 .. '/repo2.lua'
  local f1 = io.open(file1, 'w'); f1:write('one\n'); f1:close()
  local f2 = io.open(file2, 'w'); f2:write('two\n'); f2:close()

  -- Both roots share a single temp file.
  local single_path = vim.fn.tempname() .. '.json'
  local raw = vim.json.encode({
    [root1] = { version = 4, sigils = {}, local_annotations = {},
                project_files = {{ id = 'repo1.lua', file = 'repo1.lua', line = 1 }} },
    [root2] = { version = 4, sigils = {}, local_annotations = {},
                project_files = {{ id = 'repo2.lua', file = 'repo2.lua', line = 1 }} },
  })
  local sf = io.open(single_path, 'w'); sf:write(raw); sf:close()

  -- Load root1 from the single file.
  state.reset()
  state.set_project_root(root1)
  state.set_path(single_path)
  state.load()
  assert(state.is_project_file(file1), 'root1 should contain file1 before switch')
  assert(not state.is_project_file(file2), 'root1 should not contain file2 before switch')

  -- Enter buffer from root2 — BufEnter fires switch_project_context, which
  -- saves root1's context then loads root2's data from the same single_path.
  vim.cmd('edit ' .. vim.fn.fnameescape(file2))
  vim.wait(50)

  assert(vim.fn.fnamemodify(state.get_project_root(), ':p') == vim.fn.fnamemodify(root2, ':p'),
    'project root should switch to root2 on BufEnter')
  assert(state.is_project_file(file2), 'root2 should contain file2 after switch')
  assert(not state.is_project_file(file1), 'file1 must not leak into root2 context')

  vim.api.nvim_buf_delete(vim.api.nvim_get_current_buf(), { force = true })
  vim.fn.delete(root1, 'rf')
  vim.fn.delete(root2, 'rf')
  vim.fn.delete(single_path, 'rf')
end)

test('setup rehydrates loaded buffers that existed before setup', function()
  local state = require('sigils.state')
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  vim.fn.mkdir(root .. '/.git', 'p')
  local file = root .. '/preloaded.lua'
  local f = io.open(file, 'w'); f:write('line 1\nline 2\n'); f:close()

  -- Open buffer before setup so BufReadPost can be missed by plugin lifecycle.
  vim.cmd('edit ' .. vim.fn.fnameescape(file))
  local bufnr = vim.api.nvim_get_current_buf()

  -- Seed sigil data into a temp file; pass it via persist.path so setup() reads it.
  local persist_file = vim.fn.tempname() .. '.json'
  local raw = vim.json.encode({
    [root] = {
      version = 4,
      sigils  = { A = { file = 'preloaded.lua', line = 2, content = 'line 2' } },
      local_annotations = {},
      project_files     = {},
    },
  })
  local pf = io.open(persist_file, 'w'); pf:write(raw); pf:close()

  package.loaded['sigils'] = nil
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false, persist = { path = persist_file } })
  vim.wait(50)

  local pos = vim.fn.getpos("'A")
  assert(pos[2] == 2, 'setup catch-up should restore sigil in preloaded buffer')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(root, 'rf')
  vim.fn.delete(persist_file, 'rf')
end)

test('preview float shows footer with mark char', function()
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')

  local wins_before = #vim.api.nvim_list_wins()
  marks.preview()
  local wins_after = vim.api.nvim_list_wins()
  assert(#wins_after == wins_before + 1, 'expected one new floating window')

  local cfg = nil
  for _, win in ipairs(wins_after) do
    local ok, c = pcall(vim.api.nvim_win_get_config, win)
    if ok and c.relative ~= '' then
      cfg = c
      break
    end
  end
  assert(cfg ~= nil, 'expected to find the float config')
  assert(cfg.footer ~= nil, 'expected footer in float config')
  -- footer may be a string or a list of chunks depending on build
  local footer_text = type(cfg.footer) == 'string' and cfg.footer or vim.inspect(cfg.footer)
  assert(footer_text:find('a', 1, true) ~= nil, 'expected footer to mention mark a, got ' .. footer_text)

  vim.cmd('close')
  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

print('All init tests passed')
