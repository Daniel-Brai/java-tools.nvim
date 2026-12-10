---@mod java-tools.tools.database.dialect what differs between databases
---
---@brief [[
---The database behind a datasource, the SQL literal of a value in it, a statement with its
---values in place of the `?` placeholders, and how to ask it for an execution plan.
---
---Values come tagged by type: s string, n number, b boolean, d date, t time, ts timestamp,
---tz timestamp with an offset, u UUID, x bytes as hex, z null, o anything else. A value
---with no literal in a database, like `o`, makes the statement impossible to inline.
---@brief ]]

local urls = require('java-tools.tools.database.sources.urls')

local M = {}

---@alias java-tools.db.Kind
---| 'PostgreSQL'|'MySQL'|'MariaDB'|'SQL Server'|'Oracle'
---| 'H2'|'HSQLDB'|'SQLite'|'Derby'|'DB2'|'other'

local PRODUCTS = {
  { 'postgres', 'PostgreSQL' },
  { 'mariadb', 'MariaDB' },
  { 'mysql', 'MySQL' },
  { 'microsoft sql server', 'SQL Server' },
  { 'oracle', 'Oracle' },
  { 'h2', 'H2' },
  { 'hsql', 'HSQLDB' },
  { 'sqlite', 'SQLite' },
  { 'derby', 'Derby' },
  { 'db2', 'DB2' },
}

---The database, from the product name a connection reports or else from the JDBC URL. A
---MySQL URL can reach a MariaDB server, so the product wins, and the MySQL driver calls
---MariaDB MySQL, so its version, like `11.4.2-MariaDB`, wins over that.
---@param url? string
---@param product? string
---@param version? string
---@return java-tools.db.Kind
function M.kind(url, product, version)
  if (version or ''):find('MariaDB', 1, true) then
    return 'MariaDB'
  end

  local p = (product or ''):lower()

  for _, entry in ipairs(PRODUCTS) do
    if p:find(entry[1], 1, true) then
      return entry[2]
    end
  end

  local driver = url and urls.driver_for(url)

  return driver and driver.name or (url and url:find('^jdbc:db2:') and 'DB2') or 'other'
end

---@param s string
---@return string
local function quote(s)
  return "'" .. s:gsub("'", "''") .. "'"
end

local MYSQLISH = { MySQL = true, MariaDB = true }

---@param kind java-tools.db.Kind
---@param s string
---@return string
local function string_literal(kind, s)
  if MYSQLISH[kind] then
    -- Backslash escapes are on unless the server runs with NO_BACKSLASH_ESCAPES.
    return "'" .. s:gsub('\\', '\\\\'):gsub("'", "''") .. "'"
  end

  if kind == 'SQL Server' then
    return 'N' .. quote(s)
  end

  return quote(s)
end

---ISO text with a space between date and time, and Z as +00:00.
---@param s string
---@return string
local function spaced(s)
  return (s:gsub('T', ' ', 1):gsub('Z$', '+00:00'))
end

local BOOLEAN_AS_BIT = { Oracle = true, ['SQL Server'] = true, SQLite = true }

local TYPED = {
  d = { default = 'DATE %s', ['SQL Server'] = 'CAST(%s AS date)', SQLite = '%s' },
  t = { default = 'TIME %s', ['SQL Server'] = 'CAST(%s AS time)', SQLite = '%s', Oracle = '%s' },
  ts = { default = 'TIMESTAMP %s', ['SQL Server'] = 'CAST(%s AS datetime2)', SQLite = '%s' },
  tz = {
    default = 'TIMESTAMP %s',
    PostgreSQL = 'TIMESTAMP WITH TIME ZONE %s',
    H2 = 'TIMESTAMP WITH TIME ZONE %s',
    ['SQL Server'] = 'CAST(%s AS datetimeoffset)',
    MySQL = '%s',
    MariaDB = '%s',
    SQLite = '%s',
  },
  u = {
    default = '%s',
    PostgreSQL = 'CAST(%s AS uuid)',
    H2 = 'UUID %s',
    ['SQL Server'] = 'CAST(%s AS uniqueidentifier)',
  },
}

local BYTES = {
  PostgreSQL = "'\\x%s'::bytea",
  ['SQL Server'] = '0x%s',
  Oracle = "HEXTORAW('%s')",
  DB2 = "BX'%s'",
}

