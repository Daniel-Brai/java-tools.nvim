---@mod java-tools.tools.gradle.actions Gradle actions
---
---@brief [[
---What the `:Java gradle` actions do. Loaded on first use. Shares the terminal,
---Maven Central client and build-file edits with the Maven tool.
---
---Per project it remembers offline mode and the last tasks run, in
---stdpath('state')/java-tools-gradle.json. Task lists are cached by build file
---mtimes in stdpath('cache')/java-tools/gradle.
---@brief ]]

local async = require('java-tools.core.async')
local project = require('java-tools.core.project')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local build = require('java-tools.tools.gradle.build')
local central = require('java-tools.tools.maven.central')
local edit = require('java-tools.tools.maven.edit')
local term = require('java-tools.tools.maven.term')

local M = {}

M.COMMON = { 'build', 'clean build', 'test', 'bootRun', 'bootJar', 'bootBuildImage', 'assemble', 'check', 'clean' }

local STATE_FILE = vim.fs.joinpath(vim.fn.stdpath('state') --[[@as string]], 'java-tools-gradle.json')
local CACHE = vim.fs.joinpath(vim.fn.stdpath('cache') --[[@as string]], 'java-tools', 'gradle')
local state

local function load()
  state = state or util.json(util.read_file(STATE_FILE)) or {}
  return state
end

function M.save_settings()
  pcall(util.write_file, STATE_FILE, vim.json.encode(state or {}))
end

---@param root string
---@return { offline: boolean, history: string[] }
function M.settings(root)
  local s = load()
  s[root] = s[root] or { offline = false, history = {} }
  s[root].history = s[root].history or {}
  return s[root]
end

---@param buf? integer
---@return java-tools.Project|nil
function M.current(buf)
  local p = project.of(buf)

  if p.build ~= 'gradle' then
    util.warn('Not a Gradle project: ' .. p.root)
    return nil
  end

  return p
end

---@param p java-tools.Project
---@param plain? boolean
---@return string[]
function M.base(p, plain)
  local cmd = { project.build_cmd(p.root) }

  if plain then
    vim.list_extend(cmd, { '--console=plain', '-q' })
  end

  if M.settings(p.root).offline then
    table.insert(cmd, '--offline')
  end

  return cmd
end

---@param p java-tools.Project
---@param tasks string
function M.run_tasks(p, tasks)
  local s = M.settings(p.root)
  local cmd = M.base(p)
  vim.list_extend(cmd, vim.split(tasks, '%s+', { trimempty = true }))

  s.history = vim.tbl_filter(function(h)
    return h ~= tasks
  end, s.history)
  table.insert(s.history, 1, tasks)
  s.history = vim.list_slice(s.history, 1, 30)
  M.save_settings()

  term.run(cmd, { cwd = p.root, title = 'gradle ' .. tasks })
end

---@class java-tools.GradleTask
---@field name string `:module:task` or `task`
---@field group string
---@field desc string

---Parses `gradle tasks --all` output.
---@param lines string[]
---@return java-tools.GradleTask[]
function M.parse_tasks(lines)
  local tasks = {}
  local group

  for i, line in ipairs(lines) do
    local next_line = lines[i + 1] or ''

    if next_line:match('^%-%-%-%-+$') and line:match('tasks$') then
      group = line:gsub(' tasks$', '')
    elseif group and line:match('^[%w:_%-]+') and not line:match('^%-%-') then
      local name, desc = line:match('^([%w:_%-]+)%s+%-%s+(.*)$')
      name = name or line:match('^([%w:_%-]+)%s*$')

      if name and not name:match('^To$') then
        table.insert(tasks, { name = name, group = group, desc = desc or '' })
      end
    elseif line == '' and group and (lines[i + 1] or ''):match('^Rules$') then
      group = nil
    end
  end

  return tasks
end

