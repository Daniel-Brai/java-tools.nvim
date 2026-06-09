---@mod java-tools.tools.designer.source entity source edits
---
---@brief [[
---Pure text transforms on a Java source file: add a field with its annotations,
---imports and accessors, remove one, and rewrite an annotation. Each takes the file's
---text and returns the new text, so they are easy to test and to apply as small diffs.
---
---Accessors are only written when the class has no Lombok @Data, @Getter or @Setter.
---@brief ]]

local scanner = require('java-tools.java.scanner')

local M = {}

---@class java-tools.designer.FieldSpec
---@field name string
---@field type string Java type as written, like `String` or `List<Order>`.
---@field annotations string[] Annotation lines without indentation, like `@Column(nullable = false)`.
---@field imports string[] Fully qualified names to import.
---@field init? string Initializer, like `new ArrayList<>()`.
---@field accessors? boolean Write a getter and setter when the class has no Lombok.

---@param text string
---@param name string Simple class name.
---@return java-tools.java.Type|nil, java-tools.java.File
function M.find_type(text, name)
  local file = scanner.scan(text)

  for _, t in ipairs(file.all_types) do
    if t.name == name then
      return t, file
    end
  end

  return nil, file
end

---Whether the class gets accessors from Lombok.
---@param t java-tools.java.Type
---@return boolean getters, boolean setters
function M.lombok(t)
  local data = scanner.find(t.annotations, 'Data') ~= nil
  local value = scanner.find(t.annotations, 'Value') ~= nil

  return data or value or scanner.find(t.annotations, 'Getter') ~= nil,
    data or scanner.find(t.annotations, 'Setter') ~= nil
end

---The JPA package a file uses: jakarta.persistence or javax.persistence.
---@param file java-tools.java.File
---@return string
function M.jpa_package(file)
  for _, imp in ipairs(file.imports) do
    if imp:find('^javax%.persistence') then
      return 'javax.persistence'
    end
  end

  return 'jakarta.persistence'
end

