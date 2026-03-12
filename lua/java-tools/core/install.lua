---@mod java-tools.install server downloads
---
---@brief [[
---Downloads the servers java-tools runs, with no Mason or package manager needed:
---
---  jdtls        Eclipse JDT Language Server, the Java compiler and analysis engine
---  lombok       Lombok agent, so jdtls sees generated getters, builders and the rest
---  java_debug   Debug adapter bundle from vscode-java-debug
---  java_test    Test runner bundle from vscode-java-test
---  lemminx      XML language server, for schema-aware pom.xml, Spring XML and other XML
---  spring_boot  Spring Boot Language Server and its jdtls bundle, from vscode-spring-boot
---
---Each one goes to `install.dir/<name>/<version>/`. Versions are pinned and can
---be changed with `install.versions`. `:Java install` installs missing ones,
---`:Java install update` moves every component to its latest release.
---
---Needs curl, tar and unzip.
---@brief ]]

local config = require('java-tools.config.internal')
local util = require('java-tools.core.util')

local M = {}

---@class java-tools.Component
---@field name string
---@field desc string
---@field version string
---@field latest fun(cb: fun(version: string|nil))
---@field fetch fun(version: string, dest: string, cb: fun(err: string|nil))
---@field check fun(dir: string): boolean True when the install looks complete.
---@field on_demand? boolean Installed the first time a tool needs it, not on the first Java buffer.

local OPENVSX = 'https://open-vsx.org/api/'
local LEMMINX = 'https://repo.eclipse.org/content/repositories/lemminx-releases/org/eclipse/lemminx/'

---Unpacks the `extension/` folder of a .vsix (a zip) into `dest`.
local function fetch_vsix(publisher, name)
  return function(version, dest, cb)
    local file = dest .. '.vsix'
    local url = ('%s%s/%s/%s/file/%s.%s-%s.vsix'):format(OPENVSX, publisher, name, version, publisher, name, version)

    util.http(url, function(_, err)
      if err then
        return cb(err)
      end

      vim.fn.mkdir(dest, 'p')
      vim.system({ 'unzip', '-q', '-o', file, 'extension/*', '-d', dest }, {}, function(res)
        os.remove(file)
        vim.schedule(function()
          cb(res.code ~= 0 and ('unzip failed: ' .. (res.stderr or '')) or nil)
        end)
      end)
    end, { output = file })
  end
end

local function latest_vsix(publisher, name)
  return function(cb)
    util.http(OPENVSX .. publisher .. '/' .. name, function(body)
      local data = util.json(body)

      if not data or not data.allVersions then
        return cb(nil)
      end

      local best

      for v in pairs(data.allVersions) do
        -- Nightly builds have a date as the patch number, like 2.5.2026120300.
        local a, b, c = v:match('^(%d+)%.(%d+)%.(%d+)$')

        if a and #c < 8 then
          local key = { tonumber(a), tonumber(b), tonumber(c) }

          if not best or vim.version.cmp(key, best.key) > 0 then
            best = { key = key, v = v }
          end
        end
      end

      cb(best and best.v)
    end)
  end
end

local function has_glob(dir, pattern)
  return #vim.fn.glob(vim.fs.joinpath(dir, pattern), true, true) > 0
end

