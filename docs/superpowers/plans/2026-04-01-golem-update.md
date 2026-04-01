# Sigils.nvim V2 "The Golem Update" Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Transform sigils.nvim from "persist all marks globally" into a project-scoped system where A-Z marks ("golems") are indestructible, annotated, and semantically enriched — while a-z marks remain native and volatile.

**Architecture:** The `persisted` table in `state.lua` is replaced by a `golems` table keyed by mark character (A-Z). Storage moves to `<git_root>/.nvim/sigils.json` with relative file paths. A smart `'` key router intercepts A-Z jumps for stale detection and cross-file navigation. Aerial.nvim is optionally queried for symbol context.

**Tech Stack:** Lua, Neovim 0.12+ API (`vim.json`, `vim.fs`, `MarkSet` autocmd, `nvim_buf_set_extmark`). Optional: snacks.nvim (picker/notifications), aerial.nvim (symbol context).

---

## Phase 1: The JSON Golem (State Persistence Redesign)

### Task 1.1: Add `util.get_line_content()` helper

**Files:**
- Modify: `lua/sigils/util.lua`
- Test: `tests/util_spec.lua`

- [ ] **Step 1: Write the failing tests**

Append to `tests/util_spec.lua` (before the final `print` line):

```lua
test('get_line_content returns line text', function()
  local util = require('sigils.util')
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'first line', 'second line', 'third line' })

  assert(util.get_line_content(bufnr, 1) == 'first line', 'expected "first line"')
  assert(util.get_line_content(bufnr, 2) == 'second line', 'expected "second line"')
  assert(util.get_line_content(bufnr, 3) == 'third line', 'expected "third line"')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_line_content returns nil for out-of-range line', function()
  local util = require('sigils.util')
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'one', 'two' })

  assert(util.get_line_content(bufnr, 999) == nil, 'expected nil for line 999')
  assert(util.get_line_content(bufnr, 0) == nil, 'expected nil for line 0')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_line_content returns nil for invalid buffer', function()
  local util = require('sigils.util')
  assert(util.get_line_content(99999, 1) == nil, 'expected nil for invalid bufnr')
end)
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/util_spec.lua" +"qa!" 2>&1`
Expected: FAIL with "attempt to call a nil value" on `get_line_content`

- [ ] **Step 3: Implement `get_line_content` in `util.lua`**

Add before `return M` at the end of `lua/sigils/util.lua`:

```lua
--- Get the text content of a specific line in a buffer
---@param bufnr integer
---@param line integer 1-indexed line number
---@return string|nil
function M.get_line_content(bufnr, line)
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local count = vim.api.nvim_buf_line_count(bufnr)
  if line < 1 or line > count then return nil end
  local lines = vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)
  return lines[1]
end
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/util_spec.lua" +"qa!" 2>&1`
Expected: All tests PASS, including the 3 new ones

- [ ] **Step 5: Commit**

```bash
git add lua/sigils/util.lua tests/util_spec.lua
git commit -m "feat(util): add get_line_content helper for line snapshots"
```

---

### Task 1.2: Rewrite `state.lua` for golem persistence

**Files:**
- Rewrite: `lua/sigils/state.lua`
- Rewrite: `tests/state_spec.lua`

This is the largest single task. The module keeps its live mark cache (`cache`, `get_marks`, `invalidate`, `clear`, `scan_marks`) but replaces all persistence (`persisted`, `persist_path`, `save`, `load`, annotation functions) with the golem system.

- [ ] **Step 1: Write the failing tests**

Replace the entire contents of `tests/state_spec.lua`:

