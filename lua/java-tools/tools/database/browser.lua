---@mod java-tools.tools.database.browser the schema browser
---
---@brief [[
---A tree of the project's datasources, like IntelliJ's Database tool window.
---Children load when a node first opens, so large databases stay fast.
---
---Keys:
---  <CR> l   open or close a node (on a Redis source: the key browser)
---  h        close the node, or go to its parent
---  o        open the table's rows in the console
---  d        show the table's DDL
---  c        open the console of the datasource
---  y        yank the name
---  r        reload the node
---  a        add a connection, D remove a saved one
---  x        disconnect
---  q        close, ? help
---@brief ]]

local catalog = require('java-tools.tools.database.catalog')
local jdbc = require('java-tools.tools.database.jdbc')
local state = require('java-tools.tools.database.state')
local util = require('java-tools.core.util')

local M = {}

local ns = vim.api.nvim_create_namespace('java-tools.database.browser')

---@class java-tools.db.Node
---@field kind 'source'|'schema'|'table'|'group'|'leaf'|'message'
---@field label string
---@field detail? string
---@field open? boolean
---@field children? java-tools.db.Node[]
---@field loading? boolean
---@field src? java-tools.db.Source
---@field catalog? string
---@field schema? string
---@field table? string
---@field group? 'columns'|'keys'|'indexes'
---@field parent? java-tools.db.Node
---@field hl? string

---@class java-tools.db.Browser
---@field buf integer
---@field root string
---@field nodes java-tools.db.Node[]
---@field lines_to_node table<integer, java-tools.db.Node>

local browsers = {} ---@type table<integer, java-tools.db.Browser>

---@param v any
---@return string|nil
local function str(v)
  if v == nil or v == vim.NIL then
    return nil
  end

  return tostring(v)
end