---Whether a text is a plain decimal number, so nothing else can ride along in it.
---@param text string
---@return boolean
local function number(text)
  return text:match('^%-?%d+%.?%d*$') ~= nil or text:match('^%-?%d+%.?%d*[eE][%+%-]?%d+$') ~= nil
end

-- What each typed value looks like as Java prints it. Anything else gets no literal, so a
-- value can never close its quotes.
local SHAPES = {
  d = function(t)
    return t:match('^%d%d%d%d%-%d%d%-%d%d$') ~= nil
  end,
  t = function(t)
    return t:match('^%d%d:%d%d[%d:.]*$') ~= nil
  end,
  ts = function(t)
    return t:match('^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d[%d:.]*$') ~= nil
  end,
  tz = function(t)
    return t:match('^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d[%d:.]*[Z%+%-][%d:]*$') ~= nil
  end,
  u = function(t)
    return t:match('^%x+%-%x+%-%x+%-%x+%-%x+$') ~= nil
  end,
}

---The literal of a value in a database, or nil when it has none.
---@param kind java-tools.db.Kind
---@param tag string
---@param text string|nil
---@return string|nil
function M.literal(kind, tag, text)
  if tag == 'z' or text == nil then
    return 'NULL'
  end

  if tag == 'n' then
    return number(text) and text or nil
  end

  if tag == 'b' then
    local on = text == 'true'

    return BOOLEAN_AS_BIT[kind] and (on and '1' or '0') or (on and 'TRUE' or 'FALSE')
  end

  if tag == 's' then
    return string_literal(kind, text)
  end

  if tag == 'x' then
    return text:match('^%x*$') and (BYTES[kind] or "X'%s'"):format(text) or nil
  end

  local typed = TYPED[tag]

  if typed and SHAPES[tag](text) then
    local value = (tag == 'ts' or tag == 'tz') and spaced(text) or text

    return (typed[kind] or typed.default):format(quote(value))
  end
end

