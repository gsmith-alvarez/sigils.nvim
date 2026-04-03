local state = require('sigils.state')
local util = require('sigils.util')

local M = {}

local config = {
  backend = 'snacks',
  default_scope = 'all',
  group_by = 'path',
  sort_by = 'position',
  show_stale = true,
  show_annotations = true,
  max_path_length = 42,
  max_text_length = 48,
  keymaps = {
    delete = '<C-x>',
    rebake = '<C-r>',
    annotate = '<C-e>',
  },
}

local backends = {}

---@param cfg table
function M.setup(cfg)
  config = vim.tbl_deep_extend('force', config, cfg or {})
end

--- Register a custom picker backend
---@param name string
---@param backend table
function M.register_backend(name, backend)
  backends[name] = backend
end

local function is_sigil_item(item)
  return item and item.is_sigil == true
end

--- Get raw mark data for any scope
---@param opts? { scope?: string, bufnr?: integer, include_local?: boolean, include_sigils?: boolean, project_root?: string }
---@return table[] items
function M.get_items(opts)
  opts = opts or {}
  local scope = opts.scope or config.default_scope
  local include_local = opts.include_local ~= false
  local include_sigils = opts.include_sigils ~= false
  local items = {}

  local buffers = {}
  if scope == 'buffer' then
    buffers = { opts.bufnr or vim.api.nvim_get_current_buf() }
  elseif scope == 'project' then
    local root = opts.project_root or state.get_project_root() or util.git_root(0)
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

  if include_local then
    -- Get init module for project root detection (may not be loaded in tests)
    local sigils_init = nil
    pcall(function() sigils_init = require('sigils') end)
    
    for _, bufnr in ipairs(buffers) do
      local marks = state.get_marks(bufnr)
      local buf_name = vim.api.nvim_buf_get_name(bufnr)
      local line_count = vim.api.nvim_buf_line_count(bufnr)
      
      -- Detect the actual project root for this buffer
      local buf_root = nil
      if sigils_init and sigils_init.detect_buffer_root then
        buf_root = sigils_init.detect_buffer_root(bufnr)
      end
      -- Fallback to git root if init module not available
      if not buf_root then
        buf_root = util.git_root(bufnr)
      end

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
            project_root = buf_root,
          })
        end
      end
    end
  end

  -- Add sigil marks (A-Z) from persisted state
  if include_sigils then
    local roots = (scope == 'all') and state.get_all_project_roots() or { state.get_project_root() }
    
    for _, root in ipairs(roots) do
      if root then
        local all_sigils = state.get_all_sigils(root)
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
            project_root = root,
          })
        end
      end
    end
  end

  if config.sort_by == 'position' then
    table.sort(items, function(a, b)
      if a.file ~= b.file then return a.file < b.file end
      return a.line < b.line
    end)
  elseif config.sort_by == 'alpha' then
    table.sort(items, function(a, b)
      return a.mark < b.mark
    end)
  elseif config.sort_by == 'kind' then
    table.sort(items, function(a, b)
      if a.kind ~= b.kind then return a.kind < b.kind end
      return a.mark < b.mark
    end)
  end

  return items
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
  max_chars = max_chars or config.max_text_length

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

  if config.show_annotations and item.annotation and item.annotation ~= '' then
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
    -- Delete from the correct project context
    state.delete_sigil(item.mark, item.project_root)
    state.save_now(nil, item.project_root)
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
  local ok, root = state.update_sigil_from_mark(item.mark, bufnr)
  if ok and root then
    state.save_now(nil, root)
  end
  state.invalidate(bufnr)
end

-- === Backends ===

