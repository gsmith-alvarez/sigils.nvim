# sigils.nvim

Personal marks plugin for Neovim 0.13+ (nightly). Lowercase `a-z` marks stay native and
volatile, while uppercase `A-Z` marks become project-scoped "sigils" that
persist across sessions. The plugin adds sign rendering, stale detection, smart
mark routing, annotations, fuzzy rebake, and optional snacks.nvim picker
integration.

## Installation

**vim.pack** (Neovim 0.12+ built-in):

```lua
vim.pack.add({ 'https://github.com/gsmith-alvarez/sigils.nvim' })
require('sigils').setup({})
```

To defer loading until the first buffer is read (equivalent to `event = 'BufReadPost'`):

```lua
vim.api.nvim_create_autocmd('BufReadPost', { once = true, callback = function()
  vim.pack.add({ 'https://github.com/gsmith-alvarez/sigils.nvim' })
  require('sigils').setup({})
end })
```

**lazy.nvim:**

```lua
{
  'gsmith-alvarez/sigils.nvim',
  event = 'BufReadPost',
  opts = {},
}
```

## Configuration

```lua
require('sigils').setup({
  builtin_marks = { enabled = false, chars = { '.', '^', '[', ']', '<', '>' } }, -- builtin/auto-set marks in gutter (off by default)
  cyclic = true,
  notify = true,

  persist = {
    path = nil, -- override storage path (default: stdpath('state')/sigils.json)
    async = false, -- write sigils.json via vim.system (non-blocking) on 0.13+
  },

  router = {
    enabled = true,
    view_restore = true, -- restore saved window topline on sigil jumps
  },

  fuzzy_rebake = {
    enabled = true,  -- auto-recover sigils whose line drifted within radius lines
    radius  = 50,    -- search window around the stored line
    notify  = true,  -- notify when a fuzzy match is applied
  },

  signs = {
    enabled = true,
    lower   = { text = '', hl = 'MarkSignHL',         priority = 12 },
    upper   = { text = '', hl = 'MarkSignUpperHL',    priority = 14 },
    numbered = { text = '', hl = 'MarkSignNumHL',  priority = 10 }, -- shada 0-9 marks
    builtin = { text = '.', hl = 'MarkSignBuiltinHL', priority = 11 },
  },
    numbered_marks = { enabled = true }, -- render shada 0-9 marks

  -- Automatically widen signcolumn to 'yes:2' when gitsigns/signify/gitgutter
  -- is detected, to avoid sign overlap.
  auto_signcolumn = true,

  excluded_filetypes = { 'neo-tree', 'lazy', 'mason' },
  excluded_buftypes  = { 'nofile', 'terminal', 'prompt' },

  keymaps = {
    set_next     = { '<leader>ms', 'Set next available mark' },
    toggle_file  = { '<leader>mf', 'Toggle current file in project list' },
    toggle       = { '<leader>mt', 'Toggle mark at cursor' },
    annotate     = { '<leader>ma', 'Annotate mark at cursor' },
    delete_line  = { '<leader>md', 'Delete marks on line' },
    delete_buf   = { '<leader>mD', 'Delete all marks in buffer' },
    next         = { ']m', 'Next mark' },
    prev         = { '[m', 'Previous mark' },
    pick_all     = { '<leader>mm', 'Pick all marks' },
    pick_buf     = { '<leader>mM', 'Pick buffer marks' },
    explorer     = { '<leader>mx', 'Explore all marks (SigilsMarks)' },
    preview      = { '<leader>mP', 'Preview mark' },
    toggle_signs = { '<leader>mS', 'Toggle sign column display' },
    rebake       = { '<leader>mr', 'Rebake stale sigil at cursor' },
  },

  -- Project root detection (see "Project Roots" below)
  project_roots = {
    explicit = {},  -- absolute paths to treat as project roots
    markers  = {},  -- file/dir names that mark a project root
  },

  picker = {
    backend       = 'snacks',
    default_scope = 'all',      -- 'all' | 'buffer' | 'project'
    group_by      = 'path',
    sort_by       = 'position',
    show_stale    = true,
    show_annotations = true,
    max_path_length  = 42,
    max_text_length  = 48,
    keymaps = {
      delete   = '<C-x>',
      rebake   = '<C-r>',
      annotate = '<C-e>',
    },
  },
    include_numbered = false, -- surface 0-9 marks in the picker
    include_builtin = false, -- surface builtin marks in the picker
})
```

Set `keymaps = false` to disable all default keymaps.

### Project Roots

By default, sigils discovers project roots via `.git` directories. For projects
without git (Obsidian vaults, note collections, etc.), you can explicitly
declare roots or define marker-based detection.

