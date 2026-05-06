---@mod java-tools.tools.database.results the results grid
---
---@brief [[
---Shows query results under the console, one buffer per console.
---
---Keys:
---  ]p [p    next and previous page (the next page is fetched on demand)
---  <CR> K   the whole value of the cell in a float
---  yc       yank the cell
---  yr yj yi yank the row as CSV, JSON or an INSERT
---  ya yA    yank the page as CSV or JSON
---  e        edit the cell (\N for NULL), u undo the edit of a cell
---  :w       turn edits into UPDATE statements, shown before they run
---  R        run the query again
---  <C-c>    cancel the running query
---  q        close, ? help
---@brief ]]

local grid = require('java-tools.tools.database.grid')
local jdbc = require('java-tools.tools.database.jdbc')
local util = require('java-tools.core.util')

local M = {}

local ns = vim.api.nvim_create_namespace('java-tools.database.results')

---@class java-tools.db.Results
---@field buf integer
---@field root string
---@field src java-tools.db.Source
---@field sql string
---@field columns { name: string, type: string, table?: string, column?: string }[]
---@field pages any[][][]
---@field page integer
---@field cursor? string helper cursor for the next page
---@field more boolean
---@field changed table<string, any>
---@field layout? java-tools.db.Layout
---@field summary string
---@field error? string
---@field running? integer request id
---@field max integer
---@field rerun? fun()
---@field pk? string[]

local by_buf = {} ---@type table<integer, java-tools.db.Results>

local function config()
  return require('java-tools.config.internal').tool('database')
end

---@param st java-tools.db.Results
---@return any[][]
local function rows(st)
  return st.pages[st.page] or {}
end

