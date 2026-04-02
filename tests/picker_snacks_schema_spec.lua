-- tests/picker_snacks_schema_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

test('snacks picker entries always have string text and file fields', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()
  
  -- 1. Setup mock projects and marks to trigger headers
  local root1 = '/tmp/project1'
  local root2 = '/tmp/project2'
  
  state.set_project_root(root1)
  state.set_sigil('A', { file = 'file1.lua', line = 10, content = 'content 1' })
  
  state.set_project_root(root2)
  state.set_sigil('B', { file = 'file2.lua', line = 20, content = 'content 2' })

  -- 2. Mock Snacks
  local captured_items = nil
  _G.Snacks = {
    picker = function(opts)
      captured_items = opts.items
    end
  }
  package.loaded['snacks'] = _G.Snacks

  -- 3. Open picker
  picker.open({ scope = 'all', backend = 'snacks' })

  assert(captured_items ~= nil, "Picker was not called")
  assert(#captured_items > 0, "No items in picker")

  -- 4. Verify Schema for EVERY item
  for i, entry in ipairs(captured_items) do
    assert(type(entry.text) == 'string', string.format("Entry %d: text is %s", i, type(entry.text)))
    assert(type(entry.file) == 'string', string.format("Entry %d: file is %s", i, type(entry.file)))
    assert(type(entry.path) == 'string', string.format("Entry %d: path is %s", i, type(entry.path)))
    assert(type(entry.search) == 'string', string.format("Entry %d: search is %s", i, type(entry.search)))
    
    -- Ensure no nil keys in the entry table at all for mandatory fields
    local fields = {'text', 'file', 'path', 'search', 'pos'}
    for _, f in ipairs(fields) do
       assert(type(entry[f]) == 'string' or type(entry[f]) == 'table', string.format("Entry %d: field %s is %s", i, f, type(entry[f])))
    end
    
    if entry.is_header then
       assert(entry.selectable == false, string.format("Entry %d: header must be non-selectable", i))
    end
  end

  -- Cleanup
  _G.Snacks = nil
  package.loaded['snacks'] = nil
end)

print('Snacks schema validation tests passed')