---@type java-tools.Component[]
M.components = {
  {
    name = 'jdtls',
    desc = 'Eclipse JDT Language Server',
    version = '1.63.0',
    latest = function(cb)
      util.http('https://download.eclipse.org/jdtls/milestones/', function(body)
        local best

        for v in (body or ''):gmatch('>(%d+%.%d+%.%d+)/?<') do
          if not best or vim.version.cmp(v, best) > 0 then
            best = v
          end
        end

        cb(best)
      end)
    end,
    fetch = function(version, dest, cb)
      local base = 'https://download.eclipse.org/jdtls/milestones/' .. version .. '/'

      util.http(base .. 'latest.txt', function(name, err)
        if err or not name then
          return cb(err or 'no latest.txt')
        end

        local file = dest .. '.tar.gz'

        util.http(base .. vim.trim(name), function(_, err2)
          if err2 then
            return cb(err2)
          end

          vim.fn.mkdir(dest, 'p')
          vim.system({ 'tar', '-xzf', file, '-C', dest }, {}, function(res)
            os.remove(file)
            vim.schedule(function()
              cb(res.code ~= 0 and ('tar failed: ' .. (res.stderr or '')) or nil)
            end)
          end)
        end, { output = file })
      end)
    end,
    check = function(dir)
      return has_glob(dir, 'plugins/org.eclipse.equinox.launcher_*.jar')
    end,
  },
  {
    name = 'lombok',
    desc = 'Project Lombok agent',
    version = '1.18.48',
    latest = function(cb)
      util.http('https://repo1.maven.org/maven2/org/projectlombok/lombok/maven-metadata.xml', function(body)
        cb(body and body:match('<release>([^<]+)</release>'))
      end)
    end,
    fetch = function(version, dest, cb)
      vim.fn.mkdir(dest, 'p')
      local url = ('https://repo1.maven.org/maven2/org/projectlombok/lombok/%s/lombok-%s.jar'):format(version, version)
      util.http(url, function(_, err)
        cb(err)
      end, { output = vim.fs.joinpath(dest, 'lombok.jar') })
    end,
    check = function(dir)
      return util.exists(vim.fs.joinpath(dir, 'lombok.jar'))
    end,
  },
  {
    name = 'java_debug',
    desc = 'Java debug adapter (vscode-java-debug)',
    version = '0.60.0',
    latest = latest_vsix('vscjava', 'vscode-java-debug'),
    fetch = fetch_vsix('vscjava', 'vscode-java-debug'),
    check = function(dir)
      return has_glob(dir, 'extension/server/com.microsoft.java.debug.plugin-*.jar')
    end,
  },
  {
    name = 'java_test',
    desc = 'Java test runner (vscode-java-test)',
    version = '0.47.0',
    latest = latest_vsix('vscjava', 'vscode-java-test'),
    fetch = fetch_vsix('vscjava', 'vscode-java-test'),
    check = function(dir)
      return has_glob(dir, 'extension/server/*.jar')
    end,
  },
  {
    name = 'lemminx',
    desc = 'LemMinX XML Language Server',
    on_demand = true,
    version = '0.40.0',
    latest = function(cb)
      util.http(LEMMINX .. 'org.eclipse.lemminx/maven-metadata.xml', function(body)
        cb(body and body:match('<release>([^<]+)</release>'))
      end)
    end,
    fetch = function(version, dest, cb)
      vim.fn.mkdir(dest, 'p')
      local url = ('%sorg.eclipse.lemminx/%s/org.eclipse.lemminx-%s-uber.jar'):format(LEMMINX, version, version)
      util.http(url, function(_, err)
        cb(err)
      end, { output = vim.fs.joinpath(dest, 'lemminx.jar') })
    end,
    check = function(dir)
      return util.exists(vim.fs.joinpath(dir, 'lemminx.jar'))
    end,
  },
  {
    name = 'spring_boot',
    desc = 'Spring Boot Language Server (vscode-spring-boot)',
    on_demand = true,
    version = '2.4.1',
    latest = latest_vsix('VMware', 'vscode-spring-boot'),
    fetch = fetch_vsix('VMware', 'vscode-spring-boot'),
    check = function(dir)
      return has_glob(dir, 'extension/language-server/*.jar') or has_glob(dir, 'extension/language-server/BOOT-INF')
    end,
  },
}

local by_name = {}

for _, c in ipairs(M.components) do
  by_name[c.name] = c
end

local STATE = 'installed.json'

---@return table<string, string> version installed per component
local function read_state()
  return util.json(util.read_file(vim.fs.joinpath(config.install.dir, STATE))) or {}
end

local function write_state(state)
  util.write_file(vim.fs.joinpath(config.install.dir, STATE), vim.json.encode(state))
end

---The version a component should be at: the pinned one, or the one `update` installed.
---@param name string
---@return string
function M.wanted(name)
  return config.install.versions[name] or read_state()[name] or by_name[name].version
end

---Folder of an installed component, or nil when it is missing.
---@param name string
---@return string|nil
function M.path(name)
  local c = by_name[name]
  local dir = vim.fs.joinpath(config.install.dir, name, M.wanted(name))

  if c and c.check(dir) then
    return dir
  end
end

