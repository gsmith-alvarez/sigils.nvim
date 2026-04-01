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

test('full lifecycle: setup, set, navigate, annotate, persist', function()
  -- Clear any prior state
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

  -- Create a buffer with content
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

  -- 1. Set marks
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  marks.set_next() -- should place 'a' on line 1

  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  marks.set_next() -- should place 'b' on line 5

  -- Verify marks exist
  local state = require('sigils.state')
  state.invalidate(bufnr)
  local m = state.get_marks(bufnr)
  assert(m['a'] and m['a'].line == 1, 'mark a should be on line 1')
  assert(m['b'] and m['b'].line == 5, 'mark b should be on line 5')

  -- 2. Navigate
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  marks.next()
  assert(vim.api.nvim_win_get_cursor(0)[1] == 5, 'next should jump to line 5')

  marks.prev()
  assert(vim.api.nvim_win_get_cursor(0)[1] == 1, 'prev should jump to line 1')

  -- 3. Signs should be present
  local ns = vim.api.nvim_create_namespace('sigils_signs')
  marks.refresh()
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  assert(#extmarks >= 2, 'expected at least 2 sign extmarks, got ' .. #extmarks)

  -- 4. Toggle signs off and back on
  marks.toggle_signs()
  extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
  assert(#extmarks == 0, 'expected 0 extmarks after toggle off')

  marks.toggle_signs()
  extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
  assert(#extmarks >= 2, 'expected extmarks back after toggle on')

  -- 5. Delete line marks
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  marks.delete_line()
  state.invalidate(bufnr)
  m = state.get_marks(bufnr)
  assert(m['a'] == nil, 'mark a should be deleted')
  assert(m['b'] ~= nil, 'mark b should still exist')

  -- 6. Toggle
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  marks.toggle() -- places mark on line 3
  state.invalidate(bufnr)
  m = state.get_marks(bufnr)
  local has_line3 = false
  for char, data in pairs(m) do
    if require('sigils.util').is_lower(char) and data.line == 3 then
      has_line3 = true
    end
  end
  assert(has_line3, 'toggle should have placed a mark on line 3')

  -- Cleanup
  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('annotation persistence roundtrip', function()
  package.loaded['marks'] = nil
  package.loaded['marks.state'] = nil
  package.loaded['marks.signs'] = nil
  package.loaded['marks.nav'] = nil
  package.loaded['marks.picker'] = nil
  package.loaded['marks.util'] = nil

  local test_dir = vim.fn.tempname()
  vim.fn.mkdir(test_dir .. '/src', 'p')
  local persist_file = test_dir .. '/sigils.json'

  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false, persist = { path = persist_file } })

  local state = require('sigils.state')
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, test_dir .. '/src/main.lua')
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'return {}' })

  -- Set annotation directly (bypassing vim.ui.input)
  state.set_annotation('a', bufnr, 'module entry')
  state.save()

  -- Reset and reload
  state.reset()
  state.set_path(persist_file)
  state.load()

  local text = state.get_annotation('a', bufnr)
  assert(text == 'module entry', 'expected "module entry", got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_dir, 'rf')
end)

print('All integration tests passed')
