---@mod java-tools.tools.jpa.jpql JPQL and HQL analysis
---
---@brief [[
---Reads JPQL/HQL against the project's entities: which aliases stand for which
---entities, whether each path like `u.roles.name` exists, and what can come next at
---a position. Works on partial queries, so completion works while typing.
---
---Offsets are 1-based byte offsets into the query text.
---@brief ]]

local sql = require('java-tools.tools.flyway.schema')

local M = {}

local function util_lower(s)
  return s:sub(1, 1):lower() .. s:sub(2)
end

M.KEYWORDS = {
  'SELECT',
  'FROM',
  'WHERE',
  'JOIN',
  'LEFT JOIN',
  'INNER JOIN',
  'JOIN FETCH',
  'LEFT JOIN FETCH',
  'ON',
  'AND',
  'OR',
  'NOT',
  'IN',
  'IS NULL',
  'IS NOT NULL',
  'IS EMPTY',
  'IS NOT EMPTY',
  'MEMBER OF',
  'LIKE',
  'BETWEEN',
  'ORDER BY',
  'GROUP BY',
  'HAVING',
  'DISTINCT',
  'NEW',
  'AS',
  'ASC',
  'DESC',
  'UPDATE',
  'SET',
  'DELETE',
  'EXISTS',
  'CASE',
  'WHEN',
  'THEN',
  'ELSE',
  'END',
  'TREAT',
  'TYPE',
  'KEY',
  'VALUE',
  'ENTRY',
  'LIMIT',
  'OFFSET',
  -- HQL (Hibernate 6 and 7)
  'INSERT INTO',
  'VALUES',
  'UNION',
  'UNION ALL',
  'INTERSECT',
  'EXCEPT',
  'FETCH FIRST',
  'ROWS ONLY',
  'WITH',
  'RIGHT JOIN',
  'FULL JOIN',
  'CROSS JOIN',
  'NULLS FIRST',
  'NULLS LAST',
  'FILTER',
  'OVER',
  'PARTITION BY',
  'ILIKE',
  'ESCAPE',
}

M.FUNCTIONS = {
  { 'COUNT', 'COUNT(${1:alias})', 'Number of results' },
  { 'SUM', 'SUM(${1:path})', 'Sum' },
  { 'AVG', 'AVG(${1:path})', 'Average' },
  { 'MIN', 'MIN(${1:path})', 'Minimum' },
  { 'MAX', 'MAX(${1:path})', 'Maximum' },
  { 'UPPER', 'UPPER(${1:path})', 'Upper case' },
  { 'LOWER', 'LOWER(${1:path})', 'Lower case' },
  { 'TRIM', 'TRIM(${1:path})', 'Trim spaces' },
  { 'LENGTH', 'LENGTH(${1:path})', 'String length' },
  { 'CONCAT', 'CONCAT(${1:a}, ${2:b})', 'Concatenate strings' },
  { 'SUBSTRING', 'SUBSTRING(${1:path}, ${2:start}, ${3:length})', 'Part of a string' },
  { 'LOCATE', 'LOCATE(${1:search}, ${2:path})', 'Position of a substring' },
  { 'COALESCE', 'COALESCE(${1:a}, ${2:b})', 'First non-null value' },
  { 'NULLIF', 'NULLIF(${1:a}, ${2:b})', 'Null when equal' },
  { 'SIZE', 'SIZE(${1:collection})', 'Size of a collection' },
  { 'ABS', 'ABS(${1:x})', 'Absolute value' },
  { 'MOD', 'MOD(${1:a}, ${2:b})', 'Remainder' },
  { 'SQRT', 'SQRT(${1:x})', 'Square root' },
  { 'CURRENT_DATE', 'CURRENT_DATE', 'Today' },
  { 'CURRENT_TIME', 'CURRENT_TIME', 'Now (time)' },
  { 'CURRENT_TIMESTAMP', 'CURRENT_TIMESTAMP', 'Now (timestamp)' },
  { 'LOCAL DATE', 'LOCAL DATE', 'Today, as LocalDate' },
  { 'LOCAL DATETIME', 'LOCAL DATETIME', 'Now, as LocalDateTime' },
  { 'FUNCTION', "FUNCTION('${1:name}', ${2:args})", 'Call a database function' },
  { 'CAST', 'CAST(${1:x} AS ${2:String})', 'Convert a value (HQL)' },
  { 'EXTRACT', 'EXTRACT(${1:YEAR} FROM ${2:path})', 'Part of a date (HQL)' },
  { 'STR', 'STR(${1:x})', 'Convert to string (HQL)' },
  { 'FORMAT', "FORMAT(${1:date} AS '${2:yyyy-MM-dd}')", 'Format a date (HQL)' },
  { 'LISTAGG', "LISTAGG(${1:path}, '${2:, }')", 'Join values of a group (HQL)' },
  { 'LEFT', 'LEFT(${1:s}, ${2:n})', 'Leftmost characters (HQL)' },
  { 'RIGHT', 'RIGHT(${1:s}, ${2:n})', 'Rightmost characters (HQL)' },
  { 'REPLACE', 'REPLACE(${1:s}, ${2:from}, ${3:to})', 'Replace text (HQL)' },
  { 'POSITION', 'POSITION(${1:part} IN ${2:s})', 'Position of a substring (HQL)' },
  { 'TRUNC', 'TRUNC(${1:x})', 'Truncate a number or date (HQL)' },
  { 'ROUND', 'ROUND(${1:x}, ${2:digits})', 'Round a number (HQL)' },
  { 'CEILING', 'CEILING(${1:x})', 'Round up (HQL)' },
  { 'FLOOR', 'FLOOR(${1:x})', 'Round down (HQL)' },
  { 'YEAR', 'YEAR(${1:date})', 'Year of a date (HQL)' },
  { 'MONTH', 'MONTH(${1:date})', 'Month of a date (HQL)' },
  { 'DAY', 'DAY(${1:date})', 'Day of a date (HQL)' },
  { 'ID', 'ID(${1:alias})', 'Identifier of an entity (HQL)' },
  { 'VERSION', 'VERSION(${1:alias})', 'Version of an entity (HQL)' },
  { 'ELEMENTS', 'ELEMENTS(${1:collection})', 'Elements of a collection (HQL)' },
  { 'INDICES', 'INDICES(${1:list})', 'Indexes of a list (HQL)' },
  { 'ROW_NUMBER', 'ROW_NUMBER() OVER (${1:ORDER BY x})', 'Window function (HQL)' },
  { 'ARRAY_CONTAINS', 'ARRAY_CONTAINS(${1:array}, ${2:value})', 'Array contains a value (HQL 6.4+)' },
  { 'JSON_VALUE', "JSON_VALUE(${1:json}, '${2:$.path}')", 'Value from JSON (HQL 7)' },
}

