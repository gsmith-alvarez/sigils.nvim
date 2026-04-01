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
  local picker = require('sigil.picker')
  assert(picker ~= nil)
end)

test('build_items returns mark entries for buffer scope', function()
  local state = require('sigil.state')
  local picker = require('sigil.picker')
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
  local state = require('sigil.state')
  local picker = require('sigil.picker')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_proj/bar.lua')
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'function main()', 'end' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')
  state.invalidate(bufnr)

  state.set_annotation('a', bufnr, 'entry point', '/tmp/test_proj')

  local items = picker.build_items({
    scope = 'buffer',
    bufnr = bufnr,
    project_root = '/tmp/test_proj',
  })

  local found = false
  for _, item in ipairs(items) do
    if item.mark == 'a' then
      found = true
      assert(item.annotation == 'entry point',
        'expected annotation "entry point", got ' .. tostring(item.annotation))
    end
  end
  assert(found, 'expected to find mark a')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('marks function warns when snacks not available', function()
  local picker = require('sigil.picker')
  local warned = false
  local orig_notify = vim.notify
  vim.notify = function(msg, level)
    if msg:match('snacks') then warned = true end
  end

  picker.marks({ scope = 'buffer' })
  assert(warned, 'expected a warning about snacks')

  vim.notify = orig_notify
end)

print('All picker tests passed')