---The jdtls bundles a VS Code extension declares in `contributes.javaExtensions`.
---@param name string java_debug, java_test or spring_boot
---@return string[]
function M.java_extensions(name)
  local dir = M.path(name)

  if not dir then
    return {}
  end

  local ext = vim.fs.joinpath(dir, 'extension')
  local pkg = util.json(util.read_file(vim.fs.joinpath(ext, 'package.json'))) or {}
  local jars = {}

  for _, rel in ipairs(vim.tbl_get(pkg, 'contributes', 'javaExtensions') or {}) do
    local jar = vim.fs.normalize(vim.fs.joinpath(ext, rel))

    if util.exists(jar) then
      table.insert(jars, jar)
    end
  end

  return jars
end

---@param all? boolean Include components installed on demand.
---@return string[] names of components that are not installed
function M.missing(all)
  local names = {}

  for _, c in ipairs(M.components) do
    if not M.path(c.name) and (all or not c.on_demand) then
      table.insert(names, c.name)
    end
  end

  return names
end

local running = {} ---@type table<string, fun(err: string|nil)[]>

---Installs one component at a version, calling back once it is there.
---@param name string
---@param version string
---@param cb? fun(err: string|nil)
function M.install_one(name, version, cb)
  local c = by_name[name]
  local key = name .. '@' .. version

  if running[key] then
    table.insert(running[key], cb or function() end)
    return
  end

  running[key] = { cb or function() end }

  local dest = vim.fs.joinpath(config.install.dir, name, version)
  vim.fn.delete(dest, 'rf')
  vim.fn.mkdir(vim.fs.dirname(dest), 'p')

  local progress = require('java-tools.core.progress')
  local token = progress.begin('Installing ' .. c.desc .. ' ' .. version)

  c.fetch(version, dest, function(err)
    if not err and not c.check(dest) then
      err = 'the download did not contain what was expected'
    end

    progress.finish(token, c.desc .. (err and (' failed: ' .. err) or ' installed'), err ~= nil)

    if err then
      vim.fn.delete(dest, 'rf')
    else
      local state = read_state()
      state[name] = version
      write_state(state)
    end

    local waiting = running[key]
    running[key] = nil

    for _, fn in ipairs(waiting) do
      fn(err)
    end
  end)
end

---Installs every missing component. Calls back once all are done.
---@param names? string[] Only these.
---@param cb? fun(errors: table<string, string>)
function M.ensure(names, cb)
  names = names or M.missing()
  local left = #names
  local errors = {}

  if left == 0 then
    if cb then
      cb(errors)
    end

    return
  end

  for _, name in ipairs(names) do
    M.install_one(name, M.wanted(name), function(err)
      if err then
        errors[name] = err
        util.error(('Could not install %s: %s'):format(name, err))
      end

      left = left - 1

      if left == 0 and cb then
        cb(errors)
      end
    end)
  end
end

---Calls `cb` with the path of a component, installing it first when it is missing.
---Tools use it for servers they only need sometimes.
---@param name string
---@param cb fun(path: string|nil)
function M.with(name, cb)
  local path = M.path(name)

  if path then
    return cb(path)
  end

  M.install_one(name, M.wanted(name), function(err)
    cb(not err and M.path(name) or nil)
  end)
end

---Moves every component, or the named ones, to its latest release.
---@param names? string[]
function M.update(names)
  names = names and #names > 0 and names or vim.tbl_map(function(c)
    return c.name
  end, M.components)

  for _, name in ipairs(names) do
    local c = by_name[name]

    if not c then
      util.warn('Unknown component ' .. name)
    elseif config.install.versions[name] then
      util.notify(name .. ' is pinned to ' .. config.install.versions[name] .. ' in your config')
    else
      c.latest(function(version)
        if not version then
          util.warn('Could not find the latest ' .. name)
        elseif version == M.wanted(name) and M.path(name) then
          util.notify(name .. ' is up to date (' .. version .. ')')
        else
          M.install_one(name, version, function(err)
            if not err then
              util.notify(('%s %s installed. :Java restart to use it.'):format(name, version))
            end
          end)
        end
      end)
    end
  end
end

---@return string[] lines describing each component
function M.status()
  local lines = {}

  for _, c in ipairs(M.components) do
    local path = M.path(c.name)
    table.insert(
      lines,
      ('%-12s %-10s %s'):format(c.name, M.wanted(c.name), path and path or 'not installed (:Java install)')
    )
  end

  return lines
end

return M
