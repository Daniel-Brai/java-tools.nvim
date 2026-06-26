---@mod java-tools.tools.flyway.diff entities against the schema
---
---@brief [[
---Turns entities into DDL, and compares them with the schema the migrations build
---to write the migration that brings the database in line: new tables, join tables,
---new columns, foreign keys, type and nullability changes. Columns the entities no
---longer have come out as commented DROP statements, since dropping data is a choice.
---
---Types follow Hibernate's defaults for the project's database.
---@brief ]]

local M = {}

local TYPES = {
  postgresql = {
    Long = 'bigint',
    long = 'bigint',
    Integer = 'integer',
    int = 'integer',
    Short = 'smallint',
    short = 'smallint',
    Byte = 'smallint',
    byte = 'smallint',
    Boolean = 'boolean',
    boolean = 'boolean',
    Double = 'double precision',
    double = 'double precision',
    Float = 'real',
    float = 'real',
    BigDecimal = 'numeric(38, 2)',
    BigInteger = 'numeric(38, 0)',
    String = 'varchar(255)',
    Character = 'char(1)',
    char = 'char(1)',
    UUID = 'uuid',
    Instant = 'timestamp(6) with time zone',
    OffsetDateTime = 'timestamp(6) with time zone',
    ZonedDateTime = 'timestamp(6) with time zone',
    LocalDateTime = 'timestamp(6)',
    LocalDate = 'date',
    LocalTime = 'time(6)',
    Duration = 'numeric(21, 0)',
    Date = 'timestamp(6)',
    ['byte[]'] = 'bytea',
    ['Byte[]'] = 'bytea',
    lob_string = 'text',
    lob_bytes = 'bytea',
    enum_string = 'varchar(255)',
    enum_ordinal = 'smallint',
    json = 'jsonb',
  },
  mysql = {
    Long = 'bigint',
    long = 'bigint',
    Integer = 'int',
    int = 'int',
    Short = 'smallint',
    short = 'smallint',
    Byte = 'tinyint',
    byte = 'tinyint',
    Boolean = 'bit',
    boolean = 'bit',
    Double = 'double',
    double = 'double',
    Float = 'float',
    float = 'float',
    BigDecimal = 'decimal(38, 2)',
    BigInteger = 'decimal(38, 0)',
    String = 'varchar(255)',
    Character = 'char(1)',
    char = 'char(1)',
    UUID = 'binary(16)',
    Instant = 'datetime(6)',
    OffsetDateTime = 'datetime(6)',
    ZonedDateTime = 'datetime(6)',
    LocalDateTime = 'datetime(6)',
    LocalDate = 'date',
    LocalTime = 'time(6)',
    Duration = 'bigint',
    Date = 'datetime(6)',
    ['byte[]'] = 'varbinary(255)',
    lob_string = 'longtext',
    lob_bytes = 'longblob',
    enum_string = 'varchar(255)',
    enum_ordinal = 'tinyint',
    json = 'json',
  },
}

TYPES.mariadb = TYPES.mysql
TYPES.h2 = vim.tbl_extend('force', TYPES.postgresql, { json = 'json', lob_string = 'clob', lob_bytes = 'blob' })
TYPES.hsqldb = TYPES.h2
TYPES.oracle = vim.tbl_extend('force', TYPES.postgresql, {
  Long = 'number(19, 0)',
  Integer = 'number(10, 0)',
  Boolean = 'number(1, 0)',
  boolean = 'number(1, 0)',
  String = 'varchar2(255 char)',
  lob_string = 'clob',
  lob_bytes = 'blob',
  UUID = 'raw(16)',
})
TYPES.sqlserver = vim.tbl_extend('force', TYPES.postgresql, {
  Boolean = 'bit',
  boolean = 'bit',
  UUID = 'uniqueidentifier',
  Instant = 'datetimeoffset(6)',
  OffsetDateTime = 'datetimeoffset(6)',
  LocalDateTime = 'datetime2(6)',
  lob_string = 'varchar(max)',
  lob_bytes = 'varbinary(max)',
})

