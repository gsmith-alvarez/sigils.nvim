# Picker API Redesign — Future Feature

> **Status:** Planned / Not yet implemented
> **Target:** sigils.nvim v3.x
> **Date:** 2026-04-02

## Problem

The current `picker.lua` is hardcoded to `snacks.nvim`, which limits adoption for users who prefer Telescope, fzf-lua, or other picker ecosystems. The module also exposes no programmatic API — picker items are built internally and never surfaced for custom integrations.

## Proposed API

### Public API

```lua
local sigils = require('sigils')

-- Open the picker with all project marks
sigils.picker.open({
  scope = 'project',  -- 'buffer' | 'project' | 'all' (default: 'all')
  backend = 'snacks', -- 'snacks' | 'telescope' | 'fzf' | 'builtin'
})

-- Convenience shortcuts
sigils.picker.open_buffer()   -- current buffer only
sigils.picker.open_sigils()   -- A-Z sigils only
sigils.picker.open_local()    -- a-z local marks only
```

### Programmatic API (for custom integrations)

```lua
-- Get raw mark data for any scope
local items = sigils.picker.get_items({
  scope = 'project',
  bufnr = nil,           -- optional: override current buffer
  include_local = true,  -- include lowercase marks (default: true)
  include_sigils = true, -- include uppercase sigils (default: true)
})

-- Each item returned:
-- {
--   mark = 'A',
--   line = 42,
--   col = 5,
--   file = 'lua/foo.lua',
--   abs_file = '/path/to/lua/foo.lua',
--   bufnr = 3,
--   text = 'local function foo()',
--   annotation = 'main entry point',
--   stale = false,
--   is_sigil = true,
--   kind = 'sigil',
--   loaded = true,
--   symbol = 'foo',
-- }
```

### Configuration

```lua
sigils.setup({
  picker = {
    backend = 'snacks',        -- default picker backend
    default_scope = 'all',     -- default scope for picker.open()
    group_by = 'path',         -- 'path' | 'file' | 'none'
    sort_by = 'position',      -- 'position' | 'alpha' | 'kind'
    show_stale = true,         -- show stale detection badges
    show_annotations = true,   -- show annotation column
    max_path_length = 42,      -- truncate paths longer than this
    max_text_length = 48,      -- truncate preview text longer than this
    keymaps = {
      delete = '<C-x>',
      rebake = '<C-r>',
      annotate = '<C-e>',
    },
  },
})
```

### Backend Adapter Interface (for implementers)

To add a new backend, implement this interface:

```lua
local MyBackend = {}

function MyBackend.open(opts)
  -- opts.items: array of formatted picker entries
  -- opts.actions: { delete = fn, rebake = fn, annotate = fn }
  -- opts.keymaps: { delete = '<C-x>', ... }
  -- opts.confirm: fn(picker, item) -> jump to mark
end

sigils.picker.register_backend('my_picker', MyBackend)
```

## Design Decisions

| Aspect | Current | Proposed |
|--------|---------|----------|
| **Coupling** | Hardcoded to `snacks.nvim` | Pluggable backend system |
| **Access** | Single `M.marks()` | Granular entry points per scope |
| **Data** | Internal only | Exposed `get_items()` for custom integrations |
| **Config** | Inline defaults | Centralized in `setup()` |
| **Extensibility** | None | `register_backend()` for community adapters |

## Implementation Plan

1. **Extract `build_items()` into public `get_items()`** — no functional change, just expose the existing logic
2. **Create backend adapter layer** — abstract the `Snacks.picker()` call behind a common interface
3. **Implement `snacks` backend** — move current logic into the adapter pattern (no regression)
4. **Add configuration section** — picker settings in `setup()` config table
5. **Write tests** — verify `get_items()` output and backend dispatch logic
6. **Document** — update README with new API surface

## Open Questions

- Should we ship a minimal `builtin` backend (vim.ui.select-based) as a zero-dependency fallback?
- Do we want to support Telescope and fzf-lua as first-party backends, or leave those to community?
- Should `get_items()` support filtering by stale status, annotation presence, or file pattern?
