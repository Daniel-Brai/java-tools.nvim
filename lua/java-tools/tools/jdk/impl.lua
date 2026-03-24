---@mod java-tools.tools.jdk.impl JDK listing, switching and installing

local async = require('java-tools.core.async')
local buildfile = require('java-tools.tools.jdk.buildfile')
local progress = require('java-tools.core.progress')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

local function runtimes()
  return require('java-tools.core.runtimes')
end

---Forgets the cached JDK list so a new install shows up.
local function refresh_runtimes()
  local r = runtimes()

  if r.clear then
    r.clear()
  else
    package.loaded['java-tools.core.runtimes'] = nil
  end
end

local SDKMAN_INIT =
  vim.fs.joinpath(vim.env.SDKMAN_DIR or vim.fs.joinpath(vim.env.HOME or '', '.sdkman'), 'bin', 'sdkman-init.sh')

---@return boolean
function M.has_sdkman()
  return util.exists(SDKMAN_INIT)
end

---Runs an sdk command in bash and calls back with its output.
---@param args string
---@param cb fun(out: string|nil, err: string|nil)
local function sdk(args, cb)
  local script = ('export sdkman_auto_answer=true sdkman_colour_enable=false; source %q && sdk %s'):format(
    SDKMAN_INIT,
    args
  )

  vim.system({ 'bash', '-c', script }, { text = true, env = { PAGER = 'cat' } }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        cb(nil, vim.trim((res.stderr or '') .. (res.stdout or '')))
      else
        cb(res.stdout or '')
      end
    end)
  end)
end

---Shows the installed JDKs; picking one copies its home path.
function M.list()
  local jdks = runtimes().find()

  if #jdks == 0 then
    util.warn('No JDK found. :Java jdk install')
    return
  end

  vim.ui.select(jdks, {
    prompt = 'Installed JDKs',
    format_item = function(j)
      return ('Java %-3d %-14s %s'):format(j.major, j.version, j.path)
    end,
  }, function(j)
    if j then
      vim.fn.setreg('+', j.path)
      vim.fn.setreg('"', j.path)
      util.notify('Copied ' .. j.path)
    end
  end)
end

---Installs a JDK of a major version. With SDKMAN it offers the vendors; without, it
---downloads Eclipse Temurin from Adoptium into ~/.jdks.
---@param major integer
---@param cb? fun(ok: boolean)
function M.install(major, cb)
  cb = cb or function() end

  if M.has_sdkman() then
    sdk('list java', function(out, err)
      if not out then
        util.error('sdk list java failed: ' .. tostring(err))
        return cb(false)
      end

      local candidates = vim.tbl_filter(function(c)
        return c.major == major
      end, buildfile.parse_sdk_list(out))

      if #candidates == 0 then
        util.error('SDKMAN has no Java ' .. major)
        return cb(false)
      end

      -- Temurin first, it's the usual pick.
      table.sort(candidates, function(a, b)
        local ta, tb = a.id:match('%-tem$') and 0 or 1, b.id:match('%-tem$') and 0 or 1

        if ta ~= tb then
          return ta < tb
        end

        return vim.version.cmp(a.version:match('^[%d.]+') or '0', b.version:match('^[%d.]+') or '0') > 0
      end)

      vim.ui.select(candidates, {
        prompt = 'Install Java ' .. major .. ' with SDKMAN',
        format_item = function(c)
          return ('%-16s %-20s %s%s'):format(c.vendor, c.version, c.id, c.installed and '  (installed)' or '')
        end,
      }, function(c)
        if not c then
          return cb(false)
        end

        local token = progress.begin('Installing Java ' .. c.id)

        -- `sdk install` asks to make it the default; keep the user's default.
        sdk('install java ' .. c.id .. ' < /dev/null', function(_, e)
          progress.finish(token, e and ('Java ' .. c.id .. ' failed') or ('Java ' .. c.id .. ' installed'), e ~= nil)

          if e and not e:find('already installed', 1, true) then
            util.error('sdk install failed: ' .. e)
            return cb(false)
          end

          refresh_runtimes()
          cb(true)
        end)
      end)
    end)

    return
  end

  local arch = ({ x86_64 = 'x64', aarch64 = 'aarch64', arm64 = 'aarch64' })[vim.uv.os_uname().machine] or 'x64'
  local os_name = vim.fn.has('mac') == 1 and 'mac' or 'linux'
  local url = ('https://api.adoptium.net/v3/binary/latest/%d/ga/%s/%s/jdk/hotspot/normal/eclipse'):format(
    major,
    os_name,
    arch
  )
  local dest = vim.fs.joinpath(vim.env.HOME or '', '.jdks', 'temurin-' .. major)
  local file = dest .. '.tar.gz'
  local token = progress.begin('Downloading Temurin ' .. major)

  util.http(url, function(_, err)
    if err then
      progress.finish(token, 'Download failed', true)
      util.error('Could not download Temurin ' .. major .. ': ' .. err)
      return cb(false)
    end

    vim.fn.delete(dest, 'rf')
    vim.fn.mkdir(dest, 'p')
    vim.system({ 'tar', '-xzf', file, '-C', dest, '--strip-components=1' }, {}, function(res)
      os.remove(file)
      vim.schedule(function()
        progress.finish(
          token,
          res.code == 0 and ('Temurin ' .. major .. ' installed') or 'Unpacking failed',
          res.code ~= 0
        )
        refresh_runtimes()
        cb(res.code == 0)
      end)
    end)
  end, { output = file })
