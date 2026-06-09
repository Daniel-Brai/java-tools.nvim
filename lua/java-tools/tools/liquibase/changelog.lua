---@mod java-tools.tools.liquibase.changelog changelog files
---
---@brief [[
---Finds the master changelog the way Spring Boot does (`spring.liquibase.change-log`,
---by default `classpath:db/changelog/db.changelog-master.yaml`), follows `include`
---and `includeAll`, and reads YAML, XML, JSON and formatted SQL changelogs into one
---list of change sets with their changes, in the order Liquibase runs them.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---@class java-tools.liquibase.Change
---@field type string Like `createTable`.
---@field attrs table<string, any> Attributes of the change, columns and SQL excluded.
---@field columns { attrs: table<string, any>, constraints: table<string, any>, row: integer }[]
---@field sql? string For `sql`, `sqlFile` and formatted SQL change sets.
---@field row integer 0-based row in the file.

---@class java-tools.liquibase.ChangeSet
---@field id string
---@field author string
---@field file string
---@field row integer
---@field changes java-tools.liquibase.Change[]

---@class java-tools.liquibase.Changelog
---@field master string|nil
---@field files string[] Every changelog read, in order.
---@field changesets java-tools.liquibase.ChangeSet[]
---@field errors { file: string, row: integer, message: string }[]

local FORMATS = { yaml = 'yaml', yml = 'yaml', xml = 'xml', json = 'json', sql = 'sql' }

---Format of a changelog by its extension.
---@param path string
---@return 'yaml'|'xml'|'json'|'sql'|nil
function M.format(path)
  return FORMATS[(path:match('%.(%w+)$') or ''):lower()]
end

---Resolves a classpath or relative location against the resource roots.
---@param root string
---@param loc string
---@param from? string Directory of the including changelog, for relative paths.
---@return string|nil
function M.resolve(root, loc, from)
  loc = vim.trim(loc):gsub('^classpath%*?:', ''):gsub('^/', '')

  if from then
    local p = vim.fs.normalize(vim.fs.joinpath(from, loc))

    if util.exists(p) then
      return p
    end
  end

  if vim.startswith(loc, 'file:') then
    local p = loc:gsub('^file:', '')
    return util.exists(p) and p or nil
  end

  for _, kind in ipairs { 'resources', 'test-resources' } do
    for _, dir in ipairs(require('java-tools.core.project').source_dirs(root, kind)) do
      local p = vim.fs.joinpath(dir, loc)

      if util.exists(p) then
        return p
      end
    end
  end

  local p = vim.fs.normalize(vim.fs.joinpath(root, loc))

  return util.exists(p) and p or nil
end

---Path of the master changelog, or nil when the project has none.
---@param root string
---@return string|nil
function M.master(root)
  local schema = require('java-tools.tools.flyway.schema')
  local configured = schema.app_property(root, 'spring.liquibase.change-log')

  if configured then
    return M.resolve(root, configured)
  end

  for _, name in ipairs {
    'db/changelog/db.changelog-master.yaml',
    'db/changelog/db.changelog-master.yml',
    'db/changelog/db.changelog-master.xml',
    'db/changelog/db.changelog-master.json',
    'db/changelog/db.changelog-master.sql',
    'db/changelog/changelog-master.yaml',
    'db/changelog/changelog-master.xml',
  } do
    local p = M.resolve(root, name)

    if p then
      return p
    end
  end
end

---Attributes of a YAML or JSON change with `columns` taken apart.
---@param body table
---@param rows table|nil
---@return table attrs, table columns
local function split_columns(body, rows, yaml_rows)
  local attrs, columns = {}, {}

  for k, v in pairs(body) do
    if k == 'columns' and type(v) == 'table' then
      for _, entry in ipairs(v) do
        local col = type(entry) == 'table' and (entry.column or entry) or {}
        local cattrs = {}

        for ck, cv in pairs(col) do
          if ck ~= 'constraints' then
            cattrs[ck] = cv
          end
        end

        local r = yaml_rows and (yaml_rows[col] or yaml_rows[entry] or {})._ or rows

        columns[#columns + 1] = {
          attrs = cattrs,
          constraints = type(col.constraints) == 'table' and col.constraints or {},
          row = r or 0,
        }
      end
    else
      attrs[k] = v
    end
  end

  return attrs, columns
end

---@param changes any
---@param yrows table YAML rows or {}
---@param base_row integer
---@return java-tools.liquibase.Change[]
local function read_changes(changes, yrows, base_row)
  local out = {}

  for _, entry in ipairs(type(changes) == 'table' and changes or {}) do
    if type(entry) == 'table' then
      for ctype, body in pairs(entry) do
        local row = (yrows[entry] or {})[ctype] or base_row

        if type(body) == 'table' then
          local attrs, columns = split_columns(body, row, yrows)
          out[#out + 1] = {
            type = ctype,
            attrs = attrs,
            columns = columns,
            sql = type(body.sql) == 'string' and body.sql or nil,
            row = row,
          }
        elseif type(body) == 'string' and ctype == 'sql' then
          out[#out + 1] = { type = 'sql', attrs = {}, columns = {}, sql = body, row = row }
        end
      end
    end
  end

  return out
end

---Reads a YAML or JSON changelog. Includes are returned for the caller to follow.
---@param path string
---@param text string
---@param fmt 'yaml'|'json'
---@return java-tools.liquibase.ChangeSet[] sets, { file?: string, path?: string, relative: boolean, row: integer }[] includes, string|nil err
local function read_structured(path, text, fmt)
  local doc, yrows

  if fmt == 'yaml' then
    doc, yrows = require('java-tools.tools.liquibase.yaml').parse(text)
  else
    doc = util.json(text)
    yrows = {}
  end

  if type(doc) ~= 'table' or type(doc.databaseChangeLog) ~= 'table' then
    return {}, {}, 'no databaseChangeLog'
  end

  -- JSON has no rows: find each change set by its position in the text.
  local json_rows = {}

  if fmt == 'json' then
    for p in text:gmatch('()"changeSet"') do
      json_rows[#json_rows + 1] = select(1, util.offset_to_pos(text, p))
    end
  end

  local sets, includes = {}, {}
  local json_i = 0

  for _, entry in ipairs(doc.databaseChangeLog) do
    if type(entry) == 'table' then
      local row = (yrows[entry] or {})._ or 0

      if type(entry.changeSet) == 'table' then
        local cs = entry.changeSet

        if fmt == 'json' then
          json_i = json_i + 1
          row = json_rows[json_i] or 0
        else
          row = (yrows[entry] or {}).changeSet or row
        end

        sets[#sets + 1] = {
          id = tostring(cs.id or '?'),
          author = tostring(cs.author or '?'),
          file = path,
          row = row,
          changes = read_changes(cs.changes, yrows, row),
        }
      elseif type(entry.include) == 'table' then
        includes[#includes + 1] = {
          file = entry.include.file,
          relative = entry.include.relativeToChangelogFile == true or entry.include.relativeToChangelogFile == 'true',
          row = row,
        }
      elseif type(entry.includeAll) == 'table' then
        includes[#includes + 1] = {
          path = entry.includeAll.path,
          relative = entry.includeAll.relativeToChangelogFile == true
            or entry.includeAll.relativeToChangelogFile == 'true',
          row = row,
        }
      end
    end
  end

  return sets, includes
end

---Values of an XML element as change attributes.
---@param el java-tools.xml.Element
---@return java-tools.liquibase.Change
local function xml_change(el)
  local attrs = {}

  for k, v in pairs(el.attrs) do
    attrs[k] = v
  end

  local columns = {}
  local sql

  for _, c in ipairs(el.children) do
    if c.tag == 'column' then
      local constraints = {}
      local con = require('java-tools.tools.liquibase.xml').children(c, 'constraints')[1]

      if con then
        constraints = con.attrs
      end

      columns[#columns + 1] = { attrs = c.attrs, constraints = constraints, row = c.row }
    end
  end

  if el.tag == 'sql' or el.tag == 'createProcedure' or el.tag == 'createView' then
    sql = el.text
  end

  return { type = el.tag, attrs = attrs, columns = columns, sql = sql, row = el.row }
end

local NOT_CHANGES = {
  comment = true,
  preConditions = true,
  rollback = true,
  validCheckSum = true,
  modifySql = true,
  tagDatabase = false,
}

---@param path string
---@param text string
local function read_xml(path, text)
  local xml = require('java-tools.tools.liquibase.xml')
  local doc = xml.parse(text)
  local log = xml.find(doc, 'databaseChangeLog')

  if not log then
    return {}, {}, 'no databaseChangeLog'
  end

  local sets, includes = {}, {}

  for _, el in ipairs(log.children) do
    if el.tag == 'changeSet' then
      local changes = {}

      for _, c in ipairs(el.children) do
        if not NOT_CHANGES[c.tag] then
          changes[#changes + 1] = xml_change(c)
        end
      end

      sets[#sets + 1] = {
        id = el.attrs.id or '?',
        author = el.attrs.author or '?',
        file = path,
        row = el.row,
        changes = changes,
      }
    elseif el.tag == 'include' then
      includes[#includes + 1] =
        { file = el.attrs.file, relative = el.attrs.relativeToChangelogFile == 'true', row = el.row }
    elseif el.tag == 'includeAll' then
      includes[#includes + 1] =
        { path = el.attrs.path, relative = el.attrs.relativeToChangelogFile == 'true', row = el.row }
    end
  end

  return sets, includes
end

---Formatted SQL: `--changeset author:id` starts a change set, the SQL up to the next one is its change.
---@param path string
---@param text string
local function read_sql(path, text)
  local sets = {}
  local lines = util.lines(text)
  local cur

  for i, l in ipairs(lines) do
    local author, id = l:match('^%-%-%s*changeset%s+([^:%s]+):(%S+)')

    if author then
      cur = { id = id, author = author, file = path, row = i - 1, changes = {} }
      sets[#sets + 1] = cur
      cur.changes[1] = { type = 'sql', attrs = {}, columns = {}, sql = '', row = i, sql_lines = {} }
    elseif cur then
      -- `--rollback` lines are comments, so the replay skips them.
      table.insert(cur.changes[1].sql_lines, l)
    end
  end

  for _, cs in ipairs(sets) do
    local ch = cs.changes[1]
    ch.sql = table.concat(ch.sql_lines, '\n')
    ch.sql_lines = nil
  end

  return sets, {}
end

---Reads one changelog file.
---@param path string
---@return java-tools.liquibase.ChangeSet[] sets, table includes, string|nil err
function M.read(path)
  local text = util.file_text(path)

  if not text then
    return {}, {}, 'cannot read'
  end

  local fmt = M.format(path)

  if fmt == 'yaml' or fmt == 'json' then
    return read_structured(path, text, fmt)
  elseif fmt == 'xml' then
    return read_xml(path, text)
  elseif fmt == 'sql' then
    return read_sql(path, text)
  end

  return {}, {}, 'unknown changelog format'
end

---Loads the master changelog and everything it includes.
---@param root string
---@param master? string
---@return java-tools.liquibase.Changelog
function M.load(root, master)
  master = master or M.master(root)
  local result = { master = master, files = {}, changesets = {}, errors = {} }
  local seen = {}

  local function visit(path, depth)
    if seen[path] or depth > 30 then
      return
    end

    seen[path] = true
    result.files[#result.files + 1] = path
    local sets, includes, err = M.read(path)

    if err then
      result.errors[#result.errors + 1] = { file = path, row = 0, message = err }
    end

    vim.list_extend(result.changesets, sets)

    local dir = vim.fs.dirname(path)

    for _, inc in ipairs(includes) do
      if inc.file then
        local p = M.resolve(root, inc.file, inc.relative and dir or nil) or M.resolve(root, inc.file, dir)

        if p then
          visit(p, depth + 1)
        else
          result.errors[#result.errors + 1] = { file = path, row = inc.row, message = 'missing ' .. inc.file }
        end
      elseif inc.path then
        local d = inc.relative and vim.fs.normalize(vim.fs.joinpath(dir, inc.path)) or M.resolve(root, inc.path)

        if d and util.is_dir(d) then
          local files = {}

          for name, kind in vim.fs.dir(d) do
            if kind == 'file' and M.format(name) then
              files[#files + 1] = vim.fs.joinpath(d, name)
            end
          end

          table.sort(files)

          for _, f in ipairs(files) do
            visit(f, depth + 1)
          end
        else
          result.errors[#result.errors + 1] = { file = path, row = inc.row, message = 'missing folder ' .. inc.path }
        end
      end
    end
  end

  if master then
    visit(master, 0)
  end

  return result
end

---Whether a file is one of the project's changelogs, by its folder and contents.
---@param path string
---@return boolean
function M.is_changelog(path)
  if not M.format(path) then
    return false
  end

  if path:find('/db/changelog/', 1, true) or path:match('changelog[^/]*$') then
    return true
  end

  local head = (util.file_text(path) or ''):sub(1, 400)

  return head:find('databaseChangeLog', 1, true) ~= nil or head:find('liquibase formatted sql', 1, true) ~= nil
end

return M
