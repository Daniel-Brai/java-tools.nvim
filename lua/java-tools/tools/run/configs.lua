---@mod java-tools.tools.run.configs run configurations
---
---@brief [[
---Run configurations of a project, kept in stdpath('state')/java-tools/run/ so the
---project folder stays clean. IntelliJ's own configurations import from
---.idea/workspace.xml and .idea/runConfigurations/*.xml.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---@class java-tools.run.Config
---@field name string
---@field type 'application'|'spring-boot'|'junit'
---@field main string|nil Fully qualified main class.
---@field project string|nil jdtls project (module) name.
---@field vm_options string|nil
---@field args string|nil Program arguments.
---@field env table<string, string>|nil
---@field profiles string|nil Active Spring profiles, comma separated.
---@field cwd string|nil
---@field jdk string|nil JDK home.
---@field build_before boolean|nil Build before launch. Default true.
---@field runner 'java'|'build'|nil Start with java directly, or through mvn spring-boot:run / gradle bootRun.
---@field test_class string|nil For junit configs.
---@field test_method string|nil
---@field test_package string|nil
---@field source string|nil `intellij` when imported.

---@param root string
---@return string
function M.file(root)
  local name = vim.fs.basename(root):gsub('[^%w._-]', '_')

  return vim.fs.joinpath(
    vim.fn.stdpath('state') --[[@as string]],
    'java-tools',
    'run',
    name .. '-' .. vim.fn.sha256(root):sub(1, 8) .. '.json'
  )
end

---@param root string
---@return { configs: java-tools.run.Config[], last?: string }
function M.load(root)
  local data = util.json(util.read_file(M.file(root)))

  if type(data) ~= 'table' or type(data.configs) ~= 'table' then
    data = { configs = {} }
  end

  return data
end

---@param root string
---@param data { configs: java-tools.run.Config[], last?: string }
function M.save(root, data)
  util.write_file(M.file(root), vim.json.encode(data))
end

---@param root string
---@param name string
---@return java-tools.run.Config|nil
function M.get(root, name)
  for _, c in ipairs(M.load(root).configs) do
    if c.name == name then
      return c
    end
  end
end

---Adds or replaces a config by name.
---@param root string
---@param cfg java-tools.run.Config
---@param old_name? string The name it had, when renamed.
function M.put(root, cfg, old_name)
  local data = M.load(root)
  local replaced = false

  for i, c in ipairs(data.configs) do
    if c.name == (old_name or cfg.name) then
      data.configs[i] = cfg
      replaced = true
    end
  end

  if not replaced then
    table.insert(data.configs, cfg)
  end

  M.save(root, data)
end

---@param root string
---@param name string
function M.remove(root, name)
  local data = M.load(root)
  data.configs = vim.tbl_filter(function(c)
    return c.name ~= name
  end, data.configs)
  M.save(root, data)
end

---@param root string
---@param name string
function M.set_last(root, name)
  local data = M.load(root)
  data.last = name
  M.save(root, data)
end

-- IntelliJ import ----------------------------------------------------------

---@param s string
---@return string
local function unxml(s)
  return (
    s:gsub('&quot;', '"'):gsub('&apos;', "'"):gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&#10;', '\n'):gsub('&amp;', '&')
  )
end

---Attributes of a tag's attribute text.
---@param text string
---@return table<string, string>
local function attrs(text)
  local out = {}

  for k, v in text:gmatch('([%w_:%-]+)="([^"]*)"') do
    out[k] = unxml(v)
  end

  return out
end

---Replaces IntelliJ path macros.
---@param s string|nil
---@param root string
---@return string|nil
local function macros(s, root)
  if not s then
    return nil
  end

  return (
    s:gsub('%$PROJECT_DIR%$', root)
      :gsub('%$MODULE_DIR%$', root)
      :gsub('%$MODULE_WORKING_DIR%$', root)
      :gsub('%$USER_HOME%$', vim.env.HOME or '~')
  )
end

local TYPES = {
  Application = 'application',
  SpringBootApplicationConfigurationType = 'spring-boot',
  JUnit = 'junit',
}

---Parses every `<configuration>` of an IntelliJ XML file.
---@param xml string
---@param root string
---@return java-tools.run.Config[]
function M.parse_intellij(xml, root)
  local list = {}

  for head, body in xml:gmatch('<configuration(%s[^>]-)>(.-)</configuration>') do
    local a = attrs(head)
    local kind = TYPES[a.type or '']

    if kind and a.name and not head:find('default="true"', 1, true) then
      local opt = {}

      for o in body:gmatch('<option(%s[^>]-)/?>') do
        local oa = attrs(o)

        if oa.name and oa.value then
          opt[oa.name] = oa.value
        end
      end

      local env = {}

      for e in body:gmatch('<env(%s[^>]-)/?>') do
        local ea = attrs(e)

        if ea.name then
          env[ea.name] = ea.value or ''
        end
      end

      local module = body:match('<module%s+name="([^"]*)"')

      ---@type java-tools.run.Config
      local cfg = {
        name = a.name,
        type = kind,
        project = module and unxml(module),
        vm_options = opt.VM_PARAMETERS,
        args = opt.PROGRAM_PARAMETERS,
        env = next(env) and env or nil,
        profiles = opt.ACTIVE_PROFILES,
        cwd = macros(opt.WORKING_DIRECTORY, root),
        jdk = opt.ALTERNATIVE_JRE_PATH_ENABLED == 'true' and macros(opt.ALTERNATIVE_JRE_PATH, root) or nil,
        build_before = not body:find('<option name="Make" enabled="false"', 1, true),
        source = 'intellij',
      }

      if kind == 'spring-boot' then
        cfg.main = opt.SPRING_BOOT_MAIN_CLASS or opt.MAIN_CLASS_NAME
      elseif kind == 'application' then
        cfg.main = opt.MAIN_CLASS_NAME
      else
        cfg.test_class = opt.MAIN_CLASS_NAME
        cfg.test_method = opt.METHOD_NAME
        cfg.test_package = opt.PACKAGE_NAME
        cfg.test_object = opt.TEST_OBJECT
      end

      table.insert(list, cfg)
    end
  end

  return list
end

---IntelliJ configurations of a project.
---@param root string
---@return java-tools.run.Config[]
function M.intellij(root)
  local list = {}
  local seen = {}

  local files = { vim.fs.joinpath(root, '.idea', 'workspace.xml') }
  vim.list_extend(files, vim.fn.glob(vim.fs.joinpath(root, '.idea', 'runConfigurations', '*.xml'), true, true))

  for _, f in ipairs(files) do
    local xml = util.read_file(f)

    if xml then
      -- In workspace.xml only the RunManager component holds configurations.
      local manager = xml:match('<component name="RunManager"[^>]*>(.-)</component>') or xml

      for _, c in ipairs(M.parse_intellij(manager, root)) do
        if not seen[c.name] then
          seen[c.name] = true
          table.insert(list, c)
        end
      end
    end
  end

  return list
end

---Imports IntelliJ configurations, keeping ones already there.
---@param root string
---@return integer count
function M.import(root)
  local data = M.load(root)
  local have = {}

  for _, c in ipairs(data.configs) do
    have[c.name] = true
  end

  local n = 0

  for _, c in ipairs(M.intellij(root)) do
    if not have[c.name] then
      table.insert(data.configs, c)
      n = n + 1
    end
  end

  if n > 0 then
    M.save(root, data)
  end

  return n
end

-- Editing ------------------------------------------------------------------

local FIELDS = {
  { 'name', 'Name' },
  { 'type', 'Type (application, spring-boot, junit)' },
  { 'main', 'Main class' },
  { 'project', 'Project (module)' },
  { 'profiles', 'Active profiles' },
  { 'vm_options', 'VM options' },
  { 'args', 'Program arguments' },
  { 'cwd', 'Working directory' },
  { 'jdk', 'JDK home' },
  { 'runner', 'Runner (java, build)' },
  { 'build_before', 'Build before launch (true, false)' },
  { 'test_class', 'Test class' },
  { 'test_method', 'Test method' },
}

---A config as editable `key: value` lines.
---@param cfg java-tools.run.Config
---@return string[]
function M.to_lines(cfg)
  local lines = {
    '# Edit the values and :write. Empty values are left out. Lines with # are ignored.',
    '# Env vars are `env.NAME: value`, one per line.',
    '',
  }

  for _, f in ipairs(FIELDS) do
    local v = cfg[f[1]]

    if f[1]:match('^test_') and cfg.type ~= 'junit' and v == nil then
      goto continue
    end

    table.insert(lines, ('# %s'):format(f[2]))

    if type(v) == 'boolean' then
      v = tostring(v)
    end

    table.insert(lines, ('%s: %s'):format(f[1], v or ''))

    ::continue::
  end

  table.insert(lines, '')
  table.insert(lines, '# Environment variables')

  local keys = vim.tbl_keys(cfg.env or {})
  table.sort(keys)

  for _, k in ipairs(keys) do
    table.insert(lines, ('env.%s: %s'):format(k, cfg.env[k]))
  end

  table.insert(lines, 'env.: ')

  return lines
end

---Parses `key: value` lines back into a config.
---@param lines string[]
---@return java-tools.run.Config
function M.from_lines(lines)
  local cfg = { env = {} }

  for _, line in ipairs(lines) do
    if not line:match('^%s*#') then
      local k, v = line:match('^%s*([%w_.]+)%s*:%s?(.*)$')

      if k then
        v = vim.trim(v)

        if k:match('^env%.') then
          local name = k:sub(5)

          if name ~= '' then
            cfg.env[name] = v
          end
        elseif v ~= '' then
          if v == 'true' then
            cfg[k] = true
          elseif v == 'false' then
            cfg[k] = false
          else
            cfg[k] = v
          end
        end
      end
    end
  end

  if next(cfg.env) == nil then
    cfg.env = nil
  end

  return cfg
end

---Splits a command-line string into words, honouring quotes.
---@param s string|nil
---@return string[]
function M.words(s)
  local out = {}

  if not s or s == '' then
    return out
  end

  local cur, quote = {}, nil
  local had = false

  for ch in s:gmatch('.') do
    if quote then
      if ch == quote then
        quote = nil
      else
        table.insert(cur, ch)
      end
    elseif ch == '"' or ch == "'" then
      quote = ch
      had = true
    elseif ch:match('%s') then
      if #cur > 0 or had then
        table.insert(out, table.concat(cur))
        cur = {}
        had = false
      end
    else
      table.insert(cur, ch)
    end
  end

  if #cur > 0 or had then
    table.insert(out, table.concat(cur))
  end

  return out
end

return M
