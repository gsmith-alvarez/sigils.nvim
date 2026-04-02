local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

local config = {}

---@param cfg table
function M.setup(cfg)
  config = cfg
end

local function sorted_buffer_marks(bufnr, descending)
  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)
  local sorted = {}
  for char, data in pairs(marks) do
    if util.is_letter(char) then
      table.insert(sorted, { line = data.line, col = data.col })
    end
  end
  table.sort(sorted, function(a, b)
    if descending then
      return a.line > b.line
    end
    return a.line < b.line
  end)
  return sorted
end

local function loaded_marked_buffers()
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= '' and #sorted_buffer_marks(b, false) > 0 then
        table.insert(out, b)
      end
    end
  end
  table.sort(out, function(a, b) return a < b end)
  return out
end

local function next_marked_buffer(cur_buf, step)
  local buffers = loaded_marked_buffers()
  if #buffers == 0 then
    return nil
  end

  local idx = nil
  for i, b in ipairs(buffers) do
    if b == cur_buf then
      idx = i
      break
    end
  end
  if not idx then
    return buffers[1]
  end

  local i = idx + step
  if i > #buffers then
    if not config.cyclic then
      return nil
    end
    i = 1
  elseif i < 1 then
    if not config.cyclic then
      return nil
    end
    i = #buffers
  end
  return buffers[i]
end

