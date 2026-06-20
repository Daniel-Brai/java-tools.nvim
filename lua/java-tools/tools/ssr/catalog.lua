---@mod java-tools.tools.ssr.catalog built-in templates
---
---@brief [[
---Searches and fixes IntelliJ ships as inspections, written as structural templates.
---Each entry has one or more rules. A rule without `replace` only searches.
---
---Hooks:
---  filter(m)    drop a match. `m` has `text`, `binds` (name to text), `file_text`,
---               `before` and `method` (the enclosing method's text)
---  post(text, info)  edit the whole file after the replacements, e.g. add an import
---@brief ]]

local M = {}

---@class java-tools.ssr.Rule
---@field search string
---@field replace? string
---@field constraints? table<string, java-tools.ssr.Constraint>

---@class java-tools.ssr.Entry
---@field id string
---@field name string
---@field desc string
---@field rules java-tools.ssr.Rule[]
---@field scope? 'main'|'test'|'all' Which sources it looks at. All by default.
---@field types? boolean Needs jdtls for type constraints.
---@field filter? fun(m: table): boolean
---@field post? fun(text: string, info: table): string

---Adds `import line;` after the package line or the last import, when missing.
---@param text string
---@param line string like `import lombok.RequiredArgsConstructor;`
---@return string
function M.add_import(text, line)
  if text:find(line, 1, true) then
    return text
  end

  local static = line:match('^import%s+static%s') ~= nil
  local name = line:match('^import%s+static%s+([%w_.*]+)') or line:match('^import%s+([%w_.*]+)')
  local before, last_same, last_any

  -- Keep imports sorted: go before the first import of the same kind that sorts after.
  for s, body, e in text:gmatch('()import%s+([^\n;]+);()') do
    if s == 1 or text:sub(s - 1, s - 1) == '\n' then
      local is_static = body:match('^static%s') ~= nil
      local other = body:gsub('^static%s+', '')
      last_any = e

      if is_static == static then
        last_same = e

        if not before and other > name then
          before = s
        end
      end
    end
  end

  local last_end = last_same or last_any

  if before then
    return text:sub(1, before - 1) .. line .. '\n' .. text:sub(before)
  end

  if last_end then
    return text:sub(1, last_end - 1) .. '\n' .. line .. text:sub(last_end)
  end

  local _, pkg_end = text:find('package%s+[%w_.]+%s*;')

  if pkg_end then
    return text:sub(1, pkg_end) .. '\n\n' .. line .. text:sub(pkg_end + 1)
  end

  return line .. '\n' .. text
end

---Removes `import ...;` lines whose simple name no longer appears in the code.
---@param text string
---@param names string[] import paths to check, like `org.junit.Assert.assertEquals`
---@return string
function M.drop_unused_imports(text, names)
  -- A leading newline lets the first line match like the others.
  text = '\n' .. text

  for _, full in ipairs(names) do
    local simple = full:match('([%w_*]+)$')
    local escaped = full:gsub('[%.%*]', '%%%0')
    local body = text:gsub('\n[ \t]*import[^\n]*', '')

    if simple == '*' or not body:find('%f[%w_]' .. simple .. '%f[^%w_]') then
      text = text
        :gsub('\n[ \t]*import%s+static%s+' .. escaped .. '%s*;[ \t]*', '')
        :gsub('\n[ \t]*import%s+' .. escaped .. '%s*;[ \t]*', '')
    end
  end

  return text:sub(2)
end

---Adds an annotation above the declaration of class `class_name`, unless it has it.
---@param text string
---@param annotation string like `@RequiredArgsConstructor`
---@param class_name string
---@return string
function M.annotate_class(text, annotation, class_name)
  local name = annotation:match('^@([%w_.]+)')
  local nl = text:find('\n[^\n]-%f[%w_]class%s+' .. class_name .. '%f[^%w_]')
  local line_start

  if nl then
    line_start = nl + 1
  elseif text:find('^[^\n]-%f[%w_]class%s+' .. class_name .. '%f[^%w_]') then
    line_start = 1
  else
    return text
  end

  local decl = text:sub(line_start):match('^([^\n]*)')
  local head = text:sub(1, line_start - 1)

  -- The class's own annotations sit between the previous `;` or `}` and the declaration.
  local block_start = 1

  for pos in head:gmatch('()[;}]') do
    block_start = pos + 1
  end

  if (head:sub(block_start) .. decl):find('@' .. name .. '%f[^%w_]') then
    return text
  end

  local indent = decl:match('^(%s*)') or ''

  return text:sub(1, line_start - 1) .. indent .. annotation .. '\n' .. text:sub(line_start)
end

local annotate_class = M.annotate_class

---Field injection to constructor injection: adds Lombok's @RequiredArgsConstructor
---when the project has Lombok, else writes the constructor.
local function constructor_injection(text, info)
  local scanner = require('java-tools.java.scanner')
  local file = scanner.scan(text)

  for _, t in ipairs(file.all_types) do
    local finals = {}

    for _, f in ipairs(t.fields) do
      if f.modifiers.final and not f.modifiers.static then
        -- Only fields without an initializer need a constructor parameter.
        local tail = text:sub(f.s):match('^[^;]*')

        if not tail:find('=', 1, true) then
          finals[#finals + 1] = f
        end
      end
    end

    local has_ctor = false

    for _, m in ipairs(t.methods) do
      if m.constructor then
        has_ctor = true
      end
    end

    local lombok_ctor = scanner.find_any(t.annotations, { 'RequiredArgsConstructor', 'AllArgsConstructor' })

    if #finals > 0 and not has_ctor and not lombok_ctor then
      if info.lombok then
        text = annotate_class(text, '@RequiredArgsConstructor', t.name)
        text = M.add_import(text, 'import lombok.RequiredArgsConstructor;')
      else
        local params, assigns = {}, {}

        for _, f in ipairs(finals) do
          params[#params + 1] = f.type .. ' ' .. f.name
          assigns[#assigns + 1] = '        this.' .. f.name .. ' = ' .. f.name .. ';'
        end

        local ctor = ('\n    public %s(%s) {\n%s\n    }\n'):format(
          t.name,
          table.concat(params, ', '),
          table.concat(assigns, '\n')
        )
        -- After the last final field.
        local last = finals[#finals]
        local semi = text:find(';', last.s, true)

        if semi then
          local eol = text:find('\n', semi, true) or #text
          text = text:sub(1, eol) .. ctor .. text:sub(eol + 1)
        end
      end
    end
  end

  if not text:find('@Autowired', 1, true) then
    text = M.drop_unused_imports(text, { 'org.springframework.beans.factory.annotation.Autowired' })
  end

  return text
end

local function uses_junit4(m)
  return m.file_text:find('import%s+static%s+org%.junit%.Assert%.') ~= nil
    or m.file_text:find('import%s+org%.junit%.Assert;') ~= nil
end

local function junit4_post(text)
  text = M.add_import(text, 'import static org.assertj.core.api.Assertions.assertThat;')

  return M.drop_unused_imports(text, {
    'org.junit.Assert.assertEquals',
    'org.junit.Assert.assertTrue',
    'org.junit.Assert.assertFalse',
    'org.junit.Assert.assertNull',
    'org.junit.Assert.assertNotNull',
    'org.junit.Assert.assertSame',
    'org.junit.Assert',
  })
end

local STRING_LITERAL = { regex = [[^".*"$]] }

---@type java-tools.ssr.Entry[]
M.entries = {
  {
    id = 'string-equals-empty',
    name = 'equals("") instead of isEmpty()',
    desc = 'str.equals("") reads better as str.isEmpty()',
    rules = {
      { search = '$x$.equals("")', replace = '$x$.isEmpty()' },
      { search = '"".equals($x$)', replace = '$x$.isEmpty()' },
    },
  },
  {
    id = 'size-zero',
    name = 'size() == 0 or length() == 0',
    desc = 'Collections and strings have isEmpty()',
    rules = {
      { search = '$x$.size() == 0', replace = '$x$.isEmpty()' },
      { search = '$x$.size() != 0', replace = '!$x$.isEmpty()' },
      { search = '$x$.size() > 0', replace = '!$x$.isEmpty()' },
      { search = '$x$.length() == 0', replace = '$x$.isEmpty()' },
    },
  },
  {
    id = 'string-identity',
    name = '== on strings',
    desc = 'Compares references, not text. Uses equals, null-safe with the literal first',
    rules = {
      { search = '$a$ == $s$', replace = '$s$.equals($a$)', constraints = { s = STRING_LITERAL } },
      { search = '$s$ == $a$', replace = '$s$.equals($a$)', constraints = { s = STRING_LITERAL } },
      { search = '$a$ != $s$', replace = '!$s$.equals($a$)', constraints = { s = STRING_LITERAL } },
      { search = '$s$ != $a$', replace = '!$s$.equals($a$)', constraints = { s = STRING_LITERAL } },
    },
  },
  {
    id = 'boxing-constructor',
    name = 'Boxing constructors',
    desc = 'new Integer(x) and friends are deprecated. valueOf caches',
    rules = {
      {
        search = 'new $W:ident$($x$)',
        replace = '$W$.valueOf($x$)',
        constraints = { W = { regex = [[^\(Integer\|Long\|Short\|Byte\|Double\|Float\|Boolean\|Character\)$]] } },
      },
    },
  },
  {
    id = 'redundant-unboxing',
    name = 'Redundant valueOf(...).xxxValue()',
    desc = 'Integer.valueOf(s).intValue() is Integer.parseInt(s)',
    rules = {
      { search = 'Integer.valueOf($x$).intValue()', replace = 'Integer.parseInt($x$)' },
      { search = 'Long.valueOf($x$).longValue()', replace = 'Long.parseLong($x$)' },
      { search = 'Double.valueOf($x$).doubleValue()', replace = 'Double.parseDouble($x$)' },
      { search = 'Boolean.valueOf($x$).booleanValue()', replace = 'Boolean.parseBoolean($x$)' },
    },
  },
  {
    id = 'field-injection',
    name = 'Field injection to constructor injection',
    desc = '@Autowired fields become final, with @RequiredArgsConstructor or a constructor',
    scope = 'all',
    rules = {
      { search = '@Autowired $m:mods$ $T:type$ $f:ident$;', replace = 'private final $T$ $f$;' },
    },
    post = constructor_injection,
  },
  {
    id = 'optional-get',
    name = 'Optional.get() without isPresent()',
    desc = 'Throws NoSuchElementException with no message. orElseThrow() says what it does',
    types = true,
    rules = {
      { search = '$o$.get()', replace = '$o$.orElseThrow()', constraints = { o = { type = [[\<Optional\>]] } } },
    },
    filter = function(m)
      local o = m.binds.o:gsub('%W', '%%%0')
      return not (m.method:find(o .. '%s*%.%s*isPresent%s*%(') or m.method:find(o .. '%s*%.%s*isEmpty%s*%('))
    end,
  },
  {
    id = 'string-concat-loop',
    name = 'String concatenation in a loop',
    desc = 'Each += copies the string. A StringBuilder does not',
    types = true,
    rules = {
      {
        search = 'for ($h:any$) { $a:stmts$ $s:ident$ += $x$; $b:stmts$ }',
        constraints = { s = { type = [[^\(java\.lang\.\)\?String$]] } },
      },
      {
        search = 'while ($c:any$) { $a:stmts$ $s:ident$ += $x$; $b:stmts$ }',
        constraints = { s = { type = [[^\(java\.lang\.\)\?String$]] } },
      },
    },
  },
  {
    id = 'empty-catch',
    name = 'Empty catch block',
    desc = 'The exception disappears without a trace',
    rules = {
      { search = 'catch ($T:any$ $e:ident$) { }' },
    },
  },
  {
    id = 'print-stack-trace',
    name = 'printStackTrace() in main code',
    desc = 'Goes to stderr, not to the log',
    scope = 'main',
    rules = {
      { search = '$e$.printStackTrace();' },
    },
  },
  {
    id = 'system-out',
    name = 'System.out.println in main code',
    desc = 'Use the logger. Adds @Slf4j when the project has Lombok',
    scope = 'main',
    rules = {
      {
        search = 'System.$s:ident$.println($args*$);',
        replace = 'log.info($args$);',
        constraints = { s = { regex = [[^\(out\|err\)$]] } },
      },
    },
    post = function(text, info)
      if not info.lombok or text:find('%f[%w_]log%s*=') or text:find('@Slf4j', 1, true) then
        return text
      end

      local scanner = require('java-tools.java.scanner')
      local file = scanner.scan(text)
      local top = file.types[1]

      if top then
        text = annotate_class(text, '@Slf4j', top.name)
        text = M.add_import(text, 'import lombok.extern.slf4j.Slf4j;')
      end

      return text
    end,
  },
  {
    id = 'junit4-asserts',
    name = 'JUnit 4 asserts to AssertJ',
    desc = 'org.junit.Assert calls become assertThat(...) chains',
    scope = 'test',
    rules = {
      { search = 'assertEquals($e$, $a$);', replace = 'assertThat($a$).isEqualTo($e$);' },
      { search = 'Assert.assertEquals($e$, $a$);', replace = 'assertThat($a$).isEqualTo($e$);' },
      { search = 'assertTrue($a$);', replace = 'assertThat($a$).isTrue();' },
      { search = 'Assert.assertTrue($a$);', replace = 'assertThat($a$).isTrue();' },
      { search = 'assertFalse($a$);', replace = 'assertThat($a$).isFalse();' },
      { search = 'Assert.assertFalse($a$);', replace = 'assertThat($a$).isFalse();' },
      { search = 'assertNull($a$);', replace = 'assertThat($a$).isNull();' },
      { search = 'Assert.assertNull($a$);', replace = 'assertThat($a$).isNull();' },
      { search = 'assertNotNull($a$);', replace = 'assertThat($a$).isNotNull();' },
      { search = 'Assert.assertNotNull($a$);', replace = 'assertThat($a$).isNotNull();' },
    },
    filter = uses_junit4,
    post = junit4_post,
  },
  {
    id = 'new-collection',
    name = 'new ArrayList / HashMap with explicit type arguments',
    desc = 'The diamond <> infers them',
    rules = {
      {
        search = 'new $C:ident$<$T+$>()',
        replace = 'new $C$<>()',
        constraints = {
          C = {
            regex = [[^\(ArrayList\|LinkedList\|HashMap\|LinkedHashMap\|TreeMap\|HashSet\|LinkedHashSet\|TreeSet\|ArrayDeque\|ConcurrentHashMap\)$]],
          },
        },
      },
    },
  },
}

---@param id string
---@return java-tools.ssr.Entry|nil
function M.get(id)
  for _, e in ipairs(M.entries) do
    if e.id == id then
      return e
    end
  end
end

return M
