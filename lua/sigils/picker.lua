local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

--- Build picker items from marks
---@param opts { scope: string, bufnr?: integer, project_root?: string }
---@return table[] items
function M.build_items(opts)
  local scope = opts.scope or 'buffer'
  local items = {}

  local buffers = {}
  if scope == 'buffer' then
    buffers = { opts.bufnr or vim.api.nvim_get_current_buf() }
  elseif scope == 'project' then
    local root = opts.project_root or util.git_root(0)
    if root then
      for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) then
          local name = vim.api.nvim_buf_get_name(bufnr)
          if name:sub(1, #root) == root then
            table.insert(buffers, bufnr)
          end
        end
      end
    end
  elseif scope == 'all' then
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        table.insert(buffers, bufnr)
      end
    end
  end

  for _, bufnr in ipairs(buffers) do
    local marks = state.get_marks(bufnr)
    local buf_name = vim.api.nvim_buf_get_name(bufnr)
    local line_count = vim.api.nvim_buf_line_count(bufnr)

    for char, data in pairs(marks) do
      if util.is_letter(char) then
        local line_text = ''
        if data.line >= 1 and data.line <= line_count then
          local lines = vim.api.nvim_buf_get_lines(bufnr, data.line - 1, data.line, false)
          line_text = lines[1] or ''
        end

        local annotation = state.get_annotation(char, bufnr)

        table.insert(items, {
          mark = char,
          line = data.line,
          col = data.col,
          file = buf_name,
          bufnr = bufnr,
          text = line_text,
          annotation = annotation,
          stale = false,
        })
      end
    end
  end

  -- Add golem marks (A-Z) from persisted state
  local all_golems = state.get_all_golems()
  local root = state.get_project_root()

  for char, golem in pairs(all_golems) do
    local abs_path = root and (root .. '/' .. golem.file) or golem.file
    local golem_bufnr = nil
    local line_text = ''
    local stale = false

    -- Check if file is loaded in a buffer
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.api.nvim_buf_get_name(b) == abs_path then
        golem_bufnr = b
        break
      end
    end

    if golem_bufnr then
      local lc = vim.api.nvim_buf_line_count(golem_bufnr)
      if golem.line >= 1 and golem.line <= lc then
        local lines = vim.api.nvim_buf_get_lines(golem_bufnr, golem.line - 1, golem.line, false)
        line_text = lines[1] or ''
      end
      -- Stale detection using stored content
      if golem.content and line_text ~= golem.content then
        stale = true
      end
    end

    table.insert(items, {
      mark = char,
      line = golem.line,
      col = 0,
      file = golem.file, -- relative path
      bufnr = golem_bufnr,
      text = line_text,
      annotation = golem.note,
      stale = stale,
      is_golem = true,
      original_content = golem.content,
    })
  end

  table.sort(items, function(a, b)
    if a.file ~= b.file then return a.file < b.file end
    return a.line < b.line
  end)

  return items
end

--- Open snacks.picker with marks
---@param opts { scope?: string }
function M.marks(opts)
  opts = opts or {}
  local has_snacks, Snacks = pcall(require, 'snacks')
  if not has_snacks then
    vim.notify('marks.nvim: snacks.nvim required for picker', vim.log.levels.WARN)
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local items = M.build_items({
    scope = opts.scope or 'all',
    bufnr = bufnr,
  })

  local entries = {}
  for _, item in ipairs(items) do
    local stale_suffix = item.stale and ' [stale]' or ''
    local display = string.format('[%s] %s:%d%s', item.mark, item.file, item.line, stale_suffix)
    if item.text ~= '' then
      display = display .. '  | ' .. vim.trim(item.text)
    end
    if item.annotation then
      display = display .. '  | "' .. item.annotation .. '"'
    end
    table.insert(entries, {
      text = display,
      file = item.file,
      pos = { item.line, item.col },
      item = item,
    })
  end

  Snacks.picker({
    title = 'Marks',
    items = entries,
    format = function(item)
      return { { item.text } }
    end,
    confirm = function(picker, item)
      picker:close()
      if item and item.item then
        local m = item.item
        if m.bufnr and vim.api.nvim_buf_is_valid(m.bufnr) then
          vim.api.nvim_set_current_buf(m.bufnr)
        else
          vim.cmd('edit ' .. vim.fn.fnameescape(m.file))
        end
        vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      end
    end,
    actions = {
      delete_mark = function(picker, item)
        if item and item.item then
          local m = item.item
          if util.is_lower(m.mark) or util.is_upper(m.mark) then
            vim.fn.setpos("'" .. m.mark, {0, 0, 0, 0})
            if util.is_upper(m.mark) then
              state.delete_golem(m.mark)
              state.save()
            end
          end
          if m.bufnr then state.invalidate(m.bufnr) end
          picker:close()
          M.marks(opts)
        end
      end,
      edit_annotation = function(picker, item)
        if item and item.item then
          local m = item.item
          picker:close()
          vim.ui.input({ prompt = 'Annotation for mark ' .. m.mark .. ': ' }, function(text)
            if text then
              state.set_annotation(m.mark, m.bufnr, text)
              state.save()
            end
          end)
        end
      end,
    },
    win = {
      input = {
        keys = {
          ['<C-x>'] = { 'delete_mark', mode = { 'n', 'i' } },
          ['<C-e>'] = { 'edit_annotation', mode = { 'n', 'i' } },
        },
      },
    },
  })
end

return M
