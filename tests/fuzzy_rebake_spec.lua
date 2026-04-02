-- tests/fuzzy_rebake_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

test('fuzzy rebake finds line moved by offset', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()
  
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  local filepath = root .. '/test.lua'
  
  nav.setup({
    fuzzy_rebake = {
      enabled = true,
      radius = 10,
      notify = false,
    }
  })

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    'line 1',
    'new inserted line', -- line 2
    'target content',    -- line 3 (was line 2)
    'line 4',
  })
  vim.bo[bufnr].modified = false
  
  -- Manually setup a sigil that is now stale
  state.set_sigil('A', {
    file = 'test.lua',
    line = 2, -- old position
    content = 'target content'
  })
  
  state.set_project_root(root)

  local result = nav.smart_jump('A')
  
  assert(result.jumped == true, "Should have jumped")
  assert(result.healed == true, "Should have been healed")
  assert(result.line == 3, "Should have found the content on line 3, got " .. tostring(result.line))
  assert(vim.api.nvim_win_get_cursor(0)[1] == 3, "Cursor should be on line 3")
  
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(root, 'rf')
end)

test('fuzzy rebake fails if content not found within radius', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()
  
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  local filepath = root .. '/test.lua'

  nav.setup({
    fuzzy_rebake = {
      enabled = true,
      radius = 2,
      notify = false,
    }
  })

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    'line 1',
    'padding 1',
    'padding 2',
    'padding 3',
    'target content', -- line 5
  })
  vim.bo[bufnr].modified = false
  
  state.set_project_root(root)
  state.set_sigil('B', {
    file = 'test.lua',
    line = 2,
    content = 'target content'
  })

  local result = nav.smart_jump('B')
  
  assert(result.healed == false, "Should not have healed (out of radius)")
  assert(result.stale == true, "Should be stale")
  
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(root, 'rf')
end)

print('Fuzzy rebake tests passed')