**Detection priority order:**
1. Explicit paths (directories you declare as project roots)
2. Git root (`.git` directory)
3. Marker-based detection (custom file/directory names you specify)
4. Current working directory (fallback)

**Explicit roots** (recommended for Obsidian vaults):
```lua
require('sigils').setup({
  project_roots = {
    explicit = {
      '/home/user/Documents/MyVault',
      '/home/user/SecondBrain',
    },
  },
})
```

**Marker-based roots** (auto-detect projects by marker files/directories):
```lua
require('sigils').setup({
  project_roots = {
    markers = {
      '.obsidian',      -- Obsidian vault
      'package.json',   -- Node.js
      'pyproject.toml', -- Python
      '.flutter',       -- Flutter
    },
  },
})
```

Explicit roots take precedence. If a buffer's file is under an explicit root
path that root is used; otherwise markers are scanned upward through parent
directories until a match is found or the filesystem root is reached.

## Storage

All project state is stored in a single file:

```
~/.local/state/nvim/sigils.json
```

The file is a JSON object keyed by project root, so each project's sigils,
annotations, and file list are isolated from each other:

```json
{
  "/home/user/project-a": { "sigils": { … }, "project_files": [ … ] },
  "/home/user/project-b": { "sigils": { … }, "project_files": [ … ] }
}
```

The file is created automatically on first save. To use a custom path, set
`persist.path` in your config.

## API

| Function | Description |
|----------|-------------|
| `sigils.set(char?)` | Set mark at cursor (prompts if no char) |
| `sigils.set_next()` | Auto-assign next available mark |
| `sigils.toggle_file()` | Toggle current file in persistent project list |
| `sigils.toggle()` | Toggle mark on current line |
| `sigils.delete(char)` | Delete specific mark |
| `sigils.delete_line()` | Delete all marks on current line |
| `sigils.delete_buf()` | Delete all marks in buffer |
| `sigils.next()` | Jump to next mark |
| `sigils.prev()` | Jump to previous mark |
| `sigils.annotate(char?)` | Add/edit annotation for mark at cursor |
| `sigils.pick(opts?)` | Open picker |
| `sigils.preview()` | Preview mark in float window |
| `sigils.refresh()` | Force refresh signs |
| `sigils.toggle_signs()` | Toggle sign display |
| `sigils.rebake()` | Re-snapshot a sigil at the current cursor position |
| `sigils.restore_selection()` | Re-select last visual selection (gv) |
| `sigils.marks_explorer(scope?)` | Open the mark explorer (`:SigilsMarks`) |

## Keymaps

| Key | Action |
|-----|--------|
| `<leader>ms` | Set next available mark |
| `<leader>mf` | Toggle current file in project list |
| `<leader>mt` | Toggle mark at cursor |
| `<leader>ma` | Annotate mark at cursor |
| `<leader>md` | Delete marks on line |
| `<leader>mD` | Delete all marks in buffer |
| `]m` | Next mark |
| `[m` | Previous mark |
| `<leader>mm` | Pick all marks |
| `<leader>mM` | Pick buffer marks |
| `<leader>mP` | Preview mark |
| `<leader>mg` | Restore last visual selection |
| `<leader>mx` | Explore all marks (`:SigilsMarks`) |
| `<leader>mS` | Toggle sign display |
| `<leader>mr` | Rebake stale sigil at cursor |

## Sigils (A-Z persistence)

Uppercase marks are persisted per project as sigils. Each sigil stores the file
path relative to the project root, the line number, an optional annotation, and
a content snapshot used for stale detection.

- **Restore**: lazy restore on `BufReadPost` plus startup catch-up for already loaded buffers
- **Stale detection**: if the stored content no longer matches the line, the sigil is flagged stale in the picker and sign gutter
- **Smart routing**: `'A`–`'Z` jumps go through sigils' project-aware lookup (cross-file if needed)
- **Root switching**: entering a file from a different project saves the current context and loads the new one
- **Validation**: malformed entries are silently dropped on load

Lowercase marks remain native/volatile and are never persisted.

## Fuzzy rebake

When a file is edited and a sigil's stored line drifts, sigils can automatically
recover the correct position by searching for the stored content snapshot within
`fuzzy_rebake.radius` lines of where the sigil was. If a match is found the
sigil is silently updated in place.

To manually force a sigil to the current cursor position, use `sigils.rebake()`
(`<leader>mr`). This is useful when the content itself has changed and fuzzy
rebake cannot find a match.

## Annotations