--- Jump to next mark below cursor, then across loaded marked buffers
---@param bufnr integer
function M.next(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  local sorted = sorted_buffer_marks(bufnr, false)

  for _, m in ipairs(sorted) do
    if m.line > cur_line then
      vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      return
    end
  end

  local target_buf = next_marked_buffer(bufnr, 1)
  if target_buf and target_buf ~= bufnr then
    vim.api.nvim_set_current_buf(target_buf)
    local target_marks = sorted_buffer_marks(target_buf, false)
    if #target_marks > 0 then
      vim.api.nvim_win_set_cursor(0, { target_marks[1].line, target_marks[1].col })
    end
    return
  end

  if config.cyclic and #sorted > 0 then
    vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
  end
end

--- Jump to previous mark above cursor, then across loaded marked buffers
---@param bufnr integer
function M.prev(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_line = cursor[1]

  local sorted = sorted_buffer_marks(bufnr, true)

  for _, m in ipairs(sorted) do
    if m.line < cur_line then
      vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      return
    end
  end

  local target_buf = next_marked_buffer(bufnr, -1)
  if target_buf and target_buf ~= bufnr then
    vim.api.nvim_set_current_buf(target_buf)
    local target_marks = sorted_buffer_marks(target_buf, true)
    if #target_marks > 0 then
      vim.api.nvim_win_set_cursor(0, { target_marks[1].line, target_marks[1].col })
    end
    return
  end

  if config.cyclic and #sorted > 0 then
    vim.api.nvim_win_set_cursor(0, { sorted[1].line, sorted[1].col })
  end
end

--- Jump to a local mark (a-z) in the current buffer only.
--- This intentionally never opens/switches buffers.
---@param char string
---@param bufnr integer
---@return boolean jumped
function M.jump_local(char, bufnr)
  if not util.is_lower(char) then
    return false
  end

  state.invalidate(bufnr)
  local marks = state.get_marks(bufnr)
  local mark = marks[char]
  if not mark then
    -- Fallback to native mark jump
    return false
  end

  vim.api.nvim_win_set_cursor(0, { mark.line, mark.col })
  return true
end

--- Smart jump to an A-Z mark via sigil state with stale detection
---@param char string A-Z mark character
---@param jump_type string|nil "'" or "`"
---@return { jumped: boolean, stale: boolean }
function M.smart_jump(char, jump_type)
  local sigil = state.get_sigil(char)
  if not sigil then
    -- Fallback to native mark jump
    local cmd = jump_type or "'"
    pcall(vim.cmd, "normal! " .. cmd .. char)
    return { jumped = true, stale = false }
  end

  local root = state.get_project_root()
  local abs_path = sigil.file
  if not vim.startswith(abs_path, '/') then
    abs_path = root and (root .. '/' .. abs_path) or abs_path
  end

  -- Open the file if not already current
  local cur_buf_name = vim.api.nvim_buf_get_name(0)
  if vim.fn.fnamemodify(cur_buf_name, ':p') ~= vim.fn.fnamemodify(abs_path, ':p') then
    vim.cmd('edit ' .. vim.fn.fnameescape(abs_path))
  end

  -- Jump to the line/col
  local bufnr = vim.api.nvim_get_current_buf()
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local target_line = math.min(sigil.line, line_count)
  local target_col = (jump_type == "`" and sigil.col) or 0
  
  if target_line >= 1 then
    vim.api.nvim_win_set_cursor(0, { target_line, target_col })
  end

  -- Check staleness
  local stale = false
  local healed = false
  if sigil.content then
    local current_content = util.get_line_content(bufnr, target_line)
    if current_content ~= sigil.content then
      stale = true
      
      -- Attempt fuzzy rebake if enabled
      local fr = config.fuzzy_rebake
      if fr and fr.enabled then
        local new_line = util.find_line_by_content(bufnr, sigil.content, target_line, fr.radius or 50)
        if new_line then
          target_line = new_line
          stale = false
          healed = true
          
          -- Update state and native mark
          sigil.line = new_line
          state.set_sigil(char, sigil)
          state.save()
          pcall(vim.fn.setpos, "'" .. char, { bufnr, new_line, 0, 0 })
        end
      end
    end
  end

  -- Re-jump to the (potentially healed) position
  vim.api.nvim_win_set_cursor(0, { target_line, target_col })

  return { jumped = true, stale = stale, healed = healed, line = target_line }
end

--- The core router for mark jumps. Returns a string for expr = true mappings.
--- This design aims to be "Minimum Viable Interception":
--- 1. For local marks (a-z), it returns native keys, preserving all Neovim behavior.
--- 2. For global marks (A-Z), it uses a smart jump to handle cross-file/persistence.
---@param jump_type string "'" or "`"
---@return string
function M.router(jump_type)
  local ok, char = pcall(vim.fn.getcharstr)
  if not ok or char == '\27' then return "" end

  local count = vim.v.count > 0 and vim.v.count or ""
  
  -- For A-Z, we use our smart logic (handles persistence, cross-file, stale detection)
  if util.is_upper(char) then
    -- We use <cmd> to avoid interrupting operator-pending mode for simple jumps,
    -- but note that cross-file motions (e.g. d'A) are limited by Neovim itself.
    return string.format("<cmd>lua require('sigils.nav').execute_smart_jump(%q, %q)<CR>", char, jump_type)
  end

  -- For local marks and builtins, transparently pass to native engine.
  -- This is 100% robust and preserves counts, operators, and motion types.
  return count .. jump_type .. char
end

--- Wrapper for smart_jump that handles notifications and state updates.
---@param char string
---@param jump_type string
function M.execute_smart_jump(char, jump_type)
  local result
  if util.is_upper(char) then
    result = M.smart_jump(char, jump_type)
    if result.healed and config.fuzzy_rebake and config.fuzzy_rebake.notify then
      vim.notify("Sigil '" .. char .. "' was stale, but healed to line " .. result.line .. ".", vim.log.levels.INFO, { title = "Sigils" })
    elseif result.stale then
      vim.notify("Sigil '" .. char .. "' is stale. Use rebake to update.", vim.log.levels.WARN, { title = "Sigils" })
    end
  else
    local bufnr = vim.api.nvim_get_current_buf()
    local success = M.jump_local(char, bufnr)
    if not success then
      -- Final fallback if state diverged
      vim.cmd("normal! " .. jump_type .. char)
    end
  end
end

return M