---@param st java-tools.db.Results
local function render(st)
  if not vim.api.nvim_buf_is_valid(st.buf) then
    return
  end

  local lines = { st.summary }
  local layout

  if st.error then
    vim.list_extend(lines, vim.split(st.error, '\n', { plain = true }))
  elseif st.columns and #st.columns > 0 then
    -- Changed cells of this page, by row index within the page.
    local changed = {}
    local base = (st.page - 1) * st.max

    for key, v in pairs(st.changed) do
      local r, c = key:match('^(%d+):(%d+)$')
      r = tonumber(r) - base

      if r >= 1 and r <= #rows(st) then
        changed[r .. ':' .. c] = v
      end
    end

    layout = grid.layout(st.columns, rows(st), {
      max_width = config().max_column_width or 40,
      changed = changed,
    })
    vim.list_extend(lines, layout.lines)
  end

  st.layout = layout
  vim.bo[st.buf].modifiable = true
  vim.api.nvim_buf_set_lines(st.buf, 0, -1, false, lines)
  vim.bo[st.buf].modifiable = false
  vim.bo[st.buf].modified = next(st.changed) ~= nil
  vim.api.nvim_buf_clear_namespace(st.buf, ns, 0, -1)

  vim.api.nvim_buf_set_extmark(st.buf, ns, 0, 0, {
    end_col = #lines[1],
    hl_group = st.error and 'DiagnosticError' or (st.running and 'DiagnosticWarn' or 'DiagnosticOk'),
  })

  if st.error then
    for i = 2, #lines do
      vim.api.nvim_buf_set_extmark(st.buf, ns, i - 1, 0, { end_col = #lines[i], hl_group = 'DiagnosticError' })
    end

    return
  end

  if layout then
    vim.api.nvim_buf_set_extmark(st.buf, ns, 1, 0, { end_col = #lines[2], hl_group = 'Title' })
    vim.api.nvim_buf_set_extmark(st.buf, ns, 2, 0, { end_col = #lines[3], hl_group = 'FloatBorder' })

    for _, n in ipairs(layout.nulls) do
      -- layout lines are offset by the summary line.
      vim.api.nvim_buf_set_extmark(st.buf, ns, n[1] + 1, n[2], { end_col = n[3], hl_group = 'Comment' })
    end

    local base = (st.page - 1) * st.max

    for key in pairs(st.changed) do
      local r, c = key:match('^(%d+):(%d+)$')
      r, c = tonumber(r) - base, tonumber(c)
      local range = layout.cells[r] and layout.cells[r][c]

      if range then
        vim.api.nvim_buf_set_extmark(st.buf, ns, r + 2, range[1], { end_col = range[2], hl_group = 'DiffChange' })
      end
    end
  end
end

---@param st java-tools.db.Results
local function set_summary(st, res)
  local n = #rows(st)
  local total = 0

  for _, p in ipairs(st.pages) do
    total = total + #p
  end

  local parts = {}

  if st.columns and #st.columns > 0 then
    table.insert(parts, ('%d rows%s'):format(n, st.more and '+' or ''))

    if #st.pages > 1 or st.more then
      table.insert(parts, ('page %d/%d%s, %d fetched'):format(st.page, #st.pages, st.more and '+' or '', total))
    end
  end

  if res and res.counts then
    table.insert(parts, res.counts)
  end

  if res and res.ms then
    table.insert(parts, res.ms .. ' ms')
  end

  table.insert(parts, st.src.name)

  if next(st.changed) then
    table.insert(parts, vim.tbl_count(st.changed) .. ' edited, :w to save')
  end

  table.insert(parts, '? keys')
  st.summary = '✓ ' .. table.concat(parts, ' · ')
end

---Cell under the cursor: data row index in the page and column index.
---@param st java-tools.db.Results
---@return integer|nil r, integer|nil c
local function cell_at_cursor(st)
  if not st.layout then
    return nil
  end

  local pos = vim.api.nvim_win_get_cursor(0)
  local r = pos[1] - 3

  if r < 1 or r > #rows(st) then
    return nil
  end

  return r, grid.column_at(st.layout, r, pos[2])
end

---@param st java-tools.db.Results
---@param r integer
---@param c integer
---@return any
local function value(st, r, c)
  local key = ((st.page - 1) * st.max + r) .. ':' .. c

  if st.changed[key] ~= nil then
    return st.changed[key]
  end

  return rows(st)[r][c]
end

local function yank(text, what)
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, '+', text)
  util.notify('Yanked ' .. what)
end

---The table a result comes from, when every column names the same one.
---@param st java-tools.db.Results
---@return string|nil
local function source_table(st)
  local name

  for _, c in ipairs(st.columns or {}) do
    local t = c.table ~= '' and c.table or nil

    if not t or (name and t:lower() ~= name:lower()) then
      return nil
    end

    name = t
  end

  if not name then
    -- Fall back to the FROM of a simple query.
    name = st.sql:match('^%s*[Ss][Ee][Ll][Ee][Cc][Tt].-%s[Ff][Rr][Oo][Mm]%s+([%w_."`]+)')
  end

  return name and name:gsub('["`]', '') or nil
end

---Applies edited cells as UPDATE statements after showing them.
---@param st java-tools.db.Results
local function save(st)
  if not next(st.changed) then
    return
  end

  local tbl = source_table(st)

  if not tbl then
    util.warn('Edits only work on results of a single table')
    return
  end

  local info = jdbc.connected(st.root, st.src.id)
  local scope = require('java-tools.tools.database.catalog').scope(info or {})
  local bare = tbl:match('([^.]+)$')

  jdbc.meta(st.root, st.src, 'keys', vim.tbl_extend('force', scope, { table = bare }), function(res)
    local pk = {}

    for _, k in ipairs(res.ok and res.primary or {}) do
      table.insert(pk, tostring(k.column_name))
    end

    -- Some databases store unquoted names in upper or lower case.
    if #pk == 0 then
      jdbc.meta(st.root, st.src, 'keys', vim.tbl_extend('force', scope, { table = bare:upper() }), function(r2)
        for _, k in ipairs(r2.ok and r2.primary or {}) do
          table.insert(pk, tostring(k.column_name))
        end

        M.confirm_updates(st, tbl, pk)
      end)
    else
      M.confirm_updates(st, tbl, pk)
    end
  end)
end

---@param st java-tools.db.Results
---@param tbl string
---@param pk string[]
function M.confirm_updates(st, tbl, pk)
  local all = {}

  for _, p in ipairs(st.pages) do
    vim.list_extend(all, p)
  end

  local stmts, err = grid.updates(tbl, st.columns, all, st.changed, pk)

  if not stmts then
    util.error(err --[[@as string]])
    return
  end

  local preview = vim.tbl_map(function(s)
    return s .. ';'
  end, stmts)

  -- The statements show in a float while the choice is open.
  local _, preview_win = vim.lsp.util.open_floating_preview(preview, 'sql', {
    border = 'rounded',
    title = ' These statements will run ',
    max_width = math.floor(vim.o.columns * 0.9),
    focus_id = 'java-tools-db-updates',
  })

  vim.ui.select({ 'Run ' .. #stmts .. ' UPDATE statement(s)', 'Cancel' }, {
    prompt = 'Save edits to ' .. tbl,
  }, function(choice)
    pcall(vim.api.nvim_win_close, preview_win, true)

    if not choice or choice == 'Cancel' then
      return
    end

    local i = 0
    local failed

    local function step()
      i = i + 1

      if i > #stmts then
        if not failed then
          st.changed = {}
          util.notify(('Updated %d row(s)'):format(#stmts))

          if st.rerun then
            st.rerun()
          end
        end

        return
      end

      jdbc.query(st.root, st.src, stmts[i], 1, function(res)
        if not res.ok then
          failed = true
          util.error(('UPDATE failed: %s\n%s'):format(res.error, stmts[i]))
          return
        end

        step()
      end)
    end

    step()
  end)
end

---@param st java-tools.db.Results
local function show_cell(st)
  local r, c = cell_at_cursor(st)

  if not r then
    return
  end

  local v = value(st, r, c)
  local text = (v == vim.NIL or v == nil) and 'NULL' or tostring(v)

  -- JSON values read better pretty-printed.
  if text:match('^%s*[{%[]') then
    local ok, decoded = pcall(vim.json.decode, text)

    if ok then
      local pok, pretty = pcall(vim.json.encode, decoded, { indent = '  ' })
      text = pok and pretty or text
    end
  end

  local lines = vim.split(text, '\n', { plain = true })
  local col = st.columns[c]
  vim.lsp.util.open_floating_preview(lines, text:match('^%s*[{%[]') and 'json' or 'text', {
    border = 'rounded',
    title = (' %s %s '):format(col.name, col.type or ''),
    max_width = math.floor(vim.o.columns * 0.8),
    max_height = math.floor(vim.o.lines * 0.6),
    focus_id = 'java-tools-db-cell',
  })
end

local HELP = {
  ']p [p   next / previous page',
  '<CR> K  whole value of the cell',
  'yc      yank cell',
  'yr      yank row as CSV',
  'yj      yank row as JSON',
  'yi      yank row as INSERT',
  'ya yA   yank page as CSV / JSON',
  'e       edit cell (\\N is NULL)',
  'u       undo the edit of a cell',
  ':w      save edits as UPDATEs',
  'R       run again',
  '<C-c>   cancel the running query',
  'q       close',
}

---@param st java-tools.db.Results
local function keymaps(st)
  local buf = st.buf

  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true, desc = desc })
  end

  map(']p', function()
    M.next_page(st)
  end, 'Next page')
  map('[p', function()
    if st.page > 1 then
      st.page = st.page - 1
      set_summary(st)
      render(st)
    end
  end, 'Previous page')
  map('<CR>', function()
    show_cell(st)
  end, 'Show cell')
  map('K', function()
    show_cell(st)
  end, 'Show cell')
  map('<2-LeftMouse>', function()
    show_cell(st)
  end, 'Show cell')

  map('yc', function()
    local r, c = cell_at_cursor(st)

    if r then
      local v = value(st, r, c)
      yank((v == vim.NIL or v == nil) and '' or tostring(v), 'cell')
    end
  end, 'Yank cell')

  local function row_values()
    local r = cell_at_cursor(st)

    if not r then
      return nil
    end

    local row = {}

    for c = 1, #st.columns do
      row[c] = value(st, r, c)
    end

    return row
  end

  map('yr', function()
    local row = row_values()

    if row then
      yank(grid.csv(st.columns, { row }, false), 'row as CSV')
    end
  end, 'Yank row as CSV')
  map('yj', function()
    local row = row_values()

    if row then
      yank(grid.json(st.columns, { row }), 'row as JSON')
    end
  end, 'Yank row as JSON')
  map('yi', function()
    local row = row_values()

    if row then
      yank(grid.inserts(source_table(st) or 'table_name', st.columns, { row }), 'row as INSERT')
    end
  end, 'Yank row as INSERT')
  map('ya', function()
    yank(grid.csv(st.columns, rows(st)), #rows(st) .. ' rows as CSV')
  end, 'Yank page as CSV')
  map('yA', function()
    yank(grid.json(st.columns, rows(st)), #rows(st) .. ' rows as JSON')
  end, 'Yank page as JSON')

  map('e', function()
    local r, c = cell_at_cursor(st)

    if not r then
      return
    end

    local v = value(st, r, c)
    local current = (v == vim.NIL or v == nil) and '\\N' or tostring(v)

    vim.ui.input({ prompt = st.columns[c].name .. ' = ', default = current }, function(input)
      if input == nil then
        return
      end

      local key = ((st.page - 1) * st.max + r) .. ':' .. c
      local new = input == '\\N' and vim.NIL or input
      local orig = rows(st)[r][c]

      if new == orig or (new ~= vim.NIL and tostring(orig) == new) then
        st.changed[key] = nil
      else
        st.changed[key] = new
      end

      set_summary(st)
      render(st)
    end)
  end, 'Edit cell')

  map('u', function()
    local r, c = cell_at_cursor(st)

    if r then
      st.changed[((st.page - 1) * st.max + r) .. ':' .. c] = nil
      set_summary(st)
      render(st)
    end
  end, 'Undo cell edit')

  map('R', function()
    if st.rerun then
      st.rerun()
    end
  end, 'Run again')
  map('<C-c>', function()
    if st.running then
      jdbc.cancel(st.root, st.running)
    end
  end, 'Cancel query')
  map('q', '<cmd>close<cr>', 'Close')
  map('?', function()
    vim.lsp.util.open_floating_preview(HELP, 'text', { border = 'rounded', title = ' Results ' })
  end, 'Help')

  vim.api.nvim_create_autocmd('BufWriteCmd', {
    buffer = buf,
    callback = function()
      save(st)
    end,
  })
end

---The results buffer of a console, created and shown below it when needed.
---@param console_buf integer
---@param root string
---@param src java-tools.db.Source
---@return java-tools.db.Results
function M.for_console(console_buf, root, src)
  local key = vim.b[console_buf].java_tools_db_results
  local st = key and by_buf[key]

  if not st or not vim.api.nvim_buf_is_valid(st.buf) then
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = 'acwrite'
    vim.bo[buf].bufhidden = 'hide'
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = 'java-tools-db-results'
    pcall(vim.api.nvim_buf_set_name, buf, 'java-tools://db/results/' .. src.name)

    st = {
      buf = buf,
      root = root,
      src = src,
      sql = '',
      columns = {},
      pages = {},
      page = 1,
      more = false,
      changed = {},
      summary = '',
      max = config().max_rows or 500,
    }
    by_buf[buf] = st
    vim.b[console_buf].java_tools_db_results = buf
    keymaps(st)

    vim.api.nvim_create_autocmd('BufWipeout', {
      buffer = buf,
      once = true,
      callback = function()
        by_buf[buf] = nil
      end,
    })
  end

  -- Show it below the console when no window has it.
  if #util.wins_of(st.buf) == 0 then
    local cur = vim.api.nvim_get_current_win()
    local height = math.max(8, math.floor(vim.o.lines * 0.35))
    vim.cmd(('belowright %dsplit'):format(height))
    vim.api.nvim_win_set_buf(0, st.buf)
    vim.wo.wrap = false
    vim.wo.number = false
    vim.wo.relativenumber = false
    vim.wo.cursorline = true
    vim.wo.list = false
    vim.wo.spell = false
    vim.api.nvim_set_current_win(cur)
  end

  return st
end

---Marks the results as waiting for a query.
---@param st java-tools.db.Results
---@param sql string
---@param id integer|nil
function M.running(st, sql, id)
  st.running = id
  st.summary = ('⏳ running on %s… <C-c> cancels'):format(st.src.name)
  st.sql = sql
  render(st)
end

---Shows the answer of a query: the last result set, with update counts summed.
---@param st java-tools.db.Results
---@param sql string
---@param res table helper answer
function M.show(st, sql, res)
  st.running = nil
  st.sql = sql
  st.changed = {}
  st.error = nil

  if not res.ok then
    st.error = res.error
    st.summary = '✗ ' .. st.src.name
    st.columns = {}
    st.pages = {}
    render(st)
    return
  end

  local counts = 0
  local has_count = false
  local last

  for _, r in ipairs(res.results or {}) do
    if r.columns then
      last = r
    elseif r.count then
      has_count = true
      counts = counts + r.count
    end
  end

  if last then
    st.columns = last.columns
    st.pages = { last.rows }
    st.page = 1
    st.cursor = last.cursor ~= vim.NIL and last.cursor or nil
    st.more = last.more == true
  else
    st.columns = {}
    st.pages = {}
    st.cursor = nil
    st.more = false
  end

  set_summary(st, {
    ms = res.ms,
    counts = has_count and (counts .. ' row(s) affected') or (not last and 'done' or nil),
  })
  render(st)

  for _, win in ipairs(util.wins_of(st.buf)) do
    pcall(vim.api.nvim_win_set_cursor, win, { math.min(4, vim.api.nvim_buf_line_count(st.buf)), 0 })
  end
end

---Fetches and shows the next page.
---@param st java-tools.db.Results
function M.next_page(st)
  if st.page < #st.pages then
    st.page = st.page + 1
    set_summary(st)
    render(st)
    return
  end

  if not st.more or not st.cursor then
    util.notify('No more rows')
    return
  end

  st.summary = '⏳ fetching the next page…'
  render(st)

  jdbc.fetch(st.root, st.cursor, st.max, function(res)
    if not res.ok then
      st.more = false
      util.error(res.error)
      set_summary(st)
      render(st)
      return
    end

    local r = res.results[1]
    table.insert(st.pages, r.rows)
    st.page = #st.pages
    st.more = r.more == true
    st.cursor = st.more and r.cursor or nil
    set_summary(st)
    render(st)
  end)
end

---@param buf integer
---@return java-tools.db.Results|nil
function M.get(buf)
  return by_buf[buf]
end

return M
