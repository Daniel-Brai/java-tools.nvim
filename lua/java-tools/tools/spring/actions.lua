---@mod java-tools.tools.spring.actions Spring actions

local async = require('java-tools.core.async')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

local function index()
  return require('java-tools.java.index')
end

local function rel(root, path)
  return path:sub(#root + 2)
end

---Picker of every bean: stereotypes, @Bean methods and repositories.
---@param root string
function M.beans(root)
  index().ready(root, function()
    local beans = index().model(root).beans
    local width = 0

    for _, b in ipairs(beans) do
      width = math.max(width, #b.name)
    end

    vim.ui.select(beans, {
      prompt = 'Beans',
      format_item = function(b)
        return ('%-' .. width .. 's  %-14s %s'):format(b.name, '@' .. b.kind, b.type)
      end,
    }, function(b)
      if b then
        util.jump(b.path, b.row, b.col)
      end
    end)
  end)
end

---Picker of every request mapping.
---@param root string
function M.endpoints(root)
  index().ready(root, function()
    local mappings = index().model(root).mappings

    if #mappings == 0 then
      util.notify('No request mappings found')
      return
    end

    local width = 0

    for _, m in ipairs(mappings) do
      width = math.max(width, #m.path)
    end

    vim.ui.select(mappings, {
      prompt = 'Endpoints',
      format_item = function(m)
        return ('%-6s %-' .. width .. 's  %s#%s'):format(m.verb, m.path, m.type.name, m.method.name)
      end,
    }, function(m)
      if m then
        util.jump(m.path_file, m.method.row, m.method.col)
      end
    end)
  end)
end

---Profiles from application-{profile}.properties/yml files.
---@param root string
---@return string[]
function M.profiles(root)
  local found = {}

  for _, dir in ipairs(require('java-tools.core.project').source_dirs(root, 'resources')) do
    for name in vim.fs.dir(dir) do
      local p = name:match('^application%-(.+)%.properties$') or name:match('^application%-(.+)%.ya?ml$')

      if p then
        found[p] = true
      end
    end
  end

  local list = vim.tbl_keys(found)
  table.sort(list)

  return list
end

---Config files of the project, the active profile's first.
---@param root string
---@return string[]
function M.config_files(root)
  local files = {}
  local active = vim.env.SPRING_PROFILES_ACTIVE or ''

  for _, dir in ipairs(require('java-tools.core.project').source_dirs(root, 'resources')) do
    for name in vim.fs.dir(dir) do
      if
        name:match('^application.*%.properties$')
        or name:match('^application.*%.ya?ml$')
        or name:match('^bootstrap')
      then
        files[#files + 1] = vim.fs.joinpath(dir, name)
      end
    end
  end

  table.sort(files, function(a, b)
    local pa = active ~= '' and a:find('-' .. active, 1, true) and 0 or 1
    local pb = active ~= '' and b:find('-' .. active, 1, true) and 0 or 1

    if pa ~= pb then
      return pa < pb
    end

    return a < b
  end)

  return files
end

---Opens one of the config files.
---@param root string
function M.config(root)
  local files = M.config_files(root)

  if #files == 0 then
    util.warn('No application.properties or application.yml found')
    return
  end

  if #files == 1 then
    vim.cmd.edit(vim.fn.fnameescape(files[1]))
    return
  end

  vim.ui.select(files, {
    prompt = 'Config file',
    format_item = function(f)
      return rel(root, f)
    end,
  }, function(f)
    if f then
      vim.cmd.edit(vim.fn.fnameescape(f))
    end
  end)
end

---Sets the active profiles for what Neovim starts next: runs, tests and terminals
---inherit SPRING_PROFILES_ACTIVE.
---@param root string
---@param name? string
function M.profile(root, name)
  local function set(p)
    if p == 'none' or p == '' then
      vim.env.SPRING_PROFILES_ACTIVE = nil
      util.notify('No active Spring profile')
    else
      vim.env.SPRING_PROFILES_ACTIVE = p
      util.notify('Active Spring profiles: ' .. p)
    end

    vim.cmd.redrawstatus { bang = true }
  end

  if name then
    set(name)
    return
  end

  local list = M.profiles(root)
  table.insert(list, 1, 'none')
  table.insert(list, 'type several, comma separated')

  vim.ui.select(
    list,
    { prompt = 'Active profile (now: ' .. (vim.env.SPRING_PROFILES_ACTIVE or 'none') .. ')' },
    function(p)
      if p == 'type several, comma separated' then
        require('java-tools.core.ui').prompt(
          { prompt = 'Profiles: ', default = vim.env.SPRING_PROFILES_ACTIVE },
          function(v)
            if v then
              set(v)
            end
          end
        )
      elseif p then
        set(p)
      end
    end
  )
end

---Key under the cursor in a properties or YAML file, or in @Value("${...}").
---@return string|nil
local function property_at_cursor()
  local line = vim.api.nvim_get_current_line()
  local ft = vim.bo.filetype

  if ft == 'jproperties' then
    return line:match('^%s*([%w%.%-_%[%]]+)%s*[=:]')
  end

  if ft == 'yaml' then
    -- Build the dotted path from the indentation of the lines above.
    local row = vim.fn.line('.')
    local key = line:match('^%s*([%w%-_]+):')

    if not key then
      return nil
    end

    local parts = { key }
    local indent = #line:match('^(%s*)')

    for r = row - 1, 1, -1 do
      local l = vim.fn.getline(r)
      local ind = #l:match('^(%s*)')
      local k = l:match('^%s*([%w%-_]+):')

      if k and ind < indent then
        table.insert(parts, 1, k)
        indent = ind

        if ind == 0 then
          break
        end
      end
    end

    return table.concat(parts, '.')
  end

  local col = vim.fn.col('.')

  for s, key, e in line:gmatch('()%${([^}:]+)[^}]*}()') do
    if col >= s and col <= e then
      return key
    end
  end

  return line:match('%${([^}:]+)')
end

---Finds where a property is used: @Value, ${...} placeholders, @ConfigurationProperties
---fields and the config files. Results go to the quickfix list.
---@param root string
---@param key? string
function M.usages(root, key)
  key = key or property_at_cursor()

  if not key then
    util.warn('No property under the cursor')
    return
  end

  local items = {}
  local relaxed = key:gsub('%-', ''):lower()

  -- @ConfigurationProperties bindings.
  index().ready(root, function()
    for _, cp in ipairs(index().model(root).config_props) do
      for _, k in ipairs(cp.keys) do
        if k.key:gsub('%-', ''):lower() == relaxed then
          items[#items + 1] = {
            filename = cp.path,
            lnum = k.field.row + 1,
            col = k.field.col + 1,
            text = '@ConfigurationProperties ' .. cp.type.name .. '.' .. k.field.name,
          }
        end
      end
    end

    local rg = vim.fn.executable('rg') == 1
    local pattern = util.pesc(key)
    local cmd = rg
        and { 'rg', '--vimgrep', '--fixed-strings', '-g', '*.{java,properties,yml,yaml,xml,html}', key, root }
      or {
        'grep',
        '-rnF',
        '--include=*.java',
        '--include=*.properties',
        '--include=*.yml',
        '--include=*.yaml',
        key,
        root,
      }

    vim.system(cmd, { text = true }, function(res)
      vim.schedule(function()
        for _, l in ipairs(vim.split(res.stdout or '', '\n', { trimempty = true })) do
          local file, lnum, col, text

          if rg then
            file, lnum, col, text = l:match('^(.-):(%d+):(%d+):(.*)$')
          else
            file, lnum, text = l:match('^(.-):(%d+):(.*)$')
            col = 1
          end

          if file and not file:find('/target/', 1, true) and not file:find('/build/', 1, true) then
            -- Keep whole-key matches, not keys that only start the same.
            local after = text:match(pattern .. '(.?)')

            if after == '' or not after or not after:match('[%w%-_]') then
              items[#items + 1] = { filename = file, lnum = tonumber(lnum), col = tonumber(col), text = vim.trim(text) }
            end
          end
        end

        vim.fn.setqflist({}, ' ', { title = 'Usages of ' .. key, items = items })

        if #items == 0 then
          util.notify('No usages of ' .. key)
        else
          vim.cmd('botright copen')
        end
      end)
    end)
  end)
end

---The request mapping of the method under the cursor.
---@param root string
---@return java-tools.index.Mapping|nil
local function mapping_at_cursor(root)
  local path = vim.api.nvim_buf_get_name(0)
  local row = vim.fn.line('.') - 1
  local best

  -- The last mapping whose annotations start at or above the cursor.
  for _, m in ipairs(index().model(root).mappings) do
    if m.path_file == path then
      local first = m.method.row

      for _, a in ipairs(m.method.annotations) do
        first = math.min(first, a.row)
      end

      if first <= row and (not best or m.method.row > best.method.row) then
        best = m
      end
    end
  end

  return best
end

---The port the app listens on, from server.port.
---@param root string
---@return string
function M.port(root)
  local p = require('java-tools.tools.flyway.schema').app_property(root, 'server.port') or '8080'
  return p:match('%${[^:]+:(%d+)}') or p:match('^%d+$') or '8080'
end

---Appends a request for the endpoint under the cursor to http/{Controller}.http and
---opens it, for kulala.nvim, rest.nvim or the IntelliJ HTTP client format.
---@param root string
function M.http(root)
  async.run(function()
    index().wait(root)
    local m = mapping_at_cursor(root)

    if not m then
      local list = index().model(root).mappings
      m = ui.pick_one(list, 'Endpoint', function(x)
        return x.verb .. ' ' .. x.path
      end)
    end

    if not m then
      return
    end

    local verb = m.verb == 'ANY' and 'GET' or m.verb
    local path = m.path:gsub('{([^}:]+)[^}]*}', '{{%1}}')
    local base = ('http://localhost:%s'):format(M.port(root))
    local ctx = require('java-tools.tools.flyway.schema').app_property(root, 'server.servlet.context-path') or ''
    local lines = { '', '### ' .. m.type.name .. '#' .. m.method.name, verb .. ' {{baseUrl}}' .. ctx .. path }
    local scanner = require('java-tools.java.scanner')
    local body

    for _, p in ipairs(m.method.params) do
      if scanner.find(p.annotations, 'RequestBody') then
        body = p
      end
    end

    if body then
      table.insert(lines, 'Content-Type: application/json')
      table.insert(lines, '')

      -- A JSON skeleton from the body type's fields, when it is in the project.
      local tm = index().model(root).types[scanner.simple(body.type)]
      local fields = tm and tm[1].type.fields or {}
      local parts = {}

      for _, f in ipairs(fields) do
        if not f.modifiers.static then
          local v = '""'
          local s = scanner.simple(f.type)

          if s:match('^[Ii]nt') or s:match('^[Ll]ong') or s == 'BigDecimal' or s:match('^[Dd]ouble') then
            v = '0'
          elseif s:match('^[Bb]oolean') then
            v = 'false'
          elseif scanner.is_collection(f.type) then
            v = '[]'
          end

          parts[#parts + 1] = ('  "%s": %s'):format(f.name, v)
        end
      end

      table.insert(lines, '{')

      for i, p in ipairs(parts) do
        table.insert(lines, p .. (i < #parts and ',' or ''))
      end

      table.insert(lines, '}')
    end

    local file = vim.fs.joinpath(root, 'http', m.type.name .. '.http')
    local existing = util.read_file(file)

    if not existing then
      util.write_file(file, ('@baseUrl = %s\n'):format(base))
    end

    local fd = io.open(file, 'a')

    if fd then
      fd:write(table.concat(lines, '\n') .. '\n')
      fd:close()
    end

    vim.cmd.edit(vim.fn.fnameescape(file))
    vim.cmd('normal! G')
  end)
end

---Shows actuator data of the running app: health, beans, mappings, env, configprops,
---loggers, metrics. Metrics ask which one, then show its measurements.
---@param root string
---@param what? string
function M.actuator(root, what)
  async.run(function()
    local base = ('http://localhost:%s%s/actuator'):format(
      M.port(root),
      require('java-tools.tools.flyway.schema').app_property(root, 'server.servlet.context-path') or ''
    )
    local endpoints = {
      'health',
      'metrics',
      'env',
      'beans',
      'mappings',
      'configprops',
      'loggers',
      'info',
      'threaddump',
      'scheduledtasks',
      'caches',
      'conditions',
    }

    what = what or ui.pick_one(endpoints, 'Actuator endpoint')

    if not what then
      return
    end

    local body, err = async.await(util.http, base .. '/' .. what)

    if not body then
      util.error(
        ('Could not reach %s/%s: %s. Is the app running with actuator endpoints exposed?'):format(base, what, err)
      )
      return
    end

    local data = util.json(body)

    if what == 'metrics' and data and data.names then
      table.sort(data.names)
      local name = ui.pick_one(data.names, 'Metric')

      if not name then
        return
      end

      body = async.await(util.http, base .. '/metrics/' .. name)
      data = util.json(body)

      if data then
        local lines = { '# ' .. name, '', data.description or '', '' }

        for _, mm in ipairs(data.measurements or {}) do
          local v = mm.value

          if data.baseUnit == 'bytes' and type(v) == 'number' then
            v = ('%s (%.1f MiB)'):format(v, v / 1048576)
          end

          lines[#lines + 1] = ('%-14s %s %s'):format(mm.statistic, tostring(v), data.baseUnit or '')
        end

        for _, tag in ipairs(data.availableTags or {}) do
          lines[#lines + 1] = ''
          lines[#lines + 1] = ('tag %s: %s'):format(tag.tag, table.concat(tag.values, ', '))
        end

        util.scratch('java-tools://actuator/' .. name, lines, { filetype = 'markdown' })
        return
      end
    end

    local text = body

    if vim.fn.executable('jq') == 1 then
      text = util.system({ 'jq', '.' }, { stdin = body }) or body
    end

    util.scratch('java-tools://actuator/' .. what, util.lines(text), { filetype = 'json' })
  end)
end

---Spring symbols from the Spring Boot server: annotations, beans, mappings.
---@param query? string `@`, `@+`, `@/` or `@>`
function M.symbols(query)
  local client = require('java-tools.tools.spring.server').client()

  if not client then
    util.warn('The Spring Boot server is not running here')
    return
  end

  local choices = {
    { '@/', 'Request mappings' },
    { '@+', 'Beans' },
    { '@', 'Spring annotations' },
    { '@>', 'Functions' },
  }

  local function run(q)
    vim.lsp.buf.workspace_symbol(q)
  end

  if query then
    run(query)
    return
  end

  vim.ui.select(choices, {
    prompt = 'Spring symbols',
    format_item = function(c)
      return c[1] .. '  ' .. c[2]
    end,
  }, function(c)
    if c then
      run(c[1])
    end
  end)
end

return M