---Adds imports that are missing. Wildcards and java.lang count as present.
---@param lines string[]
---@param file java-tools.java.File
---@param imports string[]
---@return string[] lines
local function add_imports(lines, file, imports)
  local have = {}

  for _, imp in ipairs(file.imports) do
    have[imp] = true
  end

  local missing = {}
  local seen = {}

  for _, q in ipairs(imports) do
    local pkg = q:match('^(.*)%.[^.]+$') or ''
    local same_pkg = file.package and pkg == file.package

    if not have[q] and not have[pkg .. '.*'] and pkg ~= 'java.lang' and not same_pkg and not seen[q] then
      seen[q] = true
      missing[#missing + 1] = q
    end
  end

  if #missing == 0 then
    return lines
  end

  table.sort(missing)

  local last_import, package_row

  for i, l in ipairs(lines) do
    if l:match('^import%s') then
      last_import = i
    elseif l:match('^package%s') then
      package_row = i
    elseif l:match('^[@%a]') and not l:match('^import') and not l:match('^package') then
      -- The first annotation or declaration ends the import block.
      break
    end
  end

  local add = vim.tbl_map(function(q)
    return 'import ' .. q .. ';'
  end, missing)

  local at

  if last_import then
    at = last_import
  elseif package_row then
    at = package_row
    table.insert(add, 1, '')
  else
    at = 0
    add[#add + 1] = ''
  end

  for k, l in ipairs(add) do
    table.insert(lines, at + k, l)
  end

  return lines
end

---Indentation of the class body: the first field's, or four spaces.
---@param lines string[]
---@param t java-tools.java.Type
---@return string
local function body_indent(lines, t)
  local f = t.fields[1]

  if f then
    return (lines[f.row + 1] or ''):match('^(%s*)') or '    '
  end

  return '    '
end

---Row (1-based line) of the `;` that ends a field declaration.
local function field_end_row(text, starts, f)
  local depth = 0

  for p = f.s, #text do
    local c = text:sub(p, p)

    if c == '{' or c == '(' then
      depth = depth + 1
    elseif c == '}' or c == ')' then
      depth = depth - 1
    elseif c == ';' and depth <= 0 then
      return (scanner.rc(starts, p)) + 1
    end
  end

  return f.row + 1
end

---First row (1-based) of a field or method with its annotations and Javadoc.
local function decl_start_row(lines, member)
  local row = member.row + 1

  for _, a in ipairs(member.annotations or {}) do
    row = math.min(row, a.row + 1)
  end

  -- Javadoc or comments right above belong to the member.
  while
    row > 1 and (lines[row - 1]:match('^%s*%*') or lines[row - 1]:match('^%s*/%*%*') or lines[row - 1]:match('^%s*//'))
  do
    row = row - 1
  end

  return row
end

---Getter and setter lines for a field.
local function accessors(indent, spec, getters, setters)
  local out = {}
  local cap = spec.name:sub(1, 1):upper() .. spec.name:sub(2)
  local is_bool = spec.type == 'boolean'

  if getters then
    vim.list_extend(out, {
      '',
      ('%spublic %s %s%s() {'):format(indent, spec.type, is_bool and 'is' or 'get', cap),
      ('%s    return %s;'):format(indent, spec.name),
      indent .. '}',
    })
  end

  if setters then
    vim.list_extend(out, {
      '',
      ('%spublic void set%s(%s %s) {'):format(indent, cap, spec.type, spec.name),
      ('%s    this.%s = %s;'):format(indent, spec.name, spec.name),
      indent .. '}',
    })
  end

  return out
end

---Adds a field to a class: after its last field, with annotations, imports and,
---without Lombok, a getter and setter before the closing brace.
---@param text string
---@param class string
---@param spec java-tools.designer.FieldSpec
---@return string|nil text, string|nil err
function M.add_field(text, class, spec)
  local t, file = M.find_type(text, class)

  if not t then
    return nil, 'class ' .. class .. ' not found'
  end

  for _, f in ipairs(t.fields) do
    if f.name == spec.name then
      return nil, class .. ' already has a field ' .. spec.name
    end
  end

  local lines = vim.split(text, '\n', { plain = true })
  local starts = scanner.line_starts(text)
  local indent = body_indent(lines, t)
  local close_row = (scanner.rc(starts, t.e)) + 1

  -- After the last field, or right after the class's opening brace.
  local after

  if #t.fields > 0 then
    after = field_end_row(text, starts, t.fields[#t.fields])
  else
    local open = text:find('{', t.s, true)
    after = open and (scanner.rc(starts, open)) + 1 or close_row - 1
  end

  local block = { '' }

  for _, a in ipairs(spec.annotations) do
    block[#block + 1] = indent .. a
  end

  block[#block + 1] = ('%sprivate %s %s%s;'):format(
    indent,
    spec.type,
    spec.name,
    spec.init and (' = ' .. spec.init) or ''
  )

  local getters, setters = M.lombok(t)
  local acc = spec.accessors ~= false and accessors(indent, spec, not getters, not setters) or {}

  -- Bottom first, so earlier rows stay valid.
  if #acc > 0 then
    for k, l in ipairs(acc) do
      table.insert(lines, close_row - 1 + k, l)
    end
  end

  for k, l in ipairs(block) do
    table.insert(lines, after + k, l)
  end

  lines = add_imports(lines, file, spec.imports or {})

  return table.concat(lines, '\n')
end

---Removes a field with its annotations, and its getter and setter when present.
---@param text string
---@param class string
---@param name string
---@return string|nil text, string|nil err
function M.remove_field(text, class, name)
  local t = M.find_type(text, class)

  if not t then
    return nil, 'class ' .. class .. ' not found'
  end

  local field

  for _, f in ipairs(t.fields) do
    if f.name == name then
      field = f
    end
  end

  if not field then
    return nil, class .. ' has no field ' .. name
  end

  local lines = vim.split(text, '\n', { plain = true })
  local starts = scanner.line_starts(text)
  local ranges = {}
  local first = decl_start_row(lines, field)
  local last = field_end_row(text, starts, field)

  -- Take one blank line with it so the spacing stays even.
  if lines[first - 1] == '' then
    first = first - 1
  end

  ranges[#ranges + 1] = { first, last }

  local cap = name:sub(1, 1):upper() .. name:sub(2)
  local wanted = { ['get' .. cap] = true, ['is' .. cap] = true, ['set' .. cap] = true }

  for _, m in ipairs(t.methods) do
    if wanted[m.name] and m.body_e and #m.params <= 1 then
      local s = decl_start_row(lines, m)
      local e = (scanner.rc(starts, m.body_e)) + 1

      if lines[s - 1] == '' then
        s = s - 1
      end

      ranges[#ranges + 1] = { s, e }
    end
  end

  table.sort(ranges, function(a, b)
    return a[1] > b[1]
  end)

  for _, r in ipairs(ranges) do
    for _ = r[1], r[2] do
      table.remove(lines, r[1])
    end
  end

  return table.concat(lines, '\n')
end

---Replaces or adds an annotation on a field. `text_or_nil` nil removes it.
---@param text string
---@param class string
---@param field_name string
---@param ann string Simple annotation name, like `Column`.
---@param new string|nil New annotation, like `@Column(nullable = false)`.
---@param imports? string[]
---@return string|nil text, string|nil err
function M.set_annotation(text, class, field_name, ann, new, imports)
  local t, file = M.find_type(text, class)

  if not t then
    return nil, 'class ' .. class .. ' not found'
  end

  local field

  for _, f in ipairs(t.fields) do
    if f.name == field_name then
      field = f
    end
  end

  if not field then
    return nil, class .. ' has no field ' .. field_name
  end

  local a = scanner.find(field.annotations, ann)

  if a then
    local before, after = text:sub(1, a.s - 1), text:sub(a.e + 1)

    if new then
      text = before .. new .. after
    else
      -- Drop the annotation and its line when it stood alone.
      local line_start = before:match('.*()\n') or 0
      local rest = after:match('^[ \t]*\n')

      if before:sub(line_start + 1):match('^%s*$') and rest then
        text = before:sub(1, line_start) .. after:sub(#rest + 1)
      else
        text = before .. after:gsub('^ ', '', 1)
      end
    end
  elseif new then
    local lines = vim.split(text, '\n', { plain = true })
    local indent = (lines[field.row + 1] or ''):match('^(%s*)')

    -- Right above the declaration line, after the annotations already there.
    table.insert(lines, field.row + 1, indent .. new)
    text = table.concat(lines, '\n')
  else
    return text
  end

  if imports and #imports > 0 then
    local _, f2 = M.find_type(text, class)
    text = table.concat(add_imports(vim.split(text, '\n', { plain = true }), f2 or file, imports), '\n')
  end

  return text
end

---Builds `@Name(k = v, ...)` from ordered pairs, dropping nil values. No pairs gives `@Name`.
---@param name string
---@param args { [1]: string, [2]: string|nil }[]
---@return string
function M.annotation(name, args)
  local parts = {}

  for _, kv in ipairs(args) do
    if kv[2] ~= nil then
      parts[#parts + 1] = kv[1] == 'value' and kv[2] or (kv[1] .. ' = ' .. kv[2])
    end
  end

  if #parts == 0 then
    return '@' .. name
  end

  return ('@%s(%s)'):format(name, table.concat(parts, ', '))
end

return M
