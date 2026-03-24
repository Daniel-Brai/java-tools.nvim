---@mod java-tools.tools.generate.prompts jdtls generate prompts
---
---@brief [[
---jdtls code actions like "Generate toString()..." don't edit right away. They ask the
---client to show a prompt (fields to include, constructors to call), then send the
---answer back. These are those prompts, as checklist floats and pickers.
---@brief ]]

local async = require('java-tools.core.async')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

---The code action params a prompt command works on.
---@param cmd lsp.Command
---@param ctx table
---@return table params, integer buf, vim.lsp.Client|nil client
local function context(cmd, ctx)
  local params = cmd.arguments and cmd.arguments[1]

  if type(params) ~= 'table' or not params.textDocument then
    params = ctx.params
  end

  local buf = ctx.bufnr or vim.api.nvim_get_current_buf()
  local client = ctx.client_id and vim.lsp.get_client_by_id(ctx.client_id)
    or require('java-tools.core.jdtls').client(buf)

  return params, buf, client
end

---Rows after which IntelliJ would put a blank line, between members in
---`lines[first..last]`. jdtls inserts generated members back to back. Pure.
---@param lines string[]
---@param first integer 1-based
---@param last integer 1-based, inclusive
---@return integer[] rows 1-based; a blank line goes after each
function M.blank_rows(lines, first, last)
  local rows = {}

  local function indent(l)
    return #(l:match('^%s*'))
  end

  for i = math.max(first - 1, 1), math.min(last, #lines - 1) do
    local line, nxt = lines[i], lines[i + 1]

    if line:match('%S') and nxt:match('%S') and indent(line) == indent(nxt) and not nxt:match('^%s*}') then
      local closes = line:match('^%s*}%s*$') ~= nil
      local field_then_member = line:match(';%s*$') ~= nil
        and (nxt:match('^%s*@') ~= nil or nxt:match('%)%s*[%w%s,.<>]*{%s*$') ~= nil)

      if closes or field_then_member then
        table.insert(rows, i)
      end
    end
  end

  return rows
end

---Applies a generate edit, then spaces the members it added.
---@param edit lsp.WorkspaceEdit|nil
local function apply(edit)
  if not edit then
    return
  end

  -- Where each edit lands in a loaded buffer, to space only what was generated.
  local spans = {}

  for uri, edits in pairs(edit.changes or {}) do
    local b = vim.uri_to_bufnr(uri)

    for _, e in ipairs(edits) do
      local _, n = e.newText:gsub('\n', '')
      table.insert(spans, { buf = b, first = e.range.start.line + 1, last = e.range.start.line + 1 + n })
    end
  end

  vim.lsp.util.apply_workspace_edit(edit, 'utf-16')

  table.sort(spans, function(a, b)
    return a.first > b.first
  end)

  for _, s in ipairs(spans) do
    if vim.api.nvim_buf_is_loaded(s.buf) then
      local lines = vim.api.nvim_buf_get_lines(s.buf, 0, -1, false)
      local rows = M.blank_rows(lines, s.first, s.last)

      for i = #rows, 1, -1 do
        vim.api.nvim_buf_set_lines(s.buf, rows[i], rows[i], false, { '' })
      end
    end
  end
end

local function report(what, err)
  util.error(what .. ': ' .. (err.message or vim.inspect(err)))
end

local function field_label(f)
  return ('%s: %s'):format(f.name, f.type)
end

function M.to_string(cmd, ctx)
  local params, buf, client = context(cmd, ctx)

  if not client then
    return
  end

  async.run(function()
    local err, status = async.request(client, 'java/checkToStringStatus', params, buf)

    if err then
      return report('toString', err)
    end

    if not status then
      return
    end

    if status.exists and not ui.confirm(("toString() already exists in '%s'. Replace it?"):format(status.type)) then
      return
    end

    -- jdtls also lists getters and inherited methods. Start with plain fields checked.
    local fields = ui.pick_many(status.fields or {}, 'Members in toString()', field_label, function(f)
      if f.isSelected ~= nil then
        return f.isSelected
      end

      return not f.name:find('(', 1, true)
    end)

    if not fields then
      return
    end

    local e2, edit = async.request(client, 'java/generateToString', { context = params, fields = fields }, buf)

    if e2 then
      return report('toString', e2)
    end

    apply(edit)
  end)
end

function M.hash_code_equals(cmd, ctx)
  local params, buf, client = context(cmd, ctx)

  if not client then
    return
  end

  async.run(function()
    local err, status = async.request(client, 'java/checkHashCodeEqualsStatus', params, buf)

    if err then
      return report('equals/hashCode', err)
    end

    if not status or not status.fields or #status.fields == 0 then
      util.warn('No fields for equals() and hashCode()')
      return
    end

    local regenerate = false

    if status.existingMethods and #status.existingMethods > 0 then
      if not ui.confirm(table.concat(status.existingMethods, ' and ') .. ' already exist. Replace them?') then
        return
      end

      regenerate = true
    end

    local fields = ui.pick_many(status.fields, 'Fields in equals() and hashCode()', field_label, function(f)
      return f.isSelected ~= false
    end)

    if not fields or #fields == 0 then
      return
    end

    local e2, edit = async.request(
      client,
      'java/generateHashCodeEquals',
      { context = params, fields = fields, regenerate = regenerate },
      buf
    )

    if e2 then
      return report('equals/hashCode', e2)
    end

    apply(edit)
  end)
end

function M.constructors(cmd, ctx)
  local params, buf, client = context(cmd, ctx)

  if not client then
    return
  end

  async.run(function()
    local err, status = async.request(client, 'java/checkConstructorsStatus', params, buf)

    if err then
      return report('Constructors', err)
    end

    if not status or not status.constructors or #status.constructors == 0 then
      util.warn('No constructors to generate')
      return
    end

    local constructors = status.constructors

    if #constructors > 1 then
      constructors = ui.pick_many(constructors, 'Super constructors to call', function(c)
        return ('%s(%s)'):format(c.name, table.concat(c.parameters or {}, ', '))
      end, function(c)
        return #(c.parameters or {}) == 0
      end)

      if not constructors or #constructors == 0 then
        return
      end
    end

    local fields = status.fields or {}

    if #fields > 0 then
      fields = ui.pick_many(fields, 'Fields the constructor sets', field_label, function(f)
        return f.isSelected ~= false
      end)

      if not fields then
        return
      end
    end

    local e2, edit = async.request(
      client,
      'java/generateConstructors',
      { context = params, constructors = constructors, fields = fields },
      buf
    )

    if e2 then
      return report('Constructors', e2)
    end

    apply(edit)
  end)
end

function M.delegate_methods(cmd, ctx)
  local params, buf, client = context(cmd, ctx)

  if not client then
    return
  end

  async.run(function()
    local err, status = async.request(client, 'java/checkDelegateMethodsStatus', params, buf)

    if err then
      return report('Delegate methods', err)
    end

    if not status or not status.delegateFields or #status.delegateFields == 0 then
      util.warn('No fields to delegate to')
      return
    end

    local field = ui.pick_one(status.delegateFields, 'Delegate to', function(f)
      return field_label(f.field)
    end, true)

    if not field then
      return
    end

    if #(field.delegateMethods or {}) == 0 then
      util.notify('Every method of ' .. field.field.name .. ' is already delegated')
      return
    end

    local methods = ui.pick_many(field.delegateMethods, 'Methods to delegate', function(m)
      return ('%s(%s)'):format(m.name, table.concat(m.parameters or {}, ', '))
    end, function()
      return false
    end)

    if not methods or #methods == 0 then
      return
    end

    local entries = vim.tbl_map(function(m)
      return { field = field.field, delegateMethod = m }
    end, methods)

    local e2, edit =
      async.request(client, 'java/generateDelegateMethods', { context = params, delegateEntries = entries }, buf)

    if e2 then
      return report('Delegate methods', e2)
    end

    apply(edit)
  end)
end

function M.override_methods(cmd, ctx)
  local params, buf, client = context(cmd, ctx)

  if not client then
    return
  end

  async.run(function()
    local err, result = async.request(client, 'java/listOverridableMethods', params, buf)

    if err then
      return report('Override methods', err)
    end

    if not result or not result.methods or #result.methods == 0 then
      util.notify('Nothing to override')
      return
    end

    local methods = ui.pick_many(result.methods, 'Override or implement in ' .. (result.type or ''), function(m)
      return ('%s(%s)  %s'):format(m.name, table.concat(m.parameters or {}, ', '), m.declaringClass or '')
    end, function(m)
      return m.unimplemented == true
    end)

    if not methods or #methods == 0 then
      return
    end

    local e2, edit =
      async.request(client, 'java/addOverridableMethods', { context = params, overridableMethods = methods }, buf)

    if e2 then
      return report('Override methods', e2)
    end

    apply(edit)
  end)
end

local ACCESSOR_KIND = { [0] = 'getters', [1] = 'setters', [2] = 'getters and setters' }

function M.accessors(cmd, ctx)
  local params, buf, client = context(cmd, ctx)

  if not client then
    return
  end

  if params.kind == nil then
    params = vim.tbl_extend('force', params, { kind = 2 })
  end

  async.run(function()
    local err, accessors = async.request(client, 'java/resolveUnimplementedAccessors', params, buf)

    if err then
      return report('Getters and setters', err)
    end

    if not accessors or #accessors == 0 then
      util.notify('Every field already has its ' .. ACCESSOR_KIND[params.kind or 2])
      return
    end

    local picked = ui.pick_many(accessors, 'Fields for ' .. ACCESSOR_KIND[params.kind or 2], function(a)
      local what = {}

      if a.generateGetter then
        table.insert(what, 'getter')
      end

      if a.generateSetter then
        table.insert(what, 'setter')
      end

      return ('%s: %s  (%s%s)'):format(
        a.fieldName,
        a.typeName,
        a.isStatic and 'static ' or '',
        table.concat(what, ', ')
      )
    end)

    if not picked or #picked == 0 then
      return
    end

    local e2, edit = async.request(client, 'java/generateAccessors', { context = params, accessors = picked }, buf)

    if e2 then
      return report('Getters and setters', e2)
    end

    apply(edit)
  end)
end

---`java.action.organizeImports.chooseImports`: jdtls asks which type an ambiguous name means.
---It waits for the answer, so this returns the picks synchronously through a coroutine-free picker.
---@param args any[]
---@return table[]
function M.choose_imports(args)
  local uri, selections = args[1], args[2] or {}
  local choices = {}
  local buf = vim.uri_to_bufnr(uri)
  local ns = vim.api.nvim_create_namespace('java-tools.imports')

  for _, sel in ipairs(selections) do
    local candidates = sel.candidates or {}
    local choice = candidates[1]

    if #candidates > 1 then
      local r = sel.range

      if r and vim.api.nvim_buf_is_loaded(buf) then
        pcall(vim.api.nvim_buf_set_extmark, buf, ns, r.start.line, r.start.character, {
          end_row = r['end'].line,
          end_col = r['end'].character,
          hl_group = 'IncSearch',
        })
        vim.cmd.redraw()
      end

      local items = vim.tbl_map(function(c)
        return c.fullyQualifiedName
      end, candidates)
      local idx = vim.fn.inputlist(vim.list_extend(
        { 'Import which one?' },
        vim.tbl_map(function(i)
          return i .. '. ' .. items[i]
        end, vim.fn.range(1, #items))
      ))
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
      choice = candidates[idx] or candidates[1]
    end

    table.insert(choices, choice)
  end

  return choices
end

---`java.show.references` and `java.show.implementations`: put locations in the quickfix list.
---@param title string
function M.show_locations(title)
  return function(cmd)
    local args = cmd.arguments or cmd
    local locations = args[3] or {}

    if #locations == 0 then
      util.notify('No ' .. title:lower())
      return
    end

    vim.fn.setqflist({}, ' ', { title = title, items = vim.lsp.util.locations_to_items(locations, 'utf-16') })
    vim.cmd('botright copen')
  end
end

function M.apply_workspace_edit(cmd)
  for _, edit in ipairs(cmd.arguments or {}) do
    apply(edit)
  end
end

return M
