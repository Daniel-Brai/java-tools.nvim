---@mod java-tools.tools.jpa.gen JPA generators
---
---@brief [[
---Writes code from entities and tables:
---
---  repository   a Spring Data repository for an entity
---  dto          a record, class, or interface projection from picked attributes
---  entity       an entity class from a table of the migrations
---  ddl          the CREATE TABLE an entity maps to
---
---New files go next to existing ones of the same kind when the project has any
---(an existing `repository` package, a `dto` package), else beside the entity.
---@brief ]]

local async = require('java-tools.core.async')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

local function index()
  return require('java-tools.java.index')
end

---@param root string
---@param name? string
---@return java-tools.index.Entity|nil
local function pick_entity(root, name)
  local m = index().wait(root) and index().model(root)

  if name and m.entities[name] then
    return m.entities[name]
  end

  local list = vim.tbl_values(m.entities)
  table.sort(list, function(a, b)
    return a.class < b.class
  end)

  return ui.pick_one(list, 'Entity', function(e)
    return e.class .. '  (' .. e.table .. ')'
  end, true)
end

---Folder of a Java package under the source root that holds `sample`.
---@param sample_path string a file in the source tree
---@param sample_pkg string its package
---@param pkg string the wanted package
---@return string
local function package_dir(sample_path, sample_pkg, pkg)
  local dir = vim.fs.dirname(sample_path)
  local depth = select(2, sample_pkg:gsub('%.', '')) + 1

  for _ = 1, depth do
    dir = vim.fs.dirname(dir)
  end

  return vim.fs.joinpath(dir, (pkg:gsub('%.', '/')))
end

---Package names that hold entities, whose generated neighbours go next to them.
local ENTITY_PACKAGES = {
  entity = true,
  entities = true,
  model = true,
  models = true,
  domain = true,
  persistence = true,
}

---Package for a new file of a kind: where others of the kind live, or a sibling of the entity package.
---@param m java-tools.index.Model
---@param ent java-tools.index.Entity
---@param kind string like `repository` or `dto`
---@return string
local function package_for(m, ent, kind)
  local entity_pkg = ent.file.package or ''

  if kind == 'repository' then
    for _, r in ipairs(m.repositories) do
      if r.file.package and util.exists(r.path) then
        return r.file.package
      end
    end
  end

  -- An existing package named after the kind.
  for _, list in pairs(m.types) do
    for _, t in ipairs(list) do
      local pkg = t.file.package or ''
      local named = pkg:match('%.' .. kind .. '$') or pkg:match('%.' .. kind .. 's$')

      -- A file deleted a moment ago can still be in the index.
      if named and util.exists(t.path) then
        return pkg
      end
    end
  end

  -- Entities in `….entity` or `….model` get a sibling package. Entities in the base
  -- package, like `com.example.shop.Book`, get a subpackage, not `com.example.repository`.
  local last = entity_pkg:match('([^.]+)$') or ''
  local base = entity_pkg

  if ENTITY_PACKAGES[last] then
    base = entity_pkg:match('^(.*)%.[^.]+$') or ''
  end

  return base ~= '' and (base .. '.' .. kind) or kind
end

---Writes a new Java file and opens it. Refuses to overwrite.
---@param path string
---@param lines string[]
---@return boolean
local function create(path, lines)
  if util.exists(path) then
    util.warn(vim.fn.fnamemodify(path, ':~:.') .. ' already exists')
    vim.cmd.edit(vim.fn.fnameescape(path))
    return false
  end

  util.write_file(path, table.concat(lines, '\n') .. '\n')
  vim.cmd.edit(vim.fn.fnameescape(path))
  index().update(path)

  return true
end

