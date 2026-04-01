local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

local function is_sigil_item(item)
  return item and item.is_sigil == true
end

local function build_badges(item)
  local badges = {}

  if is_sigil_item(item) then
    table.insert(badges, 'sigil')
    if item.loaded then
      table.insert(badges, 'loaded')
    end
    if item.stale then
      table.insert(badges, 'stale')
    end
    if item.symbol and item.symbol ~= '' then
      table.insert(badges, 'symbol:' .. item.symbol)
    end
  else
    table.insert(badges, 'local')
  end

  if item.annotation and item.annotation ~= '' then
    table.insert(badges, 'note')
  end

  return badges
end

local function format_entry(item)
  local badges = build_badges(item)
  local badge_text = ''
  if #badges > 0 then
    badge_text = ' [' .. table.concat(badges, ' · ') .. ']'
  end

  local display = string.format('[%s]%s %s:%d', item.mark, badge_text, item.file, item.line)
  if item.text ~= '' then
    display = display .. '  | ' .. vim.trim(item.text)
  end
  if item.annotation then
    display = display .. '  | "' .. item.annotation .. '"'
  end

  return display
end

local function count_items(items)
  local counts = {
    total = 0,
    local_marks = 0,
    sigils = 0,
    stale = 0,
  }

  for _, item in ipairs(items) do
    counts.total = counts.total + 1
    if is_sigil_item(item) then
      counts.sigils = counts.sigils + 1
      if item.stale then
        counts.stale = counts.stale + 1
      end
    else
      counts.local_marks = counts.local_marks + 1
    end
  end

  return counts
end

local function item_label(item)
  if is_sigil_item(item) then
    return 'sigil'
  end
  return 'mark'
end

local function delete_item(item)
  if not item or not util.is_letter(item.mark) then
    return
  end

  if util.is_upper(item.mark) then
    pcall(vim.fn.setpos, "'" .. item.mark, { 0, 0, 0, 0 })
    state.delete_sigil(item.mark)
    state.save()
  else
    pcall(vim.cmd, 'delmarks ' .. item.mark)
  end

  if item.bufnr then
    state.invalidate(item.bufnr)
  end
end

local function rebake_item(item)
  if not item or not is_sigil_item(item) then
    vim.notify('Rebake only applies to uppercase sigils', vim.log.levels.WARN)
    return
  end

  local bufnr = item.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    vim.cmd('edit ' .. vim.fn.fnameescape(item.file))
    bufnr = vim.api.nvim_get_current_buf()
  end

  if not vim.api.nvim_buf_is_valid(bufnr) then
    vim.notify('Unable to rebake sigil `' .. item.mark .. '`', vim.log.levels.ERROR)
    return
  end

  local line = math.max(1, item.line)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  vim.cmd('normal! m' .. item.mark)
  state.update_sigil_from_mark(item.mark, bufnr)
  state.save()
  state.invalidate(bufnr)
end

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
      local normalized_root = vim.fn.fnamemodify(root, ':p')
      for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) then
          local name = vim.api.nvim_buf_get_name(bufnr)
          local normalized_name = vim.fn.fnamemodify(name, ':p')
          if normalized_name:sub(1, #normalized_root) == normalized_root then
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
          is_sigil = false,
          kind = 'local',
          loaded = true,
        })
      end
    end
  end

  -- Add sigil marks (A-Z) from persisted state
  local all_sigils = state.get_all_sigils()
  local root = state.get_project_root()

  for char, sigil in pairs(all_sigils) do
    local abs_path = root and (root .. '/' .. sigil.file) or sigil.file
    local sigil_bufnr = nil
    local line_text = ''
    local stale = false

    -- Check if file is loaded in a buffer
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.api.nvim_buf_get_name(b) == abs_path then
        sigil_bufnr = b
        break
      end
    end

    if sigil_bufnr then
      local lc = vim.api.nvim_buf_line_count(sigil_bufnr)
      if sigil.line >= 1 and sigil.line <= lc then
        local lines = vim.api.nvim_buf_get_lines(sigil_bufnr, sigil.line - 1, sigil.line, false)
        line_text = lines[1] or ''
      end
      -- Stale detection using stored content
      if sigil.content and line_text ~= sigil.content then
        stale = true
      end
    end

    table.insert(items, {
      mark = char,
      line = sigil.line,
      col = 0,
      file = sigil.file, -- relative path
      bufnr = sigil_bufnr,
      text = line_text,
      annotation = sigil.note,
      stale = stale,
      is_sigil = true,
      kind = 'sigil',
      loaded = sigil_bufnr ~= nil,
      symbol = sigil.symbol,
      original_content = sigil.content,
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
    vim.notify('sigils.nvim: snacks.nvim required for picker', vim.log.levels.WARN)
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local items = M.build_items({
    scope = opts.scope or 'all',
    bufnr = bufnr,
  })
  local counts = count_items(items)

  local entries = {}
  for _, item in ipairs(items) do
    table.insert(entries, {
      text = format_entry(item),
      file = item.file,
      pos = { item.line, item.col },
      item = item,
    })
  end

  Snacks.picker({
    title = string.format(
      'Marks (%d total · %d local · %d sigils · %d stale)',
      counts.total,
      counts.local_marks,
      counts.sigils,
      counts.stale
    ),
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
          delete_item(item.item)
          picker:close()
          M.marks(opts)
        end
      end,
      rebake_mark = function(picker, item)
        if item and item.item then
          rebake_item(item.item)
          picker:close()
          M.marks(opts)
        end
      end,
      edit_annotation = function(picker, item)
        if item and item.item then
          local m = item.item
          picker:close()
          vim.ui.input({ prompt = 'Annotation for ' .. item_label(m) .. ' ' .. m.mark .. ': ' }, function(text)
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
          ['<C-r>'] = { 'rebake_mark', mode = { 'n', 'i' } },
        },
      },
    },
  })
end

return M