---@param b java-tools.db.Browser
local function render(b)
  if not vim.api.nvim_buf_is_valid(b.buf) then
    return
  end

  local lines = {}
  local marks = {}
  b.lines_to_node = {}

  local function walk(nodes, depth)
    for _, node in ipairs(nodes) do
      local has_children = node.kind ~= 'leaf' and node.kind ~= 'message'
      local icon = has_children and (node.open and '▾ ' or '▸ ') or '  '

      if node.kind == 'source' then
        local connected = node.src.kind == 'redis' and require('java-tools.tools.database.redis').is_connected(node.src)
          or jdbc.connected(b.root, node.src.id) ~= nil
        icon = icon .. (connected and '● ' or '○ ')
      end

      local prefix = string.rep('  ', depth) .. icon
      local line = prefix .. node.label

      if node.detail then
        line = line .. '  ' .. node.detail
      end

      table.insert(lines, line)
      b.lines_to_node[#lines] = node

      if node.detail then
        table.insert(marks, { #lines - 1, #prefix + #node.label + 2, #line, 'Comment' })
      end

      if node.hl then
        table.insert(marks, { #lines - 1, #prefix, #prefix + #node.label, node.hl })
      end

      if node.open then
        if node.loading then
          table.insert(lines, string.rep('  ', depth + 1) .. '  loading…')
          table.insert(marks, { #lines - 1, 0, #lines[#lines], 'Comment' })
        elseif node.children then
          walk(node.children, depth + 1)
        end
      end
    end
  end

  walk(b.nodes, 0)

  if #lines == 0 then
    lines = { '  No datasource found. Press a to add one.' }
  end

  vim.bo[b.buf].modifiable = true
  vim.api.nvim_buf_set_lines(b.buf, 0, -1, false, lines)
  vim.bo[b.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(b.buf, ns, 0, -1)

  for _, m in ipairs(marks) do
    pcall(vim.api.nvim_buf_set_extmark, b.buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
  end
end

---@param b java-tools.db.Browser
local function source_nodes(b)
  local nodes = {}

  for _, src in ipairs(state.sources(b.root)) do
    table.insert(nodes, {
      kind = 'source',
      label = src.name,
      detail = src.origin,
      src = src,
      hl = 'Title',
    })
  end

  b.nodes = nodes
end

---@param node java-tools.db.Node
---@param list java-tools.db.Node[]
local function adopt(node, list)
  for _, c in ipairs(list) do
    c.parent = node
    c.src = c.src or node.src
  end

  node.children = list
end

---Loads the children of a node and calls back.
---@param b java-tools.db.Browser
---@param node java-tools.db.Node
---@param cb fun()
local function load(b, node, cb)
  local src = node.src --[[@as java-tools.db.Source]]

  local function fail(msg)
    adopt(node, { { kind = 'message', label = msg, hl = 'DiagnosticError' } })
    cb()
  end

  if node.kind == 'source' then
    if src.kind == 'redis' then
      node.open = false
      require('java-tools.tools.database.redis_ui').open(b.root, src)
      return cb()
    end

    require('java-tools.tools.database.console').connect(b.root, src, function(ok)
      if not ok then
        return fail('could not connect')
      end

      local info = jdbc.connected(b.root, src.id) or {}
      local scope = catalog.scope(info)

      jdbc.meta(b.root, src, 'schemas', {}, function(res)
        if not res.ok then
          return fail(res.error)
        end

        local list = {}
        local product = (info.product or ''):lower()
        local by_catalog = product:find('mysql') or product:find('mariadb')

        if by_catalog or #(res.schemas or {}) == 0 then
          for _, c in ipairs(res.catalogs or {}) do
            local name = str(c.table_cat)

            if name then
              table.insert(list, {
                kind = 'schema',
                label = name,
                catalog = name,
                open = name == scope.catalog,
                detail = name == scope.catalog and 'default' or nil,
              })
            end
          end
        else
          for _, s in ipairs(res.schemas) do
            local name = str(s.table_schem)

            if name then
              table.insert(list, {
                kind = 'schema',
                label = name,
                schema = name,
                catalog = str(s.table_catalog),
                open = name == scope.schema,
                detail = name == scope.schema and 'default' or nil,
              })
            end
          end
        end

        adopt(node, list)

        -- The default schema opens right away.
        local pending = 0

        for _, child in ipairs(list) do
          if child.open then
            pending = pending + 1
            child.loading = true
            load(b, child, function()
              child.loading = false
              pending = pending - 1

              if pending == 0 then
                cb()
              end
            end)
          end
        end

        if pending == 0 then
          cb()
        end
      end)
    end)
  elseif node.kind == 'schema' then
    jdbc.meta(b.root, src, 'tables', { catalog = node.catalog, schema = node.schema }, function(res)
      if not res.ok then
        return fail(res.error)
      end

      local list = {}

      for _, t in ipairs(res.tables or {}) do
        local name = str(t.table_name)
        local ttype = str(t.table_type) or 'TABLE'
        table.insert(list, {
          kind = 'table',
          label = name,
          detail = ttype ~= 'TABLE' and ttype ~= 'BASE TABLE' and ttype:lower() or nil,
          catalog = node.catalog,
          schema = node.schema,
          table = name,
        })
      end

      table.sort(list, function(a, c)
        return a.label:lower() < c.label:lower()
      end)

      node.detail = (node.detail and (node.detail .. ', ') or '') .. #list .. ' tables'
      adopt(node, list)
      cb()
    end)
  elseif node.kind == 'table' then
    adopt(node, {
      {
        kind = 'group',
        label = 'columns',
        group = 'columns',
        catalog = node.catalog,
        schema = node.schema,
        table = node.table,
        open = true,
      },
      {
        kind = 'group',
        label = 'keys',
        group = 'keys',
        catalog = node.catalog,
        schema = node.schema,
        table = node.table,
      },
      {
        kind = 'group',
        label = 'indexes',
        group = 'indexes',
        catalog = node.catalog,
        schema = node.schema,
        table = node.table,
      },
    })
    local cols = node.children[1]
    cols.loading = true
    load(b, cols, function()
      cols.loading = false
      cb()
    end)
  elseif node.kind == 'group' then
    local args = { catalog = node.catalog, schema = node.schema, table = node.table }

    jdbc.meta(b.root, src, node.group == 'columns' and 'columns' or node.group, args, function(res)
      if not res.ok then
        return fail(res.error)
      end

      local list = {}

      if node.group == 'columns' then
        for _, c in ipairs(res.columns or {}) do
          local size = str(c.column_size)
          local ctype = (str(c.type_name) or '') .. (size and size ~= '0' and ('(' .. size .. ')') or '')
          local extra = {}

          if str(c.is_nullable) == 'NO' then
            table.insert(extra, 'not null')
          end

          if str(c.column_def) then
            table.insert(extra, 'default ' .. str(c.column_def))
          end

          if str(c.is_autoincrement) == 'YES' then
            table.insert(extra, 'auto')
          end

          table.insert(list, {
            kind = 'leaf',
            label = str(c.column_name),
            detail = ctype .. (#extra > 0 and (' ' .. table.concat(extra, ', ')) or ''),
            table = node.table,
          })
        end
      elseif node.group == 'keys' then
        for _, k in ipairs(res.primary or {}) do
          table.insert(list, {
            kind = 'leaf',
            label = str(k.column_name),
            detail = 'primary key ' .. (str(k.pk_name) or ''),
            hl = 'Special',
          })
        end

        for _, k in ipairs(res.imported or {}) do
          table.insert(list, {
            kind = 'leaf',
            label = str(k.fkcolumn_name),
            detail = ('→ %s.%s  %s'):format(str(k.pktable_name), str(k.pkcolumn_name), str(k.fk_name) or ''),
          })
        end
      else
        local by_name = {}
        local order = {}

        for _, ix in ipairs(res.indexes or {}) do
          local name = str(ix.index_name)

          if name then
            if not by_name[name] then
              by_name[name] = { cols = {}, unique = ix.non_unique == false or str(ix.non_unique) == 'false' }
              table.insert(order, name)
            end

            table.insert(by_name[name].cols, str(ix.column_name))
          end
        end

        for _, name in ipairs(order) do
          local ix = by_name[name]
          table.insert(list, {
            kind = 'leaf',
            label = name,
            detail = (ix.unique and 'unique ' or '') .. '(' .. table.concat(ix.cols, ', ') .. ')',
          })
        end
      end

      if #list == 0 then
        list = { { kind = 'message', label = 'none', hl = 'Comment' } }
      end

      adopt(node, list)
      cb()
    end)
  else
    cb()
  end
end

---@param b java-tools.db.Browser
---@return java-tools.db.Node|nil
local function current(b)
  return b.lines_to_node[vim.api.nvim_win_get_cursor(0)[1]]
end

---@param b java-tools.db.Browser
---@param node java-tools.db.Node
local function toggle(b, node)
  if node.kind == 'leaf' or node.kind == 'message' then
    return
  end

  if node.open then
    node.open = false
    render(b)
    return
  end

  node.open = true

  if node.children and node.kind ~= 'source' then
    render(b)
    return
  end

  node.loading = true
  render(b)
  load(b, node, function()
    node.loading = false
    render(b)
  end)
end

---The nearest table of a node.
---@param node java-tools.db.Node|nil
---@return java-tools.db.Node|nil
local function table_of(node)
  while node and node.kind ~= 'table' do
    node = node.parent
  end

  return node
end

---Builds CREATE TABLE text from metadata, for databases without a DDL command.
---@param b java-tools.db.Browser
---@param node java-tools.db.Node
---@param cb fun(text: string)
function M.ddl(b, node, cb)
  local src = node.src --[[@as java-tools.db.Source]]
  local info = jdbc.connected(b.root, src.id) or {}
  local product = (info.product or ''):lower()
  local name = (node.schema or node.catalog) and ((node.schema or node.catalog) .. '.' .. node.table) or node.table

  if product:find('mysql') or product:find('mariadb') then
    jdbc.query(b.root, src, 'SHOW CREATE TABLE ' .. name, 1, function(res)
      local row = res.ok and res.results[1] and res.results[1].rows[1]
      cb(row and tostring(row[2]) .. ';' or ('-- ' .. tostring(res.error)))
    end)

    return
  end

  local args = { catalog = node.catalog, schema = node.schema, table = node.table }

  jdbc.meta(b.root, src, 'columns', args, function(cres)
    jdbc.meta(b.root, src, 'keys', args, function(kres)
      local lines = { 'CREATE TABLE ' .. name .. ' (' }
      local defs = {}

      for _, c in ipairs(cres.columns or {}) do
        local t = str(c.type_name) or ''
        local size = str(c.column_size)

        if size and t:upper():match('CHAR') then
          t = t .. '(' .. size .. ')'
        elseif size and (t:upper():match('NUMERIC') or t:upper():match('DECIMAL')) then
          t = t .. '(' .. size .. ',' .. (str(c.decimal_digits) or '0') .. ')'
        end

        local def = '    ' .. str(c.column_name) .. ' ' .. t

        if str(c.is_nullable) == 'NO' then
          def = def .. ' NOT NULL'
        end

        if str(c.column_def) then
          def = def .. ' DEFAULT ' .. str(c.column_def)
        end

        table.insert(defs, def)
      end

      local pk = {}

      for _, k in ipairs(kres.primary or {}) do
        table.insert(pk, str(k.column_name))
      end

      if #pk > 0 then
        table.insert(defs, '    PRIMARY KEY (' .. table.concat(pk, ', ') .. ')')
      end

      local fks = {}
      local fk_order = {}

      for _, k in ipairs(kres.imported or {}) do
        local fk = str(k.fk_name) or ('fk_' .. str(k.fkcolumn_name))

        if not fks[fk] then
          fks[fk] = { from = {}, to = {}, table = str(k.pktable_name), schema = str(k.pktable_schem) }
          table.insert(fk_order, fk)
        end

        table.insert(fks[fk].from, str(k.fkcolumn_name))
        table.insert(fks[fk].to, str(k.pkcolumn_name))
      end

      for _, fk in ipairs(fk_order) do
        local f = fks[fk]
        table.insert(
          defs,
          ('    CONSTRAINT %s FOREIGN KEY (%s) REFERENCES %s (%s)'):format(
            fk,
            table.concat(f.from, ', '),
            f.table,
            table.concat(f.to, ', ')
          )
        )
      end

      table.insert(lines, table.concat(defs, ',\n'))
      table.insert(lines, ');')
      cb(table.concat(lines, '\n'))
    end)
  end)
end

local HELP = {
  '<CR> l  open / close (Redis: key browser)',
  'h       close, or go to the parent',
  'o       open the table rows in the console',
  'd       DDL of the table',
  'c       console of the datasource',
  'y       yank the name',
  'r       reload',
  'a       add a connection',
  'D       remove a saved connection',
  'x       disconnect',
  'q       close',
}

---@param b java-tools.db.Browser
local function keymaps(b)
  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, fn, { buffer = b.buf, nowait = true, desc = desc })
  end

  local function with(fn)
    return function()
      local node = current(b)

      if node then
        fn(node)
      end
    end
  end

  map(
    '<CR>',
    with(function(n)
      toggle(b, n)
    end),
    'Open or close'
  )
  map(
    'l',
    with(function(n)
      toggle(b, n)
    end),
    'Open or close'
  )
  map(
    '<2-LeftMouse>',
    with(function(n)
      toggle(b, n)
    end),
    'Open or close'
  )
  map(
    'h',
    with(function(n)
      if n.open then
        n.open = false
        render(b)
      elseif n.parent then
        for line, other in pairs(b.lines_to_node) do
          if other == n.parent then
            vim.api.nvim_win_set_cursor(0, { line, 0 })
          end
        end
      end
    end),
    'Close or go to parent'
  )

  map(
    'o',
    with(function(n)
      local t = table_of(n)

      if not t then
        return
      end

      local console = require('java-tools.tools.database.console')
      local name = (t.schema or t.catalog) and ((t.schema or t.catalog) .. '.' .. t.table) or t.table
      local query = ('SELECT * FROM %s'):format(name)
      vim.cmd('wincmd p')
      console.open(b.root, t.src)
      local cbuf = vim.api.nvim_get_current_buf()
      local last = vim.api.nvim_buf_line_count(cbuf)
      vim.api.nvim_buf_set_lines(cbuf, last, last, false, { '', query .. ';' })
      vim.api.nvim_win_set_cursor(0, { last + 2, 0 })
      console.run_current(cbuf)
    end),
    'Open table rows'
  )

  map(
    'd',
    with(function(n)
      local t = table_of(n)

      if t then
        M.ddl(b, t, function(text)
          util.scratch('java-tools://db/ddl/' .. t.table, vim.split(text, '\n', { plain = true }), { filetype = 'sql' })
        end)
      end
    end),
    'Show DDL'
  )

  map(
    'c',
    with(function(n)
      local src = n.src

      if src then
        vim.cmd('wincmd p')

        if src.kind == 'redis' then
          require('java-tools.tools.database.redis_ui').console(b.root, src)
        else
          require('java-tools.tools.database.console').open(b.root, src)
        end
      end
    end),
    'Open console'
  )

  map(
    'y',
    with(function(n)
      local text = n.kind == 'table' and n.table or n.label
      vim.fn.setreg('"', text)
      pcall(vim.fn.setreg, '+', text)
      util.notify('Yanked ' .. text)
    end),
    'Yank name'
  )

  map(
    'r',
    with(function(n)
      if n.kind == 'source' and not n.open then
        M.refresh(b)
        return
      end

      n.children = nil
      n.open = false
      toggle(b, n)
    end),
    'Reload'
  )

  map('R', function()
    M.refresh(b)
  end, 'Reload the datasource list')

  map('a', function()
    state.add(b.root, function()
      M.refresh(b)
    end)
  end, 'Add connection')
  map('D', function()
    state.remove(b.root)
    vim.defer_fn(function()
      M.refresh(b)
    end, 500)
  end, 'Remove saved connection')

  map(
    'x',
    with(function(n)
      local s = n
      while s and s.kind ~= 'source' do
        s = s.parent
      end

      if s then
        if s.src.kind == 'redis' then
          require('java-tools.tools.database.redis').close(s.src)
        else
          jdbc.disconnect(b.root, s.src)
        end

        s.children = nil
        s.open = false
        render(b)
      end
    end),
    'Disconnect'
  )

  map('q', '<cmd>close<cr>', 'Close')
  map('?', function()
    vim.lsp.util.open_floating_preview(HELP, 'text', { border = 'rounded', title = ' Database ' })
  end, 'Help')
end

---Rebuilds the list of datasources, keeping nothing open.
---@param b java-tools.db.Browser
function M.refresh(b)
  source_nodes(b)
  render(b)
end

---Opens the browser for the project of the current buffer.
---@param root string
function M.open(root)
  for buf, b in pairs(browsers) do
    if b.root == root and vim.api.nvim_buf_is_valid(buf) then
      local wins = util.wins_of(buf)

      if #wins > 0 then
        vim.api.nvim_set_current_win(wins[1])
      else
        vim.cmd('topleft vertical 45split')
        vim.api.nvim_win_set_buf(0, buf)
      end

      return
    end
  end

  vim.cmd('topleft vertical 45split')
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(0, buf)
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].filetype = 'java-tools-db-browser'
  pcall(vim.api.nvim_buf_set_name, buf, 'java-tools://db/' .. vim.fs.basename(root))
  vim.wo.number = false
  vim.wo.relativenumber = false
  vim.wo.wrap = false
  vim.wo.cursorline = true
  vim.wo.winfixwidth = true
  vim.wo.signcolumn = 'no'

  ---@type java-tools.db.Browser
  local b = { buf = buf, root = root, nodes = {}, lines_to_node = {} }
  browsers[buf] = b
  keymaps(b)
  M.refresh(b)

  vim.api.nvim_create_autocmd('BufWipeout', {
    buffer = buf,
    once = true,
    callback = function()
      browsers[buf] = nil
    end,
  })
end

return M
