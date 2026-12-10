---@mod java-tools.tools.jpa.capture.view the capture buffer
---
---@brief [[
---One line per statement: number, time, rows, why Hibernate ran it, the SQL and the place
---in the project that caused it. <CR> opens the values and the frames below a statement.
---
---New statements are appended at most every 100 ms, and only the new lines are written, so a
---busy application costs one buffer write per tick, not one per statement.
---@brief ]]

local store = require('java-tools.tools.jpa.capture.store')

local M = {}

local SYNTAX = [[
syntax match JavaToolsCaptureHeader /\%1l.*/
syntax match JavaToolsCaptureTime /^\s*\d\+ \zs\s*[0-9.]\+m\=s/
syntax match JavaToolsCaptureNplus1 /  N+1 ×\d\+/
syntax match JavaToolsCaptureTx /  \(commit\|rollback\)$/
syntax match JavaToolsCaptureError /^\s*\d\+ \s*[0-9.]\+m\=s error .*/
syntax match JavaToolsCaptureDetail /^        .*/
highlight default link JavaToolsCaptureHeader Title
highlight default link JavaToolsCaptureTime Number
highlight default link JavaToolsCaptureNplus1 DiagnosticWarn
highlight default link JavaToolsCaptureTx Special
highlight default link JavaToolsCaptureError DiagnosticError
highlight default link JavaToolsCaptureDetail Comment
]]
local TICK = 100
local WIDTH = 160

---@class java-tools.capture.View
---@field buf integer
---@field store java-tools.capture.Store
---@field header fun(): string
---@field rows table<integer, { r: java-tools.capture.Record, detail: boolean }> Line (0-based) to record.
---@field open table<integer, boolean> Records with details shown, by number.
---@field only_nplus1 boolean
---@field shown integer Number of the last record written.
---@field trimmed integer Lines dropped from the top since the last full render.
---@field flagged java-tools.capture.Record[] Written records whose summary changed.
---@field full boolean The next tick rewrites everything.
---@field timer? uv.uv_timer_t

---@param ms number
---@return string
local function duration(ms)
  return ms >= 1000 and ('%6.2fs '):format(ms / 1000) or ('%6.1fms'):format(ms)
end

---@param r java-tools.capture.Record
---@return string
local function summary(r)
  local place = store.place(r)

  -- Only what shows is flattened, so a long statement costs no more than a short one.
  local sql = r.sql:sub(1, WIDTH * 2):gsub('%s+', ' ')

  if #sql > WIDTH then
    sql = sql:sub(1, WIDTH - 1) .. '…'
  end

  local rows = r.error and 'error' or r.batched and (r.batched .. ' batched') or r.rows and (r.rows .. ' rows') or ''

  return ('%5d %s %-11s %-5s %s%s%s%s'):format(
    r.n,
    duration(r.ms),
    rows,
    r.via or '',
    sql,
    place and ('  ' .. place) or '',
    store.is_nplus1(r) and ('  N+1 ×' .. r.group.count) or '',
    r.end_tx and ('  ' .. r.end_tx) or ''
  )
end

