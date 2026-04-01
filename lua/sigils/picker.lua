local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

local function is_sigil_item(item)
  return item and item.is_sigil == true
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

local function item_display_path(item)
  if item.kind == 'pinned' then
    local root = state.get_project_root()
    if root then
      local rel = util.relative_path(item.abs_file or item.file, root)
      if rel and rel ~= '' then
        return rel
      end
    end
    return item.file
  end

  if is_sigil_item(item) then
    return item.file
  end

  local root = state.get_project_root()
  if root and item.file and item.file ~= '' then
    local abs = item.abs_file or vim.fn.fnamemodify(item.file, ':p')
    local rel = util.relative_path(abs, root)
    if rel and rel ~= '' then
      return rel
    end
  end

  return item.file
end

local function split_path(path)
  local normalized = (path or ''):gsub('\\', '/')
  local dir = vim.fn.fnamemodify(normalized, ':h')
  local file = vim.fn.fnamemodify(normalized, ':t')

  if dir == '.' or dir == '' then
    dir = '/'
  end
  if file == '' then
    file = normalized
  end

  return dir, file
end

local truncate_text

local function middle_column(item, max_chars)
  local chunks = {}
  local used = 0
  max_chars = max_chars or 44

  local function append_text(text, hl)
    local remaining = max_chars - used
    if remaining <= 0 then
      return
    end
    local value = truncate_text(text, remaining)
    if value == '' then
      return
    end
    table.insert(chunks, { text = value, hl = hl or 'Comment' })
    used = used + vim.fn.strchars(value)
  end

  if item.annotation and item.annotation ~= '' then
    append_text('✎ ' .. item.annotation, 'String')
  end

  local secondary = nil
  local secondary_hl = 'Comment'
  if item.symbol and item.symbol ~= '' then
    secondary = 'ƒ ' .. item.symbol
    secondary_hl = 'Function'
  elseif item.text and item.text ~= '' then
    secondary = vim.trim(item.text)
    secondary_hl = 'Comment'
  end

  if secondary and used < max_chars then
    if used > 0 then
      append_text('  ', 'Comment')
    end
    append_text(secondary, secondary_hl)
  end

  if used == 0 then
    append_text('—', 'Comment')
  end

  return chunks, used
end

function truncate_text(text, max_chars)
  if not text or text == '' then
    return ''
  end
  if vim.fn.strchars(text) <= max_chars then
    return text
  end
  return vim.fn.strcharpart(text, 0, math.max(0, max_chars - 1)) .. '…'
end

