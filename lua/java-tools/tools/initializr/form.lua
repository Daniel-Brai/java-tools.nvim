---@mod java-tools.tools.initializr.form the Initializr screen
---
---@brief [[
---A full-screen form in its own tab, driven by keys:
---
---  j k              move           ]] [[  next / previous category
---  <CR>             change the field, or toggle the dependency
---  <Space>          toggle the dependency under the cursor
---  /                filter dependencies (name, id, description)
---  <BS>             clear the filter
---  s                show only the selected dependencies, or all again
---  K                full description of the dependency
---  gs  or  <C-s>    generate
---  q                close
---
---Dependencies that don't fit the chosen Spring Boot version are hidden.
---@brief ]]

local metadata = require('java-tools.tools.initializr.metadata')
local util = require('java-tools.core.util')

local M = {}

local ns = vim.api.nvim_create_namespace('java-tools.initializr')

---@class java-tools.initializr.State
---@field meta table
---@field req java-tools.initializr.Request
---@field filter string
---@field name_width? integer Width of the longest dependency name.
---@field only_selected boolean
---@field rows table<integer, { kind: 'field'|'dep'|'group', key?: string, dep?: table, group?: string }>
---@field buf integer
---@field win integer
---@field mode 'new'|'add'
---@field on_generate fun(state: java-tools.initializr.State)
---@field name_touched boolean
---@field package_touched boolean

local TYPES = {
  { 'maven-project', 'Maven' },
  { 'gradle-project', 'Gradle (Groovy)' },
  { 'gradle-project-kotlin', 'Gradle (Kotlin)' },
}

---@param s java-tools.initializr.State
---@return table[]
local function fields(s)
  local list = {
    { key = 'type', label = 'Project' },
    { key = 'language', label = 'Language' },
    { key = 'bootVersion', label = 'Spring Boot' },
    { key = 'javaVersion', label = 'Java' },
    { key = 'packaging', label = 'Packaging' },
    { key = 'configurationFileFormat', label = 'Config' },
    { key = 'groupId', label = 'Group' },
    { key = 'artifactId', label = 'Artifact' },
    { key = 'name', label = 'Name' },
    { key = 'description', label = 'Description' },
    { key = 'packageName', label = 'Package' },
  }

  if s.mode == 'add' then
    -- Only what decides which starters fit.
    return { list[1], list[2] }
  end

  return list
end

---@param s java-tools.initializr.State
---@param key string
---@return string
local function show_value(s, key)
  local v = s.req[key] or ''

  if key == 'language' then
    return ({ java = 'Java', kotlin = 'Kotlin', groovy = 'Groovy' })[v ~= '' and v or 'java']
  elseif key == 'configurationFileFormat' then
    return v == 'yaml' and 'application.yaml' or 'application.properties'
  elseif key == 'javaVersion' and v ~= '' and not require('java-tools.core.runtimes').jdk(tonumber(v)) then
    return v .. '  (not installed, offered after generating)'
  end

  if key == 'type' then
    for _, t in ipairs(TYPES) do
      if t[1] == v then
        return t[2]
      end
    end
  end

  return v
end

---@param dep table
---@param filter string
---@return boolean
local function matches(dep, filter)
  if filter == '' then
    return true
  end

  local hay = ((dep.name or '') .. ' ' .. (dep.id or '') .. ' ' .. (dep.description or '')):lower()

  for word in filter:lower():gmatch('%S+') do
    if not hay:find(word, 1, true) then
      return false
    end
  end

  return true
end

---How well a dependency matches the filter, so the cursor lands on the best one.
---`h2` should find H2 Database before OAuth2 Client.
---@param dep table
---@param filter string
---@return integer
local function score(dep, filter)
  local f = vim.trim(filter:lower())
  local name, id = (dep.name or ''):lower(), (dep.id or ''):lower()

  if f == '' then
    return 0
  elseif id == f or name == f then
    return 4
  elseif vim.startswith(name, f) or vim.startswith(id, f) then
    return 3
  elseif (' ' .. name):find(' ' .. f, 1, true) or ('-' .. id):find('-' .. f, 1, true) then
    return 2
  elseif name:find(f, 1, true) then
    return 1
  end

  return 0
