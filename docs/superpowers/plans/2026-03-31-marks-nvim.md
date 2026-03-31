# marks.nvim Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a from-scratch Neovim 0.12+ marks plugin with event-driven signs, mark annotations, and optional snacks.nvim integration.

**Architecture:** Six-module plugin (`util`, `state`, `signs`, `nav`, `picker`, `init`) built bottom-up. Vim is the source of truth for mark positions; a per-buffer cache with event-driven invalidation avoids redundant API calls. Annotations are stored as project-local JSON. snacks.nvim is soft-required for picker/notifications only.

**Tech Stack:** Lua, Neovim 0.12+ API (`nvim_buf_set_extmark`, `MarkSet` autocmd, `vim.fs`, `vim.json`), busted for tests.

**Spec:** `docs/superpowers/specs/2026-03-31-marks-nvim-design.md`

---

## File Structure

```
lua/marks/
  init.lua       -- setup(), public API, keymaps, autocmds
  signs.lua      -- extmark-based sign rendering, event-driven refresh
  state.lua      -- mark cache, annotation storage/persistence
  nav.lua        -- next/prev navigation with cycling
  picker.lua     -- snacks.picker integration (soft dependency)
  util.lua       -- mark classification, git root, buffer checks, paths

tests/
  init.lua       -- test harness (headless nvim, no plenary)
  util_spec.lua
  state_spec.lua
  signs_spec.lua
  nav_spec.lua
  picker_spec.lua
  init_spec.lua
```

Old `lua/markit/` files are reference only — we never modify them. New code goes in `lua/marks/`.

---

## Task 0: Test Harness Setup

**Files:**
- Create: `tests/init.lua` (replace plenary-based harness)
- Create: `Makefile` (replace plenary-based test runner)

Since we're dropping plenary, we need a test harness that runs with `nvim --headless` using busted standalone (no plenary wrapper).

- [ ] **Step 1: Write the test harness**

Create `tests/init.lua`:

```lua
-- tests/init.lua
-- Minimal test harness for nvim --headless + busted (no plenary)
vim.g.loaded_node_provider = 0
vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_perl_provider = 0

vim.cmd('set shortmess+=F')

local temp_dir = vim.fn.tempname()
vim.fn.mkdir(temp_dir, 'p')

vim.opt.directory = temp_dir
vim.opt.swapfile = false
vim.opt.backup = false
vim.opt.writebackup = false
vim.opt.shadafile = 'NONE'
vim.opt.undofile = false

-- Add plugin to rtp
vim.opt.rtp:append('.')

-- Cleanup on exit
vim.api.nvim_create_autocmd('VimLeavePre', {
  callback = function()
    vim.fn.delete(temp_dir, 'rf')
  end,
})
```

- [ ] **Step 2: Write the Makefile**

Replace `Makefile`:

```makefile
TESTS_DIR=tests

.PHONY: test test-file

test:
	@nvim --headless --noplugin -u tests/init.lua \
		-c "lua require('busted.runner')({ standalone = false })" \
		-c "qa!" \
		$(TESTS_DIR)/*_spec.lua 2>&1 || true
	@# Fallback: run each spec individually
	@for f in $(TESTS_DIR)/*_spec.lua; do \
		echo "=== $$f ==="; \
		nvim --headless --noplugin -u tests/init.lua \
			+"luafile $$f" \
			+"qa!"; \
	done

test-file:
	@nvim --headless --noplugin -u tests/init.lua \
		+"luafile $(FILE)" \
		+"qa!"
```

Note: If busted standalone doesn't work cleanly in the headless nvim environment, we'll use a simpler approach with plain `assert` and a tiny test helper. The first spec file (Task 1) will validate the harness works.

- [ ] **Step 3: Write a smoke test to validate the harness**

Create `tests/smoke_spec.lua`:

```lua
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
```

- [ ] **Step 4: Run smoke test**

Run: `make test-file FILE=tests/smoke_spec.lua`
Expected: "All smoke tests passed"

- [ ] **Step 5: Commit**

```bash
git add tests/init.lua tests/smoke_spec.lua Makefile
git commit -m "test: add headless test harness replacing plenary"
```

---

## Task 1: `util.lua` — Shared Helpers

**Files:**
- Create: `lua/marks/util.lua`
- Create: `tests/util_spec.lua`

This module has no internal dependencies. It provides mark classification, git root detection, buffer filtering, and path helpers used by 2+ other modules.

- [ ] **Step 1: Write failing tests for mark classification**

Create `tests/util_spec.lua`:

```lua
-- tests/util_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

-- Mark classification tests
test('is_letter returns true for lowercase', function()
  local util = require('marks.util')
  assert(util.is_letter('a') == true)
  assert(util.is_letter('z') == true)
end)

test('is_letter returns true for uppercase', function()
  local util = require('marks.util')
  assert(util.is_letter('A') == true)
  assert(util.is_letter('Z') == true)
end)

test('is_letter returns false for non-letters', function()
  local util = require('marks.util')
  assert(util.is_letter('.') == false)
  assert(util.is_letter('1') == false)
  assert(util.is_letter('^') == false)
end)

test('is_upper identifies uppercase only', function()
  local util = require('marks.util')
  assert(util.is_upper('A') == true)
  assert(util.is_upper('Z') == true)
  assert(util.is_upper('a') == false)
  assert(util.is_upper('.') == false)
end)

test('is_lower identifies lowercase only', function()
  local util = require('marks.util')
  assert(util.is_lower('a') == true)
  assert(util.is_lower('z') == true)
  assert(util.is_lower('A') == false)
  assert(util.is_lower('.') == false)
end)

test('is_builtin identifies builtin marks', function()
  local util = require('marks.util')
  assert(util.is_builtin('.') == true)
  assert(util.is_builtin('^') == true)
  assert(util.is_builtin('<') == true)
  assert(util.is_builtin('>') == true)
  assert(util.is_builtin("'") == true)
  assert(util.is_builtin('a') == false)
  assert(util.is_builtin('A') == false)
end)

-- Buffer exclusion tests
test('is_excluded returns true for excluded filetype', function()
  local util = require('marks.util')
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.bo[bufnr].filetype = 'neo-tree'
  local config = {
    excluded_filetypes = { 'neo-tree', 'lazy' },
    excluded_buftypes = {},
  }
  assert(util.is_excluded(bufnr, config) == true)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('is_excluded returns true for excluded buftype', function()
  local util = require('marks.util')
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.bo[bufnr].buftype = 'terminal'
  local config = {
    excluded_filetypes = {},
    excluded_buftypes = { 'nofile', 'terminal' },
  }
  assert(util.is_excluded(bufnr, config) == true)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('is_excluded returns false for normal buffer', function()
  local util = require('marks.util')
  local bufnr = vim.api.nvim_create_buf(true, false)
  local config = {
    excluded_filetypes = { 'neo-tree' },
    excluded_buftypes = { 'nofile' },
  }
  assert(util.is_excluded(bufnr, config) == false)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

-- Git root tests
test('git_root returns string for git repo', function()
  local util = require('marks.util')
  -- We're running from the plugin dir which is a git repo
  local root = util.git_root(0)
  assert(type(root) == 'string', 'expected string, got ' .. type(root))
end)

-- Path helpers
test('relative_path strips root prefix', function()
  local util = require('marks.util')
  local rel = util.relative_path('/home/user/project/lua/foo.lua', '/home/user/project')
  assert(rel == 'lua/foo.lua', 'expected lua/foo.lua, got ' .. tostring(rel))
end)

test('relative_path handles trailing slash', function()
  local util = require('marks.util')
  local rel = util.relative_path('/home/user/project/lua/foo.lua', '/home/user/project/')
  assert(rel == 'lua/foo.lua', 'expected lua/foo.lua, got ' .. tostring(rel))
end)

print('All util tests passed')
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `make test-file FILE=tests/util_spec.lua`
Expected: FAIL — `module 'marks.util' not found`

- [ ] **Step 3: Implement `util.lua`**

Create `lua/marks/util.lua`:

```lua
local M = {}