backends.snacks = {
  open = function(opts)
    local has_snacks, Snacks = pcall(require, 'snacks')
    if not has_snacks then
      vim.notify('sigils.nvim: snacks.nvim required for snacks backend', vim.log.levels.WARN)
      return
    end

    local items = opts.items
    local counts = count_items(items)

    -- Detect if multiple projects are present
    local projects = {}
    for _, item in ipairs(items) do
      if item.project_root then
        projects[item.project_root] = true
      end
    end
    local multi_project = vim.tbl_count(projects) > 1

    local entries = {}
    -- Reduce middle column width when in multi-project mode to account for extra indentation
    -- Multi-project adds ~8 chars of indent (project header + path header + file header + item)
    local middle_width = multi_project 
      and math.max(24, config.max_text_length - 8) 
      or config.max_text_length
    
    local function process_items(subset, level)
      local indent = string.rep('  ', level or 0)
      local grouped = {}
      
      if config.group_by ~= 'none' then
        for _, item in ipairs(subset) do
          local display_path = item_display_path(item)
          local dir, file = split_path(display_path)
          
          if config.group_by == 'path' then
            grouped[dir] = grouped[dir] or {}
            grouped[dir][file] = grouped[dir][file] or {}
            table.insert(grouped[dir][file], item)
          else -- file
            grouped[file] = grouped[file] or {}
            table.insert(grouped[file], item)
          end
        end

        local keys = vim.tbl_keys(grouped)
        table.sort(keys)

        for _, key in ipairs(keys) do
          local key_label = compact_path(key, config.max_path_length + 20)
          table.insert(entries, {
            text = string.format('%s▸ %s', indent, key_label),
            is_header = true,
          })

          if config.group_by == 'path' then
            local files = vim.tbl_keys(grouped[key])
            table.sort(files)
            for _, file in ipairs(files) do
              local file_label = compact_path(file, config.max_path_length)
              table.insert(entries, {
                text = string.format('%s  • %s', indent, file_label),
                is_header = true,
              })
              for _, item in ipairs(grouped[key][file]) do
                table.insert(entries, { item = item, indent = indent .. '    ' })
              end
            end
          else -- file
            for _, item in ipairs(grouped[key]) do
              table.insert(entries, { item = item, indent = indent .. '  ' })
            end
          end
        end
      else
        for _, item in ipairs(subset) do
          table.insert(entries, { item = item, indent = indent })
        end
      end
    end

    if multi_project then
      local by_project = {}
      for _, item in ipairs(items) do
        local root = item.project_root or 'Unknown'
        by_project[root] = by_project[root] or {}
        table.insert(by_project[root], item)
      end
      
      local roots = vim.tbl_keys(by_project)
      table.sort(roots)
      for _, root in ipairs(roots) do
        local project_name = vim.fn.fnamemodify(root, ':t')
        if project_name == '' then project_name = root end
        table.insert(entries, {
          text = string.format('󱉭 Project: %s', project_name),
          is_header = true,
          hl = 'Title',
        })
        process_items(by_project[root], 1)
      end
    else
      process_items(items, 0)
    end

    local final_entries = {}
    for _, entry in ipairs(entries) do
      local d = entry.item
      local raw_text = entry.text
      if not raw_text and d then
        raw_text = d.text or d.annotation or d.mark
      end
      local text = tostring(raw_text or " ")
      if text == "" then text = " " end
      
      -- Fully isolated entry for Snacks
      local safe = {
        text = text,
        word = text,
        is_header = not not entry.is_header,
        selectable = not entry.is_header,
        indent = tostring(entry.indent or ""),
        hl = entry.hl,
        -- Put sigil data at top level too to help matcher
        mark = d and tostring(d.mark or "") or "",
        annotation = d and tostring(d.annotation or "") or "",
        symbol = d and tostring(d.symbol or "") or "",
        stale = d and d.stale or false,
        line = d and d.line or 0,
        col = d and d.col or 0,
        bufnr = d and d.bufnr,
        sigil_data = d, 
      }
      
      if d then
        safe.file = tostring(d.abs_file or d.file or "")
        safe.path = safe.file
        safe.pos = { tonumber(d.line) or 1, tonumber(d.col) or 0 }
        
        -- Use the formatted search string for Snacks matching
        safe.text = string.format("[%s] %s %s %s", safe.mark, text, safe.file, safe.annotation)
        safe.search = safe.text
        
        safe.icon = is_sigil_item(d) and '◆' or '●'
        local mid_chunks, mid_used = middle_column(d, middle_width)
        safe.mid_chunks = mid_chunks
        safe.mid_used = mid_used
        safe.state_label = (config.show_stale and d.stale) and 'stale' or (is_sigil_item(d) and 'sigil' or 'local')
      else
        safe.file = ""
        safe.path = ""
        safe.pos = { 1, 0 }
        safe.state_label = ""
        safe.search = text
      end
      
      table.insert(final_entries, safe)
    end

    Snacks.picker({
      source = "sigils",
      title = string.format(
        'Marks (%d total · %d local · %d sigils · %d stale)',
        counts.total,
        counts.local_marks,
        counts.sigils,
        counts.stale
      ),
      items = final_entries,
      format = function(entry)
        if entry.is_header then
          return { { entry.text, entry.hl or 'Directory' } }
        end
        if not entry.sigil_data then
          return { { entry.text } }
        end

        local d = entry.sigil_data
        local is_sigil = is_sigil_item(d)
        local is_stale = d.stale == true and config.show_stale
        local icon_hl = is_stale and 'DiagnosticWarn' or (is_sigil and 'DiagnosticInfo' or 'Comment')
        local state_hl = is_stale and 'DiagnosticWarn' or (is_sigil and 'DiagnosticInfo' or 'Comment')

        local formatted = {
          { entry.indent or '' },
          { (entry.icon or '•') .. ' ', icon_hl },
          { tostring(d.mark), 'Identifier' },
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
        table.insert(formatted, { string.format('L%-4d ', d.line), 'LineNr' })
        table.insert(formatted, { entry.state_label or '', state_hl })

        return formatted
      end,
      confirm = function(picker, entry)
        if picker and picker.close then picker:close() end
        if entry and entry.sigil_data then
          local m = entry.sigil_data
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
        delete_mark = function(picker, entry)
          if entry and entry.sigil_data then
            delete_item(entry.sigil_data)
            picker:close()
            M.open({ scope = opts.scope })
          end
        end,
        rebake_mark = function(picker, entry)
          if entry and entry.sigil_data then
            rebake_item(entry.sigil_data)
            picker:close()
            M.open({ scope = opts.scope })
          end
        end,
        edit_annotation = function(picker, entry)
          if entry and entry.sigil_data then
            local m = entry.sigil_data
            picker:close()
            vim.ui.input({ prompt = 'Annotation for ' .. item_label(m) .. ' ' .. m.mark .. ': ' }, function(text)
              if text ~= nil then
                local normalized = text == '' and nil or text
                state.set_annotation(m.mark, m.bufnr, normalized)
                state.save_now(nil, m.project_root)
                M.open({ scope = opts.scope })
              end
            end)
          end
        end,
      },
      win = {
        input = {
          keys = {
            [config.keymaps.delete] = { 'delete_mark', mode = { 'n', 'i' } },
            [config.keymaps.annotate] = { 'edit_annotation', mode = { 'n', 'i' } },
            [config.keymaps.rebake] = { 'rebake_mark', mode = { 'n', 'i' } },
          },
        },
      },
    })
  end
}

