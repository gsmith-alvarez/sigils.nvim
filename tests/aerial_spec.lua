-- tests/aerial_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

test('aerial module loads', function()
  local aerial = require('sigils.aerial')
  assert(aerial ~= nil)
end)

test('is_available returns false when aerial not installed', function()
  local aerial = require('sigils.aerial')
  assert(aerial.is_available() == false, 'aerial should not be available in test env')
end)

test('get_symbol returns nil when aerial not installed', function()
  local aerial = require('sigils.aerial')
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'function foo()', 'end' })

  local symbol = aerial.get_symbol(bufnr, 1)
  assert(symbol == nil, 'expected nil when aerial unavailable')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('overlay_marks does nothing when aerial not installed', function()
  local aerial = require('sigils.aerial')
  local state = require('sigils.state')
  state.reset()

  -- Should not error
  aerial.overlay_marks(state)
end)

print('All aerial tests passed')
