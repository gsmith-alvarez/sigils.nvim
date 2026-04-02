# sigils.nvim

Personal marks plugin for Neovim 0.12+. Lowercase `a-z` marks stay native and
volatile, while uppercase `A-Z` marks become project-scoped "sigils" that
persist to `<git_root>/.nvim/sigils.json`. The plugin adds sign rendering, stale
detection, smart mark routing, annotations, and optional snacks.nvim picker
integration.

## Installation

```lua
-- lazy.nvim
{
  'your-username/sigils.nvim',
  event = 'BufReadPost',
  opts = {},
}
```

## Configuration

```lua
require('sigils').setup({
  builtin_marks = { '.', '^' },
  cyclic = true,
  notify = true,
  auto_annotate = false,
  router = {
    enabled = true,
  },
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
    toggle_file  = { '<leader>mf', 'Toggle current file in project list' },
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
    rebake       = { '<leader>mr', 'Rebake stale sigil at cursor' },
  },
  -- Project root detection (see "Project Roots" section below)
  project_roots = {
    explicit = {},  -- list of absolute paths to treat as project roots
    markers = {},   -- list of file/dir names to auto-detect project roots
  },
})
```

Set `keymaps = false` to disable all default keymaps.

### Project Roots

By default, sigils discovers project roots via `.git` directories. For projects without git (Obsidian vaults, note collections, etc.), you can explicitly declare roots or define marker-based detection.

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
      '.obsidian',     -- Obsidian vault marker
      'package.json',  -- Node.js project marker
      'pyproject.toml', -- Python project marker
      '.flutter',      -- Flutter project marker
    },
  },
})
```

**Combined approach** (explicit + markers):
```lua
require('sigils').setup({
  project_roots = {
    explicit = { '/home/user/Documents/MyVault' },
    markers = { '.obsidian', 'package.json' },
  },
})
```

Explicit roots take precedence—if a buffer's file is under an explicit root path, that root is used. Otherwise, markers are scanned upward through parent directories until a match is found or the filesystem root is reached. This allows flexible project layout for non-git projects while maintaining isolation when you explicitly declare roots.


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
| `sigils.annotate(char?)` | Add/edit annotation |
| `sigils.pick(opts?)` | Open snacks.picker |
| `sigils.preview()` | Preview mark in float |
| `sigils.refresh()` | Force refresh signs |
| `sigils.toggle_signs()` | Toggle sign display |
| `sigils.rebake()` | Re-snapshot an uppercase sigil at the cursor |

## Keymaps

| Key | Action |
|-----|--------|
| `<leader>ms` | Set next available mark |
| `<leader>mf` | Toggle current file in project list |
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
| `<leader>mr` | Rebake stale sigil at cursor |

## Sigils (A-Z persistence)

Uppercase marks are persisted per project as sigils. Each sigil stores its file
path relative to the project root, the line number, the optional note, the
optional symbol context, and a content snapshot for stale detection.

- Storage: `<project_root>/.nvim/sigils.json` (auto-detected or explicitly configured)
- Restore: lazy restore on `BufReadPost` plus startup/session catch-up for already loaded buffers
- Smart routing: typing `'A` through `'Z` uses the sigil-aware jump path
- Validation: malformed persisted sigil entries are ignored on load
- Root detection: git roots, explicit paths, marker-based detection, or fallback to current directory
- Root switching: entering a file from a different git root saves current state and loads the new root state

Lowercase marks remain native/volatile and are never persisted as sigils.

## Project file list (`<leader>mf`)

`sigils.toggle_file()` adds/removes the current file from a persistent, project-scoped list.

- Storage field: `project_files` in `<git_root>/.nvim/sigils.json`
- Stable entry shape: `{ id, file, line, content, note, symbol }`
- Identity normalization:
  - inside project root => root-relative path
  - outside root => absolute path fallback
- Rehydration: entries refresh lazily on `BufReadPost` and track staleness via stored `content`

## Annotations

Attach text notes to any uppercase sigil. Notes are stored alongside the sigil
entry in the project JSON file.

- Project-local: `<git_root>/.nvim/sigils.json`
- Non-project files fall back to the resolved project root or current working
  directory when no git root is available.

## Smart router

The router intercepts uppercase mark jumps and sends them through sigils'
project-aware lookup so stale entries can be detected before jump time.

- `'A`..`'Z`: sigil-aware jump (cross-file if needed)
- `'a`..`'z`: current-buffer local jump path (never cross-buffer)

Use `sigils.rebake()` to refresh an uppercase sigil from the current cursor
position when the stored line has drifted.

## Picker

The picker shows a collection-style overview with mark badges, counts, and
status flags. Uppercase sigils are labeled with their persistence and stale
state, and picker actions let you jump, delete, annotate, or rebake directly
from the list.
Entries are grouped by directory and file, with per-mark rows that include a
left status marker, a middle annotation/symbol text column, and right-side line
and stale state details.

## Navigation behavior

- `<leader>m]` / `<leader>m[` prefer nearest mark in current buffer.
- At buffer edges, they cycle through loaded buffers that contain marks.
- On cross-buffer jump:
  - `m]` lands on the top-most mark in target buffer
  - `m[` lands on the bottom-most mark in target buffer

## Dependencies

| Dependency | Status |
|------------|--------|
| Neovim 0.12+ | Required |
| snacks.nvim | Optional — picker and notifications |
| nvim-treesitter | Optional — reserved for future treesitter snap |