--- Check if char is a letter (a-z or A-Z)
---@param char string single character
---@return boolean
function M.is_letter(char)
  local b = char:byte()
  return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
end

--- Check if char is uppercase (A-Z)
---@param char string
---@return boolean
function M.is_upper(char)
  local b = char:byte()
  return b >= 65 and b <= 90
end

--- Check if char is lowercase (a-z)
---@param char string
---@return boolean
function M.is_lower(char)
  local b = char:byte()
  return b >= 97 and b <= 122
end

local builtin_marks = {
  ['.'] = true,
  ['^'] = true,
  ['<'] = true,
  ['>'] = true,
  ["'"] = true,
}

--- Check if char is a builtin mark
---@param char string
---@return boolean
function M.is_builtin(char)
  return builtin_marks[char] == true
end

--- Check if a buffer should be excluded based on filetype/buftype
---@param bufnr integer
---@param config table with excluded_filetypes and excluded_buftypes
---@return boolean
function M.is_excluded(bufnr, config)
  local ft = vim.bo[bufnr].filetype
  local bt = vim.bo[bufnr].buftype
  for _, excluded in ipairs(config.excluded_filetypes) do
    if ft == excluded then return true end
  end
  for _, excluded in ipairs(config.excluded_buftypes) do
    if bt == excluded then return true end
  end
  return false
end

--- Get git root for a buffer
---@param bufnr integer
---@return string|nil
function M.git_root(bufnr)
  return vim.fs.root(bufnr, '.git')
end

