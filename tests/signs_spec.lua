-- tests/signs_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

local default_config = {
  signs = {
    enabled = true,
    lower = { text = '', hl = 'MarkSignHL', priority = 12 },
    upper = { text = '', hl = 'MarkSignUpperHL', priority = 14 },
    builtin = { text = '.', hl = 'MarkSignBuiltinHL', priority = 11 },
  },
  builtin_marks = { enabled = true, chars = { '.', '^' } },
  excluded_filetypes = {},
  excluded_buftypes = {},
}

test('signs module loads', function()
  local signs = require('sigils.signs')
  assert(signs ~= nil)
end)

test('refresh places extmarks for marks', function()
  local signs = require('sigils.signs')
  local state = require('sigils.state')
  state.reset()
  signs.setup(default_config)

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')

  state.invalidate(bufnr)
  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('sigils_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  assert(#extmarks > 0, 'expected at least one extmark, got ' .. #extmarks)

  local found_a = false
  for _, em in ipairs(extmarks) do
    local details = em[4]
    if details.sign_text and details.sign_text:match('a') then
      found_a = true
    end
  end
  assert(found_a, 'expected extmark with sign_text containing "a"')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('refresh clears old extmarks before placing new ones', function()
  local signs = require('sigils.signs')
  local state = require('sigils.state')
  state.reset()
  signs.setup(default_config)

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')
  state.invalidate(bufnr)
  signs.refresh(bufnr)

  vim.cmd('delmarks a')
  state.invalidate(bufnr)
  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('sigils_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })

  local letter_signs = 0
  for _, em in ipairs(extmarks) do
    local details = em[4]
    if details.sign_text and details.sign_text:match('[a-zA-Z]') then
      letter_signs = letter_signs + 1
    end
  end
  assert(letter_signs == 0, 'expected 0 letter sign extmarks, got ' .. letter_signs)

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('refresh skips excluded buffers', function()
  local signs = require('sigils.signs')
  local state = require('sigils.state')
  state.reset()

  local config = vim.deepcopy(default_config)
  config.excluded_buftypes = { 'nofile' }
  signs.setup(config)

  local bufnr = vim.api.nvim_create_buf(false, true)

  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('sigils_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
  assert(#extmarks == 0, 'expected no extmarks on excluded buffer')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('refresh does nothing when signs disabled', function()
  local signs = require('sigils.signs')
  local state = require('sigils.state')
  state.reset()

  local config = vim.deepcopy(default_config)
  config.signs.enabled = false
  signs.setup(config)

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2' })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')
  state.invalidate(bufnr)
  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('sigils_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
  assert(#extmarks == 0, 'expected no extmarks when signs disabled')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

print('All signs tests passed')
