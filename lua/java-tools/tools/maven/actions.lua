---@mod java-tools.tools.maven.actions Maven actions
---
---@brief [[
---What the `:Java maven` actions do. Loaded on first use.
---
---Per project it remembers the active profiles, offline mode, skipping tests and
---the last goals run, in stdpath('state')/java-tools-maven.json.
---@brief ]]

local async = require('java-tools.core.async')
local project = require('java-tools.core.project')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local central = require('java-tools.tools.maven.central')
local edit = require('java-tools.tools.maven.edit')
local pom = require('java-tools.tools.maven.pom')
local term = require('java-tools.tools.maven.term')

local M = {}

M.LIFECYCLE = { 'clean', 'validate', 'compile', 'test', 'package', 'verify', 'install', 'site', 'deploy' }

M.COMMON = {
  'clean install',
  'clean package',
  'clean verify',
  'spring-boot:run',
  'spring-boot:build-image',
  'test',
  'dependency:tree',
  'dependency:resolve -Dclassifier=sources',
  'versions:display-dependency-updates',
  'help:effective-pom',
}

local STATE_FILE = vim.fs.joinpath(vim.fn.stdpath('state') --[[@as string]], 'java-tools-maven.json')
local state ---@type table<string, { offline: boolean, skip_tests: boolean, profiles: string[], history: string[] }>

local function load_state()
  if not state then
    state = util.json(util.read_file(STATE_FILE)) or {}
  end

  return state
end

local function save_state()
  pcall(util.write_file, STATE_FILE, vim.json.encode(state or {}))
end

M.save_settings = save_state

---Settings of a project root.
---@param root string
---@return { offline: boolean, skip_tests: boolean, profiles: string[], history: string[] }
function M.settings(root)
  local s = load_state()
  s[root] = s[root] or { offline = false, skip_tests = false, profiles = {}, history = {} }
  s[root].profiles = s[root].profiles or {}
  s[root].history = s[root].history or {}

  return s[root]
end

---The Maven project of the current buffer, or an error message.
---@param buf? integer
---@return java-tools.Project|nil
function M.current(buf)
  local p = project.of(buf)

  if p.build ~= 'maven' then
    util.warn('Not a Maven project: ' .. p.root)
    return nil
  end

  return p
end

---Base command with the project's flags.
---@param p java-tools.Project
---@param batch? boolean plain output for parsing
---@return string[]
function M.base(p, batch)
  local s = M.settings(p.root)
  local cmd = { project.build_cmd(p.root) }

  if batch then
    vim.list_extend(cmd, { '-B', '-ntp' })
  end

  if s.offline then
    table.insert(cmd, '-o')
  end

  if #s.profiles > 0 then
    table.insert(cmd, '-P' .. table.concat(s.profiles, ','))
  end

  return cmd
end

---Runs goals in the build terminal and records them in the history.
---@param p java-tools.Project
---@param goals string
---@param opts? { module?: string, focus?: boolean }
function M.run_goals(p, goals, opts)
  opts = opts or {}
  local s = M.settings(p.root)
  local cmd = M.base(p)

  if s.skip_tests and not goals:find('test') then
    table.insert(cmd, '-DskipTests')
  end

  if opts.module and opts.module ~= '' and opts.module ~= '.' then
    vim.list_extend(cmd, { '-pl', opts.module, '-am' })
  end

  vim.list_extend(cmd, vim.split(goals, '%s+', { trimempty = true }))

  -- Most recent first, no duplicates, at most 30.
  s.history = vim.tbl_filter(function(h)
    return h ~= goals
  end, s.history)
  table.insert(s.history, 1, goals)
  s.history = vim.list_slice(s.history, 1, 30)
  save_state()

  term.run(cmd, { cwd = p.root, title = 'mvn ' .. goals, focus = opts.focus })
end

function M.run(args)
  local p = M.current()

  if not p then
    return
  end

  if #args > 0 then
    M.run_goals(p, table.concat(args, ' '))
    return
  end

  async.run(function()
    local s = M.settings(p.root)
    local items = {}
    local seen = {}

    for _, list in ipairs { s.history, M.COMMON, M.LIFECYCLE } do
      for _, g in ipairs(list) do
        if not seen[g] then
          seen[g] = true
          table.insert(items, g)
        end
      end
    end

    table.insert(items, 'Type goals…')

    local goal = ui.pick_one(items, 'mvn', function(g)
      return vim.list_contains(s.history, g) and (g .. '  (recent)') or g
    end)

    if goal == 'Type goals…' then
      goal = ui.input('mvn', s.history[1])
    end

    if goal then
      M.run_goals(p, goal)
    end
  end)
