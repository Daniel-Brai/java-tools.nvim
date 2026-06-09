---@mod java-tools.tools.liquibase.provider changelog language features
---
---@brief [[
---Completion, hover and go-to in YAML and XML changelogs:
---
---  - change types under `changes:` or inside `<changeSet>`
---  - attributes of the change, column or constraints the cursor is in
---  - table names after tableName-like attributes, and columns of that table
---    after columnName-like ones, from the schema the changelogs build
---  - column types after `type:`
---  - hover and go-to on a table or column name: where the changelogs created it
---@brief ]]

local lsputil = require('java-tools.java.lsputil')
local spec = require('java-tools.tools.liquibase.spec')

local M = {}

local kinds = vim.lsp.protocol.CompletionItemKind

---@param ctx java-tools.server.Ctx
---@return boolean
function M.applies(ctx)
  if not (ctx.filetype == 'yaml' or ctx.filetype == 'xml') then
    return false
  end

  if not require('java-tools.core.project').get(ctx.root).uses.liquibase then
    return false
  end

  local head = table.concat(ctx.lines, '\n', 1, math.min(#ctx.lines, 15))

  return head:find('databaseChangeLog', 1, true) ~= nil
end

---@param ctx java-tools.server.Ctx
---@return java-tools.sql.Schema
local function schema(ctx)
  return (require('java-tools.tools.liquibase.replay').get(ctx.root))
end

---@param list string[]
---@param kind integer
---@param range lsp.Range
---@param fmt? fun(s: string): string insert text
---@param doc? fun(s: string): string|nil
local function items(list, kind, range, fmt, doc)
  local out = {}

  for i, s in ipairs(list) do
    out[#out + 1] = lsputil.item({
      label = s,
      kind = kind,
      insert = fmt and fmt(s) or s,
      doc = doc and doc(s) or nil,
      sort = ('%04d'):format(i),
    }, range)
  end

  return out
end

local function table_names(s)
  local out = {}

  for _, t in pairs(s.tables) do
    out[#out + 1] = t.name
  end

  table.sort(out)

  return out
end

local function column_names(s, tname)
  local t = tname and s.tables[tname:lower():match('([^.]+)$')]
  local out = {}

  for _, c in ipairs(t and t.columns or {}) do
    out[#out + 1] = c.name
  end

  return out
end

local function change_doc(name)
  local c = spec.CHANGES[name]
  return c and ('**' .. name .. '**\n\n' .. c.doc) or nil
end

local function indent_of(line)
  return #(line:match('^%s*'))
end

---The key a YAML line opens, like `createTable` from `  - createTable:`.
local function yaml_key(line)
  return line:match('^%s*%-?%s*([%w_]+):')
end

---The parent key of `row` at an indent below `indent`.
local function yaml_parent(lines, row, indent)
  for r = row - 1, 0, -1 do
    local l = lines[r + 1]

    if l:match('%S') and not l:match('^%s*#') and indent_of(l) < indent then
      -- `- key:` counts at the indent of `key`.
      local dash = l:match('^(%s*%-%s+)')
      local ind = dash and #dash or indent_of(l)

      if ind < indent then
        return yaml_key(l), r
      end
    end
  end
end

---The change the cursor row is in, and the value of an attribute of it.
local function yaml_change(lines, row)
  for r = row, 0, -1 do
    local key = yaml_key(lines[r + 1] or '')

    if key and spec.CHANGES[key] then
      return key, r
    end

    if key == 'changeSet' then
      return nil
    end
  end
end

local function yaml_sibling(lines, from, attr)
  local base = indent_of(lines[from + 1])

  for r = from + 1, math.min(#lines - 1, from + 200) do
    local l = lines[r + 1]

    if l:match('%S') and indent_of(l) <= base and r > from then
      break
    end

    local v = l:match('^%s*%-?%s*' .. attr .. ':%s*["\']?([%w_.]+)')

    if v then
      return v
    end
  end
end

---@param ctx java-tools.server.Ctx
local function yaml_completion(ctx)
  local before = ctx.before
  local s = schema(ctx)

  -- A value: `key: partial`.
  local key, partial = before:match('^%s*%-?%s*([%w_]+):%s*["\']?([%w_.,]*)$')

  if key then
    local word = partial:match('([%w_.]*)$')
    local range = {
      start = lsputil.pos(ctx.lines, ctx.row, ctx.col - #word),
      ['end'] = lsputil.pos(ctx.lines, ctx.row, ctx.col),
    }

    if spec.TABLE_ATTRS[key] then
      return items(table_names(s), kinds.Struct, range)
    end

    local change, crow = yaml_change(ctx.lines, ctx.row)

    if spec.COLUMN_ATTRS[key] and crow then
      return items(column_names(s, yaml_sibling(ctx.lines, crow, spec.COLUMN_ATTRS[key])), kinds.Field, range)
    end

    if key == 'name' and crow and (change == 'createIndex' or change == 'insert' or change == 'update') then
      return items(column_names(s, yaml_sibling(ctx.lines, crow, 'tableName')), kinds.Field, range)
    end

    if key == 'type' or key == 'newDataType' or key == 'columnDataType' then
      return items(spec.TYPES, kinds.TypeParameter, range)
    end

    return nil
  end

  -- A key: `  partial` or `  - partial`.
  local lead, word = before:match('^(%s*%-?%s*)([%w_]*)$')

  if not lead then
    return nil
  end

  local range = {
    start = lsputil.pos(ctx.lines, ctx.row, ctx.col - #word),
    ['end'] = lsputil.pos(ctx.lines, ctx.row, ctx.col),
  }
  local parent = yaml_parent(ctx.lines, ctx.row, #lead)

  local function as_key(k)
    return k .. ': '
  end

  local function as_block(k)
    return k .. ':'
  end

  if parent == 'changes' then
    local names = vim.tbl_keys(spec.CHANGES)
    table.sort(names)
    return items(names, kinds.Function, range, as_block, change_doc)
  elseif parent and spec.CHANGES[parent] then
    local list = vim.deepcopy(spec.CHANGES[parent].attrs)

    if spec.CHANGES[parent].columns then
      list[#list + 1] = 'columns'
    end

    return items(list, kinds.Property, range, as_key)
  elseif parent == 'column' then
    return items(spec.COLUMN, kinds.Property, range, as_key)
  elseif parent == 'constraints' then
    return items(spec.CONSTRAINTS, kinds.Property, range, as_key)
  elseif parent == 'changeSet' then
    return items(spec.CHANGESET, kinds.Property, range, as_key)
  elseif parent == 'columns' then
    return items({ 'column' }, kinds.Property, range, as_block)
  elseif parent == 'databaseChangeLog' then
    return items(spec.TOP, kinds.Module, range, as_block)
  end
end

---Open elements before `pos`, innermost last.
---@param text string
---@param pos integer
---@return string[]
local function xml_stack(text, pos)
  local stack = {}
  local i = 1

  while i < pos do
    local s, e, close, name, rest = text:find('<(/?)([%w_:%.%-]+)([^>]*)>', i)

    if not s or s >= pos then
      break
    end

    name = name:match(':(.+)$') or name

    if close == '/' then
      for k = #stack, 1, -1 do
        if stack[k] == name then
          for _ = #stack, k, -1 do
            stack[#stack] = nil
          end

          break
        end
      end
    elseif rest:sub(-1) ~= '/' then
      stack[#stack + 1] = name
    end

    i = e + 1
  end

  return stack
end

---@param ctx java-tools.server.Ctx
local function xml_completion(ctx)
  local starts = require('java-tools.java.scanner').line_starts(ctx.text)
  local pos = lsputil.cursor_offset(ctx, starts)
  local upto = ctx.text:sub(1, pos - 1)
  local lt = upto:match('.*()<')

  if not lt or upto:find('>', lt, true) then
    return nil
  end

  local tag_text = upto:sub(lt + 1)
  local stack = xml_stack(ctx.text, lt)
  local parent = stack[#stack]
  local s = schema(ctx)

  -- `<partial` names an element.
  local ename = tag_text:match('^([%w_]*)$')

  if ename then
    local range = lsputil.range(starts, ctx.lines, pos - #ename, pos)
    local list

    if parent == 'databaseChangeLog' then
      list = spec.TOP
    elseif parent == 'changeSet' then
      list = vim.tbl_keys(spec.CHANGES)
      table.sort(list)
      vim.list_extend(list, { 'comment', 'rollback', 'preConditions' })
    elseif parent and spec.CHANGES[parent] and spec.CHANGES[parent].columns then
      list = { 'column' }
    elseif parent == 'column' then
      list = { 'constraints' }
    else
      return nil
    end

    return items(list, kinds.Function, range, nil, change_doc)
  end

  local tag = tag_text:match('^([%w_:]+)')
  tag = tag and (tag:match(':(.+)$') or tag)

  if not tag then
    return nil
  end

  -- `attr="partial` is a value.
  local attr, value = tag_text:match('([%w_]+)%s*=%s*["\']([^"\']*)$')

  if attr then
    local word = value:match('([%w_.]*)$')
    local range = lsputil.range(starts, ctx.lines, pos - #word, pos)

    if spec.TABLE_ATTRS[attr] then
      return items(table_names(s), kinds.Struct, range)
    end

    if spec.COLUMN_ATTRS[attr] then
      local tname = tag_text:match(spec.COLUMN_ATTRS[attr] .. '%s*=%s*["\']([%w_.]+)')
      return items(column_names(s, tname), kinds.Field, range)
    end

    if tag == 'column' and attr == 'name' and parent and (parent == 'createIndex' or parent == 'update') then
      -- The table is on the enclosing element: find its opening tag.
      local open = upto:match('.*<' .. parent .. '([^>]*)>')
      local tname = open and open:match('tableName%s*=%s*["\']([%w_.]+)')
      return items(column_names(s, tname), kinds.Field, range)
    end

    if attr == 'type' or attr == 'newDataType' or attr == 'columnDataType' then
      return items(spec.TYPES, kinds.TypeParameter, range)
    end

    return nil
  end

  -- Otherwise an attribute name of the element.
  local word = tag_text:match('%s([%w_]*)$')

  if not word then
    return nil
  end

  local range = lsputil.range(starts, ctx.lines, pos - #word, pos)
  local list

  if spec.CHANGES[tag] then
    list = spec.CHANGES[tag].attrs
  elseif tag == 'column' then
    list = vim.tbl_filter(function(a)
      return a ~= 'constraints'
    end, spec.COLUMN)
  elseif tag == 'constraints' then
    list = spec.CONSTRAINTS
  elseif tag == 'changeSet' then
    list = vim.tbl_filter(function(a)
      return a ~= 'changes' and a ~= 'preConditions' and a ~= 'rollback'
    end, spec.CHANGESET)
  elseif tag == 'include' then
    list = { 'file', 'relativeToChangelogFile', 'context', 'labels' }
  elseif tag == 'includeAll' then
    list = { 'path', 'relativeToChangelogFile', 'errorIfMissingOrEmpty', 'context' }
  else
    return nil
  end

  return items(list, kinds.Property, range, function(a)
    return a .. '="$1"'
  end)
end

---@param ctx java-tools.server.Ctx
---@return lsp.CompletionItem[]|nil
function M.completion(ctx)
  if not M.applies(ctx) then
    return nil
  end

  local out = ctx.filetype == 'yaml' and yaml_completion(ctx) or xml_completion(ctx)

  -- Attribute names in XML insert a snippet with the cursor inside the quotes.
  if out and ctx.filetype == 'xml' then
    for _, it in ipairs(out) do
      if it.textEdit.newText:find('$1', 1, true) then
        it.insertTextFormat = 2
      end
    end
  end

  return out
end

---The table or column name under the cursor, by the attribute it is the value of.
---@param ctx java-tools.server.Ctx
---@return { table: java-tools.sql.Table, column?: java-tools.sql.Column }|nil
local function hit_at(ctx)
  local line = ctx.line
  local col = ctx.col + 1
  local s, e = 1, 0

  -- The word under the cursor.
  for ws, we in line:gmatch('()[%w_]+()') do
    if ws <= col and col <= we then
      s, e = ws, we - 1
      break
    end
  end

  if e == 0 then
    return nil
  end

  local word = line:sub(s, e)
  local before = line:sub(1, s - 1)
  local attr = before:match('([%w_]+)%s*[:=]%s*["\']?[%w_.,%s]*$')
  local sc = schema(ctx)

  if not attr then
    return nil
  end

  if spec.TABLE_ATTRS[attr] then
    local t = sc.tables[word:lower()]
    return t and { table = t }
  end

  local tattr = spec.COLUMN_ATTRS[attr] or (attr == 'name' and 'tableName')

  if tattr then
    local tname

    if ctx.filetype == 'xml' then
      tname = line:match(tattr .. '%s*=%s*["\']([%w_.]+)')
    else
      local _, crow = yaml_change(ctx.lines, ctx.row)
      tname = crow and yaml_sibling(ctx.lines, crow, tattr)
    end

    local t = tname and sc.tables[tname:lower()]
    local c = t and t.by_name[word:lower()]

    return c and { table = t, column = c }
  end
end

---@param ctx java-tools.server.Ctx
---@return string|nil
function M.hover(ctx)
  if not M.applies(ctx) then
    return nil
  end

  local hit = hit_at(ctx)

  return hit and require('java-tools.tools.flyway.provider').describe(hit, ctx.root)
end

---@param ctx java-tools.server.Ctx
---@return lsp.Location[]|nil
function M.definition(ctx)
  if not M.applies(ctx) then
    return nil
  end

  local hit = hit_at(ctx)

  if not hit then
    return nil
  end

  local o = (hit.column or hit.table).origin

  return { lsputil.location(o.file, o.row, o.col) }
end

return M