---@param dialect string
local function types(dialect)
  return TYPES[dialect] or TYPES.postgresql
end

---SQL type of an attribute.
---@param model java-tools.index.Model
---@param attr java-tools.index.Attribute
---@param dialect string
---@return string
function M.sql_type(model, attr, dialect)
  local t = types(dialect)
  local simple = require('java-tools.java.scanner').simple(attr.type)

  if attr.type:match('%[%]$') then
    simple = simple .. '[]'
  end

  local f = attr.field
  local scanner = require('java-tools.java.scanner')
  local code = f and scanner.find(f.annotations, 'JdbcTypeCode')

  if code and (scanner.arg_text(code, 'value') or ''):find('JSON') then
    return t.json
  end

  if attr.lob then
    return simple == 'String' and t.lob_string or t.lob_bytes
  end

  if attr.enum_string ~= nil or (model.types[simple] and model.types[simple][1].type.kind == 'enum') then
    return attr.enum_string == false and t.enum_ordinal or t.enum_string
  end

  local base = t[simple] or t[attr.type] or 'varchar(255)'

  if simple == 'String' and attr.length then
    base = base:gsub('%(%d+', '(' .. attr.length)
  end

  if (simple == 'BigDecimal') and (attr.precision or attr.scale) then
    base = base:gsub('%(%d+, %d+%)', ('(%d, %d)'):format(attr.precision or 38, attr.scale or 2))
  end

  return base
end

---Key column type of an entity, for foreign keys.
local function id_type(model, ent, dialect)
  if ent and ent.id then
    return M.sql_type(model, ent.id, dialect)
  end

  return types(dialect).Long
end

---@class java-tools.flyway.ExpectedColumn
---@field name string
---@field type string
---@field nullable boolean
---@field pk boolean
---@field identity boolean
---@field unique boolean
---@field references? string table
---@field attr? java-tools.index.Attribute

---@class java-tools.flyway.ExpectedTable
---@field name string
---@field columns java-tools.flyway.ExpectedColumn[]
---@field entity? java-tools.index.Entity
---@field sequence? string