---Where the `?` placeholders of a statement are, skipping strings, quoted names, comments
---and Postgres dollar-quoted bodies.
---@param sql string
---@param kind? java-tools.db.Kind
---@return integer[] byte offsets
function M.placeholders(sql, kind)
  local out = {}
  local i, n = 1, #sql

  while i <= n do
    local c = sql:sub(i, i)

    if c == "'" or c == '"' or (c == '`' and MYSQLISH[kind]) then
      i = (sql:find(c, i + 1, true) or n) + 1
    elseif c == '[' and kind == 'SQL Server' then
      i = (sql:find(']', i + 1, true) or n) + 1
    elseif c == '-' and sql:sub(i + 1, i + 1) == '-' then
      i = (sql:find('\n', i + 2, true) or n) + 1
    elseif c == '/' and sql:sub(i + 1, i + 1) == '*' then
      local close = sql:find('*/', i + 2, true)
      i = close and close + 2 or n + 1
    elseif c == '$' and kind == 'PostgreSQL' and sql:match('^%$[%a_]*%$', i) then
      local tag = sql:match('^%$[%a_]*%$', i)
      local close = sql:find(tag, i + #tag, true)
      i = close and close + #tag or n + 1
    else
      if c == '?' then
        out[#out + 1] = i
      end

      i = i + 1
    end
  end

  return out
end

---The statement with the literal of each value in place of its placeholder, or nil and why.
---@param sql string
---@param values { [1]: string, [2]: string|nil }[] Tag and text, in placeholder order.
---@param kind java-tools.db.Kind
---@return string|nil, string|nil err
function M.inline(sql, values, kind)
  local at = M.placeholders(sql, kind)

  if #at ~= #values then
    return nil, ('The statement has %d placeholders and %d values'):format(#at, #values)
  end

  local parts, from = {}, 1

  for i, pos in ipairs(at) do
    local literal = M.literal(kind, values[i][1], values[i][2])

    if not literal then
      return nil, ('Value %d (%s) has no literal in %s'):format(i, values[i][2] or 'NULL', kind)
    end

    parts[#parts + 1] = sql:sub(from, pos - 1)
    parts[#parts + 1] = literal
    from = pos + 1
  end

  parts[#parts + 1] = sql:sub(from)

  return table.concat(parts)
end

local WRITES = {}

for _, w in ipairs {
  'insert',
  'update',
  'delete',
  'merge',
  'upsert',
  'replace',
  'into',
  'create',
  'drop',
  'alter',
  'truncate',
  'grant',
  'revoke',
  'call',
  'exec',
  'execute',
  'lock',
  'copy',
  'set',
} do
  WRITES[w] = true
end

---Whether a statement only reads: one statement, a SELECT, WITH or VALUES, with no word that
---writes outside its strings. A false answer only means it asks first.
---@param sql string
---@return boolean
function M.reads(sql)
  -- Strings, quoted names and comments can hold any word, so they go first.
  local bare = sql:gsub("'[^']*'", "''"):gsub('"[^"]*"', '""'):gsub('/%*.-%*/', ' '):gsub('%-%-[^\n]*', ' ')
  bare = vim.trim(bare):gsub(';%s*$', ''):lower()

  if bare:find(';', 1, true) then
    return false
  end

  local first = bare:match('^%a+')

  if first ~= 'select' and first ~= 'with' and first ~= 'values' then
    return false
  end

  -- A WITH can delete, SELECT INTO creates a table and FOR UPDATE locks rows, so a statement
  -- with any of these words counts as one that writes.
  for word in bare:gmatch('%a+') do
    if WRITES[word] then
      return false
    end
  end

  return true
end

---@class java-tools.db.Explain
---@field run string[] Statements in order.
---@field show integer The statement whose result is the plan.
---@field cleanup? string[] Run whatever happens, on the same connection.

local PLAN = {
  PostgreSQL = { plan = 'EXPLAIN %s', analyze = 'EXPLAIN (ANALYZE, BUFFERS) %s' },
  MySQL = { plan = 'EXPLAIN FORMAT=TREE %s', analyze = 'EXPLAIN ANALYZE %s' },
  MariaDB = { plan = 'EXPLAIN %s', analyze = 'ANALYZE %s' },
  H2 = { plan = 'EXPLAIN %s', analyze = 'EXPLAIN ANALYZE %s' },
  HSQLDB = { plan = 'EXPLAIN PLAN FOR %s' },
  SQLite = { plan = 'EXPLAIN QUERY PLAN %s' },
}

---How to get the plan of a statement, or nil and why. Analyzing runs the statement, so it
---is only offered for statements that read.
---@param kind java-tools.db.Kind
---@param sql string
---@param analyze? boolean
---@param version? string The database version, for MySQL before 8.0.16 that has no tree format.
---@return java-tools.db.Explain|nil, string|nil err
function M.explain(kind, sql, analyze, version)
  sql = vim.trim(sql):gsub(';%s*$', '')

  if analyze and not M.reads(sql) then
    return nil, 'Analyzing runs the statement, so it is only done for statements that read'
  end

  if kind == 'Oracle' then
    if analyze then
      -- Row statistics for the session measure the run without a hint spliced into the SQL,
      -- and the last cursor of the session is the statement just run.
      return {
        run = {
          'ALTER SESSION SET statistics_level = ALL',
          sql,
          "SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'))",
        },
        show = 3,
        cleanup = { 'ALTER SESSION SET statistics_level = TYPICAL' },
      }
    end

    return {
      run = { 'EXPLAIN PLAN FOR ' .. sql, 'SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY())' },
      show = 2,
    }
  end

  if kind == 'SQL Server' then
    local option = analyze and 'STATISTICS PROFILE' or 'SHOWPLAN_TEXT'

    return {
      run = { 'SET ' .. option .. ' ON', sql },
      show = 2,
      cleanup = { 'SET ' .. option .. ' OFF' },
    }
  end

  local forms = PLAN[kind]

  if not forms then
    return nil, 'Plans of ' .. kind .. ' are not supported'
  end

  local form = forms.plan

  if analyze then
    form = forms.analyze
  end

  if not form then
    return nil, kind .. ' has no measured plan'
  end

  if kind == 'MySQL' and not analyze and version and vim.version.lt(version:match('^[%d.]+') or '0', '8.0.16') then
    form = 'EXPLAIN %s'
  end

  if kind == 'MySQL' and analyze and version and vim.version.lt(version:match('^[%d.]+') or '0', '8.0.18') then
    return nil, 'EXPLAIN ANALYZE needs MySQL 8.0.18 or newer'
  end

  return { run = { form:format(sql) }, show = 1 }
end

return M
