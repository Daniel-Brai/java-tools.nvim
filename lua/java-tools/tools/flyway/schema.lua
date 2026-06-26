---@mod java-tools.tools.flyway.schema schema from migrations
---
---@brief [[
---Builds the database schema a project ends up with by replaying its migrations in
---version order: CREATE, ALTER, DROP and RENAME of tables, columns, indexes,
---constraints and sequences. The SQL reader is forgiving and dialect agnostic, with
---PostgreSQL first. Statements it does not understand are skipped.
---
---Sources, in this order:
---  1. Flyway migrations in `spring.flyway.locations`, `db/migration` by default.
---  2. Without any, the schema.sql files Spring runs (`spring.sql.init.schema-locations`,
---     else `schema*.sql` under src/main/resources).
---
---The schema is cached and rebuilt when a file or an open buffer of one changes.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---@class java-tools.sql.Token
---@field t 'ident'|'quoted'|'string'|'number'|'op'|'param'
---@field v string
---@field u string Uppercased value, for keywords.
---@field s integer
---@field e integer

---Splits SQL into tokens, dropping whitespace and comments.
---@param text string
---@return java-tools.sql.Token[]
function M.tokenize(text)
  local toks = {}
  local n = #text
  local i = 1
  local byte, find, sub = string.byte, string.find, string.sub

  while i <= n do
    local c = byte(text, i)

    if c == 32 or c == 9 or c == 10 or c == 13 then
      local _, e = find(text, '^%s+', i)
      i = e + 1
    elseif c == 45 and byte(text, i + 1) == 45 then -- --
      local nl = find(text, '\n', i, true)
      i = nl and nl + 1 or n + 1
    elseif c == 35 then -- # MySQL comment
      local nl = find(text, '\n', i, true)
      i = nl and nl + 1 or n + 1
    elseif c == 47 and byte(text, i + 1) == 42 then
      local _, e = find(text, '*/', i + 2, true)
      i = e and e + 1 or n + 1
    elseif c == 39 then -- 'string' with '' escapes
      local j = i + 1

      while j <= n do
        if byte(text, j) == 39 then
          if byte(text, j + 1) == 39 then
            j = j + 2
          else
            break
          end
        else
          j = j + 1
        end
      end

      toks[#toks + 1] = { t = 'string', v = sub(text, i + 1, j - 1), u = '', s = i, e = math.min(j, n) }
      i = j + 1
    elseif c == 34 or c == 96 or c == 91 then -- "quoted" `quoted` [quoted]
      local close = c == 91 and ']' or string.char(c)
      local j = find(text, close, i + 1, true) or n + 1
      local v = sub(text, i + 1, j - 1)
      toks[#toks + 1] = { t = 'quoted', v = v, u = v:upper(), s = i, e = math.min(j, n) }
      i = j + 1
    elseif c == 36 and find(text, '^%$[%w_]*%$', i) then -- $tag$ ... $tag$ (Postgres bodies)
      local _, e = find(text, '^%$[%w_]*%$', i)
      local tag = sub(text, i, e)
      local close = find(text, tag, e + 1, true)
      local stop = close and (close + #tag - 1) or n
      toks[#toks + 1] = { t = 'string', v = sub(text, e + 1, (close or n + 1) - 1), u = '', s = i, e = stop }
      i = stop + 1
    elseif (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 or c >= 128 then
      local _, e = find(text, '^[%w_$\128-\255]+', i)
      local v = sub(text, i, e)
      toks[#toks + 1] = { t = 'ident', v = v, u = v:upper(), s = i, e = e }
      i = e + 1
    elseif c >= 48 and c <= 57 then
      local _, e = find(text, '^[%d.]+', i)
      toks[#toks + 1] = { t = 'number', v = sub(text, i, e), u = '', s = i, e = e }
      i = e + 1
    elseif c == 58 and find(text, '^:[%a_]', i) then -- :param
      local _, e = find(text, '^:[%w_]+', i)
      toks[#toks + 1] = { t = 'param', v = sub(text, i, e), u = '', s = i, e = e }
      i = e + 1
    elseif c == 63 and find(text, '^%?%d*', i) then -- ?1
      local _, e = find(text, '^%?%d*', i)
      toks[#toks + 1] = { t = 'param', v = sub(text, i, e), u = '', s = i, e = e }
      i = e + 1
    else
      local two = sub(text, i, i + 1)
      local v = (two == '::' or two == '<>' or two == '>=' or two == '<=' or two == '!=' or two == '||') and two
        or sub(text, i, i)
      toks[#toks + 1] = { t = 'op', v = v, u = v, s = i, e = i + #v - 1 }
      i = i + #v
    end
  end

  return toks
end

---Splits tokens into statements at top-level semicolons.
---@param toks java-tools.sql.Token[]
---@return java-tools.sql.Token[][]
function M.statements(toks)
  local out, cur = {}, {}
  local depth = 0
  local block = 0

  for _, t in ipairs(toks) do
    if t.t == 'op' and t.v == '(' then
      depth = depth + 1
    elseif t.t == 'op' and t.v == ')' then
      depth = math.max(0, depth - 1)
    elseif t.t == 'ident' and (t.u == 'BEGIN') then
      block = block + 1
    elseif t.t == 'ident' and t.u == 'END' and block > 0 then
      block = block - 1
    end

    if t.t == 'op' and t.v == ';' and depth == 0 and block == 0 then
      if #cur > 0 then
        out[#out + 1] = cur
      end

      cur = {}
    else
      cur[#cur + 1] = t
    end
  end

  if #cur > 0 then
    out[#out + 1] = cur
  end

  return out
end

---@class java-tools.sql.Origin
---@field file string
---@field row integer
---@field col integer
---@field action string

---@class java-tools.sql.Column
---@field name string
---@field type string Lowercased, like `varchar(255)` or `bigint`.
---@field nullable boolean
---@field pk boolean
---@field unique boolean
---@field default? string
---@field identity? boolean
---@field references? { table: string, column?: string }
---@field origin java-tools.sql.Origin Where it was created.
---@field history java-tools.sql.Origin[] Every statement that touched it.

---@class java-tools.sql.Table
---@field name string
---@field columns java-tools.sql.Column[]
---@field by_name table<string, java-tools.sql.Column> Lowercase name to column.
---@field pk string[]
---@field indexes { name: string, columns: string[], unique: boolean, origin: java-tools.sql.Origin }[]
---@field origin java-tools.sql.Origin
---@field history java-tools.sql.Origin[]

---@class java-tools.sql.Schema
---@field tables table<string, java-tools.sql.Table> Lowercase name to table.
---@field sequences table<string, java-tools.sql.Origin>
---@field files string[] Sources replayed, in order.
---@field versions { version: string, description: string, path: string, repeatable: boolean }[]
---@field errors { file: string, row: integer, message: string }[]

local function norm(name)
  -- Drop a schema prefix: public.users becomes users.
  return (name:match('([^.]+)$') or name):lower()
end

---Reads a possibly qualified, possibly quoted name.
local function read_name(st, i)
  local t = st[i]

  if not t or (t.t ~= 'ident' and t.t ~= 'quoted') then
    return nil, i
  end

  local name = t.v
  i = i + 1

  while st[i] and st[i].v == '.' and st[i + 1] and (st[i + 1].t == 'ident' or st[i + 1].t == 'quoted') do
    name = name .. '.' .. st[i + 1].v
    i = i + 2
  end

  return name, i
end

---Skips a balanced parenthesised group starting at `i`.
local function skip_parens(st, i)
  local depth = 0

  while st[i] do
    if st[i].v == '(' then
      depth = depth + 1
    elseif st[i].v == ')' then
      depth = depth - 1

      if depth == 0 then
        return i + 1
      end
    end

    i = i + 1
  end

  return i
end

---Text of tokens i..j joined for display.
local function join(st, i, j)
  local parts = {}

  for k = i, j do
    local t = st[k]

    if t then
      local v = t.t == 'string' and ("'" .. t.v .. "'") or t.v

      if #parts > 0 and not (t.v == '(' or t.v == ')' or t.v == ',' or parts[#parts] == '(') then
        parts[#parts + 1] = ' '
      end

      parts[#parts + 1] = v
    end
  end

  return table.concat(parts):lower()
end

local CONSTRAINT_WORDS = {
  NOT = true,
  NULL = true,
  PRIMARY = true,
  UNIQUE = true,
  DEFAULT = true,
  REFERENCES = true,
  CHECK = true,
  CONSTRAINT = true,
  GENERATED = true,
  AUTO_INCREMENT = true,
  COLLATE = true,
  COMMENT = true,
  IDENTITY = true,
  ON = true,
  AUTOINCREMENT = true,
}

---Parses a column definition from st[i] up to the end index (exclusive).
---@return java-tools.sql.Column|nil
local function column_def(st, i, stop, origin)
  local name
  name, i = read_name(st, i)

  if not name then
    return nil
  end

  -- Type: words and an optional (...) up to the first constraint keyword.
  local ts = i

  while i < stop do
    local t = st[i]

    if t.t == 'ident' and CONSTRAINT_WORDS[t.u] and i > ts then
      break
    end

    if t.v == '(' then
      i = skip_parens(st, i)
    else
      i = i + 1
    end
  end

  local col = {
    name = name,
    type = join(st, ts, i - 1),
    nullable = true,
    pk = false,
    unique = false,
    origin = origin,
    history = { origin },
  }

  while i < stop do
    local t = st[i]

    if t.u == 'NOT' and st[i + 1] and st[i + 1].u == 'NULL' then
      col.nullable = false
      i = i + 2
    elseif t.u == 'NULL' then
      i = i + 1
    elseif t.u == 'PRIMARY' then
      col.pk = true
      col.nullable = false
      i = i + 2
    elseif t.u == 'UNIQUE' then
      col.unique = true
      i = i + 1
    elseif t.u == 'DEFAULT' then
      local ds = i + 1
      i = i + 1

      if st[i] and st[i].v == '(' then
        i = skip_parens(st, i)
      else
        i = i + 1

        -- Function calls and casts: now(), 'x'::text
        while i < stop and (st[i].v == '(' or st[i].v == '::') do
          if st[i].v == '(' then
            i = skip_parens(st, i)
          else
            i = i + 2
          end
        end
      end

      col.default = join(st, ds, i - 1)
    elseif t.u == 'REFERENCES' then
      local tbl
      tbl, i = read_name(st, i + 1)
      local rc

      if st[i] and st[i].v == '(' then
        rc = st[i + 1] and st[i + 1].v
        i = skip_parens(st, i)
      end

      col.references = tbl and { table = norm(tbl), column = rc and rc:lower() } or nil
    elseif t.u == 'GENERATED' or t.u == 'AUTO_INCREMENT' or t.u == 'IDENTITY' or t.u == 'AUTOINCREMENT' then
      col.identity = true
      i = i + 1
    elseif t.v == '(' then
      i = skip_parens(st, i)
    else
      i = i + 1
    end
  end

  if col.type:match('serial') then
    col.identity = true
  end

  return col
end

---Names inside a parenthesised list at st[i] = '('.
local function name_list(st, i)
  local names = {}
  local stop = skip_parens(st, i)

  for k = i + 1, stop - 2 do
    if (st[k].t == 'ident' or st[k].t == 'quoted') and (st[k - 1].v == '(' or st[k - 1].v == ',') then
      names[#names + 1] = st[k].v:lower()
    end
  end

  return names, stop
end

---@param schema java-tools.sql.Schema
---@param tbl java-tools.sql.Table
---@param col java-tools.sql.Column
local function add_column(schema, tbl, col)
  local key = col.name:lower()
  local _ = schema

  if tbl.by_name[key] then
    for k, c in ipairs(tbl.columns) do
      if c.name:lower() == key then
        tbl.columns[k] = col
      end
    end
  else
    tbl.columns[#tbl.columns + 1] = col
  end

  tbl.by_name[key] = col

  if col.pk and not vim.list_contains(tbl.pk, key) then
    tbl.pk[#tbl.pk + 1] = key
  end
end

---Table-level constraint at st[i] (CONSTRAINT x ..., PRIMARY KEY (...), FOREIGN KEY ..., UNIQUE (...)).
local function table_constraint(tbl, st, i, stop)
  if st[i].u == 'CONSTRAINT' then
    i = i + 2
  end

  local t = st[i]

  if not t then
    return
  end

  if t.u == 'PRIMARY' and st[i + 2] and st[i + 2].v == '(' then
    local names = name_list(st, i + 2)

    for _, nm in ipairs(names) do
      if not vim.list_contains(tbl.pk, nm) then
        tbl.pk[#tbl.pk + 1] = nm
      end

      if tbl.by_name[nm] then
        tbl.by_name[nm].pk = true
        tbl.by_name[nm].nullable = false
      end
    end
  elseif t.u == 'FOREIGN' and st[i + 2] and st[i + 2].v == '(' then
    local names, j = name_list(st, i + 2)

    while j < stop and st[j].u ~= 'REFERENCES' do
      j = j + 1
    end

    local ref = read_name(st, j + 1)

    if ref then
      for _, nm in ipairs(names) do
        if tbl.by_name[nm] then
          tbl.by_name[nm].references = { table = norm(ref) }
        end
      end
    end
  elseif t.u == 'UNIQUE' then
    local k = i + 1

    while k < stop and st[k].v ~= '(' do
      k = k + 1
    end

    if st[k] then
      local names = name_list(st, k)

      if #names == 1 and tbl.by_name[names[1]] then
        tbl.by_name[names[1]].unique = true
      end
    end
  end
end

local function is_constraint_start(t)
  return t
    and (t.u == 'CONSTRAINT' or t.u == 'PRIMARY' or t.u == 'FOREIGN' or t.u == 'UNIQUE' or t.u == 'CHECK')
    and true
end

---Applies one statement to the schema.
---@param schema java-tools.sql.Schema
---@param st java-tools.sql.Token[]
---@param origin_of fun(t: java-tools.sql.Token, action: string): java-tools.sql.Origin
local function apply(schema, st, origin_of)
  local u1, u2 = st[1] and st[1].u, st[2] and st[2].u

  if u1 == 'CREATE' then
    local i = 2

    -- CREATE [OR REPLACE] [GLOBAL|LOCAL] [TEMPORARY|TEMP|UNLOGGED] TABLE
    while
      st[i]
      and (
        st[i].u == 'OR'
        or st[i].u == 'REPLACE'
        or st[i].u == 'TEMPORARY'
        or st[i].u == 'TEMP'
        or st[i].u == 'UNLOGGED'
        or st[i].u == 'GLOBAL'
        or st[i].u == 'LOCAL'
      )
    do
      i = i + 1
    end

    if st[i] and st[i].u == 'TABLE' then
      i = i + 1

      if st[i] and st[i].u == 'IF' then
        i = i + 3
      end

      local name
      name, i = read_name(st, i)

      if not name or not st[i] or st[i].v ~= '(' then
        return
      end

      local key = norm(name)
      local origin = origin_of(st[i - 1], 'create table')
      local tbl = {
        name = name:match('([^.]+)$'),
        columns = {},
        by_name = {},
        pk = {},
        indexes = {},
        origin = origin,
        history = { origin },
      }
      schema.tables[key] = tbl

      -- Each comma-separated item inside the parens.
      local stop = skip_parens(st, i) - 1
      local k = i + 1

      while k < stop do
        local item_start = k
        local depth = 0

        while k < stop do
          if st[k].v == '(' then
            depth = depth + 1
          elseif st[k].v == ')' then
            depth = depth - 1
          elseif st[k].v == ',' and depth == 0 then
            break
          end

          k = k + 1
        end

        if is_constraint_start(st[item_start]) then
          table_constraint(tbl, st, item_start, k)
        elseif st[item_start].u == 'INDEX' or st[item_start].u == 'KEY' then
          -- MySQL inline index
        else
          local col = column_def(st, item_start, k, origin_of(st[item_start], 'create column'))

          if col then
            add_column(schema, tbl, col)
          end
        end

        k = k + 1
      end
    elseif st[i] and (st[i].u == 'INDEX' or (st[i].u == 'UNIQUE' and st[i + 1] and st[i + 1].u == 'INDEX')) then
      local unique = st[i].u == 'UNIQUE'
      i = i + (unique and 2 or 1)

      if st[i] and st[i].u == 'CONCURRENTLY' then
        i = i + 1
      end

      if st[i] and st[i].u == 'IF' then
        i = i + 3
      end

      local iname = st[i] and st[i].u ~= 'ON' and st[i].v or nil

      while st[i] and st[i].u ~= 'ON' do
        i = i + 1
      end

      local tname
      tname, i = read_name(st, i + 1)

      while st[i] and st[i].v ~= '(' do
        i = i + 1
      end

      local tbl = tname and schema.tables[norm(tname)]

      if tbl and st[i] then
        local cols = name_list(st, i)
        tbl.indexes[#tbl.indexes + 1] = {
          name = iname or '',
          columns = cols,
          unique = unique,
          origin = origin_of(st[1], 'create index'),
        }

        if unique and #cols == 1 and tbl.by_name[cols[1]] then
          tbl.by_name[cols[1]].unique = true
        end
      end
    elseif st[i] and st[i].u == 'SEQUENCE' then
      i = i + 1

      if st[i] and st[i].u == 'IF' then
        i = i + 3
      end

      local name = read_name(st, i)

      if name then
        schema.sequences[norm(name)] = origin_of(st[i], 'create sequence')
      end
    end
  elseif u1 == 'DROP' and u2 == 'TABLE' then
    local i = 3

    if st[i] and st[i].u == 'IF' then
      i = i + 2
    end

    while st[i] do
      local name
      name, i = read_name(st, i)

      if name then
        schema.tables[norm(name)] = nil
      end

      if st[i] and st[i].v == ',' then
        i = i + 1
      else
        break
      end
    end
  elseif u1 == 'DROP' and u2 == 'SEQUENCE' then
    local i = 3

    if st[i] and st[i].u == 'IF' then
      i = i + 2
    end

    local name = read_name(st, i)

    if name then
      schema.sequences[norm(name)] = nil
    end
  elseif u1 == 'RENAME' and u2 == 'TABLE' then
    local from, i = read_name(st, 3)
    local to = st[i] and st[i].u == 'TO' and read_name(st, i + 1)

    if from and to and schema.tables[norm(from)] then
      local tbl = schema.tables[norm(from)]
      schema.tables[norm(from)] = nil
      tbl.name = to:match('([^.]+)$')
      schema.tables[norm(to)] = tbl
    end
  elseif u1 == 'ALTER' and u2 == 'TABLE' then
    local i = 3

    if st[i] and st[i].u == 'IF' then
      i = i + 2
    end

    if st[i] and st[i].u == 'ONLY' then
      i = i + 1
    end

    local name
    name, i = read_name(st, i)

    if not name then
      return
    end

    local key = norm(name)
    local tbl = schema.tables[key]

    if not tbl then
      return
    end

    table.insert(tbl.history, origin_of(st[1], 'alter table'))

    -- Actions separated by top-level commas.
    while st[i] do
      local s = i
      local depth = 0

      while st[i] do
        if st[i].v == '(' then
          depth = depth + 1
        elseif st[i].v == ')' then
          depth = depth - 1
        elseif st[i].v == ',' and depth == 0 then
          break
        end

        i = i + 1
      end

      local stop = i
      local a = st[s]

      if a.u == 'ADD' then
        local k = s + 1

        if st[k] and st[k].u == 'COLUMN' then
          k = k + 1
        end

        if st[k] and st[k].u == 'IF' then
          k = k + 3
        end

        if is_constraint_start(st[k]) then
          table_constraint(tbl, st, k, stop)
        elseif st[k] and (st[k].u == 'INDEX' or st[k].u == 'KEY') then
          -- MySQL ADD INDEX
        elseif st[k] then
          local col = column_def(st, k, stop, origin_of(st[k], 'add column'))

          if col then
            add_column(schema, tbl, col)
          end
        end
      elseif a.u == 'DROP' then
        local k = s + 1

        if st[k] and st[k].u == 'COLUMN' then
          k = k + 1
        end

        if st[k] and st[k].u == 'IF' then
          k = k + 2
        end

        if st[k] and st[k].u ~= 'CONSTRAINT' and st[k].u ~= 'PRIMARY' and st[k].u ~= 'FOREIGN' then
          local cname = st[k].v:lower()

          if tbl.by_name[cname] then
            tbl.by_name[cname] = nil

            for idx, c in ipairs(tbl.columns) do
              if c.name:lower() == cname then
                table.remove(tbl.columns, idx)
                break
              end
            end
          end
        end
      elseif a.u == 'RENAME' then
        local k = s + 1

        if st[k] and st[k].u == 'TO' then
          local to = read_name(st, k + 1)

          if to then
            schema.tables[key] = nil
            tbl.name = to:match('([^.]+)$')
            schema.tables[norm(to)] = tbl
            key = norm(to)
          end
        else
          if st[k] and st[k].u == 'COLUMN' then
            k = k + 1
          end

          local from = st[k] and st[k].v:lower()
          local to = st[k + 2] and st[k + 1] and st[k + 1].u == 'TO' and st[k + 2].v

          if from and to and tbl.by_name[from] then
            local col = tbl.by_name[from]
            tbl.by_name[from] = nil
            col.name = to
            tbl.by_name[to:lower()] = col
            table.insert(col.history, origin_of(st[k], 'rename column'))
          end
        end
      elseif a.u == 'ALTER' or a.u == 'MODIFY' or a.u == 'CHANGE' then
        local k = s + 1

        if st[k] and st[k].u == 'COLUMN' then
          k = k + 1
        end

        local cname = st[k] and st[k].v:lower()
        local col = cname and tbl.by_name[cname]

        if a.u == 'MODIFY' and col then
          local nc = column_def(st, k, stop, col.origin)

          if nc then
            nc.history = col.history
            table.insert(nc.history, origin_of(st[k], 'modify column'))
            add_column(schema, tbl, nc)
          end
        elseif a.u == 'CHANGE' and col then
          local nc = column_def(st, k + 1, stop, col.origin)

          if nc then
            tbl.by_name[cname] = nil

            for idx, c in ipairs(tbl.columns) do
              if c == col then
                tbl.columns[idx] = nc
              end
            end

            tbl.by_name[nc.name:lower()] = nc
            nc.history = col.history
            table.insert(nc.history, origin_of(st[k], 'change column'))
          end
        elseif col then
          table.insert(col.history, origin_of(st[k], 'alter column'))
          local w = st[k + 1]
          local w2 = st[k + 2]

          if w and (w.u == 'TYPE' or (w.u == 'SET' and w2 and w2.u == 'DATA')) then
            local ts = w.u == 'TYPE' and k + 2 or k + 4
            local te = ts

            while te < stop and st[te].u ~= 'USING' and st[te].u ~= 'COLLATE' do
              te = te + 1
            end

            col.type = join(st, ts, te - 1)
          elseif w and w.u == 'SET' and w2 and w2.u == 'NOT' then
            col.nullable = false
          elseif w and w.u == 'DROP' and w2 and w2.u == 'NOT' then
            col.nullable = true
          elseif w and w.u == 'SET' and w2 and w2.u == 'DEFAULT' then
            col.default = join(st, k + 3, stop - 1)
          elseif w and w.u == 'DROP' and w2 and w2.u == 'DEFAULT' then
            col.default = nil
          end
        end
      end

      i = stop + 1
    end
  end
end

---Replays SQL text into `schema`.
---@param schema java-tools.sql.Schema
---@param text string
---@param file string
function M.replay(schema, text, file)
  local starts = require('java-tools.java.scanner').line_starts(text)
  local rc = require('java-tools.java.scanner').rc

  local function origin_of(t, action)
    local row, col = rc(starts, t and t.s or 1)
    return { file = file, row = row, col = col, action = action }
  end

  for _, st in ipairs(M.statements(M.tokenize(text))) do
    local ok, err = pcall(apply, schema, st, origin_of)

    if not ok then
      local row = rc(starts, st[1].s)
      table.insert(schema.errors, { file = file, row = row, message = tostring(err) })
    end
  end
end

---@return java-tools.sql.Schema
function M.empty()
  return { tables = {}, sequences = {}, files = {}, versions = {}, errors = {} }
end

---Compares Flyway versions: `1.2` < `1.10` < `2`.
---@param a string
---@param b string
---@return boolean
function M.version_lt(a, b)
  local pa, pb = {}, {}

  for x in a:gmatch('%d+') do
    pa[#pa + 1] = tonumber(x)
  end

  for x in b:gmatch('%d+') do
    pb[#pb + 1] = tonumber(x)
  end

  for i = 1, math.max(#pa, #pb) do
    local x, y = pa[i] or 0, pb[i] or 0

    if x ~= y then
      return x < y
    end
  end

  return false
end

---Reads `key=value` from the project's application.properties or `key: value` from yml (flat keys only).
---@param root string
---@param key string
---@return string|nil
function M.app_property(root, key)
  for _, dir in ipairs(require('java-tools.core.project').source_dirs(root, 'resources')) do
    local props = util.read_file(vim.fs.joinpath(dir, 'application.properties'))

    if props then
      local v = props:match('\n%s*' .. util.pesc(key) .. '%s*[=:]%s*([^\n]+)')
        or props:match('^%s*' .. util.pesc(key) .. '%s*[=:]%s*([^\n]+)')

      if v then
        return vim.trim(v)
      end
    end

    for _, y in ipairs { 'application.yml', 'application.yaml' } do
      local yml = util.read_file(vim.fs.joinpath(dir, y))

      if yml then
        local last = key:match('([^.]+)$')
        local v = yml:match('\n%s*' .. util.pesc(last) .. ':%s*([^\n#]+)')

        if v and vim.trim(v) ~= '' then
          return vim.trim(v)
        end
      end
    end
  end
end

local dialects = {} ---@type table<string, string>

---The database a project talks to: postgresql, mysql, mariadb, h2, oracle, sqlserver or hsqldb.
---Read from spring.datasource.url, then from the JDBC driver among the dependencies.
---@param root string
---@return string
function M.dialect(root)
  local project = require('java-tools.core.project').get(root)
  local key = root .. project.stamp

  if dialects[key] then
    return dialects[key]
  end

  local url = M.app_property(root, 'spring.datasource.url') or ''
  local text = project.text:lower()
  local found = 'postgresql'

  for _, d in ipairs { 'postgresql', 'mysql', 'mariadb', 'oracle', 'sqlserver', 'h2', 'hsqldb' } do
    if url:find('jdbc:' .. d, 1, true) then
      dialects[key] = d
      return d
    end
  end

  if text:find('postgresql', 1, true) then
    found = 'postgresql'
  elseif text:find('mysql', 1, true) then
    found = 'mysql'
  elseif text:find('mariadb', 1, true) then
    found = 'mariadb'
  elseif text:find('ojdbc', 1, true) then
    found = 'oracle'
  elseif text:find('mssql', 1, true) then
    found = 'sqlserver'
  elseif text:find('com.h2database', 1, true) or text:find('<artifactid>h2</artifactid>', 1, true) then
    found = 'h2'
  end

  dialects[key] = found

  return found
end

---Every database the project runs against: the main one, plus the embedded database
---that @DataJpaTest swaps in when H2, HSQLDB or Derby is on the classpath.
---@param root string
---@return string[]
function M.dialects(root)
  local main = M.dialect(root)
  local list = { main }
  local text = require('java-tools.core.project').get(root).text:lower()

  local embedded = (text:find('com.h2database', 1, true) or text:find('<artifactid>h2</artifactid>', 1, true)) and 'h2'
    or (text:find('hsqldb', 1, true) and 'hsqldb')

  if embedded and embedded ~= main then
    table.insert(list, embedded)
  end

  return list
end

---Folders that hold the project's Flyway migrations.
---@param root string
---@return string[]
function M.migration_dirs(root)
  local project = require('java-tools.core.project')
  local res = project.source_dirs(root, 'resources')
  local dirs = {}
  local locations = M.app_property(root, 'spring.flyway.locations') or 'classpath:db/migration'

  for loc in locations:gmatch('[^,]+') do
    loc = vim.trim(loc)
    local fs = loc:match('^filesystem:(.+)')

    if fs then
      local p = vim.fs.normalize(vim.fs.joinpath(root, fs))

      if util.is_dir(p) then
        dirs[#dirs + 1] = p
      end
    else
      local rel = loc:gsub('^classpath:', ''):gsub('{vendor}', '*')

      for _, r in ipairs(res) do
        for _, p in ipairs(vim.fn.glob(vim.fs.joinpath(r, rel), true, true)) do
          if util.is_dir(p) then
            dirs[#dirs + 1] = p
          end
        end
      end
    end
  end

  return dirs
end

---@class java-tools.flyway.Migration
---@field version string|nil Nil for repeatable ones.
---@field description string
---@field path string
---@field repeatable boolean

---Migrations of a project, in the order Flyway runs them.
---@param root string
---@return java-tools.flyway.Migration[]
function M.migrations(root)
  local list = {}

  for _, dir in ipairs(M.migration_dirs(root)) do
    for name, kind in vim.fs.dir(dir, { depth = 10 }) do
      if kind == 'file' and name:match('%.sql$') then
        local base = vim.fs.basename(name)
        local v, d = base:match('^[Vv]([%d._]+)__(.+)%.sql$')
        local r = base:match('^[Rr]__(.+)%.sql$')

        if v then
          list[#list + 1] = {
            version = v:gsub('_', '.'),
            description = d:gsub('_', ' '),
            path = vim.fs.joinpath(dir, name),
            repeatable = false,
          }
        elseif r then
          list[#list + 1] =
            { version = nil, description = r:gsub('_', ' '), path = vim.fs.joinpath(dir, name), repeatable = true }
        end
      end
    end
  end

  table.sort(list, function(a, b)
    if a.repeatable ~= b.repeatable then
      return not a.repeatable
    end

    if a.repeatable then
      return a.description < b.description
    end

    return M.version_lt(a.version, b.version)
  end)

  return list
end

---schema.sql files Spring runs when there is no Flyway.
---@param root string
---@return string[]
local function init_scripts(root)
  local files = {}
  local loc = M.app_property(root, 'spring.sql.init.schema-locations')

  for _, r in ipairs(require('java-tools.core.project').source_dirs(root, 'resources')) do
    if loc then
      for l in loc:gmatch('[^,]+') do
        local rel = vim.trim(l):gsub('^optional:', ''):gsub('^classpath:', '')
        local p = vim.fs.joinpath(r, rel)

        if util.exists(p) then
          files[#files + 1] = p
        end
      end
    else
      for name, kind in vim.fs.dir(r, { depth = 3 }) do
        if kind == 'file' and vim.fs.basename(name):match('^schema.*%.sql$') then
          files[#files + 1] = vim.fs.joinpath(r, name)
        end
      end
    end
  end

  table.sort(files)

  return files
end

local cache = {} ---@type table<string, { stamp: string, schema: java-tools.sql.Schema }>

---@param files string[]
local function stamp_of(files)
  local parts = {}

  for _, f in ipairs(files) do
    local buf = vim.fn.bufnr(f)

    if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
      parts[#parts + 1] = f .. '#' .. vim.api.nvim_buf_get_changedtick(buf)
    else
      parts[#parts + 1] = f .. '@' .. tostring(util.mtime(f))
    end
  end

  return table.concat(parts, '|')
end

---The schema of a project, from cache when nothing changed.
---@param root string
---@return java-tools.sql.Schema
function M.get(root)
  -- A Liquibase project builds its schema from changelogs. JPA checks and SQL
  -- completion read it through here either way.
  local liquibase = require('java-tools.core.tools').get('liquibase')

  if liquibase and liquibase.active(root) then
    return liquibase.schema(root)
  end

  local migrations = M.migrations(root)
  local files = vim.tbl_map(function(m)
    return m.path
  end, migrations)

  if #files == 0 then
    files = init_scripts(root)
  end

  local stamp = stamp_of(files)
  local c = cache[root]

  if c and c.stamp == stamp then
    return c.schema
  end

  local schema = M.empty()
  schema.files = files
  schema.versions = migrations

  for _, f in ipairs(files) do
    local text = util.file_text(f)

    if text then
      M.replay(schema, text, f)
    end
  end

  cache[root] = { stamp = stamp, schema = schema }

  return schema
end

---@param schema java-tools.sql.Schema
---@param name string
---@return java-tools.sql.Table|nil
function M.table(schema, name)
  return schema.tables[norm(name)]
end

return M