backends.builtin = {
  open = function(opts)
    local items = opts.items
    if #items == 0 then
      vim.notify('No marks found', vim.log.levels.INFO)
      return
    end

    local labels = {}
    for i, item in ipairs(items) do
      local display_path = item_display_path(item)
      local label = string.format("[%s] %s:%d", item.mark, display_path, item.line)
      if item.annotation then
        label = label .. " - " .. item.annotation
      elseif item.text and item.text ~= '' then
        label = label .. " - " .. vim.trim(item.text)
      end
      table.insert(labels, label)
    end

    vim.ui.select(labels, {
      prompt = 'Select Mark:',
      format_item = function(item) return item end,
    }, function(_, idx)
      if idx then
        opts.confirm(nil, { sigil_data = items[idx] })
      end
    end)
  end
}

--- Open the picker with all project marks
---@param opts? { scope?: string, backend?: string, include_local?: boolean, include_sigils?: boolean }
function M.open(opts)
  opts = opts or {}
  local backend_name = opts.backend or config.backend
  local backend = backends[backend_name]
  
  if not backend then
    vim.notify('sigils.nvim: picker backend `' .. backend_name .. '` not found', vim.log.levels.ERROR)
    return
  end

  local scope = opts.scope or config.default_scope
  local items = M.get_items({ 
    scope = scope, 
    include_local = opts.include_local, 
    include_sigils = opts.include_sigils 
  })

  backend.open({
    items = items,
    scope = scope,
    confirm = function(picker, entry)
      if picker and picker.close then picker:close() end
      if entry and entry.sigil_data then
        local m = entry.sigil_data
        if m.bufnr and vim.api.nvim_buf_is_valid(m.bufnr) then
          vim.api.nvim_set_current_buf(m.bufnr)
        else
          local target = m.abs_file or m.file
          vim.cmd('edit ' .. vim.fn.fnameescape(target))
        end
        vim.api.nvim_win_set_cursor(0, { m.line, m.col })
      end
    end,
  })
end

-- Convenience shortcuts
function M.open_buffer() M.open({ scope = 'buffer' }) end
function M.open_project() M.open({ scope = 'project' }) end
function M.open_sigils() M.open({ include_local = false, include_sigils = true }) end
function M.open_local() M.open({ include_local = true, include_sigils = false }) end

function M.marks(opts)
  M.open(opts)
end

M.build_items = M.get_items
M.open = M.open

return M