local CLAUSE = {
  SELECT = true,
  FROM = true,
  WHERE = true,
  JOIN = true,
  ON = true,
  AND = true,
  OR = true,
  ORDER = true,
  GROUP = true,
  HAVING = true,
  SET = true,
  UPDATE = true,
  DELETE = true,
  LEFT = true,
  RIGHT = true,
  INNER = true,
  OUTER = true,
  FETCH = true,
  WITH = true,
  BY = true,
  AS = true,
  LIMIT = true,
  OFFSET = true,
  NOT = true,
  IN = true,
  IS = true,
  CASE = true,
  WHEN = true,
  THEN = true,
  ELSE = true,
  END = true,
  NEW = true,
  DISTINCT = true,
  UNION = true,
  INTO = true,
  VALUES = true,
  INTERSECT = true,
  EXCEPT = true,
  CROSS = true,
  FULL = true,
  EXISTS = true,
  ASC = true,
  DESC = true,
}

---@class java-tools.jpql.Alias
---@field name string
---@field entity? string Entity class name it stands for.
---@field path? string Path it was joined from, like `u.roles`.
---@field s integer
---@field e integer

---@class java-tools.jpql.Analysis
---@field aliases table<string, java-tools.jpql.Alias> Lowercase alias to alias.
---@field diagnostics { s: integer, e: integer, message: string, severity: integer }[]
---@field paths { s: integer, e: integer, segments: { name: string, s: integer, e: integer }[] }[]
---@field entity_refs { name: string, s: integer, e: integer }[]
---@field tokens java-tools.sql.Token[]

---Looks up an entity (or embeddable) by class or JPQL name.
---@param model java-tools.index.Model
---@param name string
---@return java-tools.index.Entity|nil
function M.entity(model, name)
  local simple = name:match('([%w_$]+)$') or name
  return model.entity_names[simple] or model.entities[simple] or model.embeddables[simple]
end