`sigils.annotate()` (`<leader>ma`) attaches a text note to any uppercase sigil.
Annotations are stored in the same project JSON file alongside the sigil entry
and are visible in the picker and sign gutter tooltip. Calling annotate with an
empty string removes the note.

## Project file list (`<leader>mf`)

`sigils.toggle_file()` adds/removes the current file from a persistent,
project-scoped list — useful for pinning files you're actively working on so
they appear in the picker regardless of whether they have marks.

- Entries are stored in the project JSON file under `project_files`
- Inside the project root, paths are stored relative to the root
- Outside the root, the absolute path is used
- Entries refresh lazily on `BufReadPost` and track staleness via stored content

## Smart router

The router (`'` and `` ` ``) intercepts mark jumps and dispatches them through
the sigil-aware path for uppercase marks, falling back to native Neovim
behavior for everything else.
- `g'` / `g\``: jumpless variant — same routing, but the destination is omitted from the jumplist. Uppercase sigils use the smart jumpless jump; every other mark falls back to native jumpless behavior.
- **View restore**: with `router.view_restore` enabled (default), a sigil jump (`'` or `g'`) restores the window topline captured when the sigil was set. Native `a-z`/builtin jumps keep Neovim's own `jumpoptions=view` behavior (sigils does not intercept them).

- `'A`–`'Z`: sigil-aware jump, cross-file if the sigil points to another buffer
- `'a`–`'z`: local jump, never leaves the current buffer
- Builtin marks (`.`, `^`, `<`, `>`, etc.) pass through unchanged

## Picker

The picker shows a collection-style overview with mark badges, stale indicators,
and annotations. Picker actions available from the list:

| Key | Action |
|-----|--------|
| `<Enter>` | Jump to mark |
| `<C-x>` | Delete mark |
| `<C-r>` | Rebake sigil |
| `<C-e>` | Edit annotation |

Entries are grouped by directory and file. Each row shows a status marker on the
left, annotation/symbol text in the middle, and line number with stale state on
the right.
## Selection, change & numbered marks

sigils now surfaces the rest of Vim's `:help mark-motions` vocabulary
alongside its `a-z`/`A-Z` handling:

- **Selection & change marks** (`[`, `]`, `<`, `>`): rendered as signs only
  when `builtin_marks.enabled` is `true` (default `false`). Enable them with
  `builtin_marks = { enabled = true, chars = { '.', '^', '[', ']', '<', '>' } }`.
  `'` (last jump origin) is intentionally excluded from the default `chars` to
  avoid a sign on every jump line — add it if you want it.
- **`gv`-style restore** — `sigils.restore_selection()` (and
  `:SigilsRestoreSelection` / `<leader>mg`) re-selects the last visual
  selection; the `<`/`>` signs show which lines a restore will hit.
- **Numbered marks `0-9`** — shada-backed; rendered via `signs.numbered`
  (`MarkSignNumHL`) when `numbered_marks.enabled` is `true` (default `false`),
  and listed in the picker/explorer.
- **Jumpless `g'` / `g\``** — routed through sigils' router without
  touching the jumplist; uppercase sigils still use the smart jumpless
  jump. Native `a-z`/builtin jumps keep Neovim's own `jumpoptions=view`.
- **`:SigilsMarks`** — opens the mark explorer, listing every mark in the
  buffer (local, sigils, builtins, and numbered) with quick delete
  (`<C-x>` on a `0-9` row deletes it; builtin rows refuse with a warning).
- **`:SigilsDelmarks`** — thin `:delmarks` wrapper.


## Navigation behavior

- `]m` / `[m` prefer the nearest mark in the current buffer
- At buffer edges they cycle through loaded buffers that contain marks
- On cross-buffer jump: `]m` lands on the top-most mark, `[m` on the bottom-most

## Dependencies

| Dependency | Status |
|------------|--------|
| Neovim 0.13+ (nightly) | Required |
| snacks.nvim | Optional — picker and notifications |

Run `:checkhealth sigils` for a quick report (Neovim version, optional deps, default persist directory).

## Repository layout

| Path | Purpose |
|------|---------|
| `lua/sigils/` | Plugin source (`require('sigils')`; `:checkhealth sigils` uses `health.lua`) |
| `tests/` | Headless tests (`make test`) |
| `doc/sigils.txt` | Vim `:help sigils` text |
| `USAGE_EXAMPLES.md` | Extra `project_roots` examples |
| `minimal_init.lua` | Local scratch config for manual `:source` |
| `.github/workflows/ci.yml` | stylua check + tests |
| `.agents/` | Optional Cursor agent notes (not used at runtime) |
