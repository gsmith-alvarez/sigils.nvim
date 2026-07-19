-- tests/marks_features_spec.lua
-- Covers the four feature areas from mark-features-plan.md:
--   1. selection / change builtin marks (signs + restore)
--   2. shada numbered 0-9 marks (signs + picker)
--   3. jumpless g'/g` jumps + sigil view restore
--   4. :SigilsMarks explorer + delmarks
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
    numbered = { text = '', hl = 'MarkSignNumHL', priority = 10 },
  },
  builtin_marks = { enabled = true, chars = { '.', '^', '[', ']', '<', '>' } },
  numbered_marks = { enabled = true },
  excluded_filetypes = {},
  excluded_buftypes = {},
}

local util = require('sigils.util')

test('classification predicates', function()
  assert(util.is_builtin('[') and util.is_builtin(']'), 'expected [ ] to be builtin')
  assert(util.is_numbered('0') and util.is_numbered('9'), 'expected 0-9 numbered')
  assert(not util.is_numbered('a'), 'expected a not numbered')
  assert(not util.is_builtin('a'), 'expected a not builtin')
end)

test('builtin signs render for [ and ]', function()
  local signs = require('sigils.signs')
  local state = require('sigils.state')
  state.reset()
  signs.setup(default_config)

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! m[') -- sets '[
  vim.cmd('normal! m]') -- sets ']

  state.invalidate(bufnr)
  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('sigils_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  local found = {}
  for _, em in ipairs(extmarks) do
    local details = em[4]
    if details.sign_text then
      found[#found + 1] = details.sign_text
    end
  end
  -- Neovim stores sign_text with a trailing space, so match on the first char.
  local has_open, has_close = false, false
  for _, t in ipairs(found) do
    if t:sub(1, 1) == '[' then has_open = true end
    if t:sub(1, 1) == ']' then has_close = true end
  end
  assert(has_open, 'expected extmark with sign_text starting "["')
  assert(has_close, 'expected extmark with sign_text starting "]"')
  vim.cmd('delmarks [')
  vim.cmd('delmarks ]')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('builtin signs are off by default (enabled = false)', function()
  local signs = require('sigils.signs')
  local state = require('sigils.state')
  state.reset()
  signs.setup({
    signs = {
      enabled = true,
      lower = { text = '', hl = 'MarkSignHL', priority = 12 },
      upper = { text = '', hl = 'MarkSignUpperHL', priority = 14 },
      builtin = { text = '.', hl = 'MarkSignBuiltinHL', priority = 11 },
      numbered = { text = '', hl = 'MarkSignNumHL', priority = 10 },
    },
    numbered_marks = { enabled = false },
    builtin_marks = { enabled = false, chars = { '[', ']' } },
    excluded_filetypes = {},
    excluded_buftypes = {},
  })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! m[')
  vim.cmd('normal! m]')

  state.invalidate(bufnr)
  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('sigils_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  for _, em in ipairs(extmarks) do
    local details = em[4]
    if details.sign_text then
      assert(details.sign_text:sub(1, 1) ~= '[' and details.sign_text:sub(1, 1) ~= ']',
        'expected NO builtin sign when builtin_marks.enabled is false')
    end
  end
  vim.cmd('delmarks [')
  vim.cmd('delmarks ]')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('scan_marks captures brackets and numbered', function()
  local state = require('sigils.state')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'aaa', 'bbb', 'ccc', 'ddd' })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! m[') -- '[
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.cmd('normal! m0') -- numbered mark 0

  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)
  assert(marks['['], 'expected scan to capture "["')
  assert(marks['0'], 'expected scan to capture numbered "0"')
  assert(marks['0'].line == 3, 'expected numbered mark 0 on line 3, got ' .. tostring(marks['0'] and marks['0'].line))

  vim.cmd('delmarks [')
  vim.cmd('delmarks 0')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('picker explorer surfaces builtin and numbered kinds', function()
  local picker = require('sigils.picker')
  local state = require('sigils.state')
  state.reset()
  picker.setup({})

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'aaa', 'bbb', 'ccc' })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! m<') -- '< start of selection
  vim.cmd('normal! m>') -- '> end of selection
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.cmd('normal! m1') -- numbered 1

  state.invalidate(bufnr)
  local items = picker.get_items({ scope = 'explorer' })
  local kinds = {}
  for _, it in ipairs(items) do
    kinds[it.kind] = true
  end
  assert(kinds['builtin'], 'expected a builtin item (kind==builtin)')
  assert(kinds['numbered'], 'expected a numbered item (kind==numbered)')
  for _, it in ipairs(items) do
    if it.kind == 'builtin' or it.kind == 'numbered' then
      assert(it.is_sigil == false, 'builtin/numbered items must have is_sigil=false')
    end
  end

  vim.cmd('delmarks <')
  vim.cmd('delmarks >')
  vim.cmd('delmarks 1')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('view captured on sigil set', function()
  local sigils = require('sigils')
  local state = require('sigils.state')
  sigils.setup({})

  local path = vim.fn.tempname()
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  local bufnr = vim.api.nvim_get_current_buf()

  local lines = {}
  for i = 1, 120 do
    lines[i] = 'line ' .. i
  end
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.opt.lines = 12 -- force a short window so the topline is not line 1
  vim.api.nvim_win_set_cursor(0, { 60, 0 })
  vim.cmd('normal! zz') -- center the cursor so the topline is deep
  vim.cmd('normal! mA') -- set sigil A

  local changed = state.update_sigil_from_mark('A', bufnr)
  assert(changed, 'expected sigil A to be captured')
  local sigil = state.get_sigil('A')
  assert(
    sigil and type(sigil.view) == 'number' and sigil.view > 1,
    'expected view > 1, got ' .. tostring(sigil and sigil.view)
  )

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('jumpless jump on lowercase mark', function()
  local nav = require('sigils.nav')
  local state = require('sigils.state')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'aaa', 'bbb', 'ccc' })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')
  state.invalidate(bufnr)
  vim.api.nvim_win_set_cursor(0, { 3, 0 }) -- move away

  local jumped = nav.jump_builtin('a', "'")
  assert(jumped == true, 'expected jump_builtin to return true')
  local line = vim.api.nvim_win_get_cursor(0)[1]
  assert(line == 1, 'expected cursor on line 1 after jump, got ' .. tostring(line))

  -- missing mark returns false (matches native "unknown mark" beep)
  assert(nav.jump_builtin('z', "'") == false, 'expected false for missing mark')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('delete numbered mark removes it from state', function()
  local picker = require('sigils.picker')
  local state = require('sigils.state')
  state.reset()
  picker.setup({})

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'aaa', 'bbb', 'ccc' })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! m5') -- numbered 5

  state.invalidate(bufnr)
  local before = state.get_marks(bufnr)
  assert(before['5'], 'expected numbered mark 5 before delete')

  -- The picker's delete_item runs exactly this for numbered marks.
  pcall(vim.cmd, 'delmarks 5')
  state.invalidate(bufnr)
  local after = state.get_marks(bufnr)
  assert(not after['5'], 'expected numbered mark 5 gone after delmarks')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('public API surface + commands + jumpless maps', function()
  local sigils = require('sigils')
  assert(type(sigils.restore_selection) == 'function', 'restore_selection missing')
  assert(type(sigils.marks_explorer) == 'function', 'marks_explorer missing')
  sigils.setup({})
  -- User commands registered.
  assert(vim.fn.exists(':SigilsMarks') == 2, ':SigilsMarks missing')
  assert(vim.fn.exists(':SigilsDelmarks') == 2, ':SigilsDelmarks missing')
  assert(vim.fn.exists(':SigilsRestoreSelection') == 2, ':SigilsRestoreSelection missing')
  -- g'/g` expr maps registered (the expr flag is set).
  local map = vim.fn.maparg("g'", 'n', false, true)
  assert(map and map.expr == 1, 'g\' map should be an expr map')
end)

test('router emits jumpless opts for uppercase', function()
  local nav = require('sigils.nav')
  local state = require('sigils.state')
  state.reset()
  -- Stub getcharstr so router does not block for interactive input.
  local orig = vim.fn.getcharstr
  vim.fn.getcharstr = function()
    return 'A'
  end
  local s = nav.router("'", { jumpless = true })
  vim.fn.getcharstr = orig
  assert(type(s) == 'string', 'router should return a string')
  assert(s:match('jumpless = true'), 'expected jumpless = true in emitted command, got ' .. s)
end)

print('All marks_features tests passed')