---Resolves `alias.a.b` to the attribute it ends at and the entity that holds it.
---@param model java-tools.index.Model
---@param analysis java-tools.jpql.Analysis
---@param segments string[]
---@return java-tools.index.Entity|nil holder, java-tools.index.Attribute|nil attr, integer|nil bad index of the first segment that does not resolve
function M.resolve(model, analysis, segments)
  local first = segments[1]
  local alias = analysis.aliases[first:lower()]
  local ent

  if alias then
    ent = alias.entity and M.entity(model, alias.entity)
  else
    -- An entity name used as a path root, like in `SELECT Job.title` (rare), or a bad alias.
    ent = M.entity(model, first)

    if not ent then
      return nil, nil, 1
    end
  end

  local attr

  for i = 2, #segments do
    if not ent then
      return nil, nil, i
    end

    attr = ent.by_name[segments[i]]

    if not attr then
      return ent, nil, i
    end

    if i < #segments then
      ent = M.entity(model, attr.target)
    end
  end

  return ent, attr, nil
end

---Analyses a JPQL query.
---@param model java-tools.index.Model
---@param text string
---@return java-tools.jpql.Analysis
function M.analyze(model, text)
  local toks = sql.tokenize(text)
  local a = { aliases = {}, diagnostics = {}, paths = {}, entity_refs = {}, tokens = toks }
  local n = #toks

  local function add_alias(name, tok, entity, path)
    if not CLAUSE[name:upper()] then
      a.aliases[name:lower()] = { name = name, entity = entity, path = path, s = tok.s, e = tok.e }
    end
  end

  -- Reads `x.y.z` starting at toks[i], returns segments and the next index.
  local function path_at(i)
    local segs = { { name = toks[i].v, s = toks[i].s, e = toks[i].e } }
    i = i + 1

    while toks[i] and toks[i].v == '.' and toks[i + 1] and toks[i + 1].t == 'ident' do
      segs[#segs + 1] = { name = toks[i + 1].v, s = toks[i + 1].s, e = toks[i + 1].e }
      i = i + 2
    end

    return segs, i
  end

  -- First pass: range variables (FROM Entity e, UPDATE Entity e, DELETE FROM Entity e) and joins.
  local i = 1
  local in_from = false

  while i <= n do
    local t = toks[i]
    local u = t.u

    if t.t == 'ident' and (u == 'FROM' or u == 'UPDATE' or u == 'INTO') then
      in_from = true
      i = i + 1

      -- Entity [AS] alias (, Entity alias)*
      while toks[i] and toks[i].t == 'ident' and not CLAUSE[toks[i].u] do
        local segs, j = path_at(i)
        local is_path = #segs > 1 and a.aliases[segs[1].name:lower()] ~= nil

        if not is_path then
          local name = table.concat(
            vim.tbl_map(function(s)
              return s.name
            end, segs),
            '.'
          )
          table.insert(a.entity_refs, { name = name, s = segs[1].s, e = segs[#segs].e })

          if toks[j] and toks[j].u == 'AS' then
            j = j + 1
          end

          if toks[j] and toks[j].t == 'ident' and not CLAUSE[toks[j].u] then
            local ent = M.entity(model, name)
            add_alias(toks[j].v, toks[j], ent and ent.class or name)
            j = j + 1
          end
        end

        i = j

        if toks[i] and toks[i].v == ',' then
          i = i + 1
        else
          break
        end
      end
    elseif t.t == 'ident' and u == 'JOIN' then
      i = i + 1

      if toks[i] and toks[i].u == 'FETCH' then
        i = i + 1
      end

      if toks[i] and toks[i].t == 'ident' then
        local segs, j = path_at(i)

        if toks[j] and toks[j].u == 'AS' then
          j = j + 1
        end

        local alias_tok = toks[j] and toks[j].t == 'ident' and not CLAUSE[toks[j].u] and toks[j] or nil

        if #segs > 1 then
          table.insert(a.paths, { s = segs[1].s, e = segs[#segs].e, segments = segs, join = true })

          if alias_tok then
            add_alias(alias_tok.v, alias_tok, nil, segs)
            j = j + 1
          end
        else
          -- Entity join (HQL): JOIN Entity e ON ...
          table.insert(a.entity_refs, { name = segs[1].name, s = segs[1].s, e = segs[1].e })

          if alias_tok then
            local ent = M.entity(model, segs[1].name)
            add_alias(alias_tok.v, alias_tok, ent and ent.class or segs[1].name)
            j = j + 1
          end
        end

        i = j
      end
    else
      i = i + 1
    end
  end

  local _ = in_from

  -- Join aliases take the entity their path ends at, in order since joins chain.
  for _ = 1, 3 do
    for _, al in pairs(a.aliases) do
      if al.path and not al.entity then
        local names = vim.tbl_map(function(s)
          return s.name
        end, al.path)
        local _, attr = M.resolve(model, a, names)

        if attr then
          al.entity = attr.target
        end
      end
    end
  end

  -- Second pass: every other dotted path.
  local known = {}

  for _, p in ipairs(a.paths) do
    known[p.s] = true
  end

  for _, r in ipairs(a.entity_refs) do
    known[r.s] = true
  end

  i = 1

  while i <= n do
    local t = toks[i]

    if
      t.t == 'ident'
      and toks[i + 1]
      and toks[i + 1].v == '.'
      and not known[t.s]
      and (i == 1 or toks[i - 1].v ~= '.')
    then
      local segs, j = path_at(i)

      if #segs > 1 then
        table.insert(a.paths, { s = segs[1].s, e = segs[#segs].e, segments = segs })
      end

      i = j
    else
      i = i + 1
    end
  end

  -- Diagnostics.
  for _, r in ipairs(a.entity_refs) do
    if not M.entity(model, r.name) then
      table.insert(a.diagnostics, {
        s = r.s,
        e = r.e,
        severity = 1,
        message = ("Unknown entity '%s'"):format(r.name),
      })
    end
  end

  for _, p in ipairs(a.paths) do
    local names = vim.tbl_map(function(s)
      return s.name
    end, p.segments)
    local first = names[1]

    if a.aliases[first:lower()] or M.entity(model, first) then
      local holder, _, bad = M.resolve(model, a, names)

      if bad then
        local seg = p.segments[bad]

        if holder then
          table.insert(a.diagnostics, {
            s = seg.s,
            e = seg.e,
            severity = 1,
            message = ("'%s' has no attribute '%s'"):format(holder.name, seg.name),
          })
        else
          local prev = p.segments[bad - 1]
          table.insert(a.diagnostics, {
            s = seg.s,
            e = seg.e,
            severity = 1,
            message = ("Cannot go into '%s': it is not an entity or embeddable"):format(prev and prev.name or first),
          })
        end
      end
    elseif not first:match('^%u') or #a.entity_refs > 0 then
      -- Lowercase roots that aren't aliases are typos of an alias. Capitalised ones may be enum constants.
      if not first:match('^%u') then
        table.insert(a.diagnostics, {
          s = p.segments[1].s,
          e = p.segments[1].e,
          severity = 1,
          message = ("Unknown alias '%s'"):format(first),
        })
      end
    end
  end

  return a
end

---@class java-tools.jpql.Completion
---@field label string
---@field kind integer LSP CompletionItemKind
---@field detail? string
---@field insert? string
---@field snippet? boolean
---@field doc? string

---Completions at `offset` (the cursor sits before text[offset]).
---@param model java-tools.index.Model
---@param text string
---@param offset integer
---@return java-tools.jpql.Completion[] items, integer word_start offset where the word under the cursor starts
function M.complete(model, text, offset)
  local before = text:sub(1, offset - 1)
  local word = before:match('[%w_$]*$') or ''
  local word_start = offset - #word
  local items = {}
  local kinds = vim.lsp.protocol.CompletionItemKind

  -- Analyse the query with the partial word removed, so a half-typed path doesn't confuse it.
  local a = M.analyze(model, text)

  -- Path completion: `alias.attr.` before the word.
  local chain = before:sub(1, word_start - 1):match('([%w_$%.]+)%.$')

  if chain then
    local segs = vim.split(chain, '.', { plain = true })
    local ent

    if #segs == 1 then
      local al = a.aliases[segs[1]:lower()]
      ent = al and al.entity and M.entity(model, al.entity) or M.entity(model, segs[1])
    else
      local _, attr = M.resolve(model, a, segs)
      ent = attr and M.entity(model, attr.target)
    end

    if ent then
      for _, attr in ipairs(ent.attributes) do
        if attr.kind ~= 'transient' then
          items[#items + 1] = {
            label = attr.name,
            kind = attr.kind == 'relation' and kinds.Reference or kinds.Field,
            detail = attr.type .. (attr.column and ('  ' .. attr.column) or ''),
            doc = ('%s.%s'):format(ent.class, attr.name)
              .. (attr.relation and ('\n\n@' .. attr.relation .. ' → ' .. attr.target) or ''),
          }
        end
      end
    end

    return items, word_start
  end

  -- What comes before the word decides between entity names and the rest.
  local prev = before:sub(1, word_start - 1):match('([%w_]+)%s*$')
  local prev_u = prev and prev:upper()
  local prev_char = before:sub(1, word_start - 1):match('(%S)%s*$')

  local wants_entity = prev_u == 'FROM'
    or prev_u == 'UPDATE'
    or prev_u == 'INTO'
    or (prev_u == 'JOIN' and word:match('^%u'))
    or (prev_char == ',' and before:upper():match('FROM[^%(]*$') and not before:upper():match('WHERE[^%(]*$'))

  if prev_u == 'NEW' then
    for name, list in pairs(model.types) do
      for _, t in ipairs(list) do
        if t.type.kind == 'record' or name:match('Dto$') or name:match('DTO$') or name:match('View$') then
          items[#items + 1] = {
            label = t.type.qualified,
            kind = kinds.Constructor,
            detail = 'constructor expression',
            insert = t.type.qualified .. '(${1})',
            snippet = true,
          }
        end
      end
    end

    return items, word_start
  end

  if wants_entity then
    for name, ent in pairs(model.entity_names) do
      items[#items + 1] = {
        label = name,
        kind = kinds.Class,
        detail = 'entity → ' .. ent.table,
        insert = name .. ' ' .. (name:sub(1, 1):lower()),
        doc = ent.qualified,
      }
    end

    return items, word_start
  end

  -- An alias is due right after an entity name.
  if prev and M.entity(model, prev) and (before:upper():match('FROM%s+[%w_]+%s*$') or prev_u ~= 'AS') then
    local ent = M.entity(model, prev)
    local short = ent.class:gsub('%l', '')
    items[#items + 1] = { label = ent.class:sub(1, 1):lower(), kind = kinds.Variable, detail = 'alias' }

    if #short > 1 then
      items[#items + 1] = { label = short:lower(), kind = kinds.Variable, detail = 'alias' }
    end

    items[#items + 1] = { label = util_lower(ent.class), kind = kinds.Variable, detail = 'alias' }

    return items, word_start
  end

  for _, al in pairs(a.aliases) do
    items[#items + 1] = {
      label = al.name,
      kind = kinds.Variable,
      detail = al.entity and ('alias of ' .. al.entity) or 'alias',
    }
  end

  local upper = word == '' or word:match('^%u') ~= nil

  for _, kw in ipairs(M.KEYWORDS) do
    items[#items + 1] = { label = upper and kw or kw:lower(), kind = kinds.Keyword }
  end

  for _, f in ipairs(M.FUNCTIONS) do
    items[#items + 1] = {
      label = upper and f[1] or f[1]:lower(),
      kind = kinds.Function,
      insert = upper and f[2] or f[2]:gsub('^[%u_ ]+', string.lower),
      snippet = true,
      detail = f[3],
    }
  end

  -- Named parameters already used are offered again after `:`.
  if before:sub(word_start - 1, word_start - 1) == ':' then
    items = {}
    local seen = {}

    for p in text:gmatch(':([%a_][%w_]*)') do
      if not seen[p] and p ~= word then
        seen[p] = true
        items[#items + 1] = { label = p, kind = kinds.Variable, detail = 'parameter' }
      end
    end
  end

  return items, word_start
end

---Where the thing at `offset` is declared: an entity, an attribute or an alias.
---@param model java-tools.index.Model
---@param text string
---@param offset integer
---@return { path: string, row: integer, col: integer }|nil
function M.definition(model, text, offset)
  local a = M.analyze(model, text)

  for _, r in ipairs(a.entity_refs) do
    if offset >= r.s and offset <= r.e + 1 then
      local ent = M.entity(model, r.name)

      if ent then
        return { path = ent.path, row = ent.type.row, col = ent.type.col }
      end
    end
  end

  for _, p in ipairs(a.paths) do
    for k, seg in ipairs(p.segments) do
      if offset >= seg.s and offset <= seg.e + 1 then
        if k == 1 then
          local al = a.aliases[seg.name:lower()]

          if al then
            return { alias = al }
          end
        end

        local names = {}

        for x = 1, k do
          names[x] = p.segments[x].name
        end

        local _, attr = M.resolve(model, a, names)

        if attr then
          return { path = attr.path, row = attr.field.row, col = attr.field.col }
        end
      end
    end
  end

  for _, al in pairs(a.aliases) do
    if offset >= al.s and offset <= al.e + 1 and al.entity then
      local ent = M.entity(model, al.entity)

      if ent then
        return { path = ent.path, row = ent.type.row, col = ent.type.col }
      end
    end
  end
end

return M