end

---The build file the Java version lives in.
---@param root string
---@return string|nil path, 'maven'|'gradle'|nil kind
local function build_file(root)
  for _, name in ipairs { 'pom.xml', 'build.gradle.kts', 'build.gradle' } do
    local p = vim.fs.joinpath(root, name)

    if util.exists(p) then
      return p, name == 'pom.xml' and 'maven' or 'gradle'
    end
  end
end

---Writes the new version into the build file, through its buffer when it is open.
---@param path string
---@param kind 'maven'|'gradle'
---@param version string
---@return string|nil what
local function write_version(path, kind, version)
  local buf = vim.fn.bufnr(path)
  local loaded = buf ~= -1 and vim.api.nvim_buf_is_loaded(buf)
  local text = loaded and util.buf_text(buf) or util.read_file(path)

  if not text then
    return nil
  end

  local new, what

  if kind == 'maven' then
    new, what = buildfile.pom(text, version)
  else
    new, what = buildfile.gradle(text, version, path:match('%.kts$') ~= nil)
  end

  if new == text then
    return what
  end

  if loaded then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, util.lines(new))
    vim.api.nvim_buf_call(buf, function()
      vim.cmd('silent noautocmd write')
    end)
  else
    util.write_file(path, new)
  end

  return what
end

---Asks jdtls to reimport the build after the version changed.
---@param root string
---@param path string
local function reimport(root, path)
  local jdtls = require('java-tools.core.jdtls')
  local client

  for _, c in ipairs(vim.lsp.get_clients { name = jdtls.NAME }) do
    if c.root_dir == root then
      client = c
    end
  end

  if not client then
    return
  end

  ---@diagnostic disable-next-line: param-type-mismatch
  client:notify('java/projectConfigurationsUpdate', { identifiers = { { uri = vim.uri_from_fname(path) } } })
  jdtls.push_settings()
end

---Sets the Java version of the current project, installing the JDK when missing.
---@param version? string
function M.set(version)
  local jdtls = require('java-tools.core.jdtls')
  local root =
    jdtls.root(vim.api.nvim_buf_get_name(0) ~= '' and vim.api.nvim_buf_get_name(0) or (vim.fn.getcwd() .. '/x'))
  local path, kind = build_file(root)

  if not path or not kind then
    util.warn('No pom.xml or build.gradle in ' .. root)
    return
  end

  async.run(function()
    local installed = {}

    for _, j in ipairs(runtimes().find()) do
      installed[j.major] = installed[j.major] or j
    end

    if not version then
      local current = require('java-tools.core.project').get(root).java_version
      local majors = { 25, 21, 17, 11, 8 }

      for m in pairs(installed) do
        if not vim.list_contains(majors, m) then
          table.insert(majors, m)
        end
      end

      table.sort(majors, function(a, b)
        return a > b
      end)

      local pick = ui.pick_one(majors, 'Java version for ' .. vim.fs.basename(root), function(m)
        local mark = tostring(m) == current and '  (current)' or ''
        local have = installed[m] and ('installed ' .. installed[m].version) or 'not installed'
        return ('Java %-3d %s%s'):format(m, have, mark)
      end)

      if not pick then
        return
      end

      version = tostring(pick)
    end

    local major = tonumber(version:match('^1%.(%d+)') or version:match('^(%d+)'))

    if not major then
      util.error('Not a Java version: ' .. version)
      return
    end

    if not installed[major] then
      if not ui.confirm('Java ' .. major .. ' is not installed. Install it now?') then
        return
      end

      local ok = async.await(M.install, major)

      if not ok then
        return
      end
    end

    local what = write_version(path, kind, major <= 8 and ('1.' .. major) or tostring(major))
    require('java-tools.core.project').clear()
    reimport(root, path)
    util.notify(
      ('%s now builds with Java %d (%s in %s)'):format(vim.fs.basename(root), major, what or '?', vim.fs.basename(path))
    )
  end)
end

return M
