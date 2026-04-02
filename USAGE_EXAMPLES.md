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

Now all files inside `~/Obsidian/MyVault/` will share marks and persist them to `~/Obsidian/MyVault/.nvim/sigils.json`.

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

Each directory gets its own independent mark storage at `.nvim/sigils.json`.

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
- Everything else falls back to current working directory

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
4. Otherwise, use current working directory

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

1. **Explicit roots**: Is the file inside any of the paths you declared? If yes, use the innermost matching root.
2. **Git root**: Is there a `.git/` directory in a parent directory? If yes, use that.
3. **Marker-based**: Scanning upward from the file's directory, does any parent contain `.obsidian`, `package.json`, etc.? If yes, use the first match found.
4. **Fallback**: Use the current working directory (`vim.fn.getcwd()`).

Persistence always uses `<detected_root>/.nvim/sigils.json`.

## Switching Between Projects

When you navigate between files from different projects:

- **Different explicit roots**: Saves old project's state, loads new project's state
- **Git repo to explicit root**: Same as above
- **Between marker-detected roots**: Same as above

The plugin automatically switches contexts and persists marks for each project independently.

## Custom Persistence Path

If you want sigils stored elsewhere (e.g., in a dotfiles directory):

```lua
require('sigils').setup({
  persist = {
    path = os.getenv('HOME') .. '/.config/sigils.json',  -- All projects share one file
  },
  project_roots = {
    explicit = {
      os.getenv('HOME') .. '/Vault',
    },
  },
})
```

When `persist.path` is set, it takes precedence over the default `<root>/.nvim/sigils.json` location.