end

function M.rerun()
  local p = M.current()

  if not p then
    return
  end

  local last = M.settings(p.root).history[1]

  if not last then
    util.warn('Nothing run yet in this project')
    return
  end

  M.run_goals(p, last)
end

function M.toggle_offline()
  local p = M.current()

  if p then
    local s = M.settings(p.root)
    s.offline = not s.offline
    save_state()
    util.notify('Maven offline mode ' .. (s.offline and 'on' or 'off'))
  end
end

function M.toggle_skip_tests()
  local p = M.current()

  if p then
    local s = M.settings(p.root)
    s.skip_tests = not s.skip_tests
    save_state()
    util.notify('Skip tests ' .. (s.skip_tests and 'on' or 'off'))
  end
end

---Every profile in the build files of a project.
---@param p java-tools.Project
---@return { id: string, active_by_default: boolean }[]
function M.profiles_of(p)
  local out, seen = {}, {}

  for _, f in ipairs(p.build_files) do
    if vim.fs.basename(f) == 'pom.xml' then
      for _, prof in ipairs(pom.read(edit.text(f)).profiles) do
        if not seen[prof.id] then
          seen[prof.id] = true
          table.insert(out, prof)
        end
      end
    end
  end

  return out
end

function M.profiles()
  local p = M.current()

  if not p then
    return
  end

  local all = M.profiles_of(p)

  if #all == 0 then
    util.notify('This project has no profiles')
    return
  end

  async.run(function()
    local s = M.settings(p.root)
    local picked = ui.pick_many(all, 'Active Maven profiles', function(x)
      return x.id .. (x.active_by_default and '  (active by default)' or '')
    end, function(x)
      return vim.list_contains(s.profiles, x.id)
    end)

    if picked then
      s.profiles = vim.tbl_map(function(x)
        return x.id
      end, picked)
      save_state()
      util.notify('Profiles: ' .. (#s.profiles > 0 and table.concat(s.profiles, ', ') or 'none'))
    end
  end)
end

function M.effective_pom()
  local p = M.current()

  if not p then
    return
  end

  local out = vim.fn.tempname() .. '.xml'
  local cmd = M.base(p, true)
  vim.list_extend(cmd, { '-q', 'help:effective-pom', '-Doutput=' .. out })

  term.background(cmd, p.root, function(code, stdout, stderr)
    if code ~= 0 or not util.exists(out) then
      util.error('effective-pom failed:\n' .. (stderr ~= '' and stderr or stdout):sub(1, 1500))
      return
    end

    local lines = util.lines(util.read_file(out) or '')
    os.remove(out)
    util.scratch(
      'java-tools://effective-pom/' .. vim.fs.basename(p.root),
      lines,
      { filetype = 'xml', split = 'tabnew' }
    )
  end, 'Effective POM')
end

---Runs dependency:tree in the background and calls back with the roots.
---@param p java-tools.Project
---@param verbose boolean
---@param cb fun(roots: java-tools.DepNode[]|nil, err: string|nil)
function M.dependency_tree(p, verbose, cb)
  local cmd = M.base(p, true)
  vim.list_extend(cmd, { 'dependency:tree' })

  if verbose then
    table.insert(cmd, '-Dverbose')
  end

  term.background(cmd, p.root, function(code, stdout)
    if code ~= 0 then
      local errs = vim.tbl_filter(function(l)
        return l:match('^%[ERROR%]')
      end, util.lines(stdout))
      cb(nil, table.concat(vim.list_slice(errs, 1, 8), '\n'))
      return
    end

    cb(require('java-tools.tools.maven.tree').parse(util.lines(stdout)))
  end, 'Resolving dependencies')
end

---Renders trees as indented lines.
---@param roots java-tools.DepNode[]
---@return string[]
function M.render_tree(roots)
  local lines = {}

  local function go(node, prefix, last)
    local label = ('%s:%s:%s'):format(node.g, node.a, node.v)

    if node.scope and node.scope ~= 'compile' then
      label = label .. ' (' .. node.scope .. ')'
    end

    if node.omitted then
      label = label .. '  ✗ ' .. node.omitted
    end

    table.insert(lines, prefix .. (last and '└─ ' or '├─ ') .. label)

    for i, c in ipairs(node.children) do
      go(c, prefix .. (last and '   ' or '│  '), i == #node.children)
    end
  end

  for _, r in ipairs(roots) do
    table.insert(lines, ('%s:%s:%s'):format(r.g, r.a, r.v))

    for i, c in ipairs(r.children) do
      go(c, '', i == #r.children)
    end

    table.insert(lines, '')
  end

  return lines
end

function M.tree()
  local p = M.current()

  if not p then
    return
  end

  M.dependency_tree(p, false, function(roots, err)
    if not roots then
      util.error('dependency:tree failed:\n' .. (err or ''))
      return
    end

    local buf = util.scratch('java-tools://dependencies/' .. vim.fs.basename(p.root), M.render_tree(roots), {
      split = 'botright vnew',
    })
    vim.bo[buf].filetype = 'java-tools-deps'
    vim.wo.wrap = false
  end)
end

function M.analyze()
  local p = M.current()

  if not p then
    return
  end

  M.dependency_tree(p, true, function(roots, err)
    if not roots then
      util.error('dependency:tree failed:\n' .. (err or ''))
      return
    end

    local conflicts = require('java-tools.tools.maven.tree').conflicts(roots)
    local lines =
      { ('# %d artifact%s with more than one version'):format(#conflicts, #conflicts == 1 and '' or 's'), '' }

    for _, c in ipairs(conflicts) do
      table.insert(lines, ('## %s  %s  → uses %s'):format(c.id, table.concat(c.versions, ', '), c.winner or '?'))

      for _, path in ipairs(c.paths) do
        table.insert(lines, '- ' .. path)
      end

      table.insert(lines, '')
    end

    util.scratch('java-tools://dependency-conflicts/' .. vim.fs.basename(p.root), lines, { filetype = 'markdown' })
  end)
end

---The pom.xml to edit: the one of the current buffer's module, or the root one.
---@param p java-tools.Project
---@return string
function M.pom_for_buffer(p)
  local path = vim.api.nvim_buf_get_name(0)

  if vim.fs.basename(path) == 'pom.xml' then
    return path
  end

  if path ~= '' then
    local dir = vim.fs.root(path, { 'pom.xml' })

    if dir and vim.startswith(dir, p.root) then
      return vim.fs.joinpath(dir, 'pom.xml')
    end
  end

  return vim.fs.joinpath(p.root, 'pom.xml')
end

---Whether the pom manages a coordinate already: Spring Boot parent or BOM, or its own
---dependencyManagement.
---@param info java-tools.pom.Info
---@param p java-tools.Project
---@param g string
---@param a string
---@return boolean
function M.is_managed(info, p, g, a)
  for _, d in ipairs(info.deps) do
    if d.managed and d.g == g and (d.a == a or d.scope == 'import') then
      return true
    end
  end

  if p.spring_boot then
    local managed = async.await(central.boot_managed, p.spring_boot)
    return central.is_managed(managed, g, a)
  end

  return false
end

M.SCOPES = { 'compile', 'runtime', 'test', 'provided', 'optional (compile)' }

---Adds a dependency picked from Maven Central.
---@param args string[] search words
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

    local file = M.pom_for_buffer(p)
    local text = edit.text(file)
    local info = pom.read(text)

    if pom.find_dep(info, art.g, art.a) then
      util.notify(art.g .. ':' .. art.a .. ' is already in ' .. vim.fn.fnamemodify(file, ':~:.'))
      return
    end

    local default_scope = (art.a:match('test') or art.a:match('junit') or art.a:match('mockito')) and 'test'
      or ((art.a == 'postgresql' or art.a == 'h2' or art.a:match('mysql') or art.a:match('mariadb')) and 'runtime')
      or 'compile'
    local scopes = vim.list_extend(
      { default_scope },
      vim.tbl_filter(function(s)
        return s ~= default_scope
      end, M.SCOPES)
    )
    local scope = ui.pick_one(scopes, 'Scope')

    if not scope then
      return
    end

    local dep = { g = art.g, a = art.a, v = art.v, scope = scope }

    if scope == 'optional (compile)' then
      dep.scope = nil
      dep.optional = true
    end

    if M.is_managed(info, p, art.g, art.a) then
      dep.v = nil
    end

    local e, why = pom.add_dependency(text, dep)

    if not e then
      util.warn(why or 'Could not add the dependency')
      return
    end

    if edit.apply(file, { e }) then
      util.notify(
        ('Added %s:%s%s. jdtls is downloading it and recompiling.'):format(
          art.g,
          art.a,
          dep.v and (':' .. dep.v) or ' (version from the BOM)'
        )
      )
    end
  end)
end

function M.remove()
  local p = M.current()

  if not p then
    return
  end

  async.run(function()
    local file = M.pom_for_buffer(p)
    local text = edit.text(file)
    local deps = vim.tbl_filter(function(d)
      return not d.managed
    end, pom.read(text).deps)
    local picked = ui.pick_many(deps, 'Remove dependencies', function(d)
      return d.g .. ':' .. d.a .. (d.scope and (' (' .. d.scope .. ')') or '')
    end, function()
      return false
    end)

    if not picked or #picked == 0 then
      return
    end

    local edits = {}

    for _, d in ipairs(picked) do
      table.insert(edits, pom.remove_dependency(text, d.g, d.a))
    end

    edit.apply(file, edits)
    util.notify(('Removed %d dependenc%s'):format(#picked, #picked == 1 and 'y' or 'ies'))
  end)
end

---@class java-tools.Upgrade
---@field file string
---@field dep java-tools.pom.Dep
---@field current string
---@field latest string
---@field via string|nil property name

---Finds deps, plugins and the parent with a newer release. Calls back with the list.
---@param p java-tools.Project
---@param cb fun(upgrades: java-tools.Upgrade[])
function M.find_upgrades(p, cb)
  local candidates = {}

  for _, file in ipairs(p.build_files) do
    if vim.fs.basename(file) == 'pom.xml' then
      local info = pom.read(edit.text(file))
      local list = vim.list_extend(vim.list_extend({}, info.deps), info.plugins)

      if info.parent and info.parent.v then
        local parent_dep = {
          g = info.parent.g,
          a = info.parent.a,
          v = info.parent.v,
          node = info.parent.node,
          managed = false,
          plugin = false,
          parent = true,
        }
        table.insert(list, 1, parent_dep)
      end

      for _, d in ipairs(list) do
        local current = pom.resolve(info, d.v)

        if current and not current:find('${', 1, true) and d.g ~= '' and d.a ~= '' then
          local prop = (d.v or ''):match('^%${([^}]+)}$')
          table.insert(candidates, { file = file, dep = d, current = current, via = prop })
        end
      end
    end
  end

  local upgrades = {}
  local jobs = {}

  for _, c in ipairs(candidates) do
    table.insert(jobs, function(done)
      central.latest(c.dep.g, c.dep.a, function(latest)
        if latest and central.compare(latest, c.current) > 0 then
          c.latest = latest
          table.insert(upgrades, c)
        end

        done()
      end, c.current)
    end)
  end

  central.parallel(jobs, 8, function()
    table.sort(upgrades, function(x, y)
      return x.dep.g .. x.dep.a < y.dep.g .. y.dep.a
    end)
    cb(upgrades)
  end)
end

---Edit that moves the parent version.
---@param text string
---@param node java-tools.pom.Node
---@param version string
local function parent_edit(text, node, version)
  local vnode = pom.child(node, 'version')
  return vnode and pom.set_text(text, vnode, version)
end

---Applies chosen upgrades, grouped by file.
---@param upgrades java-tools.Upgrade[]
function M.apply_upgrades(upgrades)
  local by_file = {}

  for _, u in ipairs(upgrades) do
    by_file[u.file] = by_file[u.file] or {}
    table.insert(by_file[u.file], u)
  end

  for file, list in pairs(by_file) do
    local text = edit.text(file)
    local edits = {}
    local done_props = {}

    for _, u in ipairs(list) do
      -- A property shared by several artifacts changes once.
      if not (u.via and done_props[u.via]) then
        local info = pom.read(text)
        local e

        if u.dep.parent then
          e = parent_edit(text, info.parent.node, u.latest)
        else
          local fresh

          for _, d in ipairs(vim.list_extend(vim.list_extend({}, info.deps), info.plugins)) do
            if d.g == u.dep.g and d.a == u.dep.a and d.managed == u.dep.managed and d.plugin == u.dep.plugin then
              fresh = d
            end
          end

          e = fresh and pom.set_version(text, fresh, u.latest)
        end

        if e then
          -- Each edit changes one line, so apply as we go and keep reading fresh text.
          text = table.concat(pom.apply(vim.split(text, '\n', { plain = true }), e), '\n')
          table.insert(edits, e)

          if u.via then
            done_props[u.via] = true
          end
        end
      end
    end

    -- Single-line replacements: rows don't move, so they apply in any order.
    edit.apply(file, edits)
  end
end

function M.upgrade()
  local p = M.current()

  if not p then
    return
  end

  util.notify('Checking Maven Central for newer versions…')

  M.find_upgrades(p, function(upgrades)
    if #upgrades == 0 then
      util.notify('Everything is up to date')
      return
    end

    async.run(function()
      local picked = ui.pick_many(upgrades, ('Upgrades (%d)'):format(#upgrades), function(u)
        local kind = u.dep.parent and 'parent ' or (u.dep.plugin and 'plugin ' or '')
        return ('%s%s:%s  %s → %s%s'):format(
          kind,
          u.dep.g,
          u.dep.a,
          u.current,
          u.latest,
          u.via and ('  (${' .. u.via .. '})') or ''
        )
      end, function(u)
        -- Major bumps start unchecked.
        return u.current:match('^(%d+)') == u.latest:match('^(%d+)')
      end)

      if picked and #picked > 0 then
        M.apply_upgrades(picked)
        util.notify(('Upgraded %d. jdtls is reimporting.'):format(#picked))
      end
    end)
  end)
end

function M.reload()
  local p = M.current()

  if not p then
    return
  end

  edit.reload(M.pom_for_buffer(p))
  edit.reload_all()
end

---Generates a project from an archetype.
---@param args string[] search words
function M.archetype(args)
  async.run(function()
    local q = table.concat(args, ' ')

    if q == '' then
      q = ui.input('Search archetypes', 'quickstart')
    end

    if not q then
      return
    end

    -- Central's search splits artifact names into words, so also ask for the standard
    -- archetypes and for artifact ids containing the text.
    local results, seen = {}, {}

    local function collect(query, rows)
      local found = async.await(function(cb)
        central.search(query, cb, { packaging = 'maven-archetype', rows = rows })
      end)

      for _, r in ipairs(found) do
        local id = r.g .. ':' .. r.a
        local hay = id:lower()

        if not seen[id] and (query ~= 'g:org.apache.maven.archetypes' or hay:find(q:lower(), 1, true)) then
          seen[id] = true
          table.insert(results, r)
        end
      end
    end

    collect('g:org.apache.maven.archetypes', 60)
    collect('a:*' .. q:gsub('%s+', '*') .. '*', 40)
    collect(q, 40)

    -- The standard ones first.
    table.sort(results, function(x, y)
      local xs, ys = x.g == 'org.apache.maven.archetypes', y.g == 'org.apache.maven.archetypes'

      if xs ~= ys then
        return xs
      end

      return x.g .. x.a < y.g .. y.a
    end)

    if #results == 0 then
      util.warn('No archetype matches ' .. q)
      return
    end

    local arch = ui.pick_one(results, 'Archetype', function(r)
      return r.g .. ':' .. r.a .. '  ' .. (r.v or '')
    end)

    if not arch then
      return
    end

    local group = ui.input('groupId', 'com.example')
    local artifact = group and ui.input('artifactId', 'demo')
    local package = artifact and ui.input('package', group .. '.' .. artifact:gsub('[^%w]', ''))
    local parent = package and ui.input('Create in folder', vim.fn.getcwd())

    if not parent then
      return
    end

    parent = vim.fn.fnamemodify(vim.fn.expand(parent), ':p'):gsub('/$', '')
    vim.fn.mkdir(parent, 'p')

    local dest = vim.fs.joinpath(parent, artifact)

    if util.exists(dest) then
      util.error(dest .. ' already exists')
      return
    end

    local cmd = {
      'mvn',
      '-B',
      '-ntp',
      'archetype:generate',
      '-DarchetypeGroupId=' .. arch.g,
      '-DarchetypeArtifactId=' .. arch.a,
      '-DarchetypeVersion=' .. arch.v,
      '-DgroupId=' .. group,
      '-DartifactId=' .. artifact,
      '-Dpackage=' .. package,
      '-Dversion=0.1.0-SNAPSHOT',
      '-DinteractiveMode=false',
    }

    term.background(cmd, parent, function(code, stdout)
      if code ~= 0 then
        local errs = vim.tbl_filter(function(l)
          return l:match('^%[ERROR%]')
        end, util.lines(stdout))
        util.error('archetype:generate failed:\n' .. table.concat(vim.list_slice(errs, 1, 8), '\n'))
        return
      end

      require('java-tools.tools.new').open_project(dest)
    end, 'Generating ' .. artifact .. ' from ' .. arch.a)
  end)
end

return M
