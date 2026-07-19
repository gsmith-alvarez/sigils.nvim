-- tests/health_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

local function with_stubbed_health(fn)
  local original = vim.health
  local calls = {}

  vim.health = {
    start = function(msg) table.insert(calls, { kind = 'start', msg = msg }) end,
    ok = function(msg) table.insert(calls, { kind = 'ok', msg = msg }) end,
    warn = function(msg) table.insert(calls, { kind = 'warn', msg = msg }) end,
    error = function(msg) table.insert(calls, { kind = 'error', msg = msg }) end,
    info = function(msg) table.insert(calls, { kind = 'info', msg = msg }) end,
  }

  local ok, err = pcall(fn, calls)
  vim.health = original
  if not ok then error(err) end
end

local function has_call(calls, kind, needle)
  for _, call in ipairs(calls) do
    if call.kind == kind and string.find(call.msg or '', needle, 1, true) then
      return true
    end
  end
  return false
end

test('check() starts health report and announces plugin title', function()
  with_stubbed_health(function(calls)
    package.loaded['sigils.health'] = nil
    local health = require('sigils.health')
    health.check()

    assert(calls[1] ~= nil and calls[1].kind == 'start', 'expected first call to be health.start')
    assert(calls[1].msg == 'sigils.nvim', 'expected health.start title to be sigils.nvim')
  end)
end)

test('check() reports default persist file path and override hint', function()
  with_stubbed_health(function(calls)
    package.loaded['sigils.health'] = nil
    local health = require('sigils.health')
    health.check()

    assert(has_call(calls, 'info', 'Default sigils file:'), 'expected default sigils file info')
    assert(has_call(calls, 'info', 'persist.path'), 'expected persist.path override hint')
  end)
end)

test('check() emits optional dependency status lines', function()
  with_stubbed_health(function(calls)
    package.loaded['sigils.health'] = nil
    local health = require('sigils.health')
    health.check()

    local has_snacks_status = has_call(calls, 'ok', 'snacks.nvim') or has_call(calls, 'warn', 'snacks.nvim')
    assert(has_snacks_status, 'expected snacks.nvim dependency status line')

    local has_gitsigns_status = has_call(calls, 'ok', 'gitsigns.nvim') or has_call(calls, 'info', 'gitsigns.nvim')
    assert(has_gitsigns_status, 'expected gitsigns.nvim dependency status line')
  end)
end)

test('check reports gitsigns active only after its setup command exists', function()
  with_stubbed_health(function(calls)
    assert(vim.fn.exists(':Gitsigns') == 0, 'test requires no pre-existing :Gitsigns command')
    package.loaded['sigils.health'] = nil
    local health = require('sigils.health')

    health.check()
    assert(has_call(calls, 'info', '`gitsigns.nvim` not active'), 'expected inactive gitsigns status before setup')

    vim.api.nvim_create_user_command('Gitsigns', function() end, { force = true })
    health.check()
    assert(has_call(calls, 'ok', '`gitsigns.nvim` is active'), 'expected active gitsigns status after setup')
    vim.api.nvim_del_user_command('Gitsigns')

  end)
end)

test('check() reports vim.pack installation status', function()
  with_stubbed_health(function(calls)
    package.loaded['sigils.health'] = nil
    local health = require('sigils.health')
    health.check()

    local has_pack_status = has_call(calls, 'ok', 'vim.pack') or has_call(calls, 'info', 'vim.pack')
    assert(has_pack_status, 'expected a vim.pack installation status line')
  end)
end)

test('check() requires Neovim 0.13', function()
  with_stubbed_health(function(calls)
    package.loaded['sigils.health'] = nil
    local health = require('sigils.health')
    health.check()

    assert(has_call(calls, 'ok', '0.13'), 'expected ok line mentioning 0.13')
  end)
end)

print('All health tests passed')
