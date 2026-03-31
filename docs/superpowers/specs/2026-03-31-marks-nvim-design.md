# marks.nvim — Personal Fork Design Spec

> A from-scratch rewrite of `markit.nvim`, modernized for Neovim 0.12+, with zero
> external dependencies and optional `snacks.nvim` integration.

---

## Key Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Build approach | Fresh build, old code as reference | Too much being cut/changed for incremental refactor |
| Annotation storage | Project-local (`.nvim/`) with `stdpath("data")` fallback | Discoverable per-project, clean fallback for non-project files |
| Keymaps | Configurable defaults in config table, overridable per-key | Flexible without requiring external wiring |
| snacks.nvim | Soft require — core works without it | Picker/notifications degrade gracefully; marks/signs/nav always work |
| User commands | None — Lua API + keymaps only | Lean; picker and keymaps cover all use cases |
| State management | Hybrid — vim as source of truth, lightweight per-buffer cache | Avoids state-sync bugs while staying efficient |
| Aerial integration | Deferred to later polish phase | Annotated marks as Aerial symbols; makes snacks picker even more optional |
| Bookmarks | Cut entirely | Not needed; annotations on marks replace the useful parts |

---

## Module Structure

```
lua/marks/
  init.lua       -- setup(), public API surface
  signs.lua      -- extmark-based sign rendering, event-driven refresh
  state.lua      -- mark cache, annotation storage, persistence
  nav.lua        -- next/prev navigation, cycling
  picker.lua     -- snacks.picker integration
  util.lua       -- shared helpers (git root, mark classification, buffer safety)
```

Six files, each with one clear responsibility. `init.lua` is the only public interface.
Module name is `marks` (not `markit`).

---

## `state.lua` — Mark Cache & Annotations

### Cache Layer

Per-buffer cache table:

```lua
{
  [bufnr] = {
    marks = { a = { line = 10, col = 5 }, B = { line = 42, col = 0, file = "/abs/path" }, ... },
    dirty = true,
    last_scan = <timestamp>,
  }
}
```

- `state.get_marks(bufnr)` — returns cached marks or rescans if dirty
- Rescan queries `nvim_buf_get_mark()` for lowercase marks, `vim.fn.getmarklist()` for uppercase/global
- Cache invalidated (marked dirty) by `MarkSet` autocmd and `nvim_buf_attach` callbacks
- Buffer detach/delete clears the cache entry entirely

### Annotation Storage

In-memory table:

```lua
{ ["relative/path/to/file.lua"] = { ["a"] = "note text", ... } }
```

- Loaded lazily on first access per project
- `state.get_annotation(mark, bufnr)` / `state.set_annotation(mark, bufnr, text)`
- Persistence via `state.save()` (JSON write) and `state.load(project_root)` (JSON read)
- Project-local path: `<git_root>/.nvim/mark_annotations.json`
- Fallback: `vim.fn.stdpath("data")/marks/<hash>.json` for non-project files
- Save triggers: on annotation set/edit/delete (debounced)

### Public Interface

```lua
state.get_marks(bufnr)                  -- { a = { line, col }, ... }
state.invalidate(bufnr)                 -- mark cache dirty
state.get_annotation(mark, bufnr)       -- string or nil
state.set_annotation(mark, bufnr, text) -- store + debounced save
state.save()                            -- write annotations to disk
state.load(root)                        -- read annotations from disk
```

---

## `signs.lua` — Event-Driven Sign Rendering

### Rendering

Uses `nvim_buf_set_extmark()` with `sign_text` and `sign_hl_group` fields.
Single namespace: `vim.api.nvim_create_namespace("marks_signs")`.

### Refresh Triggers

- `MarkSet` autocmd — mark set natively or via plugin
- `nvim_buf_attach` `on_lines` callback — content changed, marks may have shifted
- `nvim_buf_attach` `on_reload` — buffer reloaded from disk

### Refresh Flow

1. Event fires -> `state.invalidate(bufnr)`
2. `signs.refresh(bufnr)` called
3. Queries `state.get_marks(bufnr)` (rescans since dirty)
4. Clears existing extmarks in namespace for that buffer
5. Places new extmarks per mark using config-driven text, highlight, priority

