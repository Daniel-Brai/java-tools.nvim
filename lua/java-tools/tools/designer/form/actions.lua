---@mod java-tools.tools.designer.form.actions what the designer keys do

local apply = require('java-tools.tools.designer.form.apply')
local args = require('java-tools.tools.designer.form.args')
local async = require('java-tools.core.async')
local relations = require('java-tools.tools.designer.form.relations')
local render = require('java-tools.tools.designer.form.render')
local scanner = require('java-tools.java.scanner')
local source = require('java-tools.tools.designer.source')
local types = require('java-tools.tools.designer.form.types')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

local function model(st)
  return require('java-tools.java.index').model(st.root)
end

---The JPA package a file imports from.
---@param path string
---@return string
local function jpa_of(path)
  return source.jpa_package(scanner.scan(apply.text(path)))
end

---The field an attribute stands for, scanned fresh from its file.
---@param attr java-tools.index.Attribute
---@return java-tools.java.Field|nil, string text
local function field_of(attr)
  local text = apply.text(attr.path)
  local t = source.find_type(text, attr.owner)

  for _, f in ipairs(t and t.fields or {}) do
    if f.name == attr.name then
      return f, text
    end
  end

  return nil, text
end

---After a change: redraw, then offer the migration or change set that matches it.
---@param st java-tools.designer.State
local function changed(st)
  render.render(st)

  local project = require('java-tools.core.project').get(st.root)
  local liquibase = project.uses.liquibase and require('java-tools.tools.liquibase.changelog').master(st.root)

  if not (project.uses.flyway or liquibase) then
    return
  end

  local what = liquibase and 'Liquibase change set' or 'Flyway migration'

  if ui.pick_one({ 'Not now', 'Create a ' .. what }, 'Database change for this?') == 'Not now' then
    return
  end

  vim.schedule(function()
    -- Open it in the source window, so the designer stays on screen.
    if vim.api.nvim_get_current_buf() == st.buf then
      vim.cmd('wincmd p')
    end

    if liquibase then
      require('java-tools.tools.liquibase.actions').generate(st.root)
    else
      require('java-tools.tools.flyway.actions').generate(st.root)
    end
  end)
end

---Asks for the column options of a basic attribute.
---@param name string
---@param java_type string
---@param current? { length?: integer } The attribute being edited, for its current length.
---@return { nullable: boolean, unique: boolean, length?: string }|nil
local function ask_column(name, java_type, current)
  current = current or {}

  local required = ui.pick_one({ 'Nullable', 'Required (NOT NULL)' }, 'Can ' .. name .. ' be null?')

  if not required then
    return nil
  end

  local unique = ui.pick_one({ 'No', 'Yes' }, 'Unique?') == 'Yes'
  local length

  if java_type == 'String' then
    length = ui.input('Length', tostring(current.length or 255))
  end

  return { nullable = required == 'Nullable', unique = unique, length = length }
end

