sigials.nvim — V2 Architecture Spec (The "Golem" Update)

    A radically minimal, zero-dependency Neovim 0.12 plugin that weaponizes native marks into a persistent, multi-dimensional project navigation system.

The V2 Philosophy

    Semantic Overriding: Do not invent new keymaps when native ones already exist in muscle memory. Hijack the native jump (') and route it intelligently.

    The "Golem" State: Native global marks (A-Z) are fragile. sigials.nvim backs them up to a project-scoped JSON file, making them indestructible across sessions.

    Dual-Layer Navigation: * a-z (Local): Volatile, buffer-specific, natively handled by Neovim.

        A-Z (Global): Persistent, project-scoped, annotated, handled by sigials.

Core Architecture Updates

1. The JSON Golem (State Persistence)

Global marks (A-Z) are no longer tied to Neovim's volatile shada file.

    Storage: Extracted to <project_git_root>/.nvim/sigials.json.

    The Re-Animator: On VimEnter or project load, the plugin reads sigials.json. If shada has lost the mark, sigials forcefully restores the file path and line number to the Neovim API.

    Schema Upgrade:
    JSON

    {
      "A": { "file": "src/main.rs", "line": 42, "note": "Main Loop", "symbol": "fn run()" },
      "B": { "file": "lua/clay/init.lua", "line": 12, "note": "Router setup", "symbol": null }
    }

2. Aerial.nvim Integration (Semantic Snapping)

Replaces the raw vim.treesitter dependency with aerial.nvim for vastly superior, language-agnostic symbol awareness.

    Auto-Context: When setting a mark (e.g., <leader>ma), the plugin queries aerial for the current enclosing symbol (Function, Class, Method).

    Smart Annotations: If you set a mark without manually typing a note, it automatically defaults to the Aerial symbol name (e.g., "Attached to: fn handle_request").

3. Stale Mark "Ghosting" & Re-baking

Since Neovim marks track exact lines, deleting text can break global marks.

    Detection: When jumping to an A-Z mark, sigials verifies the line content against the stored JSON state.

    Ghosting: If the line content diverges drastically, the mark is flagged as [Stale] in the snacks.picker.

    Re-baking: Jumping to a stale mark drops you at the file and triggers a snacks.notify prompt: "Mark 'A' is stale. Press <leader>ms to re-bake at current cursor."