### Sign Priorities

From config, designed to coexist with `mini.diff` (priority 10):

- Builtin marks (`. ^ < > '`): priority 11
- Lowercase marks: priority 12
- Uppercase marks: priority 14

### Sign Display

Sign text defaults to the mark character itself (e.g., `a`, `B`, `.`).
Configurable per category via config `signs` table.

### Toggle

`signs.enabled` config flag (default `true`). When off, no gutter rendering occurs.
Runtime toggle via `marks.toggle_signs()`. All other plugin features (state, nav, picker, annotations) still work with signs off.

### Buffer Filtering

Skips buffers whose `filetype` or `buftype` is in the excluded lists.

### Attach/Detach

`signs.attach(bufnr)` called on `BufEnter` for new buffers.
`on_detach` callback from `nvim_buf_attach` cleans up automatically.

---

## `nav.lua` — Navigation

### API

```lua
nav.next(bufnr)   -- jump to next mark below cursor
nav.prev(bufnr)   -- jump to next mark above cursor
```

### Logic

1. Get marks from `state.get_marks(bufnr)` — only letter marks (a-z, A-Z local to buffer)
2. Get current cursor position
3. Filter marks above/below cursor line
4. Sort by distance, pick closest
5. If `config.cyclic` and nothing found in direction, wrap to other end
6. `vim.api.nvim_win_set_cursor()` to jump

No generic comparator abstraction — straightforward sort and pick.

---

## `picker.lua` — Snacks Picker Integration

### Guard

`pcall(require, "snacks")` at top. If unavailable, picker functions log a warning
via `vim.notify` and return early.

### Entry Point

```lua
picker.marks(opts)  -- opts.scope: "buffer" | "project" | "all"
```

### Flow

1. Gather marks from `state.get_marks()` scoped by buffer, project (git root), or all open buffers
2. Build items: mark char, file path, line number, line content, annotation (if any)
3. Call `Snacks.picker()` with custom source
4. Preview pane shows marked line in full file context (native Snacks file preview)

### Entry Format

```
[a] path/to/file.lua:42  | local function setup()  | "entry point"
```

Stale marks get a distinct highlight and `[stale]` suffix.

### Stale Detection

At picker-open time, compare stored line number's content against current file content.
If line content doesn't match, flag as stale. Not checked continuously.

### Action Keys

- `<CR>` — jump to mark
- `<C-x>` — delete mark
- `<C-e>` — edit annotation inline via `vim.ui.input`

---

## `util.lua` — Shared Helpers

Only things used by 2+ modules. Each module owns its own concerns.

### Mark Classification

```lua
util.is_letter(char)    -- a-z or A-Z
util.is_upper(char)     -- A-Z
util.is_lower(char)     -- a-z
util.is_builtin(char)   -- one of . ^ < > '
```

### Git Root

```lua
util.git_root(bufnr)    -- vim.fs.root(bufnr, ".git"), returns string or nil
```

### Buffer Safety

```lua
util.is_excluded(bufnr, config)  -- checks filetype/buftype against exclusion lists
```

### Path Helpers

```lua
util.relative_path(absolute, root)  -- relative path for annotation keys, using vim.fs
```

---

## `init.lua` — Public API & Setup

### `require("marks").setup(opts)`

1. Merge user config with defaults via `vim.tbl_deep_extend`
2. Load annotations from disk (`state.load()`)
3. Set up `MarkSet` autocmd -> `signs.refresh(bufnr)`
4. Set up `BufEnter` autocmd -> `signs.attach(bufnr)` for new buffers
5. Register default keymaps (unless `keymaps = false`)

### Public API

```lua
marks.set(char)          -- set mark at cursor, vim.ui.input for char if nil
marks.set_next()         -- auto-assign next available lowercase mark
marks.toggle()           -- toggle next available mark on current line
marks.delete(char)       -- delete specific mark
marks.delete_line()      -- delete all marks on current line
marks.delete_buf()       -- delete all marks in buffer
marks.next()             -- nav.next()
marks.prev()             -- nav.prev()
marks.annotate(char)     -- vim.ui.input prompt, state.set_annotation()
marks.pick(opts)         -- picker.marks(opts)
marks.preview()          -- floating window preview of mark under cursor
marks.refresh()          -- force refresh signs in current buffer
marks.toggle_signs()     -- toggle sign column display on/off
```

