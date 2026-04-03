-- tests/picker_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

test('picker module loads without snacks', function()
  local picker = require('sigils.picker')
  assert(picker ~= nil)
end)

test('build_items returns mark entries for buffer scope', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test/foo.lua')
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'local x = 1', 'local y = 2', 'return x + y' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')
  state.invalidate(bufnr)

  local items = picker.build_items({ scope = 'buffer', bufnr = bufnr })
  assert(#items >= 1, 'expected at least 1 item, got ' .. #items)

  local found_a = false
  for _, item in ipairs(items) do
    if item.mark == 'a' then
      found_a = true
      assert(item.line == 2, 'expected line 2, got ' .. tostring(item.line))
      assert(item.text:match('local y'), 'expected line content')
    end
  end
  assert(found_a, 'expected to find mark a')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('build_items includes annotation when present', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()
  state.set_project_root('/tmp')

  state.set_sigil('A', { file = 'bar.lua', line = 1, note = 'entry point', content = 'function main()' })

  local items = picker.build_items({ scope = 'all' })

  local found = false
  for _, item in ipairs(items) do
    if item.mark == 'A' then
      found = true
      assert(item.annotation == 'entry point',
        'expected annotation "entry point", got ' .. tostring(item.annotation))
    end
  end
  assert(found, 'expected to find mark A')
end)

test('marks function warns when snacks not available', function()
  local picker = require('sigils.picker')
  local warned = false
  local orig_notify = vim.notify
  vim.notify = function(msg, level)
    if msg:match('snacks') then warned = true end
  end

  picker.marks({ scope = 'buffer' })
  assert(warned, 'expected a warning about snacks')

  vim.notify = orig_notify
end)

test('build_items includes sigil marks', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()
  state.set_project_root('/tmp')

  state.set_sigil('A', { file = 'src/main.lua', line = 5, note = 'entry', content = 'fn main()' })

  local items = picker.build_items({ scope = 'all' })
  local found = false
  for _, item in ipairs(items) do
    if item.mark == 'A' then
      found = true
      assert(item.line == 5, 'expected line 5')
      assert(item.annotation == 'entry', 'expected annotation "entry"')
      assert(item.file == 'src/main.lua', 'expected relative file path')
    end
  end
  assert(found, 'expected to find sigil A in items')
end)

test('build_items detects stale sigil', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_stale/app.lua')
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'changed line', 'second' })

  state.set_project_root('/tmp/test_stale')
  state.set_sigil('A', { file = 'app.lua', line = 1, content = 'original line' })

  local items = picker.build_items({ scope = 'all' })
  local found = false
  for _, item in ipairs(items) do
    if item.mark == 'A' then
      found = true
      assert(item.stale == true, 'expected stale=true since content changed')
    end
  end
  assert(found, 'expected to find sigil A')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('build_items does not duplicate uppercase as local mark', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_sigil_dup/app.lua')
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'alpha', 'beta' })
  vim.cmd('normal! mD')
  state.set_project_root('/tmp/test_sigil_dup')
  state.update_sigil_from_mark('D', bufnr)

  local items = picker.build_items({ scope = 'all' })
  local count_d = 0
  local sigil_d = 0
  for _, item in ipairs(items) do
    if item.mark == 'D' then
      count_d = count_d + 1
      if item.is_sigil then
        sigil_d = sigil_d + 1
      end
    end
  end

  assert(count_d == 1, 'expected D once, got ' .. tostring(count_d))
  assert(sigil_d == 1, 'expected D to be sigil')
  vim.cmd('delmarks D')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('build_items resolves absolute sigil file path to loaded buffer', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/sigil_abs/utils.lua')
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    'local M = {}',
    'function M.is_linux()',
    '  return true',
    'end',
  })

  state.set_project_root('/home/gsmith-alvarez/code/vibe/nvim-plugins/sigil.nvim')
  state.set_sigil('F', {
    file = '/tmp/sigil_abs/utils.lua',
    line = 2,
    content = 'function M.is_linux()',
  })

  local items = picker.build_items({ scope = 'all' })
  local found = false
  for _, item in ipairs(items) do
    if item.mark == 'F' then
      found = true
      assert(item.bufnr == bufnr, 'expected sigil F to resolve to loaded buffer')
      assert(item.text == 'function M.is_linux()', 'expected line preview from loaded buffer')
    end
  end

  assert(found, 'expected to find sigil F')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

print('All picker tests passed')
