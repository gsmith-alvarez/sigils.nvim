# Workflow: Documenting a New Module

Use this workflow whenever you add a new file or perform a major refactor of an existing one to ensure it meets the "God-Tier" standard.

---

## Step 1: Domain & Lifecycle Analysis
1.  Identify the file's primary domain (Core, UI, LSP, Workflow, etc.).
2.  Locate where it is loaded in the [init.lua](../init.lua) boot sequence.
3.  Determine any "Phased" dependencies (e.g., must load after `mini.deps`).

## Step 2: Apply Standard Header
Every file must start with the following template:

```lua
-- [[ DOMAIN: lua/path/to/file.lua ]]
-- =============================================================================
-- Purpose: [Main goal]
-- Domain:  [Internal Category]
--
-- Architecture: [Explanation of how it connects to the system]
-- Philosophy: [Reasoning for design choices]
--
-- Maintenance:
-- 1. [Common update task]
-- =============================================================================
```

## Step 3: Implement Visual Grouping
1.  Wrap the main setup logic in a `M.setup()` or similar structure.
2.  Use ASCII bars (`-- ====` and `-- ----`) to group related configuration (e.g., grouping all buffer-local keymaps vs global settings).

## Step 4: Add "The Rationale"
1.  For every significant option or map, add a comment explaining the **WHY**.
2.  Instead of `-- set mouse to a`, use `-- WHY: Full mouse support for scrolling and interaction`.

## Step 5: Update the Inventory
1.  Add the new file to [docs/CONFIG_MAP.md](../docs/CONFIG_MAP.md).
2.  Mark it as `[x]` to indicate that documentation is complete.
