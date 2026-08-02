---@mod java-tools.tools.jpa.provider JPA language features
---
---@brief [[
---What the jpa tool answers through the `java-tools` server: JPQL/HQL completion,
---diagnostics, hover and definitions inside query strings, SQL inside native queries,
---Spring Data query method names, entity inspections, annotation docs, and the
---ddl-auto check in application properties.
---@brief ]]

local lsputil = require('java-tools.java.lsputil')
local project = require('java-tools.core.project')

local M = {}

local function index()
  return require('java-tools.java.index')
end

---@param ctx java-tools.server.Ctx
local function model(ctx)
  return index().model(ctx.root)
end

---@param root string
---@return java-tools.sql.Schema|nil
local function schema(root)
  local ok, s = pcall(function()
    return require('java-tools.tools.flyway.schema').get(root)
  end)

  return ok and s or nil
end

---JPQL needs JPA. SQL in JDBC calls and Spring Data JDBC needs only JDBC.
---@param ctx java-tools.server.Ctx
local function enabled(ctx)
  local uses = project.get(ctx.root).uses
  return uses.jpa == true or uses.jdbc == true
end

---How to read the strings of a buffer: in Spring Data JDBC projects @Query holds SQL.
---@param ctx java-tools.server.Ctx
---@return java-tools.jpa.FindOpts
local function find_opts(ctx)
  local p = project.get(ctx.root)
  return { query_is_sql = not p.uses.jpa and p.text:find('data-jdbc', 1, true) ~= nil }
end

---The query under the cursor, with the line starts of the buffer.
---@param ctx java-tools.server.Ctx
local function query_at(ctx)
  local queries = require('java-tools.tools.jpa.queries')
  local opts = find_opts(ctx)
  local _, starts = queries.of_buffer(ctx.buf, opts)
  local pos = lsputil.cursor_offset(ctx, starts)
  local q, off = queries.at(ctx.buf, pos, opts)

  return q, off, starts, pos
end

---The repository a buffer declares and its entity.
---@param m java-tools.index.Model
---@param path string
---@return table|nil repo, java-tools.index.Entity|nil entity
local function repo_of(m, path)
  for _, r in ipairs(m.repositories) do
    if r.path == path then
      return r, r.entity and require('java-tools.tools.jpa.jpql').entity(m, r.entity)
    end
  end
end

