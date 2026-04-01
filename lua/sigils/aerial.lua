local M = {}

--- Check if aerial.nvim is available
---@return boolean
function M.is_available()
  local ok = pcall(require, 'aerial')
  return ok
end

--- Get the enclosing symbol at a given line in a buffer
---@param bufnr integer
---@param line integer 1-indexed line number
---@return string|nil symbol name
function M.get_symbol(bufnr, line)
  local ok, aerial = pcall(require, 'aerial')
  if not ok then return nil end

  local ok2, location = pcall(aerial.get_location, { exact = false })
  if not ok2 or not location or #location == 0 then return nil end

  -- Return the innermost (last) symbol name
  return location[#location].name
end

--- Inject virtual text overlays into aerial sidebar windows
--- Shows [A] annotation next to lines containing marked symbols
---@param state_mod table the sigils.state module
function M.overlay_marks(state_mod)
  if not M.is_available() then return end

  local ns = vim.api.nvim_create_namespace('sigils_aerial')
  local golems = state_mod.get_all_golems()

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local ft = vim.bo[buf].filetype
    if ft == 'aerial' then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

      local line_count = vim.api.nvim_buf_line_count(buf)
      for i = 0, line_count - 1 do
        local line_text = (vim.api.nvim_buf_get_lines(buf, i, i + 1, false)[1] or '')
        for char, golem in pairs(golems) do
          if golem.symbol and line_text:match(vim.pesc(golem.symbol)) then
            local display = '[' .. char .. '] ' .. (golem.note or golem.symbol)
            pcall(vim.api.nvim_buf_set_extmark, buf, ns, i, 0, {
              virt_text = { { display, 'MarkSignUpperHL' } },
              virt_text_pos = 'eol',
            })
          end
        end
      end
    end
  end
end

return M
