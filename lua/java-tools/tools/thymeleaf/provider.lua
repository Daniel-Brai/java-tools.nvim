---@mod java-tools.tools.thymeleaf.provider Thymeleaf language features
---
---@brief [[
---Completion, hover and go-to between Spring MVC controllers and Thymeleaf templates:
---
---  - view names in controllers go to their template, and templates back to the
---    controller methods that render them
---  - th:* attributes with docs
---  - ${...} and *{...}: model attributes the matching controllers add, then fields of
---    their type; th:each variables get the element type
---  - #{...} message keys from messages*.properties
---  - @{...} URLs from the request mappings
---  - ~{...}, th:replace and th:insert: templates and their th:fragment names
---@brief ]]

local lsputil = require('java-tools.java.lsputil')
local util = require('java-tools.core.util')

local M = {}

M.ATTRIBUTES = {
  { 'th:text', 'Escaped text content: th:text="${user.name}"' },
  { 'th:utext', 'Unescaped HTML content. Only for trusted values.' },
  { 'th:each', 'Repeats the element: th:each="item, stat : ${items}"' },
  { 'th:if', 'Keeps the element when the condition holds.' },
  { 'th:unless', 'Keeps the element when the condition does not hold.' },
  { 'th:switch', 'Switch on a value; children use th:case.' },
  { 'th:case', 'A case of th:switch. th:case="*" is the default.' },
  { 'th:href', 'Link URL: th:href="@{/jobs/{id}(id=${job.id})}"' },
  { 'th:src', 'Source URL: th:src="@{/img/logo.png}"' },
  { 'th:action', 'Form action URL: th:action="@{/jobs}"' },
  { 'th:method', 'Form method. Non-GET/POST adds a hidden _method field.' },
  { 'th:object', 'Form backing object, the root of *{...}.' },
  { 'th:field', 'Binds an input to a property of th:object: th:field="*{title}"' },
  { 'th:value', 'Value attribute.' },
  { 'th:errors', 'Validation errors of a field: th:errors="*{title}"' },
  { 'th:errorclass', 'Class added when the field has errors.' },
  { 'th:fragment', 'Declares a fragment: th:fragment="header(title)"' },
  { 'th:replace', 'Replaces the element with a fragment: th:replace="~{fragments/layout :: header}"' },
  { 'th:insert', 'Inserts a fragment inside the element.' },
  { 'th:with', 'Local variables: th:with="total=${a + b}"' },
  { 'th:attr', 'Sets any attribute: th:attr="data-id=${id}"' },
  { 'th:class', 'Class attribute.' },
  { 'th:classappend', 'Appends to the class attribute.' },
  { 'th:style', 'Style attribute.' },
  { 'th:styleappend', 'Appends to the style attribute.' },
  { 'th:id', 'Id attribute.' },
  { 'th:name', 'Name attribute.' },
  { 'th:placeholder', 'Placeholder attribute.' },
  { 'th:title', 'Title attribute.' },
  { 'th:alt', 'Alt attribute.' },
  { 'th:checked', 'Checked when true.' },
  { 'th:selected', 'Selected when true.' },
  { 'th:disabled', 'Disabled when true.' },
  { 'th:readonly', 'Read-only when true.' },
  { 'th:remove', 'Removes: all, body, tag, all-but-first, none.' },
  { 'th:block', 'A tag that leaves only its content: <th:block th:each="...">' },
  { 'th:inline', 'Inlining mode: text, javascript, css, none.' },
  { 'th:onclick', 'onclick attribute.' },
  { 'th:data-*', 'Any data- attribute: th:data-id="${id}"' },
  { 'th:assert', 'Fails rendering when an expression is false.' },
  { 'th:ref', 'Fragment reference by id.' },
  { 'sec:authorize', 'Spring Security: renders when the expression allows: sec:authorize="hasRole(\'ADMIN\')"' },
  { 'sec:authentication', 'Spring Security: a property of the authentication: sec:authentication="name"' },
}

local ATTR_DOC = {}

for _, a in ipairs(M.ATTRIBUTES) do
  ATTR_DOC[a[1]] = a[2]
end

M.UTILITIES = {
  '#strings',
  '#numbers',
  '#dates',
  '#temporals',
  '#lists',
  '#sets',
  '#maps',
  '#arrays',
  '#bools',
  '#objects',
  '#aggregates',
  '#messages',
  '#uris',
  '#conversions',
  '#fields',
  '#authorization',
  '#authentication',
  '#request',
  '#session',
  '#ctx',
  '#locale',
}