---Tasks of a project, cached by its build files.
---@param p java-tools.Project
---@param cb fun(tasks: java-tools.GradleTask[], err: string|nil)
function M.tasks(p, cb)
  local key = vim.fn.sha256(p.root .. p.stamp):sub(1, 16)
  local file = vim.fs.joinpath(CACHE, key .. '.json')
  local hit = util.json(util.read_file(file))

  if hit then
    return cb(hit)
  end

  local cmd = { project.build_cmd(p.root), '--console=plain', 'tasks', '--all' }

  term.background(cmd, p.root, function(code, stdout, stderr)
    if code ~= 0 then
      return cb({}, (stderr ~= '' and stderr or stdout):sub(1, 1500))
    end

    local tasks = M.parse_tasks(util.lines(stdout))
    pcall(util.write_file, file, vim.json.encode(tasks))
    cb(tasks)
  end, 'Listing Gradle tasks')
end

function M.run(args)
  local p = M.current()

  if not p then
    return
  end

  if #args > 0 then
    return M.run_tasks(p, table.concat(args, ' '))
  end

  async.run(function()
    local s = M.settings(p.root)
    local tasks, err = async.await(M.tasks, p)

    if err then
      util.warn('Could not list tasks, showing common ones: ' .. err:sub(1, 200))
    end

    local items, seen = {}, {}

    for _, h in ipairs(s.history) do
      seen[h] = true
      table.insert(items, { name = h, desc = 'recent' })
    end

    for _, t in ipairs(tasks) do
      if not seen[t.name] then
        seen[t.name] = true
        table.insert(items, { name = t.name, desc = t.group .. (t.desc ~= '' and (' · ' .. t.desc) or '') })
      end
    end

    for _, c in ipairs(M.COMMON) do
      if not seen[c] then
        table.insert(items, { name = c, desc = '' })
      end
    end

    table.insert(items, { name = 'Type tasks…', desc = '' })

    local width = 0

    for _, it in ipairs(items) do
      width = math.max(width, #it.name)
    end

    local pick = ui.pick_one(items, 'gradle', function(it)
      return it.name .. string.rep(' ', width - #it.name + 2) .. it.desc
    end)

    if not pick then
      return
    end

    local tasks_str = pick.name

    if tasks_str == 'Type tasks…' then
      tasks_str = ui.input('gradle', s.history[1])
    end

    if tasks_str then
      M.run_tasks(p, tasks_str)
    end
  end)
end

function M.rerun()
  local p = M.current()

  if p then
    local last = M.settings(p.root).history[1]

    if last then
      M.run_tasks(p, last)
    else
      util.warn('Nothing run yet in this project')
    end
  end
end

function M.toggle_offline()
  local p = M.current()

  if p then
    local s = M.settings(p.root)
    s.offline = not s.offline
    M.save_settings()
    util.notify('Gradle offline mode ' .. (s.offline and 'on' or 'off'))
  end
end

---The build script to edit: the module of the current buffer, or the root one.
---@param p java-tools.Project
---@return string|nil
function M.script_for_buffer(p)
  local path = vim.api.nvim_buf_get_name(0)
  local base = vim.fs.basename(path)

  if base == 'build.gradle' or base == 'build.gradle.kts' then
    return path
  end

  local dir = path ~= '' and vim.fs.root(path, { 'build.gradle', 'build.gradle.kts' }) or p.root

  for _, name in ipairs { 'build.gradle.kts', 'build.gradle' } do
    local f = vim.fs.joinpath(dir or p.root, name)

    if util.exists(f) then
      return f
    end
  end

  for _, name in ipairs { 'build.gradle.kts', 'build.gradle' } do
    local f = vim.fs.joinpath(p.root, name)

    if util.exists(f) then
      return f
    end
  end
end

---@param p java-tools.Project
---@return string|nil
local function catalog_file(p)
  local f = vim.fs.joinpath(p.root, 'gradle', 'libs.versions.toml')
  return util.exists(f) and f or nil
end

---Whether a platform manages versions: the Spring dependency-management plugin or a platform().
---@param p java-tools.Project
---@param g string
---@param a string
---@return boolean
function M.is_managed(p, g, a)
  local text = p.text

  if not p.spring_boot then
    return false
  end

  local spring_dm = text:find('io.spring.dependency-management', 1, true)
    or text:find('platform(', 1, true)
    or text:find('enforcedPlatform(', 1, true)

  if not spring_dm then
    return false
  end

  local managed = async.await(central.boot_managed, p.spring_boot)

  return central.is_managed(managed, g, a)
end

M.CONFS = {
  'implementation',
  'runtimeOnly',
  'testImplementation',
  'compileOnly',
  'api',
  'annotationProcessor',
  'testRuntimeOnly',
  'developmentOnly',
}

function M.add(args)
  local p = M.current()

  if not p then
    return
  end

  async.run(function()
    local art = central.pick(table.concat(args, ' '))

    if not art then
      return
    end

    local script = M.script_for_buffer(p)

    if not script then
      util.error('No build.gradle found')
      return
    end

    local default = (art.a:match('test') or art.a:match('junit') or art.a:match('mockito')) and 'testImplementation'
      or ((art.a == 'lombok' or art.a:match('processor')) and 'compileOnly')
      or ((art.a == 'postgresql' or art.a == 'h2' or art.a:match('mysql') or art.a:match('mariadb')) and 'runtimeOnly')
      or 'implementation'
    local confs = vim.list_extend(
      { default },
      vim.tbl_filter(function(c)
        return c ~= default
      end, M.CONFS)
    )
    local conf = ui.pick_one(confs, 'Configuration')

    if not conf then
      return
    end

    local version = art.v

    if M.is_managed(p, art.g, art.a) then
      version = nil
    end

    local kotlin = script:match('%.kts$') ~= nil
    local catalog = catalog_file(p)

    if catalog then
      local edits, key = build.catalog_add(edit.lines(catalog), art.g, art.a, version)

      if #edits > 0 then
        edit.apply(catalog, edits, { reload = false })
      end

      local e, why = build.add(edit.lines(script), kotlin, conf, build.accessor(key), true)

      if not e then
        util.warn(why or 'Could not add the dependency')
        return
      end

      edit.apply(script, { e })
      util.notify(
        ('Added %s (%s:%s) to the catalog and %s. Gradle is syncing.'):format(
          build.accessor(key),
          art.g,
          art.a,
          vim.fs.basename(script)
        )
      )
    else
      local notation = art.g .. ':' .. art.a .. (version and (':' .. version) or '')
      local e, why = build.add(edit.lines(script), kotlin, conf, notation)

      if not e then
        util.warn(why or 'Could not add the dependency')
        return
      end

      -- Lombok needs the annotation processor too.
      local edits = { e }

      if art.a == 'lombok' and conf == 'compileOnly' then
        local lines = require('java-tools.tools.maven.pom').apply(edit.lines(script), e)
        local e2 = build.add(lines, kotlin, 'annotationProcessor', notation)

        if e2 then
          edits = {}
          edit.apply(script, { e }, { reload = false })
          table.insert(edits, e2)
        end
      end

      edit.apply(script, edits)
      util.notify(('Added %s %s. jdtls is syncing Gradle.'):format(conf, notation))
    end
  end)
end

function M.remove()
  local p = M.current()

  if not p then
    return
  end

  async.run(function()
    local script = M.script_for_buffer(p)

    if not script then
      return
    end

    local deps = build.deps(edit.lines(script))
    local picked = ui.pick_many(deps, 'Remove dependencies', function(d)
      return d.conf .. ' ' .. (d.alias or (d.g .. ':' .. d.a .. (d.v and (':' .. d.v) or '')))
    end, function()
      return false
    end)

    if not picked or #picked == 0 then
      return
    end

    edit.apply(script, vim.tbl_map(build.remove, picked))
    util.notify(('Removed %d dependenc%s'):format(#picked, #picked == 1 and 'y' or 'ies'))
  end)
end

---@class java-tools.GradleUpgrade
---@field file string
---@field g string
---@field a string
---@field current string
---@field latest string
---@field dep? java-tools.gradle.Dep
---@field lib? java-tools.catalog.Library

---@param p java-tools.Project
---@param cb fun(upgrades: java-tools.GradleUpgrade[])
function M.find_upgrades(p, cb)
  local candidates = {}

  for _, f in ipairs(p.build_files) do
    local base = vim.fs.basename(f)

    if base == 'build.gradle' or base == 'build.gradle.kts' then
      for _, d in ipairs(build.deps(edit.lines(f))) do
        if d.g and d.v and not d.v:find('$', 1, true) then
          table.insert(candidates, { file = f, g = d.g, a = d.a, current = d.v, dep = d })
        end
      end
    elseif base == 'libs.versions.toml' then
      local cat = build.catalog(edit.lines(f))

      for _, l in ipairs(cat.libraries) do
        local v = l.v or (l.ref and cat.versions[l.ref] and cat.versions[l.ref].value)

        if v then
          table.insert(candidates, { file = f, g = l.g, a = l.a, current = v, lib = l })
        end
      end
    end
  end

  local out, jobs = {}, {}

  for _, c in ipairs(candidates) do
    table.insert(jobs, function(done)
      central.latest(c.g, c.a, function(latest)
        if latest and central.compare(latest, c.current) > 0 then
          c.latest = latest
          table.insert(out, c)
        end

        done()
      end, c.current)
    end)
  end

  central.parallel(jobs, 8, function()
    table.sort(out, function(x, y)
      return x.g .. x.a < y.g .. y.a
    end)
    cb(out)
  end)
end

---@param upgrades java-tools.GradleUpgrade[]
function M.apply_upgrades(upgrades)
  local by_file = {}

  for _, u in ipairs(upgrades) do
    by_file[u.file] = by_file[u.file] or {}
    table.insert(by_file[u.file], u)
  end

  for file, list in pairs(by_file) do
    local lines = edit.lines(file)
    local edits, seen_rows = {}, {}

    for _, u in ipairs(list) do
      local e = u.dep and build.set_version(u.dep, u.latest)
        or (u.lib and build.catalog_set_version(lines, u.lib, u.latest))

      if e and not seen_rows[e.row] then
        seen_rows[e.row] = true
        table.insert(edits, e)
      end
    end

    edit.apply(file, edits)
  end
end

function M.upgrade()
  local p = M.current()

  if not p then
    return
  end

  util.notify('Checking Maven Central for newer versions…')

  M.find_upgrades(p, function(ups)
    if #ups == 0 then
      util.notify('Everything is up to date')
      return
    end

    async.run(function()
      local picked = ui.pick_many(ups, ('Upgrades (%d)'):format(#ups), function(u)
        return ('%s:%s  %s → %s%s'):format(u.g, u.a, u.current, u.latest, u.lib and '  (catalog)' or '')
      end, function(u)
        return u.current:match('^(%d+)') == u.latest:match('^(%d+)')
      end)

      if picked and #picked > 0 then
        M.apply_upgrades(picked)
        util.notify(('Upgraded %d. jdtls is syncing Gradle.'):format(#picked))
      end
    end)
  end)
end

---Runs `dependencies` for a configuration in the background.
---@param p java-tools.Project
---@param conf string
---@param cb fun(roots: java-tools.GradleDepNode[]|nil, err: string|nil, lines: string[]|nil)
function M.dependency_tree(p, conf, cb)
  local cmd = M.base(p, true)
  vim.list_extend(cmd, { 'dependencies', '--configuration', conf })

  term.background(cmd, p.root, function(code, stdout, stderr)
    if code ~= 0 then
      return cb(nil, (stderr ~= '' and stderr or stdout):sub(1, 1500))
    end

    local lines = util.lines(stdout)
    local parsed = require('java-tools.tools.gradle.tree').parse(lines)

    cb(parsed[conf] or {}, nil, lines)
  end, 'Resolving ' .. conf)
end

function M.dependencies(args)
  local p = M.current()

  if not p then
    return
  end

  local conf = args[1] or 'runtimeClasspath'

  M.dependency_tree(p, conf, function(_, err, lines)
    if err then
      util.error('gradle dependencies failed:\n' .. err)
      return
    end

    local body = vim.tbl_filter(function(l)
      return l:match('^[|+\\ ]') ~= nil or l:match('^%w+ %- ') ~= nil
    end, lines or {})

    util.scratch('java-tools://gradle-dependencies/' .. conf, body, { split = 'botright vnew' })
    vim.wo.wrap = false
  end)
end

function M.analyze(args)
  local p = M.current()

  if not p then
    return
  end

  local conf = args[1] or 'runtimeClasspath'

  M.dependency_tree(p, conf, function(roots, err)
    if not roots then
      util.error('gradle dependencies failed:\n' .. (err or ''))
      return
    end

    local conflicts = require('java-tools.tools.gradle.tree').conflicts(roots)
    local lines = {
      ('# %s: %d artifact%s with different requested versions'):format(conf, #conflicts, #conflicts == 1 and '' or 's'),
      '',
    }

    for _, c in ipairs(conflicts) do
      table.insert(lines, ('## %s → %s%s'):format(c.id, c.selected or '?', c.failed and '  FAILED' or ''))

      for _, r in ipairs(c.requests) do
        table.insert(lines, ('- %s asks for %s'):format(r.by, r.v))
      end

      table.insert(lines, '')
    end

    util.scratch('java-tools://gradle-conflicts/' .. conf, lines, { filetype = 'markdown' })
  end)
end

function M.reload()
  local p = M.current()

  if p then
    local script = M.script_for_buffer(p)

    if script then
      edit.reload(script)
    end

    edit.reload_all()
  end
end

---Gradle on PATH, or the newest one a wrapper already downloaded.
---@return string|nil
function M.gradle_binary()
  if vim.fn.executable('gradle') == 1 then
    return 'gradle'
  end

  local home = vim.env.GRADLE_USER_HOME or vim.fs.joinpath(vim.env.HOME or '', '.gradle')
  local found =
    vim.fn.glob(vim.fs.joinpath(home, 'wrapper', 'dists', 'gradle-*', '*', 'gradle-*', 'bin', 'gradle'), true, true)
  local compare = require('java-tools.tools.maven.central').compare

  table.sort(found, function(a, b)
    return compare(a:match('gradle%-([%d.]+)/bin') or '0', b:match('gradle%-([%d.]+)/bin') or '0') > 0
  end)

  return found[1]
end

---`gradle init` for a new Java application or library.
---@param kind 'java-application'|'java-library'
function M.init(kind)
  async.run(function()
    local gradle = M.gradle_binary()

    if not gradle then
      util.error('gradle init needs Gradle. Install it with `sdk install gradle`.')
      return
    end

    local name = ui.input('Project name', kind == 'java-library' and 'mylib' or 'myapp')
    local package = name and ui.input('Package', 'com.example.' .. name:gsub('[^%w]', ''):lower())
    local dsl = package and ui.pick_one({ 'kotlin', 'groovy' }, 'Build script DSL')
    local jdk = require('java-tools.core.runtimes').jdk()
    local java = dsl and ui.input('Java version', jdk and tostring(jdk.major) or '21')
    local parent = java and ui.input('Create in folder', vim.fn.getcwd())

    if not parent then
      return
    end

    parent = vim.fn.fnamemodify(vim.fn.expand(parent), ':p'):gsub('/$', '')
    local dest = vim.fs.joinpath(parent, name)

    if util.exists(dest) then
      util.error(dest .. ' already exists')
      return
    end

    vim.fn.mkdir(dest, 'p')

    local cmd = {
      gradle,
      'init',
      '--type',
      kind,
      '--dsl',
      dsl,
      '--test-framework',
      'junit-jupiter',
      '--project-name',
      name,
      '--package',
      package,
      '--no-split-project',
      '--java-version',
      java,
      '--no-incubating',
      '--overwrite',
    }

    term.background(cmd, dest, function(code, stdout, stderr)
      if code ~= 0 then
        util.error('gradle init failed:\n' .. (stderr ~= '' and stderr or stdout):sub(1, 1500))
        return
      end

      require('java-tools.tools.new').open_project(dest)
    end, 'gradle init ' .. name)
  end)
end

return M
