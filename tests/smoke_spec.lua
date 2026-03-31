-- tests/smoke_spec.lua
-- Validates test harness works
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

test('nvim api is available', function()
  assert(vim.api.nvim_get_current_buf() > 0)
end)

test('plugin is on rtp', function()
  local rtp = vim.opt.rtp:get()
  local found = false
  for _, path in ipairs(rtp) do
    if path == '.' or path:match('markit%.nvim$') then
      found = true
      break
    end
  end
  assert(found, 'plugin not found on rtp')
end)

print('All smoke tests passed')