---Folders with templates.
---@param root string
---@return string[]
function M.template_dirs(root)
  local prefix = require('java-tools.tools.flyway.schema').app_property(root, 'spring.thymeleaf.prefix')
    or 'classpath:/templates/'
  local rel = prefix:gsub('^classpath:/?', ''):gsub('/$', '')
  local dirs = {}

  for _, r in ipairs(require('java-tools.core.project').source_dirs(root, 'resources')) do
    local d = vim.fs.joinpath(r, rel)

    if util.is_dir(d) then
      dirs[#dirs + 1] = d
    end
  end

  return dirs
end

---File of a view name, or nil.
---@param root string
---@param view string like `jobs/list` or `redirect:/x`
---@return string|nil
function M.template(root, view)
  if view:match('^redirect:') or view:match('^forward:') then
    return nil
  end

  view = view:gsub('^/', ''):gsub('%s*::.*$', '')

  for _, d in ipairs(M.template_dirs(root)) do
    for _, suffix in ipairs { '.html', '', '.xhtml' } do
      local p = vim.fs.joinpath(d, view .. suffix)

      if suffix ~= '' or p:match('%.html$') then
        if util.exists(p) then
          return p
        end
      end
    end
  end
end

---View name of a template path.
---@param root string
---@param path string
---@return string|nil
function M.view_of(root, path)
  for _, d in ipairs(M.template_dirs(root)) do
    if vim.startswith(path, d .. '/') then
      return path:sub(#d + 2):gsub('%.html$', '')
    end
  end
end

---Every template view name.
---@param root string
---@return string[]
function M.views(root)
  local out = {}

  for _, d in ipairs(M.template_dirs(root)) do
    for name, kind in vim.fs.dir(d, { depth = 10 }) do
      if kind == 'file' and name:match('%.html$') then
        out[#out + 1] = name:gsub('%.html$', '')
      end
    end
  end

  table.sort(out)

  return out
end

---Controller methods that render a view.
---@param root string
---@param view string
---@return { type: java-tools.java.Type, method: java-tools.java.Method, path: string }[]
function M.controllers_for(root, view)
  local idx = require('java-tools.java.index')
  local m = idx.model(root)
  local out = {}
  local seen = {}

  for _, c in ipairs(m.controllers) do
    for _, meth in ipairs(c.type.methods) do
      for _, r in ipairs(meth.returns) do
        if r:gsub('^/', '') == view and not seen[meth] then
          seen[meth] = true
          out[#out + 1] = { type = c.type, method = meth, path = c.path }
        end
      end
    end
  end

  return out
end

---Type of a model attribute expression in a controller method, when it can tell.
---@param root string
---@param meth java-tools.java.Method
---@param expr string
---@return string|nil
local function guess_type(root, meth, expr, owner)
  local scanner = require('java-tools.java.scanner')
  expr = vim.trim(expr or '')

  local new = expr:match('^new%s+([%w_.]+)')

  if new then
    return new
  end

  for _, p in ipairs(meth.params) do
    if p.name == expr then
      return p.type
    end
  end

  for _, f in ipairs(owner and owner.fields or {}) do
    if f.name == expr then
      return f.type
    end
  end

  -- repo.findAll() / service.findById(...) on a repository of an entity.
  local recv, call = expr:match('^([%w_]+)%s*%.%s*([%w_]+)')

  if recv and owner then
    for _, f in ipairs(owner.fields) do
      if f.name == recv then
        local idx = require('java-tools.java.index')
        local m = idx.model(root)

        for _, r in ipairs(m.repositories) do
          if r.type.name == scanner.simple(f.type) and r.entity then
            if call:match('^findAll') or call:match('^findBy.*s$') then
              return 'List<' .. r.entity .. '>'
            end

            return r.entity
          end
        end

        -- A service method: use its declared return type when the service is in the project.
        local svc = m.types[scanner.simple(f.type)]

        for _, entry in ipairs(svc or {}) do
          for _, mm in ipairs(entry.type.methods) do
            if mm.name == call and mm.type then
              return mm.type
            end
          end
        end
      end
    end
  end
end

---Model attributes available to a template, with their types when known.
---@param root string
---@param view string
---@return table<string, { type?: string, controller: string, path: string, row: integer }>
function M.model_attributes(root, view)
  local attrs = {}
  local scanner = require('java-tools.java.scanner')

  for _, c in ipairs(M.controllers_for(root, view)) do
    for _, name in ipairs(c.method.model) do
      attrs[name] = attrs[name]
        or {
          type = guess_type(root, c.method, (c.method.model_exprs or {})[name], c.type),
          controller = c.type.name .. '#' .. c.method.name,
          path = c.path,
          row = c.method.row,
        }
    end

    -- @ModelAttribute parameters and methods of the controller.
    for _, p in ipairs(c.method.params) do
      local ma = scanner.find(p.annotations, 'ModelAttribute')

      if ma then
        local name = scanner.arg_string(ma)
          or scanner.arg_string(ma, 'name')
          or util.lower_first(scanner.simple(p.type))
        attrs[name] = attrs[name]
          or { type = p.type, controller = c.type.name .. '#' .. c.method.name, path = c.path, row = c.method.row }
      end
    end

    for _, mm in ipairs(c.type.methods) do
      local ma = scanner.find(mm.annotations, 'ModelAttribute')

      if ma and mm.type then
        local name = scanner.arg_string(ma)
          or scanner.arg_string(ma, 'name')
          or util.lower_first(scanner.simple(mm.type))
        attrs[name] = attrs[name]
          or { type = mm.type, controller = c.type.name .. '#' .. mm.name, path = c.path, row = mm.row }
      end
    end
  end

  return attrs
end

---Properties of a type in the project: fields of classes, components of records,
---attributes of entities. Getters count too.
---@param root string
---@param ty string
---@return { name: string, type: string, path: string, row: integer, col: integer }[]
function M.properties(root, ty)
  local scanner = require('java-tools.java.scanner')
  local idx = require('java-tools.java.index')
  local m = idx.model(root)
  local simple = scanner.simple(ty)
  local out = {}
  local ent = m.entities[simple] or m.embeddables[simple]

  if ent then
    for _, a in ipairs(ent.attributes) do
      out[#out + 1] = { name = a.name, type = a.type, path = a.path, row = a.field.row, col = a.field.col }
    end

    return out
  end

  for _, entry in ipairs(m.types[simple] or {}) do
    for _, f in ipairs(entry.type.fields) do
      if not f.modifiers.static then
        out[#out + 1] = { name = f.name, type = f.type, path = entry.path, row = f.row, col = f.col }
      end
    end

    for _, mm in ipairs(entry.type.methods) do
      local prop = mm.name:match('^get(%u[%w_]*)$') or mm.name:match('^is(%u[%w_]*)$')

      if prop and #mm.params == 0 and mm.type then
        local name = util.lower_first(prop)
        local dup = false

        for _, o in ipairs(out) do
          if o.name == name then
            dup = true
          end
        end

        if not dup then
          out[#out + 1] = { name = name, type = mm.type, path = entry.path, row = mm.row, col = mm.col }
        end
      end
    end
  end

  return out
end

---Variables the template declares above the cursor with th:each and th:with.
---@param lines string[]
---@param row integer
---@return table<string, string> name -> the expression it iterates or equals
local function template_vars(lines, row)
  local vars = {}

  for r = 1, row + 1 do
    local l = lines[r] or ''

    for v, stat, expr in l:gmatch('th:each="%s*([%w_]+)%s*,?%s*([%w_]*)%s*:%s*%${([^}]*)}') do
      vars[v] = { each = vim.trim(expr) }

      if stat ~= '' then
        vars[stat] = { stat = true }
      end
    end

    for body in l:gmatch('th:with="([^"]*)"') do
      for v, expr in body:gmatch('([%w_]+)%s*=%s*%${([^}]*)}') do
        vars[v] = { with = vim.trim(expr) }
      end
    end

    for expr in l:gmatch('th:object="%${([^}]*)}"') do
      vars['*'] = { with = vim.trim(expr) }
    end
  end

  return vars
end

---Type of a dotted expression like `job.company.name`, or nil.
---@param root string
---@param model table model attributes
---@param vars table template variables
---@param expr string
---@return string|nil
local function expr_type(root, model, vars, expr, depth)
  depth = depth or 0

  if depth > 5 then
    return nil
  end

  local scanner = require('java-tools.java.scanner')
  local parts = vim.split(expr, '.', { plain = true })
  local head = table.remove(parts, 1)
  local ty

  if model[head] then
    ty = model[head].type
  elseif vars[head] and vars[head].each then
    local coll = expr_type(root, model, vars, vars[head].each, depth + 1)
    ty = coll and scanner.element(coll)
  elseif vars[head] and vars[head].with then
    ty = expr_type(root, model, vars, vars[head].with, depth + 1)
  end

  for _, p in ipairs(parts) do
    if not ty then
      return nil
    end

    local found

    for _, prop in ipairs(M.properties(root, ty)) do
      if prop.name == p then
        found = prop.type
      end
    end

    ty = found
  end

  return ty
end

---Message keys from messages*.properties.
---@param root string
---@return { key: string, value: string, path: string, row: integer }[]
function M.messages(root)
  local base = require('java-tools.tools.flyway.schema').app_property(root, 'spring.messages.basename') or 'messages'
  local out = {}
  local seen = {}

  for b in base:gmatch('[^,]+') do
    b = vim.trim(b):gsub('^classpath:', '')

    for _, r in ipairs(require('java-tools.core.project').source_dirs(root, 'resources')) do
      local dir = vim.fs.joinpath(r, vim.fs.dirname(b) ~= '.' and vim.fs.dirname(b) or '')
      local stem = vim.fs.basename(b)

      if util.is_dir(dir) then
        for name in vim.fs.dir(dir) do
          if name:match('^' .. util.pesc(stem) .. '[_%w]*%.properties$') then
            local path = vim.fs.joinpath(dir, name)

            for row, line in ipairs(util.lines(util.read_file(path) or '')) do
              local k, v = line:match('^%s*([^#!=:%s][^=:]-)%s*[=:]%s*(.*)$')

              if k and not seen[k] then
                seen[k] = true
                out[#out + 1] = { key = vim.trim(k), value = v, path = path, row = row - 1 }
              end
            end
          end
        end
      end
    end
  end

  return out
end

---Fragments a template declares.
---@param path string
---@return { name: string, row: integer, col: integer, sig: string }[]
function M.fragments(path)
  local out = {}

  for row, line in ipairs(util.lines(util.file_text(path) or '')) do
    for col, sig in line:gmatch('()th:fragment="([^"]+)"') do
      out[#out + 1] = { name = sig:match('^([%w_%-]+)'), sig = sig, row = row - 1, col = col - 1 }
    end
  end

  return out
end

---Expression context at the cursor in a template line.
---@param before string
---@return string|nil kind, string|nil text Kind is `$`, `*`, `#`, `@` or `~`; text is what follows the brace.
local function expr_context(before)
  local best_pos, kind, text

  for pos, k, t in before:gmatch('()([%$%*#@~]){([^}]*)$') do
    if not best_pos or pos > best_pos then
      best_pos, kind, text = pos, k, t
    end
  end

  return kind, text
end

---@param ctx java-tools.server.Ctx
---@return boolean
local function enabled(ctx)
  return require('java-tools.core.project').get(ctx.root).uses.thymeleaf == true
end

---@param ctx java-tools.server.Ctx
---@return lsp.CompletionItem[]|nil
function M.completion(ctx)
  if ctx.filetype ~= 'html' or not enabled(ctx) then
    return nil
  end

  local kinds = vim.lsp.protocol.CompletionItemKind
  local items = {}
  local word = ctx.before:match('[%w_%-%.:/]*$') or ''

  local function range_for(w)
    return { start = lsputil.pos(ctx.lines, ctx.row, ctx.col - #w), ['end'] = lsputil.pos(ctx.lines, ctx.row, ctx.col) }
  end

  local kind, text = expr_context(ctx.before)

  -- Attribute names: inside a tag, not inside a quoted value.
  if not kind then
    local in_tag = ctx.before:match('<[%w%-:]+[^>]*$')
    local quotes = select(2, (in_tag or ''):gsub('"', ''))

    if in_tag and quotes % 2 == 0 then
      local w = ctx.before:match('[%w:%-]*$')

      for _, a in ipairs(M.ATTRIBUTES) do
        items[#items + 1] = lsputil.item({
          label = a[1],
          kind = kinds.Property,
          doc = a[2],
          insert = a[1]:gsub('%*$', '') .. '="$1"',
          snippet = true,
        }, range_for(w))
      end

      return items
    end

    -- Fragment expressions without ~{ }: th:replace="fragments/x :: y"
    local attr_val = ctx.before:match('th:[%w]+="([^"]*)$')

    if attr_val and ctx.before:match('th:replace="[^"]*$') or (attr_val and ctx.before:match('th:insert="[^"]*$')) then
      kind, text = '~', attr_val
    else
      return nil
    end
  end

  if kind == '$' or kind == '*' then
    local view = M.view_of(ctx.root, ctx.path)
    local model = view and M.model_attributes(ctx.root, view) or {}
    local vars = template_vars(ctx.lines, ctx.row)
    local chain = text:match('([%w_%.]+)$') or ''
    local dotted = chain:match('^(.*)%.[%w_]*$')
    local w = chain:match('[%w_]*$') or ''

    if kind == '*' and not dotted and vars['*'] then
      dotted = vars['*'].with
    end

    if dotted then
      local ty = expr_type(ctx.root, model, vars, dotted)

      for _, p in ipairs(ty and M.properties(ctx.root, ty) or {}) do
        items[#items + 1] = lsputil.item({ label = p.name, kind = kinds.Field, detail = p.type }, range_for(w))
      end

      return items
    end

    for name, a in pairs(model) do
      items[#items + 1] = lsputil.item({
        label = name,
        kind = kinds.Variable,
        detail = a.type or 'model attribute',
        doc = 'Added by `' .. a.controller .. '`',
      }, range_for(w))
    end

    for name, v in pairs(vars) do
      if name ~= '*' then
        items[#items + 1] = lsputil.item({
          label = name,
          kind = kinds.Variable,
          detail = v.each and ('th:each over ' .. v.each) or (v.stat and 'iteration status' or 'th:with'),
        }, range_for(w))
      end
    end

    for _, u in ipairs(M.UTILITIES) do
      items[#items + 1] = lsputil.item({ label = u, kind = kinds.Module, detail = 'Thymeleaf utility' }, range_for(w))
    end

    for _, k in ipairs { 'param', 'session', 'application', 'request' } do
      items[#items + 1] = lsputil.item({ label = k, kind = kinds.Keyword }, range_for(w))
    end

    return items
  end

  if kind == '#' then
    local w = text:match('[%w_%.%-]*$') or ''

    for _, msg in ipairs(M.messages(ctx.root)) do
      items[#items + 1] = lsputil.item({ label = msg.key, kind = kinds.Text, detail = msg.value }, range_for(w))
    end

    return items
  end

  if kind == '@' then
    local w = text:match('[^%s(]*$') or ''
    local m = require('java-tools.java.index').model(ctx.root)
    local seen = {}

    for _, mp in ipairs(m.mappings) do
      if not seen[mp.path] then
        seen[mp.path] = true
        items[#items + 1] = lsputil.item({
          label = mp.path,
          kind = kinds.Reference,
          detail = mp.verb .. ' ' .. mp.type.name .. '#' .. mp.method.name,
        }, range_for(w))
      end
    end

    return items
  end

  if kind == '~' then
    local tpl, partial = text:match('^%s*([^:]-)%s*::%s*([%w_%-]*)$')

    if tpl then
      local file = M.template(ctx.root, vim.trim(tpl))

      for _, f in ipairs(file and M.fragments(file) or {}) do
        items[#items + 1] = lsputil.item({ label = f.name, kind = kinds.Snippet, detail = f.sig }, range_for(partial))
      end

      return items
    end

    local w = text:match('[%w_/%-]*$') or ''

    for _, v in ipairs(M.views(ctx.root)) do
      items[#items + 1] = lsputil.item({ label = v, kind = kinds.File }, range_for(w))
    end

    return items
  end
end

---@param ctx java-tools.server.Ctx
---@return lsp.Location[]|nil
function M.definition(ctx)
  if not enabled(ctx) then
    return nil
  end

  local col = ctx.col + 1

  -- In Java: a view name string goes to its template.
  if ctx.filetype == 'java' then
    for s, v, e in ctx.line:gmatch('()"([^"]*)"()') do
      if col > s and col < e then
        local file = M.template(ctx.root, v)

        if file then
          local frag = v:match('::%s*([%w_%-]+)')

          for _, f in ipairs(frag and M.fragments(file) or {}) do
            if f.name == frag then
              return { lsputil.location(file, f.row, f.col) }
            end
          end

          return { lsputil.location(file, 0, 0) }
        end
      end
    end

    return nil
  end

  if ctx.filetype ~= 'html' then
    return nil
  end

  -- Fragment references: ~{tpl :: frag} or th:replace="tpl :: frag"
  for s, body, e in ctx.line:gmatch('()th:[%w]+="([^"]*)"()') do
    if col >= s and col <= e then
      local inner = body:match('^~{(.*)}$') or body
      local tpl, frag = inner:match('^%s*([^:]-)%s*::%s*([%w_%-]+)')
      tpl = tpl or (not inner:find('[%$#@*]{') and inner:match('^%s*([%w_/%-]+)%s*$'))

      if tpl then
        local file = M.template(ctx.root, vim.trim(tpl))

        if file then
          for _, f in ipairs(frag and M.fragments(file) or {}) do
            if f.name == frag then
              return { lsputil.location(file, f.row, f.col) }
            end
          end

          return { lsputil.location(file, 0, 0) }
        end
      end
    end
  end

  -- #{key}
  for s, key, e in ctx.line:gmatch('()#{([^}(]+)[^}]*}()') do
    if col >= s and col <= e then
      for _, msg in ipairs(M.messages(ctx.root)) do
        if msg.key == vim.trim(key) then
          return { lsputil.location(msg.path, msg.row, 0) }
        end
      end
    end
  end

  -- @{/url}
  for s, url, e in ctx.line:gmatch('()@{([^}(]+)[^}]*}()') do
    if col >= s and col <= e then
      local m = require('java-tools.java.index').model(ctx.root)
      local out = {}
      local pat = '^' .. url:gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0'):gsub('%%{[^}]*%%}', '[^/]+') .. '$'

      for _, mp in ipairs(m.mappings) do
        local norm = mp.path:gsub('{[^}]*}', 'X')

        if
          mp.path == url
          or norm:match(pat:gsub('%[%^/%]%+', 'X'))
          or mp.path:gsub('{[^}]*}', '{}') == url:gsub('{[^}]*}', '{}')
        then
          out[#out + 1] = lsputil.location(mp.path_file, mp.method.row, mp.method.col)
        end
      end

      return out
    end
  end

  -- ${attr...}: where the controller adds it, or the property.
  for s, body, e in ctx.line:gmatch('()[%$%*]{([^}]*)}()') do
    if col >= s and col <= e then
      local view = M.view_of(ctx.root, ctx.path)
      local model = view and M.model_attributes(ctx.root, view) or {}
      local vars = template_vars(ctx.lines, ctx.row)

      -- The dotted word under the cursor, cut at the cursor.
      local rel_col = col - s - 1
      local upto = body:sub(1, rel_col):match('([%w_%.]+)$') or ''
      local rest = body:sub(rel_col + 1):match('^([%w_]*)') or ''
      local chain = upto .. rest
      local parts = vim.split(chain, '.', { plain = true })

      if #parts == 1 and model[parts[1]] then
        local a = model[parts[1]]
        return { lsputil.location(a.path, a.row, 0) }
      end

      if #parts > 1 then
        local last = table.remove(parts)
        local ty = expr_type(ctx.root, model, vars, table.concat(parts, '.'))

        for _, p in ipairs(ty and M.properties(ctx.root, ty) or {}) do
          if p.name == last then
            return { lsputil.location(p.path, p.row, p.col) }
          end
        end
      end
    end
  end
end

---@param ctx java-tools.server.Ctx
---@return string|nil
function M.hover(ctx)
  if ctx.filetype ~= 'html' or not enabled(ctx) then
    return nil
  end

  local col = ctx.col + 1

  for s, name, e in ctx.line:gmatch('()(%a+:[%w%-]+)()') do
    if col >= s and col < e and ATTR_DOC[name] then
      return ('**%s**\n\n%s\n\n[Thymeleaf docs](https://www.thymeleaf.org/doc/tutorials/3.1/usingthymeleaf.html)'):format(
        name,
        ATTR_DOC[name]
      )
    end
  end

  for s, body, e in ctx.line:gmatch('()%${([^}]*)}()') do
    if col >= s and col <= e then
      local view = M.view_of(ctx.root, ctx.path)
      local model = view and M.model_attributes(ctx.root, view) or {}
      local head = body:match('^%s*([%w_]+)')
      local a = head and model[head]

      if a then
        return ('**%s**: `%s`\n\nAdded by `%s`'):format(head, a.type or '?', a.controller)
      end
    end
  end
end

return M