--- Get relative path from an absolute path and root
---@param absolute string
---@param root string
---@return string
function M.relative_path(absolute, root)
  -- Normalize: strip trailing slash from root
  if root:sub(-1) == '/' then
    root = root:sub(1, -2)
  end
  -- Strip root prefix + separator
  if absolute:sub(1, #root) == root then
    return absolute:sub(#root + 2) -- +2 to skip the /
  end
  return absolute
end

return M
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `make test-file FILE=tests/util_spec.lua`
Expected: "All util tests passed"

- [ ] **Step 5: Commit**

```bash
git add lua/marks/util.lua tests/util_spec.lua
git commit -m "feat(util): add shared helpers — mark classification, git root, paths"
```

---

## Task 2: `state.lua` — Mark Cache & Annotation Storage

**Files:**
- Create: `lua/marks/state.lua`
- Create: `tests/state_spec.lua`

Depends on: `util.lua`

The state module is the data backbone. It provides a per-buffer mark cache (vim as source of truth, invalidated by events) and project-scoped annotation storage with JSON persistence.

- [ ] **Step 1: Write failing tests for mark cache**

Create `tests/state_spec.lua`:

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

-- Cache tests
test('get_marks returns table for valid buffer', function()
  local state = require('marks.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  -- Set a mark in the buffer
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
  local state = require('marks.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })
  vim.cmd('delmarks a-z')

  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table', 'expected table')
  -- Should have no letter marks (may have builtin marks like . or ')
  local letter_count = 0
  for char, _ in pairs(marks) do
    if require('marks.util').is_letter(char) then
      letter_count = letter_count + 1
    end
  end
  assert(letter_count == 0, 'expected no letter marks, got ' .. letter_count)

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('invalidate causes rescan on next get_marks', function()
  local state = require('marks.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })

  -- First call populates cache
  vim.cmd('delmarks a-z')
  local marks1 = state.get_marks(bufnr)
  local count1 = 0
  for char, _ in pairs(marks1) do
    if require('marks.util').is_letter(char) then count1 = count1 + 1 end
  end

  -- Set a mark outside of state
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')

  -- Without invalidate, cache is stale
  local marks_stale = state.get_marks(bufnr)
  local count_stale = 0
  for char, _ in pairs(marks_stale) do
    if require('marks.util').is_letter(char) then count_stale = count_stale + 1 end
  end
  assert(count_stale == count1, 'cache should still be stale')

  -- After invalidate, rescan picks up the new mark
  state.invalidate(bufnr)
  local marks2 = state.get_marks(bufnr)
  assert(marks2['a'] ~= nil, 'expected mark a after invalidate')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('clear removes buffer from cache', function()
  local state = require('marks.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1' })

  state.get_marks(bufnr) -- populate
  state.clear(bufnr)

  -- Next call should rescan (no error)
  local marks = state.get_marks(bufnr)
  assert(type(marks) == 'table')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

-- Annotation tests
test('set_annotation and get_annotation roundtrip', function()
  local state = require('marks.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_project/foo.lua')

  state.set_annotation('a', bufnr, 'entry point', '/tmp/test_project')
  local text = state.get_annotation('a', bufnr, '/tmp/test_project')
  assert(text == 'entry point', 'expected "entry point", got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('get_annotation returns nil when no annotation exists', function()
  local state = require('marks.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_project/bar.lua')

  local text = state.get_annotation('z', bufnr, '/tmp/test_project')
  assert(text == nil, 'expected nil')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('set_annotation with nil text deletes annotation', function()
  local state = require('marks.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, '/tmp/test_project/baz.lua')

  state.set_annotation('a', bufnr, 'note', '/tmp/test_project')
  state.set_annotation('a', bufnr, nil, '/tmp/test_project')
  local text = state.get_annotation('a', bufnr, '/tmp/test_project')
  assert(text == nil, 'expected nil after delete')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

-- Persistence tests
test('save and load annotations roundtrip', function()
  local state = require('marks.state')
  state.reset()

  local test_dir = vim.fn.tempname()
  vim.fn.mkdir(test_dir .. '/.nvim', 'p')

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, test_dir .. '/src/main.lua')

  state.set_annotation('a', bufnr, 'main entry', test_dir)
  state.save(test_dir)

  -- Reset and reload
  state.reset()
  state.load(test_dir)

  local text = state.get_annotation('a', bufnr, test_dir)
  assert(text == 'main entry', 'expected "main entry" after reload, got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_dir, 'rf')
end)

print('All state tests passed')
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `make test-file FILE=tests/state_spec.lua`
Expected: FAIL — `module 'marks.state' not found`

- [ ] **Step 3: Implement `state.lua`**

Create `lua/marks/state.lua`:

```lua
local util = require('marks.util')

local M = {}

-- Per-buffer mark cache: { [bufnr] = { marks = {}, dirty = true } }
local cache = {}

-- Annotation storage: { [relative_path] = { [mark_char] = "text" } }
local annotations = {}

--- Reset all state (for testing)
function M.reset()
  cache = {}
  annotations = {}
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

--- Get annotation text for a mark
---@param mark string mark character
---@param bufnr integer
---@param project_root string|nil
---@return string|nil
function M.get_annotation(mark, bufnr, project_root)
  if not project_root then return nil end
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  local rel = util.relative_path(buf_name, project_root)
  local file_annotations = annotations[rel]
  if not file_annotations then return nil end
  return file_annotations[mark]
end

--- Set annotation text for a mark (nil to delete)
---@param mark string mark character
---@param bufnr integer
---@param text string|nil
---@param project_root string|nil
function M.set_annotation(mark, bufnr, text, project_root)
  if not project_root then return end
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  local rel = util.relative_path(buf_name, project_root)

  if text == nil then
    -- Delete
    if annotations[rel] then
      annotations[rel][mark] = nil
      if vim.tbl_isempty(annotations[rel]) then
        annotations[rel] = nil
      end
    end
  else
    -- Set
    if not annotations[rel] then
      annotations[rel] = {}
    end
    annotations[rel][mark] = text
  end
end

--- Save annotations to disk as JSON
---@param project_root string
function M.save(project_root)
  if vim.tbl_isempty(annotations) then return end

  local dir = project_root .. '/.nvim'
  vim.fn.mkdir(dir, 'p')
  local path = dir .. '/mark_annotations.json'
  local json = vim.json.encode(annotations)
  local f = io.open(path, 'w')
  if f then
    f:write(json)
    f:close()
  end
end

--- Load annotations from disk
---@param project_root string
function M.load(project_root)
  local path = project_root .. '/.nvim/mark_annotations.json'
  local f = io.open(path, 'r')
  if not f then return end
  local content = f:read('*a')
  f:close()
  if content and content ~= '' then
    local ok, data = pcall(vim.json.decode, content)
    if ok and type(data) == 'table' then
      annotations = data
    end
  end
end

--- Get the raw annotations table (for picker use)
---@return table
function M.get_annotations()
  return annotations
end

return M
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `make test-file FILE=tests/state_spec.lua`
Expected: "All state tests passed"

- [ ] **Step 5: Commit**

```bash
git add lua/marks/state.lua tests/state_spec.lua
git commit -m "feat(state): add mark cache and annotation storage with JSON persistence"
```

---

## Task 3: `signs.lua` — Event-Driven Sign Rendering

**Files:**
- Create: `lua/marks/signs.lua`
- Create: `tests/signs_spec.lua`

Depends on: `state.lua`, `util.lua`

Uses `nvim_buf_set_extmark` with `sign_text` field for rendering. Triggered by `MarkSet` autocmd and `nvim_buf_attach` callbacks. No timers.

- [ ] **Step 1: Write failing tests for signs**

Create `tests/signs_spec.lua`:

```lua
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
  builtin_marks = { '.', '^' },
  excluded_filetypes = {},
  excluded_buftypes = {},
}

test('signs module loads', function()
  local signs = require('marks.signs')
  assert(signs ~= nil)
end)

test('refresh places extmarks for marks', function()
  local signs = require('marks.signs')
  local state = require('marks.state')
  state.reset()
  signs.setup(default_config)

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')

  state.invalidate(bufnr)
  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('marks_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  assert(#extmarks > 0, 'expected at least one extmark, got ' .. #extmarks)

  -- Check the extmark has sign_text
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
  local signs = require('marks.signs')
  local state = require('marks.state')
  state.reset()
  signs.setup(default_config)

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')
  state.invalidate(bufnr)
  signs.refresh(bufnr)

  -- Delete the mark and refresh again
  vim.cmd('delmarks a')
  state.invalidate(bufnr)
  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('marks_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })

  -- Should have no letter mark extmarks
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
  local signs = require('marks.signs')
  local state = require('marks.state')
  state.reset()

  local config = vim.deepcopy(default_config)
  config.excluded_buftypes = { 'nofile' }
  signs.setup(config)

  local bufnr = vim.api.nvim_create_buf(false, true) -- scratch buffer (nofile)
  vim.bo[bufnr].buftype = 'nofile'

  signs.refresh(bufnr)

  local ns = vim.api.nvim_create_namespace('marks_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
  assert(#extmarks == 0, 'expected no extmarks on excluded buffer')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('refresh does nothing when signs disabled', function()
  local signs = require('marks.signs')
  local state = require('marks.state')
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

  local ns = vim.api.nvim_create_namespace('marks_signs')
  local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {})
  assert(#extmarks == 0, 'expected no extmarks when signs disabled')

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

print('All signs tests passed')
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `make test-file FILE=tests/signs_spec.lua`
Expected: FAIL — `module 'marks.signs' not found`

- [ ] **Step 3: Implement `signs.lua`**

Create `lua/marks/signs.lua`:

```lua
local state = require('marks.state')
local util = require('marks.util')

local M = {}

local ns = vim.api.nvim_create_namespace('marks_signs')
local config = {}
local attached_bufs = {}

--- Store config reference
---@param cfg table
function M.setup(cfg)
  config = cfg
end

--- Refresh signs for a buffer
---@param bufnr integer
function M.refresh(bufnr)
  if not config.signs or not config.signs.enabled then return end
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  if util.is_excluded(bufnr, config) then return end

  -- Clear existing signs
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local marks = state.get_marks(bufnr)
  local builtin_set = {}
  for _, b in ipairs(config.builtin_marks or {}) do
    builtin_set[b] = true
  end

  for char, data in pairs(marks) do
    local sign_cfg
    if util.is_lower(char) then
      sign_cfg = config.signs.lower
    elseif util.is_upper(char) then
      sign_cfg = config.signs.upper
    elseif util.is_builtin(char) and builtin_set[char] then
      sign_cfg = config.signs.builtin
    end

    if sign_cfg and data.line > 0 then
      local line_count = vim.api.nvim_buf_line_count(bufnr)
      local line = math.min(data.line, line_count)
      pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, line - 1, 0, {
        sign_text = char,
        sign_hl_group = sign_cfg.hl,
        priority = sign_cfg.priority,
      })
    end
  end
end

--- Attach event-driven refresh to a buffer
---@param bufnr integer
function M.attach(bufnr)
  if attached_bufs[bufnr] then return end
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  if util.is_excluded(bufnr, config) then return end

  attached_bufs[bufnr] = true

  vim.api.nvim_buf_attach(bufnr, false, {
    on_lines = function(_, buf)
      state.invalidate(buf)
      vim.schedule(function()
        M.refresh(buf)
      end)
    end,
    on_reload = function(_, buf)
      state.invalidate(buf)
      vim.schedule(function()
        M.refresh(buf)
      end)
    end,
    on_detach = function(_, buf)
      attached_bufs[buf] = nil
      state.clear(buf)
    end,
  })

  M.refresh(bufnr)
end

--- Toggle signs on/off at runtime
function M.toggle()
  config.signs.enabled = not config.signs.enabled
  if config.signs.enabled then
    -- Re-refresh all attached buffers
    for bufnr, _ in pairs(attached_bufs) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        state.invalidate(bufnr)
        M.refresh(bufnr)
      end
    end
  else
    -- Clear all signs
    for bufnr, _ in pairs(attached_bufs) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
      end
    end
  end
end

return M
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `make test-file FILE=tests/signs_spec.lua`
Expected: "All signs tests passed"

- [ ] **Step 5: Commit**

```bash
git add lua/marks/signs.lua tests/signs_spec.lua
git commit -m "feat(signs): add event-driven extmark sign rendering"
```

---

## Task 4: `nav.lua` — Navigation

**Files:**
- Create: `lua/marks/nav.lua`
- Create: `tests/nav_spec.lua`

Depends on: `state.lua`, `util.lua`

- [ ] **Step 1: Write failing tests for navigation**

Create `tests/nav_spec.lua`:

```lua
-- tests/nav_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

local function setup_buffer_with_marks()
  local state = require('marks.state')
  state.reset()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
    'line 1', 'line 2', 'line 3', 'line 4', 'line 5',
    'line 6', 'line 7', 'line 8', 'line 9', 'line 10',
  })
  vim.cmd('delmarks a-z')
  -- Set marks: a on line 3, b on line 7
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.cmd('normal! ma')
  vim.api.nvim_win_set_cursor(0, { 7, 0 })
  vim.cmd('normal! mb')
  state.invalidate(bufnr)
  return bufnr
end

test('next jumps to next mark below cursor', function()
  local nav = require('marks.nav')
  nav.setup({ cyclic = true })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  nav.next(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 3, 'expected line 3, got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('prev jumps to previous mark above cursor', function()
  local nav = require('marks.nav')
  nav.setup({ cyclic = true })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  nav.prev(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 3, 'expected line 3, got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('next wraps around when cyclic', function()
  local nav = require('marks.nav')
  nav.setup({ cyclic = true })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 9, 0 })
  nav.next(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 3, 'expected line 3 (wrap), got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('prev wraps around when cyclic', function()
  local nav = require('marks.nav')
  nav.setup({ cyclic = true })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  nav.prev(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 7, 'expected line 7 (wrap), got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('next does not wrap when cyclic is false', function()
  local nav = require('marks.nav')
  nav.setup({ cyclic = false })
  local bufnr = setup_buffer_with_marks()

  vim.api.nvim_win_set_cursor(0, { 9, 0 })
  nav.next(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  -- Should stay where it is — no mark below line 9
  assert(pos[1] == 9, 'expected line 9 (no wrap), got ' .. pos[1])

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('next does nothing when no marks exist', function()
  local state = require('marks.state')
  state.reset()
  local nav = require('marks.nav')
  nav.setup({ cyclic = true })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2' })
  vim.cmd('delmarks a-z')
  state.invalidate(bufnr)

  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  nav.next(bufnr)
  local pos = vim.api.nvim_win_get_cursor(0)
  assert(pos[1] == 1, 'expected line 1 (no marks), got ' .. pos[1])

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

print('All nav tests passed')
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `make test-file FILE=tests/nav_spec.lua`
Expected: FAIL — `module 'marks.nav' not found`

- [ ] **Step 3: Implement `nav.lua`**

Create `lua/marks/nav.lua`:

```lua
local state = require('marks.state')
local util = require('marks.util')

local M = {}

local config = {}

---@param cfg table
function M.setup(cfg)
  config = cfg
end

--- Jump to next mark below cursor in buffer
---@param bufnr integer
function M.next(bufnr)
  local marks = state.get_marks(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  -- Collect letter marks as { line, col } sorted by line
  local sorted = {}
  for char, data in pairs(marks) do
    if util.is_letter(char) then
      table.insert(sorted, { line = data.line, col = data.col })
    end
  end
  table.sort(sorted, function(a, b) return a.line < b.line end)

  if #sorted == 0 then return end

  -- Find first mark with line > cur_line
  for _, m in ipairs(sorted) do
    if m.line > cur_line then
      vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      return
    end
  end

  -- Wrap if cyclic
  if config.cyclic then
    vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
  end
end

--- Jump to previous mark above cursor in buffer
---@param bufnr integer
function M.prev(bufnr)
  local marks = state.get_marks(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  -- Collect letter marks sorted by line descending
  local sorted = {}
  for char, data in pairs(marks) do
    if util.is_letter(char) then
      table.insert(sorted, { line = data.line, col = data.col })
    end
  end
  table.sort(sorted, function(a, b) return a.line > b.line end)

  if #sorted == 0 then return end

  -- Find first mark with line < cur_line
  for _, m in ipairs(sorted) do
    if m.line < cur_line then
      vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      return
    end
  end

  -- Wrap if cyclic
  if config.cyclic then
    vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
  end
end

return M
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `make test-file FILE=tests/nav_spec.lua`
Expected: "All nav tests passed"

- [ ] **Step 5: Commit**

```bash
git add lua/marks/nav.lua tests/nav_spec.lua
git commit -m "feat(nav): add next/prev mark navigation with cycling"
```

---

## Task 5: `picker.lua` — Snacks Picker Integration

**Files:**
- Create: `lua/marks/picker.lua`
- Create: `tests/picker_spec.lua`

Depends on: `state.lua`, `util.lua`. Soft-requires `snacks.nvim`.

- [ ] **Step 1: Write failing tests for picker**

Create `tests/picker_spec.lua`:

```lua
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
  local picker = require('marks.picker')
  assert(picker ~= nil)
end)

test('build_items returns mark entries for buffer scope', function()
  local state = require('marks.state')
  local picker = require('marks.picker')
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
  local state = require('marks.state')
  local picker = require('marks.picker')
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
  local picker = require('marks.picker')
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `make test-file FILE=tests/picker_spec.lua`
Expected: FAIL — `module 'marks.picker' not found`

- [ ] **Step 3: Implement `picker.lua`**

Create `lua/marks/picker.lua`:

```lua
local state = require('marks.state')
local util = require('marks.util')

local M = {}

-- Snapshot of line content when marks were first seen (for stale detection)
M._line_snapshots = {}

--- Build picker items from marks
---@param opts { scope: string, bufnr?: integer, project_root?: string }
---@return table[] items
function M.build_items(opts)
  local scope = opts.scope or 'buffer'
  local items = {}

  local buffers = {}
  if scope == 'buffer' then
    buffers = { opts.bufnr or vim.api.nvim_get_current_buf() }
  elseif scope == 'project' then
    local root = opts.project_root or util.git_root(0)
    if root then
      for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) then
          local name = vim.api.nvim_buf_get_name(bufnr)
          if name:sub(1, #root) == root then
            table.insert(buffers, bufnr)
          end
        end
      end
    end
  elseif scope == 'all' then
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        table.insert(buffers, bufnr)
      end
    end
  end

  local project_root = opts.project_root or util.git_root(0)

  for _, bufnr in ipairs(buffers) do
    local marks = state.get_marks(bufnr)
    local buf_name = vim.api.nvim_buf_get_name(bufnr)
    local line_count = vim.api.nvim_buf_line_count(bufnr)

    for char, data in pairs(marks) do
      if util.is_letter(char) then
        local line_text = ''
        if data.line >= 1 and data.line <= line_count then
          local lines = vim.api.nvim_buf_get_lines(bufnr, data.line - 1, data.line, false)
          line_text = lines[1] or ''
        end

        local annotation = state.get_annotation(char, bufnr, project_root)

        -- Stale detection: if we have a cached line content snapshot for this mark
        -- and it differs from current content, flag as stale
        -- (snapshot is stored when mark is first seen via build_items)
        local stale = false
        local snapshot_key = buf_name .. ':' .. char
        if M._line_snapshots[snapshot_key] then
          if M._line_snapshots[snapshot_key] ~= line_text then
            stale = true
          end
        else
          M._line_snapshots[snapshot_key] = line_text
        end

        table.insert(items, {
          mark = char,
          line = data.line,
          col = data.col,
          file = buf_name,
          bufnr = bufnr,
          text = line_text,
          annotation = annotation,
          stale = stale,
        })
      end
    end
  end

  table.sort(items, function(a, b)
    if a.file ~= b.file then return a.file < b.file end
    return a.line < b.line
  end)

  return items
end

--- Open snacks.picker with marks
---@param opts { scope?: string }
function M.marks(opts)
  opts = opts or {}
  local has_snacks, Snacks = pcall(require, 'snacks')
  if not has_snacks then
    vim.notify('marks.nvim: snacks.nvim required for picker', vim.log.levels.WARN)
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local project_root = util.git_root(bufnr)
  local items = M.build_items({
    scope = opts.scope or 'all',
    bufnr = bufnr,
    project_root = project_root,
  })

  -- Format items for snacks.picker
  local entries = {}
  for _, item in ipairs(items) do
    local stale_suffix = item.stale and ' [stale]' or ''
    local display = string.format('[%s] %s:%d%s', item.mark, item.file, item.line, stale_suffix)
    if item.text ~= '' then
      display = display .. '  | ' .. vim.trim(item.text)
    end
    if item.annotation then
      display = display .. '  | "' .. item.annotation .. '"'
    end
    table.insert(entries, {
      text = display,
      file = item.file,
      pos = { item.line, item.col },
      item = item,
    })
  end

  Snacks.picker({
    title = 'Marks',
    items = entries,
    format = function(item)
      return { { item.text } }
    end,
    confirm = function(picker, item)
      picker:close()
      if item and item.item then
        local m = item.item
        if m.bufnr and vim.api.nvim_buf_is_valid(m.bufnr) then
          vim.api.nvim_set_current_buf(m.bufnr)
        else
          vim.cmd('edit ' .. vim.fn.fnameescape(m.file))
        end
        vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      end
    end,
    actions = {
      delete_mark = function(picker, item)
        if item and item.item then
          local m = item.item
          if util.is_lower(m.mark) then
            vim.cmd('delmarks ' .. m.mark)
          elseif util.is_upper(m.mark) then
            vim.cmd('delmarks ' .. m.mark)
          end
          state.invalidate(m.bufnr)
          -- Refresh picker
          picker:close()
          M.marks(opts)
        end
      end,
      edit_annotation = function(picker, item)
        if item and item.item then
          local m = item.item
          picker:close()
          vim.ui.input({ prompt = 'Annotation for mark ' .. m.mark .. ': ' }, function(text)
            if text then
              local root = project_root or util.git_root(m.bufnr)
              state.set_annotation(m.mark, m.bufnr, text, root)
              state.save(root)
            end
          end)
        end
      end,
    },
    win = {
      input = {
        keys = {
          ['<C-x>'] = { 'delete_mark', mode = { 'n', 'i' } },
          ['<C-e>'] = { 'edit_annotation', mode = { 'n', 'i' } },
        },
      },
    },
  })
end

return M
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `make test-file FILE=tests/picker_spec.lua`
Expected: "All picker tests passed"

- [ ] **Step 5: Commit**

```bash
git add lua/marks/picker.lua tests/picker_spec.lua
git commit -m "feat(picker): add snacks.picker integration with stale detection"
```

---

## Task 6: `init.lua` — Public API, Setup, and Keymaps

**Files:**
- Create: `lua/marks/init.lua`
- Create: `tests/init_spec.lua`

Depends on: all other modules

This is the public surface. It wires everything together: config merging, autocmd setup, keymap registration, and the API that keymaps call.

- [ ] **Step 1: Write failing tests for init**

Create `tests/init_spec.lua`:

```lua
-- tests/init_spec.lua
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print('PASS: ' .. name)
  else
    print('FAIL: ' .. name .. ' - ' .. tostring(err))
    vim.cmd('cquit 1')
  end
end

test('marks module loads', function()
  local marks = require('marks')
  assert(marks ~= nil)
  assert(type(marks.setup) == 'function')
end)

test('setup merges config with defaults', function()
  local marks = require('marks')
  marks.setup({
    cyclic = false,
    notify = false,
    keymaps = false,
  })
  -- Should not error
  assert(true)
end)

test('setup with default config does not error', function()
  local marks = require('marks')
  marks.setup({
    keymaps = false,
  })
  assert(true)
end)

test('public API functions exist', function()
  local marks = require('marks')
  marks.setup({ keymaps = false })

  assert(type(marks.set) == 'function', 'missing set')
  assert(type(marks.set_next) == 'function', 'missing set_next')
  assert(type(marks.toggle) == 'function', 'missing toggle')
  assert(type(marks.delete) == 'function', 'missing delete')
  assert(type(marks.delete_line) == 'function', 'missing delete_line')
  assert(type(marks.delete_buf) == 'function', 'missing delete_buf')
  assert(type(marks.next) == 'function', 'missing next')
  assert(type(marks.prev) == 'function', 'missing prev')
  assert(type(marks.annotate) == 'function', 'missing annotate')
  assert(type(marks.pick) == 'function', 'missing pick')
  assert(type(marks.preview) == 'function', 'missing preview')
  assert(type(marks.refresh) == 'function', 'missing refresh')
  assert(type(marks.toggle_signs) == 'function', 'missing toggle_signs')
end)

test('set_next places a mark and refreshes', function()
  local marks = require('marks')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 2, 0 })

  marks.set_next()

  local pos = vim.api.nvim_buf_get_mark(bufnr, 'a')
  assert(pos[1] == 2, 'expected mark a on line 2, got ' .. pos[1])

  vim.cmd('delmarks a')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('delete removes a mark', function()
  local marks = require('marks')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! ma')

  marks.delete('a')

  local pos = vim.api.nvim_buf_get_mark(bufnr, 'a')
  assert(pos[1] == 0, 'expected mark a to be deleted, got line ' .. pos[1])

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('delete_line removes all marks on current line', function()
  local marks = require('marks')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2', 'line 3' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal! ma')
  vim.cmd('normal! mb')

  marks.delete_line()

  local pos_a = vim.api.nvim_buf_get_mark(bufnr, 'a')
  local pos_b = vim.api.nvim_buf_get_mark(bufnr, 'b')
  assert(pos_a[1] == 0, 'expected mark a deleted')
  assert(pos_b[1] == 0, 'expected mark b deleted')

  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

test('toggle places mark if none on line, removes if present', function()
  local marks = require('marks')
  marks.setup({ keymaps = false, notify = false })

  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'line 1', 'line 2' })
  vim.cmd('delmarks a-z')
  vim.api.nvim_win_set_cursor(0, { 1, 0 })

  -- First toggle: should place a mark
  marks.toggle()
  local state = require('marks.state')
  state.invalidate(bufnr)
  local m = state.get_marks(bufnr)
  local has_mark = false
  for char, data in pairs(m) do
    if require('marks.util').is_lower(char) and data.line == 1 then
      has_mark = true
    end
  end
  assert(has_mark, 'expected a mark on line 1 after toggle')

  -- Second toggle: should remove the mark
  marks.toggle()
  state.invalidate(bufnr)
  m = state.get_marks(bufnr)
  has_mark = false
  for char, data in pairs(m) do
    if require('marks.util').is_lower(char) and data.line == 1 then
      has_mark = true
    end
  end
  assert(not has_mark, 'expected no mark on line 1 after second toggle')

  vim.cmd('delmarks a-z')
  vim.api.nvim_buf_delete(bufnr, { force = true })
end)

print('All init tests passed')
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `make test-file FILE=tests/init_spec.lua`
Expected: FAIL — `module 'marks' not found` (since `lua/marks/init.lua` doesn't exist yet)

- [ ] **Step 3: Implement `init.lua`**

Create `lua/marks/init.lua`:

```lua
local state = require('marks.state')
local signs = require('marks.signs')
local nav = require('marks.nav')
local picker = require('marks.picker')
local util = require('marks.util')

local M = {}

local config = {}
local augroup = nil

--- Default configuration
local defaults = {
  builtin_marks = {},
  cyclic = true,
  notify = true,
  auto_annotate = false,
  signs = {
    enabled = true,
    lower = { text = '', hl = 'MarkSignHL', priority = 12 },
    upper = { text = '', hl = 'MarkSignUpperHL', priority = 14 },
    builtin = { text = '.', hl = 'MarkSignBuiltinHL', priority = 11 },
  },
  excluded_filetypes = {},
  excluded_buftypes = {},
  keymaps = {
    set_next     = { '<leader>ms', 'Set next available mark' },
    toggle       = { '<leader>mt', 'Toggle mark at cursor' },
    annotate     = { '<leader>ma', 'Annotate mark at cursor' },
    delete_line  = { '<leader>md', 'Delete marks on line' },
    delete_buf   = { '<leader>mD', 'Delete all marks in buffer' },
    next         = { '<leader>m]', 'Next mark' },
    prev         = { '<leader>m[', 'Previous mark' },
    pick_all     = { '<leader>mm', 'Pick all marks' },
    pick_buf     = { '<leader>mM', 'Pick buffer marks' },
    preview      = { '<leader>mP', 'Preview mark' },
    toggle_signs = { '<leader>mS', 'Toggle sign column display' },
  },
}

--- Send a notification (snacks if available, else vim.notify)
---@param msg string
---@param level? integer
local function notify(msg, level)
  if not config.notify then return end
  level = level or vim.log.levels.INFO
  local has_snacks, Snacks = pcall(require, 'snacks')
  if has_snacks and Snacks.notify then
    Snacks.notify(msg, { level = level, timeout = 1500 })
  else
    vim.notify(msg, level)
  end
end

--- Find the next available lowercase mark in a buffer
---@param bufnr integer
---@return string|nil
local function next_available_mark(bufnr)
  local marks = state.get_marks(bufnr)
  for i = 97, 122 do -- a-z
    local char = string.char(i)
    if not marks[char] then
      return char
    end
  end
  return nil
end

--- Set up highlight groups
local function setup_highlights()
  vim.api.nvim_set_hl(0, 'MarkSignHL', { default = true, link = 'Identifier' })
  vim.api.nvim_set_hl(0, 'MarkSignUpperHL', { default = true, link = 'Identifier' })
  vim.api.nvim_set_hl(0, 'MarkSignBuiltinHL', { default = true, link = 'Comment' })
  vim.api.nvim_set_hl(0, 'MarkSignNumHL', { default = true, link = 'CursorLineNr' })
end

--- Register keymaps
---@param km table
local function setup_keymaps(km)
  local map = function(key, fn, desc)
    vim.keymap.set('n', key[1], fn, { desc = key[2] or desc, silent = true })
  end

  if km.set_next then map(km.set_next, M.set_next) end
  if km.toggle then map(km.toggle, M.toggle) end
  if km.annotate then map(km.annotate, M.annotate) end
  if km.delete_line then map(km.delete_line, M.delete_line) end
  if km.delete_buf then map(km.delete_buf, M.delete_buf) end
  if km.next then map(km.next, M.next) end
  if km.prev then map(km.prev, M.prev) end
  if km.pick_all then map(km.pick_all, function() M.pick({ scope = 'all' }) end) end
  if km.pick_buf then map(km.pick_buf, function() M.pick({ scope = 'buffer' }) end) end
  if km.preview then map(km.preview, M.preview) end
  if km.toggle_signs then map(km.toggle_signs, M.toggle_signs) end
end

--- Set up autocommands
local function setup_autocmds()
  if augroup then
    vim.api.nvim_del_augroup_by_id(augroup)
  end
  augroup = vim.api.nvim_create_augroup('marks_nvim', { clear = true })

  vim.api.nvim_create_autocmd('BufEnter', {
    group = augroup,
    callback = function(args)
      signs.attach(args.buf)
    end,
  })

  -- MarkSet fires when a mark is placed
  vim.api.nvim_create_autocmd('MarkSet', {
    group = augroup,
    callback = function(args)
      local bufnr = args.buf
      state.invalidate(bufnr)
      vim.schedule(function()
        signs.refresh(bufnr)
      end)
    end,
  })
end

-- =====================
-- Public API
-- =====================

--- Set a specific mark at cursor
---@param char? string mark character (prompts if nil)
function M.set(char)
  if char then
    vim.cmd('normal! m' .. char)
    notify('Mark `' .. char .. '` set')
  else
    vim.ui.input({ prompt = 'Mark: ' }, function(input)
      if input and #input == 1 and util.is_letter(input) then
        vim.cmd('normal! m' .. input)
        notify('Mark `' .. input .. '` set')
      end
    end)
  end
end

--- Set next available lowercase mark at cursor
function M.set_next()
  local bufnr = vim.api.nvim_get_current_buf()
  state.invalidate(bufnr)
  local char = next_available_mark(bufnr)
  if not char then
    notify('No available marks (a-z all used)', vim.log.levels.WARN)
    return
  end
  vim.cmd('normal! m' .. char)
  state.invalidate(bufnr)
  signs.refresh(bufnr)
  notify('Mark `' .. char .. '` set')
end

--- Toggle: if marks exist on current line, delete them; otherwise set next
function M.toggle()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)

  -- Check for existing letter marks on this line
  local marks_on_line = {}
  for char, data in pairs(marks) do
    if util.is_lower(char) and data.line == cur_line then
      table.insert(marks_on_line, char)
    end
  end

  if #marks_on_line > 0 then
    -- Delete all marks on this line
    for _, char in ipairs(marks_on_line) do
      vim.cmd('delmarks ' .. char)
    end
    state.invalidate(bufnr)
    signs.refresh(bufnr)
    notify('Marks deleted from line ' .. cur_line)
  else
    M.set_next()
  end
end

--- Delete a specific mark
---@param char string
function M.delete(char)
  if not char or not util.is_letter(char) then return end
  local bufnr = vim.api.nvim_get_current_buf()
  vim.cmd('delmarks ' .. char)
  state.invalidate(bufnr)
  signs.refresh(bufnr)
  notify('Mark `' .. char .. '` deleted', vim.log.levels.WARN)
end

--- Delete all marks on current line
function M.delete_line()
  local bufnr = vim.api.nvim_get_current_buf()
  local cur_line = vim.api.nvim_win_get_cursor(0)[1]

  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)

  for char, data in pairs(marks) do
    if util.is_letter(char) and data.line == cur_line then
      vim.cmd('delmarks ' .. char)
    end
  end

  state.invalidate(bufnr)
  signs.refresh(bufnr)
end

--- Delete all marks in buffer
function M.delete_buf()
  vim.cmd('delmarks a-z')
  local bufnr = vim.api.nvim_get_current_buf()
  state.invalidate(bufnr)
  signs.refresh(bufnr)
  notify('All buffer marks deleted', vim.log.levels.WARN)
end

--- Jump to next mark
function M.next()
  local bufnr = vim.api.nvim_get_current_buf()
  state.invalidate(bufnr)
  nav.next(bufnr)
end

--- Jump to previous mark
function M.prev()
  local bufnr = vim.api.nvim_get_current_buf()
  state.invalidate(bufnr)
  nav.prev(bufnr)
end

--- Add or edit annotation on a mark
---@param char? string mark character (prompts if nil)
function M.annotate(char)
  local bufnr = vim.api.nvim_get_current_buf()
  local project_root = util.git_root(bufnr)
  if not project_root then
    project_root = vim.fn.stdpath('data') .. '/marks'
  end

  local function do_annotate(mark_char)
    local current = state.get_annotation(mark_char, bufnr, project_root)
    vim.ui.input({
      prompt = 'Annotation for mark ' .. mark_char .. ': ',
      default = current or '',
    }, function(text)
      if text ~= nil then
        if text == '' then text = nil end
        state.set_annotation(mark_char, bufnr, text, project_root)
        state.save(project_root)
        if text then
          notify('Annotation set for mark `' .. mark_char .. '`')
        else
          notify('Annotation removed for mark `' .. mark_char .. '`')
        end
      end
    end)
  end

  if char then
    do_annotate(char)
  else
    vim.ui.input({ prompt = 'Mark to annotate: ' }, function(input)
      if input and #input == 1 and util.is_letter(input) then
        do_annotate(input)
      end
    end)
  end
end

--- Open marks picker
---@param opts? { scope?: string }
function M.pick(opts)
  picker.marks(opts or {})
end

--- Preview mark under cursor in a floating window
function M.preview()
  local bufnr = vim.api.nvim_get_current_buf()
  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)
  local cur_line = vim.api.nvim_win_get_cursor(0)[1]

  -- Find mark on current line
  local mark_char = nil
  for char, data in pairs(marks) do
    if util.is_letter(char) and data.line == cur_line then
      mark_char = char
      break
    end
  end

  if not mark_char then
    notify('No mark on current line', vim.log.levels.WARN)
    return
  end

  local data = marks[mark_char]
  local lines = vim.api.nvim_buf_get_lines(bufnr, math.max(0, data.line - 6), data.line + 5, false)
  local project_root = util.git_root(bufnr)
  local annotation = state.get_annotation(mark_char, bufnr, project_root)

  local content = { 'Mark `' .. mark_char .. '` — line ' .. data.line }
  if annotation then
    table.insert(content, 'Annotation: ' .. annotation)
  end
  table.insert(content, string.rep('─', 40))
  for _, line in ipairs(lines) do
    table.insert(content, line)
  end

  local float_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(float_buf, 0, -1, false, content)
  local width = 60
  local height = #content
  vim.api.nvim_open_win(float_buf, true, {
    relative = 'cursor',
    row = 1,
    col = 0,
    width = width,
    height = height,
    style = 'minimal',
    border = 'rounded',
  })

  -- Close on any key
  vim.keymap.set('n', 'q', '<cmd>close<CR>', { buffer = float_buf, silent = true })
  vim.keymap.set('n', '<Esc>', '<cmd>close<CR>', { buffer = float_buf, silent = true })
end

--- Force refresh signs in current buffer
function M.refresh()
  local bufnr = vim.api.nvim_get_current_buf()
  state.invalidate(bufnr)
  signs.refresh(bufnr)
end

--- Toggle sign column display
function M.toggle_signs()
  signs.toggle()
end

--- Setup the plugin
---@param opts? table
function M.setup(opts)
  opts = opts or {}
  config = vim.tbl_deep_extend('force', defaults, opts)

  -- Reset state for clean setup
  state.reset()

  -- Set up submodules
  signs.setup(config)
  nav.setup(config)

  -- Set up highlights
  setup_highlights()

  -- Load annotations
  local root = util.git_root(0)
  if root then
    state.load(root)
  end

  -- Set up autocmds
  setup_autocmds()

  -- Set up keymaps
  if config.keymaps ~= false then
    setup_keymaps(config.keymaps)
  end
end

return M
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `make test-file FILE=tests/init_spec.lua`
Expected: "All init tests passed"

- [ ] **Step 5: Commit**

```bash
git add lua/marks/init.lua tests/init_spec.lua
git commit -m "feat(init): add public API, setup, keymaps, and autocmds"
```

---

## Task 7: Integration Test & Cleanup

**Files:**
- Create: `tests/integration_spec.lua`
- Remove: `tests/smoke_spec.lua` (served its purpose)

End-to-end test that validates the full plugin lifecycle: setup, set marks, navigate, annotate, persist, refresh signs.

- [ ] **Step 1: Write integration test**

Create `tests/integration_spec.lua`:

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

test('full lifecycle: setup, set, navigate, annotate, persist', function()
  -- Clear any prior state
  package.loaded['marks'] = nil
  package.loaded['marks.state'] = nil
  package.loaded['marks.signs'] = nil
  package.loaded['marks.nav'] = nil
  package.loaded['marks.picker'] = nil
  package.loaded['marks.util'] = nil

  local marks = require('marks')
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
  local state = require('marks.state')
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
  local ns = vim.api.nvim_create_namespace('marks_signs')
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
    if require('marks.util').is_lower(char) and data.line == 3 then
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
  vim.fn.mkdir(test_dir .. '/.nvim', 'p')
  vim.fn.mkdir(test_dir .. '/src', 'p')

  local marks = require('marks')
  marks.setup({ keymaps = false, notify = false })

  local state = require('marks.state')
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, test_dir .. '/src/main.lua')
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { 'return {}' })

  -- Set annotation directly (bypassing vim.ui.input)
  state.set_annotation('a', bufnr, 'module entry', test_dir)
  state.save(test_dir)

  -- Reset and reload
  state.reset()
  state.load(test_dir)

  local text = state.get_annotation('a', bufnr, test_dir)
  assert(text == 'module entry', 'expected "module entry", got ' .. tostring(text))

  vim.api.nvim_buf_delete(bufnr, { force = true })
  vim.fn.delete(test_dir, 'rf')
end)

print('All integration tests passed')
```

- [ ] **Step 2: Run integration tests**

Run: `make test-file FILE=tests/integration_spec.lua`
Expected: "All integration tests passed"

- [ ] **Step 3: Run all tests together**

Run:
```bash
for f in tests/util_spec.lua tests/state_spec.lua tests/signs_spec.lua tests/nav_spec.lua tests/picker_spec.lua tests/init_spec.lua tests/integration_spec.lua; do
  echo "=== $f ==="
  nvim --headless --noplugin -u tests/init.lua +"luafile $f" +"qa!" || exit 1
done
```

Expected: All specs pass.

- [ ] **Step 4: Remove smoke test, commit**

```bash
rm tests/smoke_spec.lua
git add tests/integration_spec.lua
git rm tests/smoke_spec.lua
git commit -m "test: add integration tests, remove smoke test"
```

---

## Task 8: Documentation & Final Cleanup

**Files:**
- Modify: `README.md`
- Verify: All old `lua/markit/` files are still present (reference only, not modified)

- [ ] **Step 1: Update README.md**

Replace the contents of `README.md` with documentation for the new `marks` module. Cover:
- What it is (personal fork, Neovim 0.12+)
- Installation (lazy.nvim example)
- Configuration (full config table with comments)
- API reference (all public functions)
- Default keymaps table

```markdown
# marks.nvim

Personal marks plugin for Neovim 0.12+. Event-driven sign rendering, mark annotations,
and optional snacks.nvim picker integration.

## Installation

```lua
-- lazy.nvim
{
  'your-username/marks.nvim',
  event = 'BufReadPost',
  opts = {},
}
```

## Configuration

```lua
require('marks').setup({
  builtin_marks = { '.', '^' },
  cyclic = true,
  notify = true,
  auto_annotate = false,
  signs = {
    enabled = true,
    lower   = { text = '', hl = 'MarkSignHL',         priority = 12 },
    upper   = { text = '', hl = 'MarkSignUpperHL',    priority = 14 },
    builtin = { text = '.', hl = 'MarkSignBuiltinHL', priority = 11 },
  },
  excluded_filetypes = { 'neo-tree', 'lazy', 'mason' },
  excluded_buftypes = { 'nofile', 'terminal', 'prompt' },
  keymaps = {
    set_next     = { '<leader>ms', 'Set next available mark' },
    toggle       = { '<leader>mt', 'Toggle mark at cursor' },
    annotate     = { '<leader>ma', 'Annotate mark at cursor' },
    delete_line  = { '<leader>md', 'Delete marks on line' },
    delete_buf   = { '<leader>mD', 'Delete all marks in buffer' },
    next         = { '<leader>m]', 'Next mark' },
    prev         = { '<leader>m[', 'Previous mark' },
    pick_all     = { '<leader>mm', 'Pick all marks' },
    pick_buf     = { '<leader>mM', 'Pick buffer marks' },
    preview      = { '<leader>mP', 'Preview mark' },
    toggle_signs = { '<leader>mS', 'Toggle sign column display' },
  },
})
```

## API

| Function | Description |
|----------|-------------|
| `marks.set(char?)` | Set mark at cursor (prompts if no char) |
| `marks.set_next()` | Auto-assign next available mark |
| `marks.toggle()` | Toggle mark on current line |
| `marks.delete(char)` | Delete specific mark |
| `marks.delete_line()` | Delete all marks on current line |
| `marks.delete_buf()` | Delete all marks in buffer |
| `marks.next()` | Jump to next mark |
| `marks.prev()` | Jump to previous mark |
| `marks.annotate(char?)` | Add/edit annotation |
| `marks.pick(opts?)` | Open snacks.picker |
| `marks.preview()` | Preview mark in float |
| `marks.refresh()` | Force refresh signs |
| `marks.toggle_signs()` | Toggle sign display |

## Keymaps

| Key | Action |
|-----|--------|
| `<leader>ms` | Set next available mark |
| `<leader>mt` | Toggle mark at cursor |
| `<leader>ma` | Annotate mark at cursor |
| `<leader>md` | Delete marks on line |
| `<leader>mD` | Delete all marks in buffer |
| `<leader>m]` | Next mark |
| `<leader>m[` | Previous mark |
| `<leader>mm` | Pick all marks |
| `<leader>mM` | Pick buffer marks |
| `<leader>mP` | Preview mark |
| `<leader>mS` | Toggle sign display |

Set `keymaps = false` to disable all default keymaps.
```

- [ ] **Step 2: Verify old markit files are untouched**

Run: `git diff lua/markit/`
Expected: No changes to any file under `lua/markit/`.

- [ ] **Step 3: Run full test suite one final time**

Run: `make test` or run all spec files individually.
Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
git add README.md
git commit -m "docs: update README for marks.nvim rewrite"
```

---

## Summary

| Task | Module | What it builds |
|------|--------|---------------|
| 0 | Test harness | Headless nvim test runner (no plenary) |
| 1 | `util.lua` | Mark classification, git root, path helpers |
| 2 | `state.lua` | Per-buffer mark cache + annotation storage/persistence |
| 3 | `signs.lua` | Event-driven extmark sign rendering |
| 4 | `nav.lua` | Next/prev navigation with cycling |
| 5 | `picker.lua` | Snacks.picker integration (soft dep) |
| 6 | `init.lua` | Public API, setup, keymaps, autocmds |
| 7 | Integration | Full lifecycle tests |
| 8 | Docs | README + final verification |
