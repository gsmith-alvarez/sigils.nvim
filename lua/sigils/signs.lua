local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

local ns = vim.api.nvim_create_namespace('sigils_signs')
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
        -- Metadata for status column plugins
        sigil = char,
        sigil_type = util.is_upper(char) and 'sigil' or 'local',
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
    for bufnr, _ in pairs(attached_bufs) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        state.invalidate(bufnr)
        M.refresh(bufnr)
      end
    end
  else
    for bufnr, _ in pairs(attached_bufs) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
      end
    end
  end
end

return M