---@param ctx java-tools.server.Ctx
---@return lsp.CompletionItem[]|nil
function M.completion(ctx)
  if ctx.filetype ~= 'java' or not enabled(ctx) then
    return nil
  end

  local queries = require('java-tools.tools.jpa.queries')
  local q, off, starts, pos = query_at(ctx)
  local m = model(ctx)

  if q and q.kind == 'named-ref' then
    local range = lsputil.range(starts, ctx.lines, queries.to_buffer(q, 1), queries.to_buffer(q, #q.text + 1))
    local out = {}

    for name, nq in pairs(require('java-tools.tools.jpa.named').all(m)) do
      out[#out + 1] = lsputil.item({
        label = name,
        kind = vim.lsp.protocol.CompletionItemKind.Constant,
        detail = nq.native and 'native query' or 'JPQL',
        doc = '```sql\n' .. nq.query .. '\n```',
      }, range)
    end

    return out
  end

  if q then
    local items, word_start

    -- A :#{...} or ?#{...} expression belongs to SpEL, which completes it.
    for _, seg in ipairs(require('java-tools.tools.spring.spel.sites').segments(q.text, 'query')) do
      if off >= seg.s and (seg.open or off <= seg.e + 1) then
        return nil
      end
    end

    if q.native then
      local s = schema(ctx.root)

      if not s then
        return nil
      end

      items, word_start = require('java-tools.tools.flyway.sqlcomplete').complete(s, q.text, off)
    else
      items, word_start = require('java-tools.tools.jpa.jpql').complete(m, q.text, off)
    end

    local range = lsputil.range(starts, ctx.lines, queries.to_buffer(q, word_start), pos)
    local out = {}

    for i, it in ipairs(items) do
      it.sort = ('%04d'):format(i)
      out[#out + 1] = lsputil.item(it, range)
    end

    return out
  end

  -- Query method names in a repository interface.
  local word = ctx.before:match('([%a_][%w_]*)$')

  if not word or word == '' then
    return nil
  end

  local repo, ent = repo_of(m, ctx.path)

  if not (repo and ent) then
    return nil
  end

  -- Only where a method name goes: after a return type, or at the start of a line.
  local lead = ctx.before:sub(1, #ctx.before - #word)

  if not (lead:match('^%s*$') or lead:match('[%w_>%]?]%s+$')) or lead:match('[=(.]') then
    return nil
  end

  local derived = require('java-tools.tools.jpa.derived')
  local list = derived.complete(m, ent, word)

  if #list == 0 then
    return nil
  end

  local range = {
    start = lsputil.pos(ctx.lines, ctx.row, ctx.col - #word),
    ['end'] = lsputil.pos(ctx.lines, ctx.row, ctx.col),
  }
  local out = {}
  local kinds = vim.lsp.protocol.CompletionItemKind

  for i, it in ipairs(list) do
    out[#out + 1] = lsputil.item({
      label = it.label,
      kind = kinds.Method,
      detail = it.detail,
      sort = ('%04d'):format(i),
      doc = ('Spring Data query method on **%s**'):format(ent.class),
    }, range)
  end

  return out
end

---@param ctx java-tools.server.Ctx
---@return lsp.Diagnostic[]|nil
function M.diagnostics(ctx)
  if ctx.filetype == 'jproperties' or ctx.filetype == 'yaml' then
    return M.properties_diagnostics(ctx)
  end

  if ctx.filetype ~= 'java' or not enabled(ctx) then
    return nil
  end

  local out = {}
  local m = model(ctx)
  local queries = require('java-tools.tools.jpa.queries')
  local jpql = require('java-tools.tools.jpa.jpql')
  local list, starts = queries.of_buffer(ctx.buf, find_opts(ctx))
  local named = require('java-tools.tools.jpa.named').all(m)
  local s = nil

  for _, q in ipairs(list) do
    if q.kind == 'named-ref' then
      if not named[q.text] then
        out[#out + 1] = {
          range = lsputil.range(starts, ctx.lines, queries.to_buffer(q, 1), queries.to_buffer(q, #q.text + 1)),
          severity = 1,
          message = ("No @NamedQuery called '%s'"):format(q.text),
          source = 'jpql',
        }
      end
    elseif not q.native then
      local a = jpql.analyze(m, q.text)

      for _, d in ipairs(a.diagnostics) do
        out[#out + 1] = {
          range = lsputil.range(starts, ctx.lines, queries.to_buffer(q, d.s), queries.to_buffer(q, d.e + 1)),
          severity = d.severity,
          message = d.message,
          source = 'jpql',
        }
      end
    elseif q.native then
      s = s or schema(ctx.root)

      if s and next(s.tables) then
        -- Unknown tables in native SQL.
        local toks = require('java-tools.tools.flyway.schema').tokenize(q.text)

        for i, t in ipairs(toks) do
          if t.t == 'ident' and (t.u == 'FROM' or t.u == 'JOIN' or t.u == 'UPDATE' or t.u == 'INTO') then
            local nx = toks[i + 1]

            if nx and (nx.t == 'ident' or nx.t == 'quoted') and nx.v ~= '(' and nx.u ~= 'SELECT' then
              local name = nx.v:match('([^.]+)$'):lower()

              if not s.tables[name] then
                out[#out + 1] = {
                  range = lsputil.range(starts, ctx.lines, queries.to_buffer(q, nx.s), queries.to_buffer(q, nx.e + 1)),
                  severity = 2,
                  message = ("Table '%s' is not in the migrations"):format(nx.v),
                  source = 'sql',
                }
              end
            end
          end
        end
      end
    end
  end

  -- Query methods of repositories.
  local file = index().file(ctx.path)
  local repo, ent = repo_of(m, ctx.path)

  if file and repo and ent then
    local derived = require('java-tools.tools.jpa.derived')
    local scanner = require('java-tools.java.scanner')

    for _, meth in ipairs(repo.type.methods) do
      local declared = scanner.find(meth.annotations, 'Query') or scanner.find(meth.annotations, 'NativeQuery')

      -- A method named after a @NamedQuery runs that query, so its name isn't parsed.
      if not declared and not require('java-tools.tools.jpa.named').for_method(m, ent, meth.name) then
        local r = derived.check(m, ent, meth.name)

        for _, p in ipairs(r and r.problems or {}) do
          out[#out + 1] = {
            range = {
              start = lsputil.pos(ctx.lines, meth.row, meth.col + p.s - 1),
              ['end'] = lsputil.pos(ctx.lines, meth.row, meth.col + p.e),
            },
            severity = 1,
            message = p.message,
            source = 'spring-data',
          }
        end
      end
    end
  end

  if file then
    s = s or schema(ctx.root)
    local flyway_schema = require('java-tools.tools.flyway.schema')
    local found = require('java-tools.tools.jpa.inspect').file(m, file, {
      schema = s,
      dialect = flyway_schema.dialect(ctx.root),
      dialects = flyway_schema.dialects(ctx.root),
    })
    vim.list_extend(out, lsputil.diagnostics(ctx.lines, found, 'jpa'))
  end

  return out
end

---Flags `ddl-auto` values that fight with Flyway or Liquibase.
---@param ctx java-tools.server.Ctx
---@return lsp.Diagnostic[]|nil
function M.properties_diagnostics(ctx)
  local name = vim.fs.basename(ctx.path)

  if not name:match('^application') then
    return nil
  end

  local p = project.get(ctx.root)

  if not (p.uses.flyway or p.uses.liquibase) then
    return nil
  end

  local out = {}

  for row, line in ipairs(ctx.lines) do
    local value_col, value

    if ctx.filetype == 'jproperties' then
      local s, e, v = line:find('^%s*spring%.jpa%.hibernate%.ddl%-auto%s*[=:]%s*([%w%-]+)')

      if s then
        value, value_col = v, e - #v
      end
    else
      local s, e, v = line:find('^%s*ddl%-auto:%s*([%w%-]+)')

      if s then
        value, value_col = v, e - #v
      end
    end

    if value and (value == 'update' or value == 'create' or value == 'create-drop') then
      out[#out + 1] = {
        range = {
          start = lsputil.pos(ctx.lines, row - 1, value_col),
          ['end'] = lsputil.pos(ctx.lines, row - 1, value_col + #value),
        },
        severity = 2,
        message = ('ddl-auto=%s changes the schema behind %s. Use validate or none, and change the schema with migrations.'):format(
          value,
          p.uses.flyway and 'Flyway' or 'Liquibase'
        ),
        source = 'jpa',
      }
    end
  end

  return out
end

---@param ctx java-tools.server.Ctx
---@return string|nil
function M.hover(ctx)
  if ctx.filetype ~= 'java' then
    return nil
  end

  -- The word under the cursor.
  local s, e = 1, #ctx.line

  for i = ctx.col + 1, 1, -1 do
    if not ctx.line:sub(i, i):match('[%w_]') then
      s = i + 1
      break
    end

    s = i
  end

  for i = ctx.col + 1, #ctx.line do
    if not ctx.line:sub(i, i):match('[%w_]') then
      e = i - 1
      break
    end
  end

  local word = ctx.line:sub(s, e)

  -- Annotation docs come from the spring tool.
  if ctx.line:sub(s - 1, s - 1) == '@' then
    return nil
  end

  if not enabled(ctx) then
    return nil
  end

  local m = model(ctx)
  local jpql = require('java-tools.tools.jpa.jpql')
  local named = require('java-tools.tools.jpa.named')
  local q, off = query_at(ctx)

  if q and q.kind == 'named-ref' then
    local nq = named.all(m)[q.text]
    return nq and ('**%s** on `%s`\n\n```sql\n%s\n```'):format(nq.name, nq.entity, nq.query) or nil
  end

  if q and not q.native then
    local def = jpql.definition(m, q.text, off)

    if def and def.path then
      for _, ent in pairs(m.entities) do
        if ent.path == def.path and ent.type.row == def.row then
          return ('**%s** → table `%s`\n\n%d attributes'):format(ent.qualified, ent.table, #ent.attributes)
        end

        for _, a in ipairs(ent.attributes) do
          if a.path == def.path and a.field.row == def.row then
            return ('**%s.%s**: `%s`\n\n%s%s'):format(
              ent.class,
              a.name,
              a.type,
              a.column and ('column `' .. a.column .. '`') or '',
              a.relation and ('\n\n@' .. a.relation .. ' → ' .. a.target) or ''
            )
          end
        end
      end
    end

    return nil
  end

  -- Query method name: what it means.
  local repo, ent = repo_of(m, ctx.path)

  if repo and ent and word:match('^%l') then
    local nq = named.for_method(m, ent, word)

    if nq then
      return ('Runs named query **%s**\n\n```sql\n%s\n```'):format(nq.name, nq.query)
    end

    local r = require('java-tools.tools.jpa.derived').check(m, ent, word)

    if r and r.ok then
      local parts = {}

      for _, p in ipairs(r.properties) do
        parts[#parts + 1] = table.concat(
          vim.tbl_map(function(a)
            return a.name
          end, p.path),
          '.'
        )
      end

      return ('**%s** query on `%s`\n\nProperties: %s'):format(r.subject, ent.class, table.concat(parts, ', '))
    end
  end

  -- Entity class name: its table and columns.
  local ent2 = m.entities[word]

  if ent2 then
    local lines = { ('**%s** → table `%s`'):format(ent2.qualified, ent2.table), '' }
    local sch = schema(ctx.root)
    local tbl = sch and sch.tables[ent2.table:lower()]

    if tbl then
      table.insert(lines, ('Defined in `%s`'):format(vim.fs.basename(tbl.origin.file)))
      table.insert(lines, '')
    end

    table.insert(lines, '| attribute | column | type |')
    table.insert(lines, '|---|---|---|')

    for _, a in ipairs(ent2.attributes) do
      table.insert(lines, ('| %s | %s | %s |'):format(a.name, a.column or '', a.type))
    end

    return table.concat(lines, '\n')
  end
end

---@param ctx java-tools.server.Ctx
---@return lsp.Location[]|nil
function M.definition(ctx)
  if ctx.filetype ~= 'java' or not enabled(ctx) then
    return nil
  end

  local m = model(ctx)
  local queries = require('java-tools.tools.jpa.queries')
  local named = require('java-tools.tools.jpa.named')
  local q, off, starts = query_at(ctx)

  if q and q.kind == 'named-ref' then
    local nq = named.all(m)[q.text]
    return nq and { lsputil.location(nq.path, nq.row, nq.col) } or nil
  end

  -- A repository method named after a @NamedQuery jumps to it.
  if not q then
    local repo, ent = repo_of(m, ctx.path)
    local word = ctx.line:sub(1, ctx.col + 1):match('([%w_]+)$')
    word = word and (word .. (ctx.line:sub(ctx.col + 2):match('^([%w_]*)') or ''))
    local nq = repo and ent and word and named.for_method(m, ent, word)

    if nq then
      return { lsputil.location(nq.path, nq.row, nq.col) }
    end
  end

  if q and not q.native then
    local def = require('java-tools.tools.jpa.jpql').definition(m, q.text, off)

    if def and def.path then
      return { lsputil.location(def.path, def.row, def.col) }
    elseif def and def.alias then
      local r, c = require('java-tools.java.scanner').rc(starts, queries.to_buffer(q, def.alias.s))
      return { lsputil.location(ctx.path, r, c) }
    end

    return nil
  end

  if q and q.native then
    local s = schema(ctx.root)
    local hit = s and require('java-tools.tools.flyway.sqlcomplete').at(s, q.text, off)

    if hit then
      local o = hit.column and hit.column.origin or hit.table.origin
      return { lsputil.location(o.file, o.row, o.col) }
    end

    return nil
  end

  -- @Table(name = "x"), @Column(name = "y"), @JoinColumn(name = "z") → the migration.
  local str = nil

  for s, v, e in ctx.line:gmatch('()"([^"]*)"()') do
    if ctx.col + 1 >= s and ctx.col + 1 < e then
      str = v
    end
  end

  if str and ctx.line:match('@%s*[%w.]*Table') or (str and ctx.line:match('@%s*[%w.]*Column')) then
    local s = schema(ctx.root)

    if s then
      if ctx.line:match('Table') and s.tables[str:lower()] then
        local o = s.tables[str:lower()].origin
        return { lsputil.location(o.file, o.row, o.col) }
      end

      -- A column: find the table of the entity in this file.
      local file = index().file(ctx.path)

      for _, t in ipairs(file and file.all_types or {}) do
        local ent = m.entities[t.name]
        local tbl = ent and s.tables[ent.table:lower()]
        local col = tbl and tbl.by_name[str:lower()]

        if col then
          -- The last statement that touched it: a rename or type change beats the create.
          local o = col.history[#col.history] or col.origin
          return { lsputil.location(o.file, o.row, o.col) }
        end
      end
    end
  end
end

---@param ctx java-tools.server.Ctx
---@return lsp.CodeAction[]|nil
function M.code_actions(ctx, range)
  if ctx.filetype ~= 'java' or not enabled(ctx) then
    return nil
  end

  local m = model(ctx)
  local file = index().file(ctx.path)
  local dialects = require('java-tools.tools.flyway.schema').dialects(ctx.root)
  local actions = require('java-tools.tools.jpa.fixes').reserved_columns(ctx, m, range, dialects)

  for _, t in ipairs(file and file.all_types or {}) do
    local ent = m.entities[t.name]

    if ent then
      local args = { ctx.root, t.name }
      local has_repo = false

      for _, r in ipairs(m.repositories) do
        if r.entity == t.name then
          has_repo = true
        end
      end

      if not has_repo then
        actions[#actions + 1] = {
          title = 'Create Spring Data repository for ' .. t.name,
          kind = 'source',
          command = { title = 'repository', command = 'java-tools.jpa.repository', arguments = args },
        }
      end

      actions[#actions + 1] = {
        title = 'Create DTO / projection from ' .. t.name,
        kind = 'source',
        command = { title = 'dto', command = 'java-tools.jpa.dto', arguments = args },
      }
      actions[#actions + 1] = {
        title = 'Show DDL of ' .. t.name,
        kind = 'source',
        command = { title = 'ddl', command = 'java-tools.jpa.ddl', arguments = args },
      }

      if project.get(ctx.root).uses.flyway then
        actions[#actions + 1] = {
          title = 'Generate Flyway migration for entity changes',
          kind = 'source',
          command = { title = 'migration', command = 'java-tools.flyway.generate', arguments = { ctx.root } },
        }
      end
    end
  end

  return actions
end

M.commands = {
  ['java-tools.jpa.repository'] = function(args)
    vim.schedule(function()
      require('java-tools.tools.jpa.gen').repository(args[1], args[2])
    end)
  end,
  ['java-tools.jpa.dto'] = function(args)
    vim.schedule(function()
      require('java-tools.tools.jpa.gen').dto(args[1], args[2])
    end)
  end,
  ['java-tools.jpa.ddl'] = function(args)
    vim.schedule(function()
      require('java-tools.tools.jpa.gen').ddl(args[1], args[2])
    end)
  end,
}

return M