end

---Width of the longest dependency name, so descriptions line up with a gap after it.
---@param s java-tools.initializr.State
---@return integer
local function name_width(s)
  if s.name_width then
    return s.name_width
  end

  local width = 0

  for _, group in ipairs(s.meta.dependencies.values) do
    for _, d in ipairs(group.values) do
      width = math.max(width, vim.fn.strdisplaywidth(d.name or ''))
    end
  end

  s.name_width = width

  return width
end

---@param s java-tools.initializr.State
local function render(s)
  local lines, marks = {}, {}
  s.rows = {}

  local function add(line, row, hls)
    table.insert(lines, line)

    if row then
      s.rows[#lines] = row
    end

    for _, h in ipairs(hls or {}) do
      table.insert(marks, { #lines - 1, h[1], h[2], h[3] })
    end
  end

  local title = s.mode == 'add' and '  Add Spring Boot starters' or '  Spring Initializr'
  add(title, nil, { { 0, #title, 'Title' } })
  add('  <CR> change/toggle  <Space> toggle  / filter  s selected only  K details  gs generate  q close', nil, {
    { 0, -1, 'Comment' },
  })
  add('')

  for _, f in ipairs(fields(s)) do
    local label = ('  %-13s'):format(f.label)
    local value = show_value(s, f.key)
    add(
      label .. value,
      { kind = 'field', key = f.key },
      { { 0, #label, 'Label' }, { #label, #label + #value, 'String' } }
    )
  end

  add('')

  local selected_names = {}
  local by_id = {}

  for _, group in ipairs(s.meta.dependencies.values) do
    for _, d in ipairs(group.values) do
      by_id[d.id] = d
    end
  end

  for _, id in ipairs(s.req.dependencies) do
    table.insert(selected_names, by_id[id] and by_id[id].name or id)
  end

  local sel = ('  Selected (%d): %s'):format(
    #selected_names,
    #selected_names > 0 and table.concat(selected_names, ', ') or 'none'
  )
  add(sel, nil, { { 0, #sel, 'DiagnosticOk' } })

  local filter_line = '  Filter: '
    .. (s.filter ~= '' and s.filter or '(press /)')
    .. (s.only_selected and '   [selected only]' or '')
  add(filter_line, nil, { { 0, #filter_line, 'Comment' } })
  add('')

  for _, group in ipairs(s.meta.dependencies.values) do
    local shown = {}

    for _, d in ipairs(group.values) do
      local is_sel = vim.list_contains(s.req.dependencies, d.id)

      if
        metadata.in_range(d.versionRange, s.req.bootVersion)
        and matches(d, s.filter)
        and (not s.only_selected or is_sel)
      then
        table.insert(shown, d)
      end
    end

    if #shown > 0 then
      local header = '  ' .. group.name
      add(header, { kind = 'group', group = group.name }, { { 0, #header, 'Title' } })

      for _, d in ipairs(shown) do
        local is_sel = vim.list_contains(s.req.dependencies, d.id)
        local box = is_sel and '[x]' or '[ ]'
        local gap = name_width(s) - vim.fn.strdisplaywidth(d.name) + 3
        local name = ('    %s %s'):format(box, d.name) .. string.rep(' ', gap)
        local desc = (d.description or ''):gsub('\n', ' ')
        add(name .. desc, { kind = 'dep', dep = d }, {
          { 4, 7, is_sel and 'DiagnosticOk' or 'Comment' },
          { #name, #name + #desc, 'Comment' },
        })
      end
    end
  end

  vim.bo[s.buf].modifiable = true
  vim.api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
  vim.bo[s.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)

  for _, m in ipairs(marks) do
    local line = lines[m[1] + 1]
    local e = m[3] == -1 and #line or math.min(m[3], #line)

    if m[2] < e then
      vim.api.nvim_buf_set_extmark(s.buf, ns, m[1], m[2], { end_col = e, hl_group = m[4] })
    end
  end
end

---@param s java-tools.initializr.State
---@param dep table
local function toggle(s, dep)
  if vim.list_contains(s.req.dependencies, dep.id) then
    s.req.dependencies = vim.tbl_filter(function(x)
      return x ~= dep.id
    end, s.req.dependencies)
  else
    table.insert(s.req.dependencies, dep.id)
  end

  render(s)
end

---Package from group and artifact, the way Initializr derives it.
---@param group string
---@param artifact string
---@return string
local function package_of(group, artifact)
  return (group .. '.' .. artifact):gsub('[^%w.]', ''):lower()
end

---@param s java-tools.initializr.State
---@param key string
local function edit_field(s, key)
  local function done()
    render(s)
  end

  local function choose(values, fmt)
    vim.ui.select(values, {
      prompt = key,
      format_item = fmt,
    }, function(v)
      if v then
        s.req[key] = type(v) == 'table' and v.id or v

        if key == 'bootVersion' then
          -- Drop what the new version does not support.
          local by_id = {}

          for _, group in ipairs(s.meta.dependencies.values) do
            for _, d in ipairs(group.values) do
              by_id[d.id] = d
            end
          end

          s.req.dependencies = vim.tbl_filter(function(id)
            return not by_id[id] or metadata.in_range(by_id[id].versionRange, s.req.bootVersion)
          end, s.req.dependencies)
        end
      end

      done()
    end)
  end

  if key == 'type' then
    vim.ui.select(TYPES, {
      prompt = 'Project',
      format_item = function(t)
        return t[2]
      end,
    }, function(t)
      if t then
        s.req.type = t[1]
      end

      done()
    end)
  elseif key == 'configurationFileFormat' then
    choose({ 'properties', 'yaml' }, function(v)
      return v == 'yaml' and 'application.yaml' or 'application.properties'
    end)
  elseif key == 'bootVersion' or key == 'javaVersion' or key == 'packaging' or key == 'language' then
    local values = s.meta[key].values
    choose(values, function(v)
      return v.name .. (v.id == s.meta[key].default and '  (default)' or '')
    end)
  else
    require('java-tools.core.ui').prompt({ prompt = key .. ': ', default = s.req[key] }, function(v)
      if v and v ~= '' then
        s.req[key] = v

        if key == 'name' then
          s.name_touched = true
        elseif key == 'packageName' then
          s.package_touched = true
        end

        -- Name and package follow the artifact until edited by hand.
        if key == 'artifactId' or key == 'groupId' then
          if not s.name_touched and key == 'artifactId' then
            s.req.name = v
          end

          if not s.package_touched then
            s.req.packageName = package_of(s.req.groupId, s.req.artifactId)
          end
        end
      end

      done()
    end)
  end
end

---@param s java-tools.initializr.State
local function details(s)
  local row = s.rows[vim.api.nvim_win_get_cursor(s.win)[1]]

  if not (row and row.kind == 'dep') then
    return
  end

  local d = row.dep
  local lines = { '# ' .. d.name, '', '`' .. d.id .. '`', '', d.description or '' }

  if d.versionRange then
    vim.list_extend(lines, { '', 'Spring Boot ' .. d.versionRange })
  end

  for _, l in ipairs(d._links and d._links.reference and { d._links.reference } or {}) do
    if l.href then
      vim.list_extend(lines, { '', 'Reference: ' .. l.href })
    end
  end

  vim.lsp.util.open_floating_preview(lines, 'markdown', { border = 'rounded', max_width = 80 })
end

---Opens the form.
---@param meta table Initializr metadata
---@param opts { mode: 'new'|'add', req?: table, on_generate: fun(state: java-tools.initializr.State) }
function M.open(meta, opts)
  local req = {
    type = 'maven-project',
    bootVersion = meta.bootVersion.default,
    javaVersion = meta.javaVersion.default,
    packaging = meta.packaging.default,
    groupId = meta.groupId.default or 'com.example',
    artifactId = meta.artifactId.default or 'demo',
    name = meta.name.default or 'demo',
    description = meta.description.default or 'Demo project for Spring Boot',
    packageName = meta.packageName.default or 'com.example.demo',
    version = meta.version.default or '0.0.1-SNAPSHOT',
    dependencies = {},
  }

  -- The newest JDK installed is the sensible default when Initializr offers it.
  local jdk = require('java-tools.core.runtimes').jdk()

  if jdk then
    for _, v in ipairs(meta.javaVersion.values) do
      if tonumber(v.id) == jdk.major then
        req.javaVersion = v.id
      end
    end
  end

  req = vim.tbl_extend('force', req, opts.req or {})

  vim.cmd('tabnew')
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = 'java-tools-initializr'
  pcall(vim.api.nvim_buf_set_name, buf, 'java-tools://initializr')

  local win = vim.api.nvim_get_current_win()

  for opt, value in pairs { number = false, relativenumber = false, signcolumn = 'no', wrap = false, cursorline = true } do
    vim.wo[win][opt] = value
  end

  ---@type java-tools.initializr.State
  local s = {
    meta = meta,
    req = req,
    filter = '',
    only_selected = false,
    rows = {},
    buf = buf,
    win = win,
    mode = opts.mode,
    on_generate = opts.on_generate,
    name_touched = false,
    package_touched = false,
  }

  render(s)
  vim.api.nvim_win_set_cursor(win, { 4, 0 })

  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true, desc = desc })
  end

  local function current()
    return s.rows[vim.api.nvim_win_get_cursor(win)[1]]
  end

  local function activate()
    local row = current()

    if not row then
      return
    end

    if row.kind == 'field' then
      edit_field(s, row.key)
    elseif row.kind == 'dep' then
      toggle(s, row.dep)
    end
  end

  map('<CR>', activate, 'Change or toggle')
  map('<2-LeftMouse>', activate, 'Change or toggle')
  map('<Space>', function()
    local row = current()

    if row and row.kind == 'dep' then
      toggle(s, row.dep)
      vim.cmd('normal! j')
    end
  end, 'Toggle dependency')
  map('/', function()
    require('java-tools.core.ui').prompt({ prompt = 'Filter dependencies: ' }, function(v)
      if v then
        s.filter = v
        render(s)

        -- Land on the best match, the topmost one on a tie.
        local best, best_score

        for row, r in pairs(s.rows) do
          if r.kind == 'dep' then
            local sc = score(r.dep, v)

            if not best or sc > best_score or (sc == best_score and row < best) then
              best, best_score = row, sc
            end
          end
        end

        if best then
          vim.api.nvim_win_set_cursor(win, { best, 0 })
        end
      end
    end)
  end, 'Filter')
  map('<BS>', function()
    s.filter = ''
    render(s)
  end, 'Clear filter')
  map('s', function()
    s.only_selected = not s.only_selected
    render(s)
  end, 'Selected only')
  map('K', function()
    details(s)
  end, 'Details')
  map(']]', function()
    local cur = vim.api.nvim_win_get_cursor(win)[1]

    for row = cur + 1, vim.api.nvim_buf_line_count(buf) do
      if s.rows[row] and s.rows[row].kind == 'group' then
        return vim.api.nvim_win_set_cursor(win, { row, 0 })
      end
    end
  end, 'Next category')
  map('[[', function()
    local cur = vim.api.nvim_win_get_cursor(win)[1]

    for row = cur - 1, 1, -1 do
      if s.rows[row] and s.rows[row].kind == 'group' then
        return vim.api.nvim_win_set_cursor(win, { row, 0 })
      end
    end
  end, 'Previous category')

  local function generate()
    s.on_generate(s)
  end

  map('gs', generate, 'Generate')
  map('<C-s>', generate, 'Generate')
  map('q', function()
    vim.cmd('tabclose')
  end, 'Close')
  map('?', function()
    util.notify(table.concat({
      'j k        move',
      ']] [[      next / previous category',
      '<CR>       change field / toggle',
      '<Space>    toggle dependency',
      '/          filter',
      '<BS>       clear filter',
      's          selected only',
      'K          details',
      'gs <C-s>   generate',
      'q          close',
    }, '\n'))
  end, 'Keys')

  return s
end

return M