```lua
-- tests/state_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

-- === Cache tests (unchanged from V1) ===

test('get_marks returns table for valid buffer', function()
  local state = require('sigils.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')

  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table', 'expected table')
  assert(marks['a'] ~= nil, 'expected mark a to exist')
  assert(marks['a'].line == 2, 'expected line 2, got ' .. tostring(marks['a'].line))

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_marks returns empty table for buffer with no marks', function()
  local state = require('sigils.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })
  vim.cmd('delmarks a-z')

  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table', 'expected table')
  local letter_count = 0
  for char, _ in pairs(marks) do
    if require('sigils.util').is_letter(char) then
      letter_count = letter_count + 1
    end
  end
  assert(letter_count == 0, 'expected no letter marks, got ' .. letter_count)

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('invalidate causes rescan on next get_marks', function()
  local state = require('sigils.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')

  local marks1 = state.get_marks(bufnr)
  assert(marks1['a'] ~= nil, 'expected mark a')

  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.cmd('normal! mb')

  local marks2 = state.get_marks(bufnr)
  assert(marks2['b'] == nil, 'cache should be stale, b should not appear yet')

  state.invalidate(bufnr)
  local marks3 = state.get_marks(bufnr)
  assert(marks3['b'] ~= nil, 'after invalidate, b should appear')

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('clear removes buffer from cache', function()
  local state = require('sigils.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })

  state.get_marks(bufnr)
  state.clear(bufnr)
  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table', 'get_marks should still return a table after clear')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

-- === Golem tests ===

test('set_golem and get_golem roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  state.set_golem('A', { file = 'src/main.lua', line = 10, note = 'entry', symbol = nil, content = 'fn main()' })
  local g = state.get_golem('A')
  assert(g ~= nil, 'expected golem A to exist')
  assert(g.file == 'src/main.lua', 'expected file src/main.lua, got ' .. tostring(g.file))
  assert(g.line == 10, 'expected line 10, got ' .. tostring(g.line))
  assert(g.note == 'entry', 'expected note "entry"')
  assert(g.content == 'fn main()', 'expected content "fn main()"')
end)

test('get_golem returns nil for unset mark', function()
  local state = require('sigils.state')
  state.reset()
  assert(state.get_golem('Z') == nil, 'expected nil for unset golem')
end)

test('delete_golem removes entry', function()
  local state = require('sigils.state')
  state.reset()

  state.set_golem('B', { file = 'foo.lua', line = 1 })
  assert(state.get_golem('B') ~= nil, 'golem B should exist')
  state.delete_golem('B')
  assert(state.get_golem('B') == nil, 'golem B should be deleted')
end)

test('get_all_golems returns full table', function()
  local state = require('sigils.state')
  state.reset()

  state.set_golem('A', { file = 'a.lua', line = 1 })
  state.set_golem('C', { file = 'c.lua', line = 5 })

  local all = state.get_all_golems()
  assert(all['A'] ~= nil, 'expected golem A')
  assert(all['C'] ~= nil, 'expected golem C')
  assert(all['B'] == nil, 'expected no golem B')
end)

test('save and load golems roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'

  state.set_path(persist_file)
  state.set_golem('A', { file = 'src/main.lua', line = 42, note = 'Main Loop', symbol = 'run', content = 'fn main()' })
  state.set_golem('B', { file = 'lib/util.lua', line = 10, note = nil, symbol = nil, content = 'local M = {}' })
  state.save()

  state.reset()
  state.set_path(persist_file)
  state.load()

  local a = state.get_golem('A')
  assert(a ~= nil, 'golem A should survive roundtrip')
  assert(a.file == 'src/main.lua', 'file mismatch')
  assert(a.line == 42, 'line mismatch')
  assert(a.note == 'Main Loop', 'note mismatch')
  assert(a.symbol == 'run', 'symbol mismatch')
  assert(a.content == 'fn main()', 'content mismatch')

  local b = state.get_golem('B')
  assert(b ~= nil, 'golem B should survive roundtrip')
  assert(b.note == nil, 'B note should be nil')

  vim.fn.delete(test_dir, 'rf')
end)

test('save creates .nvim directory', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'

  state.set_path(persist_file)
  state.set_golem('A', { file = 'x.lua', line = 1 })
  state.save()

  assert(vim.fn.isdirectory(test_dir .. '/.nvim') == 1, '.nvim directory should be created')

  vim.fn.delete(test_dir, 'rf')
end)

test('load handles missing file gracefully', function()
  local state = require('sigils.state')
  state.reset()
  state.set_path('/tmp/nonexistent_dir_12345/sigils.json')
  state.load() -- should not error
  assert(state.get_golem('A') == nil, 'no golems after loading missing file')
end)

test('load handles malformed JSON gracefully', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  vim.fn.mkdir(test_dir, 'p')
  local path = test_dir .. '/sigils.json'
  local f = io.open(path, 'w')
  f:write('this is not json {{{')
  f:close()

  state.set_path(path)
  state.load() -- should not error
  assert(state.get_golem('A') == nil, 'no golems after loading malformed JSON')

  vim.fn.delete(test_dir, 'rf')
end)

test('update_golem_from_mark snapshots mark and content', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root .. '/src', 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/src/app.lua'
  local f = io.open(filepath, 'w')
  f:write('local M = {}\nfunction M.run()\n  print("hi")\nend\nreturn M\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')

  state.update_golem_from_mark('A', bufnr)

  local g = state.get_golem('A')
  assert(g ~= nil, 'golem A should exist')
  assert(g.file == 'src/app.lua', 'expected relative path src/app.lua, got ' .. tostring(g.file))
  assert(g.line == 2, 'expected line 2, got ' .. tostring(g.line))
  assert(g.content == 'function M.run()', 'expected content "function M.run()", got ' .. tostring(g.content))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('update_golem_from_mark preserves existing note', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  -- Pre-set a golem with a note
  state.set_golem('A', { file = 'foo.lua', line = 1, note = 'Important spot', content = 'old content' })

  local filepath = test_root .. '/foo.lua'
  local f = io.open(filepath, 'w')
  f:write('new content\nsecond line\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! mA')

  state.update_golem_from_mark('A', bufnr)

  local g = state.get_golem('A')
  assert(g.note == 'Important spot', 'note should be preserved, got ' .. tostring(g.note))
  assert(g.content == 'new content', 'content should be updated')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('restore_golems sets vim marks', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/target.lua'
  local f = io.open(filepath, 'w')
  f:write('line 1\nline 2\nline 3\nline 4\nline 5\n')
  f:close()

  state.set_golem('A', { file = 'target.lua', line = 3, content = 'line 3' })

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  vim.cmd('delmarks A')
  state.restore_golems(bufnr)

  local pos = vim.fn.getpos("'A")
  assert(pos[2] == 3, 'mark A should be on line 3, got ' .. tostring(pos[2]))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('get_annotation returns golem note for A-Z', function()
  local state = require('sigils.state')
  state.reset()

  state.set_golem('A', { file = 'x.lua', line = 1, note = 'the entry point' })

  local bufnr = vim.api.nvim_create_buf(true, false)
  local text = state.get_annotation('A', bufnr)
  assert(text == 'the entry point', 'expected "the entry point", got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('set_annotation updates golem note for A-Z', function()
  local state = require('sigils.state')
  state.reset()

  state.set_golem('A', { file = 'x.lua', line = 1, note = nil })

  local bufnr = vim.api.nvim_create_buf(true, false)
  state.set_annotation('A', bufnr, 'new note')

  local g = state.get_golem('A')
  assert(g.note == 'new note', 'expected "new note", got ' .. tostring(g.note))

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_annotation returns nil for volatile a-z marks', function()
  local state = require('sigils.state')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  assert(state.get_annotation('a', bufnr) == nil, 'a-z should return nil by default')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

print('All state tests passed')
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/state_spec.lua" +"qa!" 2>&1`
Expected: Cache tests PASS, golem tests FAIL (functions don't exist yet)

- [ ] **Step 3: Rewrite `state.lua`**

Replace the entire contents of `lua/sigils/state.lua`:

```lua
local util = require('sigils.util')

local M = {}

-- Per-buffer mark cache: { [bufnr] = { marks = {}, dirty = true } }
local cache = {}

-- Golem storage (A-Z only): { ["A"] = { file, line, note?, symbol?, content? }, ... }
local golems = {}

-- Project root for relative path computation
local project_root = nil

-- Configured path for persistence file
local persist_path = nil

--- Reset all state (for testing)
function M.reset()
  cache = {}
  golems = {}
end

--- Set the path for persistent storage
---@param path string absolute path to sigils.json
function M.set_path(path)
  persist_path = path
end

--- Set the project root for relative path computation
---@param root string absolute path to project root
function M.set_project_root(root)
  project_root = root
end

--- Get the project root
---@return string|nil
function M.get_project_root()
  return project_root
end

--- Scan vim for marks in a buffer and return them
---@param bufnr integer
---@return table<string, { line: integer, col: integer, file?: string }>
local function scan_marks(bufnr)
  local marks = {}

  -- Local marks (a-z and builtins)
  for _, char in ipairs(vim.split('abcdefghijklmnopqrstuvwxyz', '')) do
    local pos = vim.api.nvim_buf_get_mark(bufnr, char)
    if pos[1] ~= 0 then
      marks[char] = { line = pos[1], col = pos[2] }
    end
  end

  -- Builtin marks
  for _, char in ipairs({ '.', '^', '<', '>', "'" }) do
    local pos = vim.api.nvim_buf_get_mark(bufnr, char)
    if pos[1] ~= 0 then
      marks[char] = { line = pos[1], col = pos[2] }
    end
  end

  -- Global marks (A-Z) — only include those pointing to this buffer
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  for _, entry in ipairs(vim.fn.getmarklist()) do
    local char = entry.mark:sub(2) -- strip leading '
    if util.is_upper(char) then
      local mark_file = vim.fn.fnamemodify(entry.file, ':p')
      if mark_file == buf_name then
        marks[char] = { line = entry.pos[2], col = entry.pos[3], file = mark_file }
      end
    end
  end

  return marks
end

--- Get marks for a buffer, using cache if clean
---@param bufnr integer
---@return table<string, { line: integer, col: integer, file?: string }>
function M.get_marks(bufnr)
  local entry = cache[bufnr]
  if entry and not entry.dirty then
    return entry.marks
  end

  local marks = scan_marks(bufnr)
  cache[bufnr] = { marks = marks, dirty = false }
  return marks
end

--- Mark a buffer's cache as dirty (will rescan on next get_marks)
---@param bufnr integer
function M.invalidate(bufnr)
  local entry = cache[bufnr]
  if entry then
    entry.dirty = true
  end
end

--- Remove a buffer from the cache entirely
---@param bufnr integer
function M.clear(bufnr)
  cache[bufnr] = nil
end

-- === Golem API (A-Z persistence) ===

--- Get a golem entry for a mark character
---@param char string A-Z mark character
---@return { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }|nil
function M.get_golem(char)
  return golems[char]
end

--- Set or update a golem entry
---@param char string A-Z mark character
---@param data { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }
function M.set_golem(char, data)
  golems[char] = data
end

--- Delete a golem entry
---@param char string A-Z mark character
function M.delete_golem(char)
  golems[char] = nil
end

--- Get all golem entries
---@return table<string, { file: string, line: integer, note: string|nil, symbol: string|nil, content: string|nil }>
function M.get_all_golems()
  return golems
end

--- Build a golem entry from a live A-Z mark in a buffer
---@param char string A-Z mark character
---@param bufnr integer buffer where the mark is set
function M.update_golem_from_mark(char, bufnr)
  if not project_root then return end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  -- Get mark position
  local pos = vim.api.nvim_buf_get_mark(bufnr, char)
  if pos[1] == 0 then return end -- mark not set

  local rel_path = util.relative_path(buf_name, project_root)
  local content = util.get_line_content(bufnr, pos[1])

  -- Preserve existing note and symbol if golem already exists
  local existing = golems[char]
  local note = existing and existing.note or nil
  local symbol = existing and existing.symbol or nil

  golems[char] = {
    file = rel_path,
    line = pos[1],
    note = note,
    symbol = symbol,
    content = content,
  }
end

--- Restore golem marks into a buffer if its file matches any golem
---@param bufnr integer
function M.restore_golems(bufnr)
  if not project_root then return end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == '' then return end

  local rel_path = util.relative_path(buf_name, project_root)
  local line_count = vim.api.nvim_buf_line_count(bufnr)

  for char, golem in pairs(golems) do
    if golem.file == rel_path then
      local target_line = math.min(golem.line, line_count)
      if target_line >= 1 then
        pcall(vim.fn.setpos, "'" .. char, { bufnr, target_line, 0, 0 })
      end
    end
  end
end

-- === Annotation API (bridges both golem and volatile marks) ===

--- Get annotation for a mark
---@param mark string mark character
---@param bufnr integer (unused for A-Z, kept for API compat)
---@return string|nil
function M.get_annotation(mark, bufnr)
  if util.is_upper(mark) then
    local g = golems[mark]
    return g and g.note or nil
  end
  -- a-z marks: no persistent annotations in V2
  return nil
end

--- Set annotation for a mark
---@param mark string mark character
---@param bufnr integer (unused for A-Z, kept for API compat)
---@param text string|nil
function M.set_annotation(mark, bufnr, text)
  if util.is_upper(mark) then
    local g = golems[mark]
    if g then
      g.note = text
    end
  end
  -- a-z marks: no persistent annotations in V2
end

-- === Persistence ===

--- Save golems to disk as JSON
---@param path string|nil override path (defaults to persist_path)
function M.save(path)
  path = path or persist_path
  if not path then return end

  local dir = vim.fn.fnamemodify(path, ':h')
  vim.fn.mkdir(dir, 'p')

  local ok, json = pcall(vim.json.encode, golems)
  if not ok then return end

  local f = io.open(path, 'w')
  if f then
    f:write(json)
    f:close()
  end
end

--- Load golems from disk
---@param path string|nil override path (defaults to persist_path)
function M.load(path)
  path = path or persist_path
  if not path then return end

  local f = io.open(path, 'r')
  if not f then return end
  local content = f:read('*a')
  f:close()

  if content and content ~= '' then
    local ok, data = pcall(vim.json.decode, content)
    if ok and type(data) == 'table' then
      -- Validate schema: keys should be single uppercase chars
      -- If keys are file paths (V1 format), ignore
      for key, _ in pairs(data) do
        if type(key) == 'string' and #key == 1 and util.is_upper(key) then
          golems[key] = data[key]
        end
      end
    end
  end
end

return M
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/state_spec.lua" +"qa!" 2>&1`
Expected: All tests PASS

- [ ] **Step 5: Commit**

```bash
git add lua/sigils/state.lua tests/state_spec.lua
git commit -m "feat(state): rewrite persistence for project-scoped A-Z golem marks"
```

---

### Task 1.3: Update `init.lua` for golem lifecycle

**Files:**
- Modify: `lua/sigils/init.lua`
- Modify: `tests/init_spec.lua`
- Modify: `tests/integration_spec.lua`

- [ ] **Step 1: Write the failing tests**

Append to `tests/init_spec.lua` (before the final `print` line):

```lua
test('setup auto-detects project persist path', function()
  package.loaded['sigils'] = nil
  package.loaded['sigils.state'] = nil
  local marks = require('sigils')
  marks.setup({ keymaps = false, notify = false })

  local state = require('sigils.state')
  local root = state.get_project_root()
  -- In a git repo, root should be non-nil
  assert(root ~= nil, 'project root should be detected')
end)
```

Replace `tests/integration_spec.lua` entirely:

```lua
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

test('full lifecycle: setup, set a-z, navigate, signs', function()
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

  -- Set marks
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  marks.set_next()
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  marks.set_next()

  -- Verify
  local state = require('sigils.state')
  state.invalidate(bufnr)
  local m = state.get_marks(bufnr)
  assert(m['a'] and m['a'].line == 1, 'mark a should be on line 1')
  assert(m['b'] and m['b'].line == 5, 'mark b should be on line 5')

  -- Navigate
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  marks.next()
  assert(vim.api.nvim_win_get_cursor(0)[1] == 5, 'next should jump to line 5')
  marks.prev()
  assert(vim.api.nvim_win_get_cursor(0)[1] == 1, 'prev should jump to line 1')

  -- Signs
  local ns = vim.api.nvim_create_namespace('sigils_signs')
  marks.refresh()
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  assert(#extmarks >= 2, 'expected at least 2 sign extmarks, got ' .. #extmarks)

  -- Toggle signs off/on
  marks.toggle_signs()
  extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
  assert(#extmarks == 0, 'expected 0 extmarks after toggle off')
  marks.toggle_signs()

  -- Delete
  marks.delete_line()
  state.invalidate(bufnr)
  m = state.get_marks(bufnr)
  assert(m['a'] == nil, 'mark a should be deleted')

  -- Toggle on empty line
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  marks.toggle()
  state.invalidate(bufnr)
  m = state.get_marks(bufnr)
  local found = false
  for char, data in pairs(m) do
    if require('sigils.util').is_lower(char) and data.line == 3 then
      found = true
    end
  end
  assert(found, 'toggle should have placed a mark on line 3')

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('golem lifecycle: set A-Z mark, persist, reload, restore', function()
  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  local persist_file = test_root .. '/.nvim/sigils.json'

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
    persist = { path = persist_file },
  })

  local state = require('sigils.state')
  state.set_project_root(test_root)

  -- Create a file and set a global mark
  local filepath = test_root .. '/main.lua'
  local f = io.open(filepath, 'w')
  f:write('local M = {}\nfunction M.setup()\n  -- setup\nend\nreturn M\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')

  -- Update and save golem
  state.update_golem_from_mark('A', bufnr)
  state.save()

  -- Verify golem
  local g = state.get_golem('A')
  assert(g ~= nil, 'golem A should exist')
  assert(g.file == 'main.lua', 'expected relative path main.lua, got ' .. tostring(g.file))
  assert(g.line == 2, 'expected line 2')
  assert(g.content == 'function M.setup()', 'expected content match')

  -- Reset and reload
  vim.cmd('delmarks A')
  state.reset()
  state.set_path(persist_file)
  state.set_project_root(test_root)
  state.load()

  -- Verify golem survived
  g = state.get_golem('A')
  assert(g ~= nil, 'golem A should survive reload')
  assert(g.file == 'main.lua', 'file should survive')
  assert(g.content == 'function M.setup()', 'content should survive')

  -- Restore into buffer
  state.restore_golems(bufnr)
  local pos = vim.fn.getpos("'A")
  assert(pos[2] == 2, 'restored mark A should be on line 2, got ' .. tostring(pos[2]))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

print('All integration tests passed')
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/init_spec.lua" +"qa!" 2>&1`
Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/integration_spec.lua" +"qa!" 2>&1`
Expected: New tests may fail if init.lua still references old `state.update_persisted`, `state.restore`, etc.

- [ ] **Step 3: Update `init.lua`**

Key changes to `lua/sigils/init.lua`:

1. **Config defaults:** Change `persist` section:
```lua
persist = {
  path = nil, -- auto: <git_root>/.nvim/sigils.json
},
router = {
  enabled = true,
},
```

2. **`setup_autocmds()`:** Replace `BufReadPost` and `VimLeavePre` handlers, update `MarkSet`:

```lua
-- BufReadPost: restore golems for the opened file
vim.api.nvim_create_autocmd('BufReadPost', {
  group = augroup,
  callback = function(args)
    vim.schedule(function()
      state.restore_golems(args.buf)
      signs.refresh(args.buf)
    end)
  end,
})

-- MarkSet: for A-Z marks, update golem and save
vim.api.nvim_create_autocmd('MarkSet', {
  group = augroup,
  callback = function(args)
    local bufnr = args.buf
    state.invalidate(bufnr)
    vim.schedule(function()
      signs.refresh(bufnr)
      -- Update any A-Z golems pointing to this buffer
      local buf_name = vim.api.nvim_buf_get_name(bufnr)
      if buf_name ~= '' then
        for _, entry in ipairs(vim.fn.getmarklist()) do
          local char = entry.mark:sub(2)
          if util.is_upper(char) then
            local mark_file = vim.fn.fnamemodify(entry.file, ':p')
            if mark_file == buf_name then
              state.update_golem_from_mark(char, bufnr)
            end
          end
        end
        state.save()
      end
    end)
  end,
})

-- VimLeavePre: save all golems
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = augroup,
  callback = function()
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        local buf_name = vim.api.nvim_buf_get_name(bufnr)
        if buf_name ~= '' then
          for _, entry in ipairs(vim.fn.getmarklist()) do
            local char = entry.mark:sub(2)
            if util.is_upper(char) then
              local mark_file = vim.fn.fnamemodify(entry.file, ':p')
              if mark_file == buf_name then
                state.update_golem_from_mark(char, bufnr)
              end
            end
          end
        end
      end
    end
    state.save()
  end,
})
```

3. **`M.setup()`:** Replace the persist_path/load block:
```lua
-- Detect project root
local root = util.git_root(0) or vim.fn.getcwd()
state.set_project_root(root)

-- Configure persistence
local persist_path = config.persist.path or (root .. '/.nvim/sigils.json')
state.set_path(persist_path)
state.load()
```

4. **`M.set(char)`:** After setting an A-Z mark, update the golem:
```lua
function M.set(char)
  if char then
    vim.cmd('normal! m' .. char)
    notify('Mark `' .. char .. '` set')
    if util.is_upper(char) then
      local bufnr = vim.api.nvim_get_current_buf()
      state.update_golem_from_mark(char, bufnr)
      state.save()
    end
  else
    vim.ui.input({ prompt = 'Mark: ' }, function(input)
      if input and #input == 1 and util.is_letter(input) then
        vim.cmd('normal! m' .. input)
        notify('Mark `' .. input .. '` set')
        if util.is_upper(input) then
          local bufnr = vim.api.nvim_get_current_buf()
          state.update_golem_from_mark(input, bufnr)
          state.save()
        end
      end
    end)
  end
end
```

5. **`M.delete(char)`:** If A-Z, also delete the golem:
```lua
function M.delete(char)
  if not char or not util.is_letter(char) then return end
  local bufnr = vim.api.nvim_get_current_buf()
  vim.cmd('delmarks ' .. char)
  if util.is_upper(char) then
    state.delete_golem(char)
    state.save()
  end
  state.invalidate(bufnr)
  signs.refresh(bufnr)
  notify('Mark `' .. char .. '` deleted', vim.log.levels.WARN)
end
```

6. **`M.delete_line()`:** When deleting, check for A-Z marks:
```lua
function M.delete_line()
  local bufnr = vim.api.nvim_get_current_buf()
  local cur_line = vim.api.nvim_win_get_cursor(0)[1]
  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)
  for char, data in pairs(marks) do
    if util.is_letter(char) and data.line == cur_line then
      vim.cmd('delmarks ' .. char)
      if util.is_upper(char) then
        state.delete_golem(char)
      end
    end
  end
  state.save()
  state.invalidate(bufnr)
  signs.refresh(bufnr)
end
```

7. **`M.annotate(char)`:** Remove project_root resolution (already done in V1.5, but verify the calls use the new 2-arg API):
```lua
-- In do_annotate:
state.set_annotation(mark_char, bufnr, text)
state.save()
```

8. **`M.preview()`:** Already updated — uses `state.get_annotation(mark_char, bufnr)` (2 args).

9. **Remove old V1 functions that referenced `state.update_persisted`:** Replace all `state.update_persisted(bufnr)` calls in `M.delete_buf()`, `M.delete_line()`, etc. with golem-specific logic or remove entirely for a-z-only operations.

10. **`M.delete_buf()`:** Only deletes a-z (`delmarks a-z`). No golem changes needed:
```lua
function M.delete_buf()
  vim.cmd('delmarks a-z')
  local bufnr = vim.api.nvim_get_current_buf()
  state.invalidate(bufnr)
  signs.refresh(bufnr)
  notify('All buffer marks deleted', vim.log.levels.WARN)
end
```

- [ ] **Step 4: Run all tests**

Run: `make test`
Expected: All tests PASS

- [ ] **Step 5: Commit**

```bash
git add lua/sigils/init.lua tests/init_spec.lua tests/integration_spec.lua
git commit -m "feat(init): wire up project-scoped golem persistence in setup and autocmds"
```

---

### Task 1.4: Update `picker.lua` for golem marks

**Files:**
- Modify: `lua/sigils/picker.lua`
- Modify: `tests/picker_spec.lua`

- [ ] **Step 1: Write the failing tests**

Append to `tests/picker_spec.lua` (before the final `print` line):

```lua
test('build_items includes golem marks', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()

  state.set_golem('A', { file = 'src/main.lua', line = 5, note = 'entry', content = 'fn main()' })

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
  assert(found, 'expected to find golem A in items')
end)

test('build_items detects stale golem', function()
  local state = require('sigils.state')
  local picker = require('sigils.picker')
  state.reset()

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_stale/app.lua')
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'changed line', 'second' })

  state.set_project_root('/tmp/test_stale')
  state.set_golem('A', { file = 'app.lua', line = 1, content = 'original line' })

  local items = picker.build_items({ scope = 'all' })
  local found = false
  for _, item in ipairs(items) do
    if item.mark == 'A' then
      found = true
      assert(item.stale == true, 'expected stale=true since content changed')
    end
  end
  assert(found, 'expected to find golem A')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/picker_spec.lua" +"qa!" 2>&1`
Expected: New tests FAIL

- [ ] **Step 3: Update `picker.lua`**

In `build_items()`, after the existing loop that collects a-z marks from loaded buffers, add golem items:

```lua
  -- Add golem marks (A-Z) from persisted state
  local all_golems = state.get_all_golems()
  local root = state.get_project_root()

  for char, golem in pairs(all_golems) do
    local abs_path = root and (root .. '/' .. golem.file) or golem.file
    local golem_bufnr = nil
    local line_text = ''
    local stale = false

    -- Check if file is loaded in a buffer
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.api.nvim_buf_get_name(b) == abs_path then
        golem_bufnr = b
        break
      end
    end

    if golem_bufnr then
      local lc = vim.api.nvim_buf_line_count(golem_bufnr)
      if golem.line >= 1 and golem.line <= lc then
        local lines = vim.api.nvim_buf_get_lines(golem_bufnr, golem.line - 1, golem.line, false)
        line_text = lines[1] or ''
      end
      -- Stale detection using stored content
      if golem.content and line_text ~= golem.content then
        stale = true
      end
    end

    table.insert(items, {
      mark = char,
      line = golem.line,
      col = 0,
      file = golem.file, -- relative path
      bufnr = golem_bufnr,
      text = line_text,
      annotation = golem.note,
      stale = stale,
      is_golem = true,
      original_content = golem.content,
    })
  end
```

Remove `M._line_snapshots` and V1 stale detection code (the `snapshot_key` logic). Stale detection is now golem-only via the `content` field.

Also update `M.marks()` to remove the `project_root` resolution since golems handle their own paths.

Update the `delete_mark` action to also call `state.delete_golem(m.mark)` when deleting an A-Z mark, and `state.save()`.

- [ ] **Step 4: Run all tests**

Run: `make test`
Expected: All tests PASS

- [ ] **Step 5: Commit**

```bash
git add lua/sigils/picker.lua tests/picker_spec.lua
git commit -m "feat(picker): show golem marks with stale detection in picker"
```

---

## Phase 2: The Smart Router

### Task 2.1: Add `smart_jump()` to `nav.lua`

**Files:**
- Modify: `lua/sigils/nav.lua`
- Modify: `tests/nav_spec.lua`

- [ ] **Step 1: Write the failing tests**

Append to `tests/nav_spec.lua` (before the final `print` line):

```lua
test('smart_jump jumps to golem mark in same buffer', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/jump.lua'
  local f = io.open(filepath, 'w')
  f:write('line 1\nline 2\nline 3\nline 4\nline 5\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  state.set_golem('A', { file = 'jump.lua', line = 4, content = 'line 4' })
  state.restore_golems(bufnr)

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local result = nav.smart_jump('A')

  assert(result.jumped == true, 'expected jumped=true')
  assert(vim.api.nvim_win_get_cursor(0)[1] == 4, 'expected cursor on line 4')
  assert(result.stale == false, 'expected stale=false')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('smart_jump returns stale=true when content changed', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/stale.lua'
  local f = io.open(filepath, 'w')
  f:write('modified content\nline 2\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  -- Golem says line 1 should be "original content" but file now has "modified content"
  state.set_golem('B', { file = 'stale.lua', line = 1, content = 'original content' })
  state.restore_golems(bufnr)

  local result = nav.smart_jump('B')
  assert(result.jumped == true, 'expected jumped=true')
  assert(result.stale == true, 'expected stale=true since content diverged')

  vim.cmd('delmarks B')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)

test('smart_jump returns stale=false when content matches', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/fresh.lua'
  local f = io.open(filepath, 'w')
  f:write('exact match\nline 2\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  state.set_golem('C', { file = 'fresh.lua', line = 1, content = 'exact match' })
  state.restore_golems(bufnr)

  local result = nav.smart_jump('C')
  assert(result.stale == false, 'expected stale=false')

  vim.cmd('delmarks C')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/nav_spec.lua" +"qa!" 2>&1`
Expected: New tests FAIL — `smart_jump` doesn't exist

- [ ] **Step 3: Implement `smart_jump` in `nav.lua`**

Add to `lua/sigils/nav.lua` (before `return M`):

```lua
--- Smart jump to an A-Z mark via golem state with stale detection
---@param char string A-Z mark character
---@return { jumped: boolean, stale: boolean }
function M.smart_jump(char)
  local golem = state.get_golem(char)
  if not golem then
    -- Fallback to native mark jump
    pcall(vim.cmd, "normal! '" .. char)
    return { jumped = true, stale = false }
  end

  local root = state.get_project_root()
  local abs_path = root and (root .. '/' .. golem.file) or golem.file

  -- Open the file if not already current
  local cur_buf_name = vim.api.nvim_buf_get_name(0)
  if vim.fn.fnamemodify(cur_buf_name, ':p') ~= vim.fn.fnamemodify(abs_path, ':p') then
    vim.cmd('edit ' .. vim.fn.fnameescape(abs_path))
  end

  -- Jump to the line
  local bufnr = vim.api.nvim_get_current_buf()
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local target_line = math.min(golem.line, line_count)
  if target_line >= 1 then
    vim.api.nvim_win_set_cursor(0, { target_line, 0 })
  end

  -- Check staleness
  local stale = false
  if golem.content then
    local current_content = util.get_line_content(bufnr, target_line)
    if current_content ~= golem.content then
      stale = true
    end
  end

  return { jumped = true, stale = stale }
end
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/nav_spec.lua" +"qa!" 2>&1`
Expected: All tests PASS

- [ ] **Step 5: Commit**

```bash
git add lua/sigils/nav.lua tests/nav_spec.lua
git commit -m "feat(nav): add smart_jump for A-Z golem mark navigation"
```

---

### Task 2.2: Add `'` key router and `rebake` command

**Files:**
- Modify: `lua/sigils/init.lua`
- Modify: `tests/init_spec.lua`

- [ ] **Step 1: Write the failing tests**

Append to `tests/init_spec.lua` (before the final `print` line):

```lua
test('public API includes rebake', function()
  local marks = require('sigils')
  assert(type(marks.rebake) == 'function', 'rebake should be a function')
end)

test('rebake updates golem at new position', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/rebake.lua'
  local f = io.open(filepath, 'w')
  f:write('old line\nnew target\nthird line\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  -- Golem A was on line 1
  state.set_golem('A', { file = 'rebake.lua', line = 1, content = 'old line' })

  -- Move cursor to line 2 and rebake
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! mA')
  state.update_golem_from_mark('A', bufnr)

  local g = state.get_golem('A')
  assert(g.line == 2, 'golem A should now be on line 2, got ' .. tostring(g.line))
  assert(g.content == 'new target', 'content should be "new target", got ' .. tostring(g.content))

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/init_spec.lua" +"qa!" 2>&1`
Expected: `rebake` function test should FAIL

- [ ] **Step 3: Add router and rebake to `init.lua`**

Add `M.rebake()` function (before `M.setup`):

```lua
function M.rebake()
  vim.ui.input({ prompt = 'Mark to re-bake: ' }, function(input)
    if input and #input == 1 and util.is_upper(input) then
      local bufnr = vim.api.nvim_get_current_buf()
      vim.cmd('normal! m' .. input)
      state.update_golem_from_mark(input, bufnr)
      state.save()
      signs.refresh(bufnr)
      notify('Mark `' .. input .. '` re-baked')
    end
  end)
end
```

In `setup_keymaps()`, add the smart router when `config.router.enabled`:

```lua
if config.router and config.router.enabled then
  vim.keymap.set('n', "'", function()
    local ok, char = pcall(vim.fn.getcharstr)
    if not ok or char == '\27' then return end

    if util.is_upper(char) then
      local result = nav.smart_jump(char)
      if result.stale then
        notify("Mark '" .. char .. "' is stale. Use rebake to update.", vim.log.levels.WARN)
      end
    else
      vim.api.nvim_feedkeys("'" .. char, 'n', false)
    end
  end, { desc = 'Smart mark router', silent = true })
end
```

Add to keymaps defaults:
```lua
rebake = { '<leader>mr', 'Re-bake stale mark at cursor' },
```

Add to `setup_keymaps`:
```lua
if km.rebake then map(km.rebake, M.rebake) end
```

- [ ] **Step 4: Run all tests**

Run: `make test`
Expected: All tests PASS

- [ ] **Step 5: Commit**

```bash
git add lua/sigils/init.lua tests/init_spec.lua
git commit -m "feat(init): add smart mark router on quote key and rebake command"
```

---

## Phase 3: Stale Detection Refinement

### Task 3.1: Verify content field in golem operations

**Files:**
- Test: `tests/state_spec.lua` (verify existing behavior)
- Test: `tests/integration_spec.lua`

This task verifies edge cases for the `content` field that should already work from Task 1.2.

- [ ] **Step 1: Add edge case tests**

Append to `tests/state_spec.lua` (before the final `print` line):

```lua
test('content field survives save/load roundtrip', function()
  local state = require('sigils.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  local persist_file = test_dir .. '/.nvim/sigils.json'

  state.set_path(persist_file)
  state.set_golem('A', { file = 'x.lua', line = 1, content = 'fn main() {' })
  state.save()

  state.reset()
  state.set_path(persist_file)
  state.load()

  local g = state.get_golem('A')
  assert(g.content == 'fn main() {', 'content should survive roundtrip')

  vim.fn.delete(test_dir, 'rf')
end)

test('update_golem_from_mark sets symbol to nil when aerial unavailable', function()
  local state = require('sigils.state')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/nosymbol.lua'
  local f = io.open(filepath, 'w')
  f:write('local x = 1\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! mA')

  state.update_golem_from_mark('A', bufnr)
  local g = state.get_golem('A')
  assert(g.symbol == nil, 'symbol should be nil without aerial')

  vim.cmd('delmarks A')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)
```

- [ ] **Step 2: Run tests**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/state_spec.lua" +"qa!" 2>&1`
Expected: All tests PASS (these verify existing behavior)

- [ ] **Step 3: Commit**

```bash
git add tests/state_spec.lua
git commit -m "test(state): verify content field and aerial fallback edge cases"
```

---

### Task 3.2: Integration test for stale jump flow

**Files:**
- Modify: `tests/integration_spec.lua`

- [ ] **Step 1: Add stale detection integration test**

Append to `tests/integration_spec.lua` (before the final `print` line):

```lua
test('smart_jump detects stale mark and reports it', function()
  local state = require('sigils.state')
  local nav = require('sigils.nav')
  state.reset()

  local test_root = vim.fn.tempname()
  vim.fn.mkdir(test_root, 'p')
  state.set_project_root(test_root)

  local filepath = test_root .. '/drift.lua'
  local f = io.open(filepath, 'w')
  f:write('this line changed\nsecond line\n')
  f:close()

  vim.cmd('edit ' .. vim.fn.fnameescape(filepath))
  local bufnr = vim.api.nvim_get_current_buf()

  -- Golem stored with old content
  state.set_golem('D', { file = 'drift.lua', line = 1, content = 'original first line' })
  state.restore_golems(bufnr)

  local result = nav.smart_jump('D')
  assert(result.jumped == true, 'should have jumped')
  assert(result.stale == true, 'should detect stale (content mismatch)')

  vim.cmd('delmarks D')
  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_root, 'rf')
end)
```

- [ ] **Step 2: Run test**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/integration_spec.lua" +"qa!" 2>&1`
Expected: PASS

- [ ] **Step 3: Commit**

```bash
git add tests/integration_spec.lua
git commit -m "test(integration): verify stale detection on smart_jump"
```

---

## Phase 4: Aerial.nvim Integration

### Task 4.1: Create `aerial.lua` module

**Files:**
- Create: `lua/sigils/aerial.lua`
- Create: `tests/aerial_spec.lua`

- [ ] **Step 1: Write the failing tests**

Create `tests/aerial_spec.lua`:

```lua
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/aerial_spec.lua" +"qa!" 2>&1`
Expected: FAIL — module doesn't exist

- [ ] **Step 3: Create `lua/sigils/aerial.lua`**

```lua
local M = {}

--- Check if aerial.nvim is available
---@return boolean
function M.is_available()
  local ok = pcall(require, 'aerial')
  return ok
end

--- Get the enclosing symbol at a given line in a buffer
---@param bufnr integer
---@param line integer 1-indexed line number
---@return string|nil symbol name
function M.get_symbol(bufnr, line)
  local ok, aerial = pcall(require, 'aerial')
  if not ok then return nil end

  local ok2, location = pcall(aerial.get_location, { exact = false })
  if not ok2 or not location or #location == 0 then return nil end

  -- Return the innermost (last) symbol name
  return location[#location].name
end

--- Inject virtual text overlays into aerial sidebar windows
--- Shows [A] annotation next to lines containing marked symbols
---@param state_mod table the sigils.state module
function M.overlay_marks(state_mod)
  if not M.is_available() then return end

  local ns = vim.api.nvim_create_namespace('sigils_aerial')
  local golems = state_mod.get_all_golems()

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if ft == 'aerial' then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

      local line_count = vim.api.nvim_buf_line_count(buf)
      for i = 0, line_count - 1 do
        local line_text = (vim.api.nvim_buf_get_lines(buf, i, i + 1, false)[1] or '')
        for char, golem in pairs(golems) do
          if golem.symbol and line_text:match(vim.pesc(golem.symbol)) then
            local display = '[' .. char .. '] ' .. (golem.note or golem.symbol)
            pcall(vim.api.nvim_buf_set_extmark, buf, ns, i, 0, {
              virt_text = { { display, 'MarkSignUpperHL' } },
              virt_text_pos = 'eol',
            })
          end
        end
      end
    end
  end
end

return M
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `nvim --headless --noplugin -u tests/init.lua +"luafile tests/aerial_spec.lua" +"qa!" 2>&1`
Expected: All 4 tests PASS

- [ ] **Step 5: Commit**

```bash
git add lua/sigils/aerial.lua tests/aerial_spec.lua
git commit -m "feat(aerial): add aerial.nvim integration module with graceful fallback"
```

---

### Task 4.2: Wire aerial into golem creation and setup

**Files:**
- Modify: `lua/sigils/state.lua`
- Modify: `lua/sigils/init.lua`

- [ ] **Step 1: Write the test**

Append to `tests/state_spec.lua` (before `print`). The test from Task 3.1 already covers this (`update_golem_from_mark sets symbol to nil when aerial unavailable`). No new test needed — this step wires the call.

- [ ] **Step 2: Update `state.lua` to query aerial**

In `update_golem_from_mark`, after setting the golem fields, add:

```lua
  -- Query aerial for symbol context (graceful if not available)
  local ok_aerial, aerial_mod = pcall(require, 'sigils.aerial')
  if ok_aerial and aerial_mod.is_available() then
    local sym = aerial_mod.get_symbol(bufnr, pos[1])
    if sym then
      golems[char].symbol = sym
      -- Default note to symbol name if no note exists
      if not golems[char].note then
        golems[char].note = sym
      end
    end
  end
```

- [ ] **Step 3: Update `init.lua` to overlay aerial on FileType event**

In `setup_autocmds()`, add:

```lua
vim.api.nvim_create_autocmd('FileType', {
  group = augroup,
  pattern = 'aerial',
  callback = function()
    local ok_aerial, aerial_mod = pcall(require, 'sigils.aerial')
    if ok_aerial then
      vim.schedule(function()
        aerial_mod.overlay_marks(state)
      end)
    end
  end,
})
```

- [ ] **Step 4: Run all tests**

Run: `make test`
Expected: All tests PASS

- [ ] **Step 5: Commit**

```bash
git add lua/sigils/state.lua lua/sigils/init.lua
git commit -m "feat(init): wire aerial symbol context into golem creation"
```

---

## Phase Summary

| Phase | Tasks | What it delivers |
|-------|-------|-----------------|
| 1 | 1.1–1.4 | Project-scoped A-Z golem persistence, new JSON schema, updated picker |
| 2 | 2.1–2.2 | Smart `'` key router, stale notification, rebake command |
| 3 | 3.1–3.2 | Content-based stale detection verification |
| 4 | 4.1–4.2 | Aerial.nvim symbol context and overlay |

## Verification

After all phases, run the full test suite:

```bash
make test
```

Expected: All tests pass across all 9 test files (util, state, signs, nav, picker, init, integration, aerial).

Manual verification:
1. Open a git repo in Neovim
2. Set mark A on a line: `mA`
3. Check `<git_root>/.nvim/sigils.json` — should contain the golem entry
4. Quit and reopen — mark A should be restored
5. Modify the marked line, then press `'A` — should see stale warning
6. `<leader>mr` to rebake the mark
