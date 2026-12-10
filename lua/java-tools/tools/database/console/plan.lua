---@mod java-tools.tools.database.console.plan execution plans
---
---@brief [[
---Asks the database how it runs a statement, the way that database asks: EXPLAIN on
---PostgreSQL, MySQL, MariaDB and H2, EXPLAIN PLAN FOR with DBMS_XPLAN on Oracle, SHOWPLAN on
---SQL Server. Plans open as text, since the grid would cut their lines: one text column
---as it is, a wider plan like MariaDB's as an aligned table.
---
---The measured plan runs the statement, so it is only done for statements that read.
---@brief ]]

local dialect = require('java-tools.tools.database.dialect')
local jdbc = require('java-tools.tools.database.jdbc')
local util = require('java-tools.core.util')

local M = {}

---Runs the statements of a plan one after the other on the console's connection, then
---the cleanup ones whatever happened.
---@param root string
---@param src java-tools.db.Source
---@param steps java-tools.db.Explain
---@param cb fun(res: table)
local function run(root, src, steps, cb)
  local shown

  local function cleanup(i)
    local s = steps.cleanup and steps.cleanup[i]

    if not s then
      return cb(shown)
    end

    jdbc.query(root, src, s, 1, function()
      cleanup(i + 1)
    end)
  end

  local function step(i)
    jdbc.query(root, src, steps.run[i], 10000, function(res)
      if i == steps.show or not res.ok then
        shown = res
      end

      if not res.ok or i == #steps.run then
        return cleanup(1)
      end

      step(i + 1)
    end)
  end

  step(1)
end

---@param cell any
---@return string
local function cell_text(cell)
  return (cell == nil or cell == vim.NIL) and '' or tostring(cell)
end

---The plan as text: the lines of a one-column plan, or an aligned table of a wider one.
---@param res table
---@return string[]
local function text_of(res)
  local last

  for _, r in ipairs(res.results or {}) do
    last = r.columns and r or last
  end

  if not last then
    return {}
  end

  local lines = {}

  if #last.columns == 1 then
    for _, row in ipairs(last.rows or {}) do
      vim.list_extend(lines, vim.split(cell_text(row[1]), '\n', { plain = true }))
    end

    return lines
  end

  local names = vim.tbl_map(function(c)
    return type(c) == 'table' and (c.label or c.name) or tostring(c)
  end, last.columns)
  local widths = vim.tbl_map(function(n)
    return vim.fn.strdisplaywidth(n)
  end, names)

  for _, row in ipairs(last.rows or {}) do
    for i = 1, #names do
      widths[i] = math.max(widths[i], vim.fn.strdisplaywidth(cell_text(row[i])))
    end
  end

  local function line(cells)
    local parts = {}

    for i = 1, #names do
      local text = cells[i]
      parts[i] = text .. string.rep(' ', widths[i] - vim.fn.strdisplaywidth(text))
    end

    return (table.concat(parts, '  '):gsub('%s+$', ''))
  end

  lines[1] = line(names)

  for _, row in ipairs(last.rows or {}) do
    lines[#lines + 1] = line(vim.tbl_map(cell_text, { unpack(row, 1, #names) }))
  end

  return lines
end

---The statement on one line for the plan's header, without the comments above it, which the
---console's own header lines would otherwise fill.
---@param sql string
---@return string
local function statement(sql)
  local kept = {}

  for line in vim.gsplit(sql, '\n', { plain = true }) do
    local bare = vim.trim(line)

    if bare ~= '' and (#kept > 0 or not vim.startswith(bare, '--')) then
      kept[#kept + 1] = bare
    end
  end

  return table.concat(kept, ' '):sub(1, 200)
end

---Shows the plan of a statement on a datasource that is connected.
---@param root string
---@param src java-tools.db.Source
---@param sql string
---@param opts? { analyze?: boolean }
function M.show(root, src, sql, opts)
  opts = opts or {}
  local info = jdbc.connected(root, src.id) or {}
  local kind = dialect.kind(src.url, info.product, info.version)
  local steps, err = dialect.explain(kind, sql, opts.analyze, info.version)

  if not steps then
    return util.warn(err)
  end

  run(root, src, steps, function(res)
    if not res.ok then
      return util.error('The plan failed: ' .. tostring(res.error))
    end

    local title = ('%s plan%s'):format(kind, opts.analyze and ', measured' or '')
    local header = { '-- ' .. title, '-- ' .. statement(sql), '' }
    local body = text_of(res)

    -- Oracle answers a missing grant with a plan line, so the fix goes beside it.
    if kind == 'Oracle' and (body[1] or ''):find('no SELECT privilege', 1, true) then
      body[#body + 1] = '-- Measured plans need SELECT_CATALOG_ROLE, or SELECT on V$SESSION, V$SQL and'
      body[#body + 1] = '-- V$SQL_PLAN_STATISTICS_ALL. The plain plan, without them, works.'
    end

    util.scratch('java-tools://plan', vim.list_extend(header, body), { filetype = 'java-tools-plan' })
  end)
end

return M