---Tables the entities need, join tables included.
---@param model java-tools.index.Model
---@param dialect string
---@return java-tools.flyway.ExpectedTable[]
function M.expected(model, dialect)
  local jpql = require('java-tools.tools.jpa.jpql')
  local scanner = require('java-tools.java.scanner')
  local out = {}
  local names = vim.tbl_keys(model.entities)
  table.sort(names)

  for _, name in ipairs(names) do
    local ent = model.entities[name]
    local tbl = { name = ent.table, columns = {}, entity = ent }

    local function add_attr(attr, prefix)
      if attr.kind == 'transient' then
        return
      end

      if attr.kind == 'embedded' then
        local emb = model.embeddables[attr.target]

        for _, a in ipairs(emb and emb.attributes or {}) do
          add_attr(a, (prefix or '') .. '')
        end

        return
      end

      if attr.kind == 'relation' then
        if (attr.relation == 'ManyToOne' or attr.relation == 'OneToOne') and not attr.mapped_by then
          local target = jpql.entity(model, attr.target)
          tbl.columns[#tbl.columns + 1] = {
            name = attr.column,
            type = id_type(model, target, dialect),
            nullable = attr.nullable ~= false
              and not (scanner.arg_text(scanner.find(attr.field.annotations, attr.relation), 'optional') == 'false'),
            pk = false,
            identity = false,
            unique = attr.relation == 'OneToOne',
            references = target and target.table,
            attr = attr,
          }
        end

        return
      end

      if attr.relation == 'ElementCollection' then
        return
      end

      local is_id = attr.kind == 'id'
      local strategy = attr.generated or ''

      tbl.columns[#tbl.columns + 1] = {
        name = attr.column,
        type = M.sql_type(model, attr, dialect),
        nullable = (not is_id) and attr.nullable ~= false and not attr.type:match('^[a-z]'),
        pk = is_id,
        identity = is_id and strategy:find('IDENTITY') ~= nil,
        unique = attr.unique == true,
        attr = attr,
      }

      if is_id and (strategy:find('SEQUENCE') or strategy:find('AUTO')) and not strategy:find('UUID') then
        tbl.sequence = ent.table .. '_seq'
      end
    end

    for _, a in ipairs(ent.attributes) do
      add_attr(a)
    end

    out[#out + 1] = tbl

    -- Join tables of owning many-to-many sides.
    for _, a in ipairs(ent.attributes) do
      if a.relation == 'ManyToMany' and not a.mapped_by then
        local target = jpql.entity(model, a.target)
        local jt = scanner.find(a.field.annotations, 'JoinTable')
        local join_name = a.join_table or (ent.table .. '_' .. require('java-tools.java.index').physical(a.name))
        local own_col, inv_col

        if jt then
          local jc = jt.args.joinColumns
          local ic = jt.args.inverseJoinColumns
          local function first_name(v)
            if not v then
              return nil
            end

            local item = v.kind == 'array' and v.value[1] or v

            if item and item.kind == 'annotation' then
              return scanner.arg_string(item.value, 'name')
            end
          end

          own_col, inv_col = first_name(jc), first_name(ic)
        end

        own_col = own_col or (require('java-tools.java.index').physical(ent.name) .. '_id')
        inv_col = inv_col or (require('java-tools.java.index').physical(a.name) .. '_id')

        out[#out + 1] = {
          name = join_name,
          columns = {
            {
              name = own_col,
              type = id_type(model, ent, dialect),
              nullable = false,
              pk = true,
              identity = false,
              unique = false,
              references = ent.table,
            },
            {
              name = inv_col,
              type = id_type(model, target, dialect),
              nullable = false,
              pk = true,
              identity = false,
              unique = false,
              references = target and target.table,
            },
          },
        }
      end
    end
  end

  return out
end

---@param col java-tools.flyway.ExpectedColumn
---@param dialect string
---@return string
local function column_sql(col, dialect)
  local parts = { col.name, col.type:upper() }

  if col.identity then
    if dialect == 'mysql' or dialect == 'mariadb' then
      parts[#parts + 1] = 'AUTO_INCREMENT'
    elseif dialect == 'sqlserver' then
      parts[#parts + 1] = 'IDENTITY'
    else
      parts[#parts + 1] = 'GENERATED BY DEFAULT AS IDENTITY'
    end
  end

  if not col.nullable then
    parts[#parts + 1] = 'NOT NULL'
  end

  if col.unique and not col.pk then
    parts[#parts + 1] = 'UNIQUE'
  end

  return table.concat(parts, ' ')
end

---CREATE TABLE for one expected table, foreign keys included.
---@param tbl java-tools.flyway.ExpectedTable
---@param dialect string
---@return string[] lines
function M.create_table(tbl, dialect)
  local lines = {}

  if tbl.sequence then
    lines[#lines + 1] = ('CREATE SEQUENCE %s START WITH 1 INCREMENT BY 50;'):format(tbl.sequence)
    lines[#lines + 1] = ''
  end

  local reserved = require('java-tools.sql.reserved')

  for _, c in ipairs(tbl.columns) do
    if #reserved.rejected_by(c.name, { dialect }) > 0 then
      lines[#lines + 1] = ('-- %s is a reserved word in %s. Rename or quote it in the entity, or this fails.'):format(
        c.name,
        reserved.NAMES[dialect] or dialect
      )
    end
  end

  lines[#lines + 1] = ('CREATE TABLE %s ('):format(tbl.name)
  local items = {}
  local pk = {}

  for _, c in ipairs(tbl.columns) do
    items[#items + 1] = '    ' .. column_sql(c, dialect)

    if c.pk then
      pk[#pk + 1] = c.name
    end
  end

  if #pk > 0 then
    items[#items + 1] = ('    PRIMARY KEY (%s)'):format(table.concat(pk, ', '))
  end

  for _, c in ipairs(tbl.columns) do
    if c.references then
      items[#items + 1] = ('    CONSTRAINT fk_%s_%s FOREIGN KEY (%s) REFERENCES %s'):format(
        tbl.name,
        c.name,
        c.name,
        c.references
      )
    end
  end

  for i, item in ipairs(items) do
    lines[#lines + 1] = item .. (i < #items and ',' or '')
  end

  lines[#lines + 1] = ');'

  return lines
end

---Loosely normalised type, so `varchar(255)` matches `character varying(255)` and `int` matches `integer`.
---@param t string
---@return string
function M.norm_type(t)
  t = t:lower():gsub('%s+', ' ')
  t = t:gsub('character varying', 'varchar'):gsub('^int4$', 'integer'):gsub('^int$', 'integer')
  t = t:gsub('^int8', 'bigint'):gsub('^int2', 'smallint'):gsub('^bool$', 'boolean'):gsub('^decimal', 'numeric')
  t = t:gsub('timestamp%(6%)', 'timestamp'):gsub('time%(6%)', 'time'):gsub('timestamptz', 'timestamp with time zone')
  t = t:gsub('^serial$', 'integer'):gsub('^bigserial$', 'bigint'):gsub('%s*,%s*', ',')
  t = t:gsub('datetime%(6%)', 'datetime')
  return t
end

local FAMILIES = {
  { 'timestamp', 'datetime', 'timestamptz' },
  { 'text', 'longtext', 'mediumtext', 'tinytext', 'clob', 'varchar(max)', 'nvarchar(max)', 'character large object' },
  { 'boolean', 'bit', 'tinyint(1)', 'bool', 'number(1' },
  { 'blob', 'mediumblob', 'longblob', 'tinyblob', 'varbinary', 'bytea', 'binary large object', 'oid' },
  { 'integer', 'int', 'mediumint', 'number(10' },
  { 'bigint', 'number(19' },
  { 'smallint', 'tinyint' },
  { 'numeric', 'decimal', 'number' },
  { 'double', 'float', 'real', 'double precision' },
  { 'varchar', 'nvarchar', 'varchar2', 'character varying', 'char varying', 'char' },
  { 'json', 'jsonb' },
  { 'uuid', 'binary(16)', 'uniqueidentifier', 'raw(16)' },
}

---The family of a type: equal for types Hibernate reads and writes the same way.
---@param t string
---@return string
function M.family(t)
  t = M.norm_type(t)

  for i, fam in ipairs(FAMILIES) do
    for _, prefix in ipairs(fam) do
      if
        t == prefix
        or vim.startswith(t, prefix .. '(')
        or vim.startswith(t, prefix .. ' ')
        or (prefix:sub(-1) == '(' and vim.startswith(t, prefix))
      then
        return 'f' .. i
      end
    end
  end

  return t:match('^[%a ]+') or t
end

---@class java-tools.flyway.Change
---@field kind 'create_table'|'add_column'|'drop_column'|'alter_type'|'set_not_null'|'drop_not_null'|'add_fk'|'drop_table'
---@field table string
---@field column? string
---@field sql string[]
---@field destructive boolean

---What the migrations miss compared with the entities.
---@param model java-tools.index.Model
---@param schema java-tools.sql.Schema
---@param dialect string
---@return java-tools.flyway.Change[]
function M.diff(model, schema, dialect)
  local changes = {}
  local expected = M.expected(model, dialect)

  for _, tbl in ipairs(expected) do
    local have = schema.tables[tbl.name:lower()]

    if not have then
      changes[#changes + 1] = {
        kind = 'create_table',
        table = tbl.name,
        sql = M.create_table(tbl, dialect),
        destructive = false,
      }
    else
      local mysql = dialect == 'mysql' or dialect == 'mariadb'

      for _, c in ipairs(tbl.columns) do
        local hc = have.by_name[c.name:lower()]

        if not hc then
          local col = vim.deepcopy(c)
          local sql = {}

          -- A NOT NULL column on a table with rows needs a default or a backfill.
          if not c.nullable then
            col.nullable = true
            sql[#sql + 1] = ('ALTER TABLE %s ADD COLUMN %s;'):format(tbl.name, column_sql(col, dialect))
            sql[#sql + 1] = ('-- update %s set %s = ... where %s is null;'):format(tbl.name, c.name, c.name)
            sql[#sql + 1] = mysql and ('ALTER TABLE %s MODIFY COLUMN %s;'):format(tbl.name, column_sql(c, dialect))
              or ('ALTER TABLE %s ALTER COLUMN %s SET NOT NULL;'):format(tbl.name, c.name)
          else
            sql[#sql + 1] = ('ALTER TABLE %s ADD COLUMN %s;'):format(tbl.name, column_sql(col, dialect))
          end

          if c.references then
            sql[#sql + 1] = ('ALTER TABLE %s ADD CONSTRAINT fk_%s_%s FOREIGN KEY (%s) REFERENCES %s;'):format(
              tbl.name,
              tbl.name,
              c.name,
              c.name,
              c.references
            )
          end

          changes[#changes + 1] =
            { kind = 'add_column', table = tbl.name, column = c.name, sql = sql, destructive = false }
        else
          local a, b = M.norm_type(hc.type), M.norm_type(c.type)
          local len_a, len_b = a:match('^varchar%((%d+)'), b:match('^varchar%((%d+)')
          local explicit_len = c.attr and c.attr.length ~= nil
          local mismatch = M.family(a) ~= M.family(b) and not (hc.identity and c.identity)

          -- A length only counts when the entity says it.
          if not mismatch and len_a and len_b and len_a ~= len_b and explicit_len then
            mismatch = true
          end

          if mismatch then
            changes[#changes + 1] = {
              kind = 'alter_type',
              table = tbl.name,
              column = c.name,
              sql = {
                mysql
                    and ('ALTER TABLE %s MODIFY COLUMN %s; -- was %s'):format(tbl.name, column_sql(c, dialect), hc.type)
                  or ('ALTER TABLE %s ALTER COLUMN %s TYPE %s; -- was %s'):format(
                    tbl.name,
                    c.name,
                    c.type:upper(),
                    hc.type
                  ),
              },
              destructive = false,
            }
          end

          if not c.pk and c.nullable ~= hc.nullable and not mysql then
            changes[#changes + 1] = {
              kind = c.nullable and 'drop_not_null' or 'set_not_null',
              table = tbl.name,
              column = c.name,
              sql = {
                ('ALTER TABLE %s ALTER COLUMN %s %s NOT NULL;'):format(
                  tbl.name,
                  c.name,
                  c.nullable and 'DROP' or 'SET'
                ),
              },
              destructive = false,
            }
          end

          if c.references and not hc.references then
            changes[#changes + 1] = {
              kind = 'add_fk',
              table = tbl.name,
              column = c.name,
              sql = {
                ('ALTER TABLE %s ADD CONSTRAINT fk_%s_%s FOREIGN KEY (%s) REFERENCES %s;'):format(
                  tbl.name,
                  tbl.name,
                  c.name,
                  c.name,
                  c.references
                ),
              },
              destructive = false,
            }
          end
        end
      end

      -- Columns no attribute maps to.
      local mapped = {}

      for _, c in ipairs(tbl.columns) do
        mapped[c.name:lower()] = true
      end

      for _, hc in ipairs(have.columns) do
        if not mapped[hc.name:lower()] and tbl.entity then
          changes[#changes + 1] = {
            kind = 'drop_column',
            table = tbl.name,
            column = hc.name,
            sql = { ('-- ALTER TABLE %s DROP COLUMN %s;'):format(tbl.name, hc.name) },
            destructive = true,
          }
        end
      end
    end
  end

  return changes
end

---The SQL of a migration for the given changes.
---@param changes java-tools.flyway.Change[]
---@return string[]
function M.render(changes)
  local lines = {}
  local last_table

  for _, ch in ipairs(changes) do
    if #lines > 0 and (ch.kind == 'create_table' or ch.table ~= last_table) then
      lines[#lines + 1] = ''
    end

    vim.list_extend(lines, ch.sql)
    last_table = ch.table
  end

  return lines
end

return M
