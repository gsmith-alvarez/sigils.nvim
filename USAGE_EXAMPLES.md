# Project Roots Usage Examples

This document demonstrates the new `project_roots` configuration for managing sigils in non-git projects.

## Scenario 1: Obsidian Vault (Explicit Root)

If you have an Obsidian vault without git initialization:

```lua
require('sigils').setup({
  project_roots = {
    explicit = {
      os.getenv('HOME') .. '/Obsidian/MyVault',
    },
  },
})
```

Now all files inside `~/Obsidian/MyVault/` share marks for that root. Persistence uses the same single JSON file as the rest of Neovim (default `vim.fn.stdpath('state') .. '/sigils.json'`), with each project root as a top-level key — not a separate file under the vault. See README “Storage”.

## Scenario 2: Multiple Knowledge Bases

If you maintain multiple vaults/projects:

```lua
require('sigils').setup({
  project_roots = {
    explicit = {
      os.getenv('HOME') .. '/Obsidian/Work',
      os.getenv('HOME') .. '/Obsidian/Personal',
      os.getenv('HOME') .. '/Projects/Website',
    },
  },
})
```

Each directory is its own project root; its sigils are stored under that root’s key in the shared `sigils.json` file (same layout as the default state path).

## Scenario 3: Auto-Detection with Markers

If you want sigils to automatically detect Obsidian vaults by looking for `.obsidian` directories:

```lua
require('sigils').setup({
  project_roots = {
    markers = { '.obsidian' },
  },
})
```

Now any file opened from a directory containing `.obsidian/` will use that directory as its project root. This works for any number of vaults discovered in your file system.

## Scenario 4: Hybrid Approach

Combine explicit roots (high priority) with marker-based detection (for flexibility):

```lua
require('sigils').setup({
  project_roots = {
    explicit = {
      os.getenv('HOME') .. '/MainVault',  -- Always use this as the explicit root
    },
    markers = {
      '.obsidian',      -- Also detect other Obsidian vaults
      'package.json',   -- And Node.js projects
      'pyproject.toml', -- And Python projects
    },
  },
})
```

**Behavior:**
- Files under `~/MainVault/` always use `~/MainVault` as root
- Files with a `.obsidian/` ancestor use that as root
- Files with `package.json` or `pyproject.toml` use those directories as roots
- Everything else: see “How Root Detection Works” for fallback behavior

## Scenario 5: Git + Non-Git Mixed Workflow

If you work with both git repos and non-git projects:

```lua
require('sigils').setup({
  project_roots = {
    explicit = {
      os.getenv('HOME') .. '/Documents/Vault',
    },
    markers = {
      '.obsidian',
      'package.json',
    },
  },
})
```

**Detection order:**
1. Is the file under `~/Documents/Vault`? → Use that
2. Is there a `.git/` ancestor? → Use that (git root takes priority after explicit)
3. Is there a `.obsidian/` or `package.json` ancestor? → Use that
4. Otherwise: no new root is detected for that buffer (initial `setup()` still seeds the session from `vim.fn.getcwd()` when nothing else matches; afterward, buffers with no match keep the previous active root until you visit a buffer inside a known root)

## Scenario 6: Custom Project Marker

If you use a custom project convention (e.g., `.myproject` file):

```lua
require('sigils').setup({
  project_roots = {
    markers = {
      '.myproject',
      '.obsidian',
      'package.json',
    },
  },
})
```

Now directories containing `.myproject` will be recognized as project roots.

## How Root Detection Works

When you open a file, sigils checks in this order:

1. **Explicit roots**: Is the file’s path under any entry in `project_roots.explicit`? The **first** matching entry in config order wins (prefix match). If two explicit paths overlap, list the **more specific** path earlier so it is checked first.
2. **Git root**: Is there a `.git/` directory in a parent directory? If yes, use that.
3. **Marker-based**: Walk upward from the file’s directory toward the filesystem root. At each directory, markers are checked in **`markers` array order**; the first marker that exists (file or directory) at that level makes that directory the root — i.e. the nearest ancestor where some marker matches, with ties broken by marker list order.
4. **Fallback**: If nothing matches, `setup()` still picks an initial root using `detect_project_root(0)` or `vim.fn.getcwd()`. On later `BufEnter`, a buffer with no match does **not** switch the active root to cwd; the previous root stays active until you enter a buffer inside a detected root.

**Persistence:** one JSON file for the whole editor (default `vim.fn.stdpath('state') .. '/sigils.json'`). Each detected root has its own object inside that file; changing buffer roots loads the slice for the new root. Optional `persist.path` only changes the path to that same file (see “Custom Persistence Path”).

## Switching Between Projects

When you navigate between files from different projects:

- **Different explicit roots**: Saves old project's state, loads new project's state
- **Git repo to explicit root**: Same as above
- **Between marker-detected roots**: Same as above

The plugin automatically switches contexts and persists marks for each project independently.

## Custom Persistence Path

The default store is already a **single** file with one JSON object per project root. Set `persist.path` when you want that same keyed-by-root file somewhere else (e.g. synced dotfiles), not to get “one file for all projects” — that is always the model.

```lua
require('sigils').setup({
  persist = {
    path = os.getenv('HOME') .. '/.config/sigils/sigils.json',
  },
  project_roots = {
    explicit = {
      os.getenv('HOME') .. '/Vault',
    },
  },
})
```

`persist.path` replaces the default `stdpath('state')/sigils.json` location only; the on-disk format is unchanged (top-level keys are absolute project roots).