local function compact_path(path, max_chars)
  if not path or path == '' then
    return ''
  end

  local p = path:gsub('\\', '/')
  local home = vim.loop.os_homedir()
  if home and home ~= '' then
    local home_norm = home:gsub('\\', '/')
    if p:sub(1, #home_norm) == home_norm then
      p = '~' .. p:sub(#home_norm + 1)
    end
  end

  local len = vim.fn.strchars(p)
  if len <= max_chars then
    return p
  end

  local keep_left = math.max(8, math.floor((max_chars - 1) * 0.5))
  local keep_right = math.max(8, max_chars - keep_left - 1)
  local left = vim.fn.strcharpart(p, 0, keep_left)
  local right_start = math.max(0, len - keep_right)
  local right = vim.fn.strcharpart(p, right_start, keep_right)
  return left .. '…' .. right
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
      if util.is_lower(char) then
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
          abs_file = vim.fn.fnamemodify(buf_name, ':p'),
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
  local pinned = state.get_pinned_files()

  for char, sigil in pairs(all_sigils) do
    local abs_path = sigil.file
    if root and sigil.file and sigil.file:sub(1, 1) ~= '/' then
      abs_path = root .. '/' .. sigil.file
    end
    abs_path = vim.fn.fnamemodify(abs_path, ':p')
    local sigil_bufnr = nil
    local line_text = ''
    local stale = false

    -- Check if file is loaded in a buffer
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      local buf_name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(b), ':p')
      if vim.api.nvim_buf_is_loaded(b) and buf_name == abs_path then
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
      file = sigil.file,
      abs_file = abs_path,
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

  -- Add pinned file entries (collection manager view)
  local pinned_lookup = {}
  for _, p in ipairs(pinned) do
    pinned_lookup[p] = true
  end

  for _, path in ipairs(pinned) do
    local normalized = vim.fn.fnamemodify(path, ':p')
    local pbuf = nil
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.fn.fnamemodify(vim.api.nvim_buf_get_name(b), ':p') == normalized then
        pbuf = b
        break
      end
    end
    local label = root and util.relative_path(normalized, root) or normalized
    table.insert(items, {
      mark = '•',
      line = 1,
      col = 0,
      file = label,
      abs_file = normalized,
      bufnr = pbuf,
      text = '',
      annotation = nil,
      stale = false,
      is_sigil = false,
      kind = 'pinned',
      loaded = pbuf ~= nil,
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
  local middle_width = 48
  local grouped = {}
  for _, item in ipairs(items) do
    local display_path = item_display_path(item)
    local dir, file = split_path(display_path)
    grouped[dir] = grouped[dir] or {}
    grouped[dir][file] = grouped[dir][file] or {}
    table.insert(grouped[dir][file], item)
  end

  local dirs = vim.tbl_keys(grouped)
  table.sort(dirs)

  for _, dir in ipairs(dirs) do
    local dir_label = compact_path(dir, 68)
    table.insert(entries, {
      text = string.format('▸ %s', dir_label),
      is_header = true,
    })

    local files = vim.tbl_keys(grouped[dir])
    table.sort(files)
    for _, file in ipairs(files) do
      local file_label = compact_path(file, 42)
      table.insert(entries, {
        text = string.format('  • %s', file_label),
        is_header = true,
      })

      local file_items = grouped[dir][file]
      table.sort(file_items, function(a, b)
        if a.line ~= b.line then
          return a.line < b.line
        end
        return a.mark < b.mark
      end)

      for _, item in ipairs(file_items) do
        local icon = item.kind == 'pinned' and '★' or (is_sigil_item(item) and '◆' or '●')
        local mid_chunks, mid_used = middle_column(item, middle_width)
        local state_label = item.kind == 'pinned' and 'pinned' or (item.stale and 'stale' or (is_sigil_item(item) and 'sigil' or 'local'))

        table.insert(entries, {
          file = item.file,
          pos = { item.line, item.col },
          item = item,
          icon = icon,
          mid_chunks = mid_chunks,
          mid_used = mid_used,
          state_label = state_label,
        })
      end
    end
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
    format = function(entry)
      if entry.is_header then
        return { { entry.text, 'Directory' } }
      end
      if not entry.item then
        return { { entry.text } }
      end

      local is_sigil = is_sigil_item(entry.item)
      local is_stale = entry.item.stale == true
      local icon_hl = is_stale and 'DiagnosticWarn' or (is_sigil and 'DiagnosticInfo' or 'Comment')
      local state_hl = is_stale and 'DiagnosticWarn' or (is_sigil and 'DiagnosticInfo' or 'Comment')

      local formatted = {
        { '    ' },
        { (entry.icon or '•') .. ' ', icon_hl },
        { tostring(entry.item.mark), 'Identifier' },
        { '  ' },
      }

      local used = 0
      for _, chunk in ipairs(entry.mid_chunks or {}) do
        table.insert(formatted, { chunk.text, chunk.hl })
        used = used + vim.fn.strchars(chunk.text)
      end
      local pad = math.max(0, middle_width - used)
      if pad > 0 then
        table.insert(formatted, { string.rep(' ', pad), 'Comment' })
      end

      table.insert(formatted, { '  ' })
      table.insert(formatted, { string.format('L%-4d ', entry.item.line), 'LineNr' })
      table.insert(formatted, { entry.state_label or '', state_hl })

      return formatted
    end,
    confirm = function(picker, item)
      picker:close()
      if item and item.item then
        local m = item.item
        if m.bufnr and vim.api.nvim_buf_is_valid(m.bufnr) then
          vim.api.nvim_set_current_buf(m.bufnr)
        else
          local target = m.abs_file or m.file
          vim.cmd('edit ' .. vim.fn.fnameescape(target))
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
            if text ~= nil then
              local normalized = text
              if normalized == '' then
                normalized = nil
              end
              state.set_annotation(m.mark, m.bufnr, normalized)
              state.save()
              M.marks(opts)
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