### Notifications

If snacks is available and `config.notify = true`, mark set/delete operations
fire `Snacks.notify()`. Otherwise falls back to `vim.notify`.

---

## Configuration

```lua
require("marks").setup({
  -- Show these builtin marks in the sign column
  builtin_marks = { ".", "^" },

  -- Cycle at buffer boundaries when navigating
  cyclic = true,

  -- Show notifications on mark operations
  notify = true,

  -- Prompt for annotation when setting a mark
  auto_annotate = false,

  -- Snap to treesitter node with <leader>mF
  treesitter_snap = true,

  -- Sign appearance and priorities (must not conflict with mini.diff at 10)
  signs = {
    enabled = true,
    lower   = { text = "", hl = "MarkSignHL",         priority = 12 },
    upper   = { text = "", hl = "MarkSignUpperHL",    priority = 14 },
    builtin = { text = ".", hl = "MarkSignBuiltinHL", priority = 11 },
  },

  -- Filetypes/buftypes to ignore entirely
  excluded_filetypes = { "neo-tree", "lazy", "mason" },
  excluded_buftypes = { "nofile", "terminal", "prompt" },

  -- Keymaps (set to false to disable all, or override individual keys)
  keymaps = {
    set_next     = { "<leader>ms", "Set next available mark" },
    toggle       = { "<leader>mt", "Toggle mark at cursor" },
    annotate     = { "<leader>ma", "Annotate mark at cursor" },
    delete_line  = { "<leader>md", "Delete marks on line" },
    delete_buf   = { "<leader>mD", "Delete all marks in buffer" },
    next         = { "<leader>m]", "Next mark" },
    prev         = { "<leader>m[", "Previous mark" },
    pick_all     = { "<leader>mm", "Pick all marks" },
    pick_buf     = { "<leader>mM", "Pick buffer marks" },
    preview      = { "<leader>mP", "Preview mark" },
    toggle_signs = { "<leader>mS", "Toggle sign column display" },
    -- ts_snap reserved for future: { "<leader>mF", "Set mark at treesitter node" },
  },
})
```

---

## Neovim 0.12 API Usage

| Feature | Approach |
|---------|----------|
| Sign rendering trigger | `MarkSet` autocmd + `nvim_buf_attach` |
| Sign rendering method | `nvim_buf_set_extmark` with `sign_text` field |
| Git root detection | `vim.fs.root(bufnr, ".git")` |
| List iteration | `vim.iter()` |
| Path utilities | `vim.fs.*` |
| JSON encode/decode | `vim.json.encode` / `vim.json.decode` |

---

## Dependencies

| Dependency | Status | Notes |
|------------|--------|-------|
| `snacks.nvim` | Optional | Picker, notifications — core works without it |
| `aerial.nvim` | Optional | Annotated marks as symbol entries — deferred |
| `nvim-treesitter` | Optional | Only for `treesitter_snap` feature |
| `plenary.nvim` | Removed | Replaced by 0.12 stdlib |
| `pickme.nvim` | Removed | Replaced by snacks.picker |

---

## Deferred Features

These are explicitly out of scope for the initial build, to be added later:

### Aerial Integration

Annotated marks surfaced as entries in Aerial's symbol list for the current buffer,
so you can navigate to them alongside functions and classes. Since Aerial already has
a snacks.picker integration path, the marks picker and Aerial share the same mental
model: "where are the important things in this file/project?"

Implementation: provide a custom Aerial backend that returns annotated marks as
symbol entries (kind = "Mark" or similar). Aerial handles the sidebar display,
jumping, and its own snacks.picker path — the plugin just needs to feed it data.
This further reduces the need for snacks.picker to be present, since Aerial provides
its own navigation UI.

### Other Deferred

- `:checkhealth` integration
- Treesitter-aware mark placement (implementation deferred, config key reserved)