---@param r java-tools.capture.Record
---@return string[]
local function details(r)
  local out = {}

  for line in vim.gsplit(r.sql, '\n', { plain = true }) do
    out[#out + 1] = '        ' .. line
  end

  local function values(label, list)
    local parts = {}

    for i, v in ipairs(list) do
      parts[i] = ('%d=%s'):format(i, v[1] == 'z' and 'NULL' or (v[2] or ''))
    end

    out[#out + 1] = '        ' .. label .. table.concat(parts, ', ')
  end

  if r.values and #r.values > 0 then
    values('values ', r.values)
  end

  for i, row in ipairs(r.batch or {}) do
    values(('row %d '):format(i), row)
  end

  if r.error then
    out[#out + 1] = '        error ' .. r.error:gsub('\n', ' ')
  end

  out[#out + 1] = ('        connection %d, transaction %d, %s'):format(r.conn, r.tx, r.thread)

  if r.sampled then
    out[#out + 1] = '        frames of an earlier run of this SQL, as the app ran more than 1000 a second'
  end

  for _, f in ipairs(store.frames(r)) do
    out[#out + 1] = ('        at %s.%s%s'):format(f.class, f.method, f.line > 0 and (':' .. f.line) or '')
  end

  return out
end

---@param view java-tools.capture.View
---@param r java-tools.capture.Record
---@return boolean
local function visible(view, r)
  return not view.only_nplus1 or store.is_nplus1(r)
end

---Lines of a record, adding them to the row map. `row` is the line of `lines[1]`.
---@param view java-tools.capture.View
---@param r java-tools.capture.Record
---@param row integer
---@param lines string[]
local function emit(view, r, row, lines)
  lines[#lines + 1] = summary(r)
  view.rows[row + #lines - 1] = { r = r, detail = false }
  r.vline = row + #lines - 1 + view.trimmed

  if view.open[r.n] then
    for _, l in ipairs(details(r)) do
      lines[#lines + 1] = l
      view.rows[row + #lines - 1] = { r = r, detail = true }
    end
  end
end

---@param view java-tools.capture.View
local function write(view, from, to, lines)
  vim.bo[view.buf].modifiable = true
  vim.api.nvim_buf_set_lines(view.buf, from, to, false, lines)
  vim.bo[view.buf].modifiable = false
end

---Drops the lines of records the store no longer keeps, from the top.
---@param view java-tools.capture.View
local function trim(view)
  local oldest = view.store.records[view.store.first]
  local n = oldest and oldest.n or math.huge
  local gone = 0

  while view.rows[gone + 1] and view.rows[gone + 1].r.n < n do
    gone = gone + 1
  end

  if gone == 0 then
    return
  end

  write(view, 1, 1 + gone, {})
  view.trimmed = view.trimmed + gone

  local last = #view.rows
  table.move(view.rows, gone + 1, last, 1)

  for row = last - gone + 1, last do
    view.rows[row] = nil
  end
end

---Rewrites the summaries of records that became part of an N+1 after they were written.
---@param view java-tools.capture.View
local function rewrite(view)
  for _, r in ipairs(view.flagged) do
    local row = r.vline and r.vline - view.trimmed

    if row and row >= 1 and view.rows[row] and view.rows[row].r == r then
      write(view, row, row + 1, { summary(r) })
    end
  end

  view.flagged = {}
end

---Writes what changed since the last tick.
---@param view java-tools.capture.View
local function render(view)
  if not vim.api.nvim_buf_is_valid(view.buf) then
    return
  end

  write(view, 0, 1, { view.header() })

  if view.full then
    view.full = false
    view.rows = {}

    local lines = {}
    view.shown = 0
    view.trimmed = 0

    for _, r in store.each(view.store) do
      if visible(view, r) then
        emit(view, r, 1, lines)
      end

      view.shown = r.n
    end

    write(view, 1, -1, lines)
    view.flagged = {}
    return
  end

  trim(view)
  rewrite(view)

  local count = vim.api.nvim_buf_line_count(view.buf)
  local lines = {}

  for _, r in store.since(view.store, view.shown) do
    if visible(view, r) then
      emit(view, r, count, lines)
    end

    view.shown = r.n
  end

  if #lines > 0 then
    write(view, count, count, lines)

    for _, win in ipairs(vim.fn.win_findbuf(view.buf)) do
      -- Follow the end like a log, unless the cursor was moved away from it.
      if vim.api.nvim_win_get_cursor(win)[1] >= count - 1 then
        vim.api.nvim_win_set_cursor(win, { count + #lines, 0 })
      end
    end
  end
end

---Asks for a render on the next tick. Statements arriving in the meantime share it.
---@param view java-tools.capture.View
---@param full? boolean
function M.changed(view, full)
  view.full = view.full or full or false

  if view.timer then
    return
  end

  view.timer = vim.defer_fn(function()
    view.timer = nil
    render(view)
  end, TICK)
end

---The record on a line of the view.
---@param view java-tools.capture.View
---@param row? integer 1-based, the cursor's when nil
---@return java-tools.capture.Record|nil
function M.at(view, row)
  row = (row or vim.api.nvim_win_get_cursor(0)[1]) - 1
  local info = view.rows[row]

  return info and info.r
end

---Shows or hides the details of the statement under the cursor.
---@param view java-tools.capture.View
function M.toggle(view)
  local r = M.at(view)

  if r then
    view.open[r.n] = not view.open[r.n] or nil
    M.changed(view, true)
  end
end

---@param view java-tools.capture.View
function M.filter(view)
  view.only_nplus1 = not view.only_nplus1
  M.changed(view, true)
end

---Opens the view in a split, or returns to it.
---@param name string
---@param st java-tools.capture.Store
---@param header fun(): string
---@return java-tools.capture.View
function M.open(name, st, header)
  local buf = vim.fn.bufnr(name)

  if buf == -1 then
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, name)
    vim.bo[buf].filetype = 'java-tools-capture'
    vim.api.nvim_buf_call(buf, function()
      vim.cmd(SYNTAX)
    end)
    vim.bo[buf].bufhidden = 'hide'
    vim.bo[buf].modifiable = false
  end

  local wins = vim.fn.win_findbuf(buf)

  if #wins > 0 then
    vim.api.nvim_set_current_win(wins[1])
  else
    vim.cmd('botright split')
    vim.api.nvim_win_set_buf(0, buf)
    vim.wo.wrap = false
    vim.wo.cursorline = true
  end

  ---@type java-tools.capture.View
  local view = {
    buf = buf,
    store = st,
    header = header,
    rows = {},
    open = {},
    only_nplus1 = false,
    shown = 0,
    trimmed = 0,
    flagged = {},
    full = true,
  }
  M.changed(view, true)

  return view
end

return M
