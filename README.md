# sigil.nvim

Personal marks plugin for Neovim 0.12+. Event-driven sign rendering, mark annotations,
and optional snacks.nvim picker integration.

## Installation

```lua
-- lazy.nvim
{
  'your-username/sigil.nvim',
  event = 'BufReadPost',
  opts = {},
}
```

## Configuration

```lua
require('sigil').setup({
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

Set `keymaps = false` to disable all default keymaps.

## API

| Function | Description |
|----------|-------------|
| `sigil.set(char?)` | Set mark at cursor (prompts if no char) |
| `sigil.set_next()` | Auto-assign next available mark |
| `sigil.toggle()` | Toggle mark on current line |
| `sigil.delete(char)` | Delete specific mark |
| `sigil.delete_line()` | Delete all marks on current line |
| `sigil.delete_buf()` | Delete all marks in buffer |
| `sigil.next()` | Jump to next mark |
| `sigil.prev()` | Jump to previous mark |
| `sigil.annotate(char?)` | Add/edit annotation |
| `sigil.pick(opts?)` | Open snacks.picker |
| `sigil.preview()` | Preview mark in float |
| `sigil.refresh()` | Force refresh signs |
| `sigil.toggle_signs()` | Toggle sign display |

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

## Annotations

Attach text notes to any named mark, stored per-project as JSON.

- Project-local: `<git_root>/.nvim/mark_annotations.json`
- Fallback: `vim.fn.stdpath("data")/marks/` for non-project files

## Dependencies

| Dependency | Status |
|------------|--------|
| Neovim 0.12+ | Required |
| snacks.nvim | Optional — picker and notifications |
| nvim-treesitter | Optional — reserved for future treesitter snap |