---@param root string
---@param name? string
function M.repository(root, name)
  async.run(function()
    local ent = pick_entity(root, name)

    if not ent then
      return
    end

    local m = index().model(root)
    local pkg = package_for(m, ent, 'repository')
    local id_type = ent.id and require('java-tools.java.scanner').simple(ent.id.type) or 'Long'
    local cls = ent.class .. 'Repository'
    local imports = { ent.qualified, 'org.springframework.data.jpa.repository.JpaRepository' }

    if id_type == 'UUID' then
      table.insert(imports, 'java.util.UUID')
    end

    table.sort(imports)

    local lines = { 'package ' .. pkg .. ';', '' }

    for _, imp in ipairs(imports) do
      lines[#lines + 1] = 'import ' .. imp .. ';'
    end

    vim.list_extend(lines, {
      '',
      ('public interface %s extends JpaRepository<%s, %s> {'):format(cls, ent.class, id_type),
      '}',
    })

    local path = vim.fs.joinpath(package_dir(ent.path, ent.file.package or '', pkg), cls .. '.java')
    create(path, lines)
  end)
end

---@param root string
---@param name? string
function M.dto(root, name)
  async.run(function()
    local ent = pick_entity(root, name)

    if not ent then
      return
    end

    local attrs = vim.tbl_filter(function(a)
      return a.kind ~= 'transient'
    end, ent.attributes)

    local picked = ui.pick_many(attrs, 'Attributes of ' .. ent.class, function(a)
      return a.name .. ': ' .. a.type .. (a.relation and ('  @' .. a.relation) or '')
    end, function(a)
      return a.kind ~= 'relation'
    end)

    if not picked or #picked == 0 then
      return
    end

    local uses_lombok = require('java-tools.core.project').get(root).uses.lombok
    local kinds = { 'record', 'interface projection', 'class' }

    if uses_lombok then
      table.insert(kinds, 'class with Lombok')
    end

    local kind = ui.pick_one(kinds, 'Kind')

    if not kind then
      return
    end

    local default = ent.class .. (kind == 'interface projection' and 'View' or 'Dto')
    local cls = ui.input('Name', default)

    if not cls then
      return
    end

    local m = index().model(root)
    local pkg = package_for(m, ent, kind == 'interface projection' and 'projection' or 'dto')

    -- Relations become the target's id, the way JPA Buddy flattens them.
    local fields = {}
    local imports = {}

    for _, a in ipairs(picked) do
      local ty = a.type
      local nm = a.name

      if a.kind == 'relation' and not a.collection then
        local target = m.entities[a.target]
        ty = target and target.id and require('java-tools.java.scanner').simple(target.id.type) or 'Long'
        nm = a.name .. 'Id'
      elseif a.kind == 'relation' then
        ty = 'java.util.Set<Long>'
        nm = a.name:gsub('s$', '') .. 'Ids'
      end

      fields[#fields + 1] = { type = ty, name = nm }

      -- Carry over imports the entity file has for these types.
      for _, imp in ipairs(ent.file.imports) do
        local last = imp:match('([%w_]+)$')

        if ty:find(last, 1, true) and not imports[imp] then
          imports[imp] = true
        end
      end
    end

    local lines = { 'package ' .. pkg .. ';', '' }
    local imp_list = vim.tbl_keys(imports)

    if kind == 'class with Lombok' then
      vim.list_extend(imp_list, { 'lombok.AllArgsConstructor', 'lombok.Data', 'lombok.NoArgsConstructor' })
    end

    table.sort(imp_list)

    for _, imp in ipairs(imp_list) do
      lines[#lines + 1] = 'import ' .. imp .. ';'
    end

    if #imp_list > 0 then
      lines[#lines + 1] = ''
    end

    lines[#lines + 1] = ('/** %s of {@link %s}. */'):format(
      kind == 'interface projection' and 'Projection' or 'DTO',
      ent.qualified
    )

    if kind == 'record' then
      local params = vim.tbl_map(function(f)
        return f.type .. ' ' .. f.name
      end, fields)
      lines[#lines + 1] = ('public record %s('):format(cls)

      for i, p in ipairs(params) do
        lines[#lines + 1] = '        ' .. p .. (i < #params and ',' or '')
      end

      lines[#lines + 1] = ') {'
      lines[#lines + 1] = '}'
    elseif kind == 'interface projection' then
      lines[#lines + 1] = ('public interface %s {'):format(cls)

      for _, f in ipairs(fields) do
        local getter = (f.type == 'boolean' and 'is' or 'get') .. util.upper_first(f.name)
        lines[#lines + 1] = ('    %s %s();'):format(f.type, getter)
        lines[#lines + 1] = ''
      end

      if lines[#lines] == '' then
        lines[#lines] = nil
      end

      lines[#lines + 1] = '}'
    elseif kind == 'class with Lombok' then
      vim.list_extend(lines, { '@Data', '@NoArgsConstructor', '@AllArgsConstructor' })
      lines[#lines + 1] = ('public class %s {'):format(cls)

      for _, f in ipairs(fields) do
        lines[#lines + 1] = ('    private %s %s;'):format(f.type, f.name)
      end

      lines[#lines + 1] = '}'
    else
      lines[#lines + 1] = ('public class %s {'):format(cls)

      for _, f in ipairs(fields) do
        lines[#lines + 1] = ('    private %s %s;'):format(f.type, f.name)
      end

      lines[#lines + 1] = ''
      lines[#lines + 1] = ('    public %s() {'):format(cls)
      lines[#lines + 1] = '    }'

      for _, f in ipairs(fields) do
        local cap = util.upper_first(f.name)
        vim.list_extend(lines, {
          '',
          ('    public %s %s%s() {'):format(f.type, f.type == 'boolean' and 'is' or 'get', cap),
          ('        return %s;'):format(f.name),
          '    }',
          '',
          ('    public void set%s(%s %s) {'):format(cap, f.type, f.name),
          ('        this.%s = %s;'):format(f.name, f.name),
          '    }',
        })
      end

      lines[#lines + 1] = '}'
    end

    create(vim.fs.joinpath(package_dir(ent.path, ent.file.package or '', pkg), cls .. '.java'), lines)
  end)
end

---@param root string
---@param name? string
function M.ddl(root, name)
  async.run(function()
    local ent = pick_entity(root, name)

    if not ent then
      return
    end

    local diff = require('java-tools.tools.flyway.diff')
    local dialect = require('java-tools.tools.flyway.schema').dialect(root)
    local lines = { ('-- DDL of %s for %s'):format(ent.class, dialect), '' }

    for _, tbl in ipairs(diff.expected(index().model(root), dialect)) do
      if tbl.entity == ent or (tbl.columns[1] and tbl.columns[1].references == ent.table and not tbl.entity) then
        vim.list_extend(lines, diff.create_table(tbl, dialect))
        lines[#lines + 1] = ''
      end
    end

    util.scratch('java-tools://ddl/' .. ent.class, lines, { filetype = 'sql', split = 'botright vnew' })
  end)
end

local SQL_TO_JAVA = {
  { '^bigint', 'Long' },
  { '^bigserial', 'Long' },
  { '^int8', 'Long' },
  { '^serial', 'Integer' },
  { '^int', 'Integer' },
  { '^integer', 'Integer' },
  { '^mediumint', 'Integer' },
  { '^smallint', 'Short' },
  { '^tinyint%(1%)', 'Boolean' },
  { '^tinyint', 'Short' },
  { '^bool', 'Boolean' },
  { '^bit', 'Boolean' },
  { '^numeric', 'BigDecimal' },
  { '^decimal', 'BigDecimal' },
  { '^number', 'BigDecimal' },
  { '^double', 'Double' },
  { '^float', 'Double' },
  { '^real', 'Float' },
  { '^uuid', 'UUID' },
  { '^timestamp.*time zone', 'OffsetDateTime' },
  { '^timestamptz', 'OffsetDateTime' },
  { '^timestamp', 'LocalDateTime' },
  { '^datetime', 'LocalDateTime' },
  { '^date', 'LocalDate' },
  { '^time', 'LocalTime' },
  { '^bytea', 'byte[]' },
  { 'blob', 'byte[]' },
  { '^varbinary', 'byte[]' },
  { '^jsonb?', 'String' },
}

local JAVA_IMPORTS = {
  BigDecimal = 'java.math.BigDecimal',
  UUID = 'java.util.UUID',
  OffsetDateTime = 'java.time.OffsetDateTime',
  LocalDateTime = 'java.time.LocalDateTime',
  LocalDate = 'java.time.LocalDate',
  LocalTime = 'java.time.LocalTime',
}

---Java type for an SQL column type.
---@param sql_type string
---@return string
function M.java_type(sql_type)
  local t = sql_type:lower()

  for _, m in ipairs(SQL_TO_JAVA) do
    if t:match(m[1]) then
      return m[2]
    end
  end

  return 'String'
end

---Writes an entity for a table of the migrations, JPA Buddy's "Entity from DB".
---@param root string
---@param table_name? string
function M.entity(root, table_name)
  async.run(function()
    local schema = require('java-tools.tools.flyway.schema').get(root)
    local m = index().wait(root) and index().model(root)
    local taken = {}

    for _, e in pairs(m.entities) do
      taken[e.table:lower()] = e
    end

    local tbl

    if table_name then
      tbl = schema.tables[table_name:lower()]
    else
      local list = vim.tbl_values(schema.tables)
      table.sort(list, function(a, b)
        return a.name < b.name
      end)

      tbl = ui.pick_one(list, 'Table', function(t)
        return t.name .. (taken[t.name:lower()] and ('  (mapped by ' .. taken[t.name:lower()].class .. ')') or '')
      end)
    end

    if not tbl then
      return
    end

    -- Singular class name: order_lines → OrderLine.
    local base = tbl.name:gsub('ies$', 'y'):gsub('([^s])s$', '%1')
    local cls = ui.input('Entity class', util.pascal(base))

    if not cls then
      return
    end

    local sample = next(m.entities) and m.entities[next(m.entities)]
    local pkg

    if sample then
      pkg = sample.file.package
    else
      pkg = ui.input('Package')
    end

    if not pkg then
      return
    end

    local by_table = {}

    for _, e in pairs(m.entities) do
      by_table[e.table:lower()] = e
    end

    local uses_lombok = require('java-tools.core.project').get(root).uses.lombok
    local imports = { ['jakarta.persistence.*'] = true }
    local body = {}

    for _, c in ipairs(tbl.columns) do
      local ref = c.references and by_table[c.references.table]

      if c.pk then
        body[#body + 1] = '    @Id'

        if c.identity then
          body[#body + 1] = '    @GeneratedValue(strategy = GenerationType.IDENTITY)'
        elseif c.type:match('uuid') then
          body[#body + 1] = '    @GeneratedValue(strategy = GenerationType.UUID)'
        end
      end

      if ref and not c.pk then
        local field = util.camel(c.name:gsub('_id$', ''))
        body[#body + 1] = '    @ManyToOne(fetch = FetchType.LAZY' .. (c.nullable and '' or ', optional = false') .. ')'
        body[#body + 1] = ('    @JoinColumn(name = "%s"%s)'):format(c.name, c.nullable and '' or ', nullable = false')
        body[#body + 1] = ('    private %s %s;'):format(ref.class, field)
      else
        local jt = M.java_type(c.type)
        local field = util.camel(c.name)
        local args = { ('name = "%s"'):format(c.name) }

        if not c.nullable and not c.pk then
          args[#args + 1] = 'nullable = false'
        end

        local len = c.type:match('^varchar%((%d+)%)')

        if len and len ~= '255' then
          args[#args + 1] = 'length = ' .. len
        end

        local p, s = c.type:match('%((%d+),%s*(%d+)%)')

        if p and jt == 'BigDecimal' then
          args[#args + 1] = 'precision = ' .. p
          args[#args + 1] = 'scale = ' .. s
        end

        if c.unique and not c.pk then
          args[#args + 1] = 'unique = true'
        end

        if c.type:match('json') then
          body[#body + 1] = '    @JdbcTypeCode(SqlTypes.JSON)'
          imports['org.hibernate.annotations.JdbcTypeCode'] = true
          imports['org.hibernate.type.SqlTypes'] = true
        end

        body[#body + 1] = ('    @Column(%s)'):format(table.concat(args, ', '))
        body[#body + 1] = ('    private %s %s;'):format(jt, field)

        if JAVA_IMPORTS[jt] then
          imports[JAVA_IMPORTS[jt]] = true
        end
      end

      body[#body + 1] = ''
    end

    if body[#body] == '' then
      body[#body] = nil
    end

    if uses_lombok then
      imports['lombok.Getter'] = true
      imports['lombok.Setter'] = true
      imports['lombok.NoArgsConstructor'] = true
    end

    local lines = { 'package ' .. pkg .. ';', '' }
    local imp_list = vim.tbl_keys(imports)
    table.sort(imp_list)

    for _, imp in ipairs(imp_list) do
      lines[#lines + 1] = 'import ' .. imp .. ';'
    end

    lines[#lines + 1] = ''

    if uses_lombok then
      vim.list_extend(lines, { '@Getter', '@Setter', '@NoArgsConstructor' })
    end

    vim.list_extend(lines, {
      '@Entity',
      ('@Table(name = "%s")'):format(tbl.name),
      ('public class %s {'):format(cls),
    })
    vim.list_extend(lines, body)

    if not uses_lombok then
      vim.list_extend(lines, { '', ('    protected %s() {'):format(cls), '    }' })
    end

    lines[#lines + 1] = '}'

    local dir = sample and package_dir(sample.path, sample.file.package or '', pkg)
      or vim.fs.joinpath(require('java-tools.core.project').source_dirs(root, 'main')[1] or root, (pkg:gsub('%.', '/')))

    create(vim.fs.joinpath(dir, cls .. '.java'), lines)
  end)
end

return M