---Adds an attribute.
---@param st java-tools.designer.State
function M.add_attribute(st)
  async.run(function()
    local m = model(st)
    local ent = m.entities[st.class]

    if not ent then
      return
    end

    local name = ui.input('Attribute name')

    if not types.valid_name(name) then
      return
    end

    local pick = ui.pick_one(types.choices(m), 'Type of ' .. name, function(c)
      return c.label .. (c.kind ~= 'java' and ('  (' .. c.kind .. ')') or '')
    end)

    if not pick then
      return
    end

    local jpa = jpa_of(ent.path)
    local annotations, imports = {}, types.imports(m, pick.label)

    if pick.kind == 'embeddable' then
      annotations[1] = '@Embedded'
      imports[#imports + 1] = jpa .. '.Embedded'
    else
      local col = ask_column(name, pick.label)

      if not col then
        return
      end

      if pick.kind == 'enum' then
        annotations[#annotations + 1] = '@Enumerated(EnumType.STRING)'
        vim.list_extend(imports, { jpa .. '.Enumerated', jpa .. '.EnumType' })
      end

      annotations[#annotations + 1] = source.annotation('Column', {
        { 'name', '"' .. types.column(name) .. '"' },
        { 'nullable', not col.nullable and 'false' or nil },
        { 'unique', col.unique and 'true' or nil },
        { 'length', col.length and col.length ~= '255' and col.length or nil },
      })
      imports[#imports + 1] = jpa .. '.Column'
    end

    local ok = apply.edit(ent.path, function(text)
      return source.add_field(text, ent.class, {
        name = name,
        type = pick.label,
        annotations = annotations,
        imports = imports,
      })
    end)

    if ok then
      changed(st)
    end
  end)
end

---Adds a relation, and the other side in the target when asked.
---@param st java-tools.designer.State
function M.add_relation(st)
  async.run(function()
    local m = model(st)
    local ent = m.entities[st.class]

    if not ent then
      return
    end

    local kind = ui.pick_one(types.RELATIONS, 'Relation from ' .. ent.class)

    if not kind then
      return
    end

    local targets = {}

    for cname, e in pairs(m.entities) do
      if e.kind == 'entity' then
        targets[#targets + 1] = cname
      end
    end

    table.sort(targets)

    local target = ui.pick_one(targets, kind .. ' to')

    if not target then
      return
    end

    local tent = m.entities[target]

    local to_many = kind == 'OneToMany' or kind == 'ManyToMany'
    local default = util.lower_first(target)
    local name = ui.input('Field name in ' .. ent.class, to_many and types.plural(default) or default)

    if not types.valid_name(name) then
      return
    end

    local back_many = kind == 'ManyToOne' or kind == 'ManyToMany'
    local back_default = util.lower_first(ent.class)
    local back_name = back_many and types.plural(back_default) or back_default
    local inverse = ui.confirm(('Add the other side in %s (%s)?'):format(target, back_name))

    local this, back = relations.sides(kind, ent.class, target, name, back_name, jpa_of(ent.path))
    vim.list_extend(this.imports, types.imports(m, target))

    if kind == 'OneToMany' and not inverse then
      relations.unidirectional(this, back_name, jpa_of(ent.path))
    end

    local ok = apply.edit(ent.path, function(text)
      return source.add_field(text, ent.class, this)
    end)

    if ok and inverse then
      -- The target may import from javax while this file uses jakarta.
      local tjpa = jpa_of(tent.path)

      back.imports = vim.tbl_map(function(q)
        return (q:gsub('^jakarta%.persistence', tjpa))
      end, back.imports)
      vim.list_extend(back.imports, types.imports(m, ent.class))

      apply.edit(tent.path, function(text)
        return source.add_field(text, tent.class, back)
      end)
    end

    if ok then
      changed(st)
    end
  end)
end

---Asks for new fetch and cascade values of a relation and rewrites its annotation.
---@param st java-tools.designer.State
---@param a java-tools.index.Attribute
---@param field java-tools.java.Field
---@param text string
local function edit_relation(st, a, field, text)
  local fetch = ui.pick_one({ 'keep', 'LAZY', 'EAGER', 'default' }, 'Fetch for ' .. a.name)

  if not fetch then
    return
  end

  local cascades = { 'keep', 'none', 'ALL', 'PERSIST, MERGE', 'PERSIST', 'MERGE', 'REMOVE' }
  local cascade = ui.pick_one(cascades, 'Cascade for ' .. a.name)

  if not cascade then
    return
  end

  local jpa = jpa_of(a.path)
  local changes, imports = {}, {}

  if fetch == 'default' then
    changes.fetch = ''
  elseif fetch ~= 'keep' then
    changes.fetch = 'FetchType.' .. fetch
    imports[#imports + 1] = jpa .. '.FetchType'
  end

  if cascade == 'none' then
    changes.cascade = ''
  elseif cascade ~= 'keep' then
    local parts = vim.tbl_map(function(c)
      return 'CascadeType.' .. vim.trim(c)
    end, vim.split(cascade, ','))

    changes.cascade = #parts == 1 and parts[1] or ('{' .. table.concat(parts, ', ') .. '}')
    imports[#imports + 1] = jpa .. '.CascadeType'
  end

  local new = args.rebuild(scanner.find(field.annotations, a.relation), a.relation, changes, text)

  local ok = apply.edit(a.path, function(tx)
    return source.set_annotation(tx, a.owner, a.name, a.relation, new, imports)
  end)

  if ok then
    changed(st)
  end
end

---Asks for the column name and options of an attribute and rewrites its @Column.
---@param st java-tools.designer.State
---@param a java-tools.index.Attribute
---@param field java-tools.java.Field
---@param text string
local function edit_attribute(st, a, field, text)
  local column = ui.input('Column name', a.column or types.column(a.name))

  if not column then
    return
  end

  local col = ask_column(a.name, a.type, a)

  if not col then
    return
  end

  local length = col.length or ''

  local new = args.rebuild(scanner.find(field.annotations, 'Column'), 'Column', {
    name = '"' .. column .. '"',
    nullable = col.nullable and '' or 'false',
    unique = col.unique and 'true' or '',
    length = (length ~= '' and length ~= '255') and length or '',
  }, text)

  local ok = apply.edit(a.path, function(tx)
    return source.set_annotation(tx, a.owner, a.name, 'Column', new, { jpa_of(a.path) .. '.Column' })
  end)

  if ok then
    changed(st)
  end
end

---Edits the attribute or relation under the cursor.
---@param st java-tools.designer.State
function M.edit_item(st)
  local it = render.item(st)

  if not it then
    return
  end

  async.run(function()
    local field, text = field_of(it.attr)

    if not field then
      util.error('Field ' .. it.attr.name .. ' not found in ' .. it.attr.path)
      return
    end

    if it.kind == 'relation' then
      edit_relation(st, it.attr, field, text)
    else
      edit_attribute(st, it.attr, field, text)
    end
  end)
end

---Toggles unique on the attribute under the cursor.
---@param st java-tools.designer.State
function M.toggle_unique(st)
  local it = render.item(st)

  if not it or it.kind ~= 'attr' then
    util.warn('Put the cursor on an attribute')
    return
  end

  local a = it.attr
  local field, text = field_of(a)

  if not field then
    return
  end

  local col = scanner.find(field.annotations, 'Column')
  local new = args.rebuild(col, 'Column', { unique = a.unique and '' or 'true' }, text)

  local ok = apply.edit(a.path, function(tx)
    return source.set_annotation(tx, a.owner, a.name, 'Column', new, { jpa_of(a.path) .. '.Column' })
  end)

  if ok then
    render.render(st)
  end
end

---The other side of a bidirectional relation, when there is one.
---@param st java-tools.designer.State
---@param a java-tools.index.Attribute
---@return java-tools.index.Attribute|nil
local function other_side(st, a)
  local tent = model(st).entities[a.target]

  for _, b in ipairs(tent and tent.attributes or {}) do
    if b.kind == 'relation' and b.target == st.class and (b.mapped_by == a.name or a.mapped_by == b.name) then
      return b
    end
  end
end

---Deletes the attribute or relation under the cursor, and the other side when asked.
---@param st java-tools.designer.State
function M.delete_item(st)
  local it = render.item(st)

  if not it then
    return
  end

  async.run(function()
    local a = it.attr

    if not ui.confirm(('Delete %s.%s and its accessors?'):format(a.owner, a.name)) then
      return
    end

    -- Find the other side before this one is gone from the index.
    local other = it.kind == 'relation' and other_side(st, a) or nil

    local ok = apply.edit(a.path, function(text)
      return source.remove_field(text, a.owner, a.name)
    end)

    if not ok then
      return
    end

    if other and ui.confirm(('Also delete %s.%s, the other side?'):format(other.owner, other.name)) then
      apply.edit(other.path, function(text)
        return source.remove_field(text, other.owner, other.name)
      end)
    end

    changed(st)
  end)
end

---Jumps to the field under the cursor, in the window the designer was opened from.
---@param st java-tools.designer.State
function M.jump(st)
  local it = render.item(st)

  if not it then
    return
  end

  vim.cmd('wincmd p')
  util.jump(it.attr.path, it.attr.field.row, it.attr.field.col)
end

return M
