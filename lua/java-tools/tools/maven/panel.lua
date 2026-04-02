---@mod java-tools.tools.maven.panel the Maven panel
---
---@brief [[
---A side panel like IntelliJ's Maven tool window, for the current project:
---
---  each module
---    Lifecycle     <CR> runs the phase in that module
---    Plugins       open one to list its goals, <CR> runs a goal
---    Profiles      <Space> turns one on or off, `*` marks the active ones
---    Dependencies  what the pom declares, then the resolved tree on demand
---
---Panel keys besides the tree ones (`?` lists all):
---  r  run goals          R  run the last goals again
---  a  add a dependency   x  remove the dependency under the cursor
---  u  upgrades           e  effective POM
---  t  dependency tree    c  conflicts
---  O  offline on/off     S  skip tests on/off
---  gr reload in jdtls    gd go to the line in pom.xml
---@brief ]]

local actions = require('java-tools.tools.maven.actions')
local edit = require('java-tools.tools.maven.edit')
local pom = require('java-tools.tools.maven.pom')
local term = require('java-tools.tools.maven.term')
local treeview = require('java-tools.tools.maven.treeview')
local util = require('java-tools.core.util')

local M = {}

---Goals of plugins most projects use, so they show without asking Maven.
M.KNOWN_GOALS = {
  ['maven-clean-plugin'] = { 'clean' },
  ['maven-compiler-plugin'] = { 'compile', 'testCompile' },
  ['maven-surefire-plugin'] = { 'test' },
  ['maven-failsafe-plugin'] = { 'integration-test', 'verify' },
  ['maven-jar-plugin'] = { 'jar', 'test-jar' },
  ['maven-install-plugin'] = { 'install' },
  ['maven-deploy-plugin'] = { 'deploy' },
  ['maven-resources-plugin'] = { 'resources', 'testResources' },
  ['maven-dependency-plugin'] = { 'tree', 'analyze', 'resolve', 'copy-dependencies', 'purge-local-repository' },
  ['versions-maven-plugin'] = {
    'display-dependency-updates',
    'display-plugin-updates',
    'display-property-updates',
    'use-latest-releases',
  },
  ['spring-boot-maven-plugin'] = { 'run', 'start', 'stop', 'repackage', 'build-image', 'build-info', 'process-aot' },
  ['flyway-maven-plugin'] = { 'migrate', 'info', 'validate', 'repair', 'clean', 'baseline' },
  ['jacoco-maven-plugin'] = { 'prepare-agent', 'report', 'check' },
  ['native-maven-plugin'] = { 'compile', 'compile-no-fork', 'test' },
  ['maven-javadoc-plugin'] = { 'javadoc', 'jar' },
  ['maven-source-plugin'] = { 'jar', 'jar-no-fork' },
  ['spotless-maven-plugin'] = { 'apply', 'check' },
  ['jib-maven-plugin'] = { 'build', 'dockerBuild', 'buildTar' },
  ['liquibase-maven-plugin'] = { 'update', 'status', 'rollback', 'diff' },
  ['hibernate-enhance-maven-plugin'] = { 'enhance' },
}

---The prefix Maven uses on the command line for a plugin.
---@param a string artifactId
---@return string
function M.prefix(a)
  return a:match('^maven%-(.-)%-plugin$') or a:match('^(.-)%-maven%-plugin$') or a
end

---@param p java-tools.Project
---@param module string relative path, '' for the root
---@param plugin java-tools.pom.Dep
---@return java-tools.TreeNode
local function plugin_node(p, module, plugin)
  local prefix = M.prefix(plugin.a)

  local function goal_nodes(goals)
    return vim.tbl_map(function(goal)
      return {
        label = prefix .. ':' .. goal,
        icon = '',
        action = function()
          actions.run_goals(p, prefix .. ':' .. goal, { module = module })
        end,
      }
    end, goals)
  end

  local known = M.KNOWN_GOALS[plugin.a]

  return {
    label = plugin.a,
    icon = '',
    detail = plugin.v,
    data = { kind = 'plugin', dep = plugin },
    children = known and goal_nodes(known) or function(done)
      local cmd = actions.base(p, true)
      vim.list_extend(cmd, { 'help:describe', '-Dplugin=' .. plugin.g .. ':' .. plugin.a })

      term.background(cmd, p.root, function(_, stdout)
        local goals = {}

        for line in stdout:gmatch('[^\n]+') do
          local g = line:match('^' .. util.pesc(prefix) .. ':([%w%-]+)%s*$')

          if g then
            table.insert(goals, g)
          end
        end

        done(#goals > 0 and goal_nodes(goals) or { { label = 'No goals found', hl = 'Comment' } })
      end)
    end,
  }
end

---@param p java-tools.Project
---@param file string
---@return java-tools.TreeNode
local function module_node(p, file)
  local info = pom.read(edit.text(file))
  local dir = vim.fs.dirname(file)
  local module = dir == p.root and '' or dir:sub(#p.root + 2)
  local s = actions.settings(p.root)

  local lifecycle = vim.tbl_map(function(phase)
    return {
      label = phase,
      icon = '',
      action = function()
        actions.run_goals(p, phase, { module = module })
      end,
    }
  end, actions.LIFECYCLE)

  local plugins = {}

  for _, pl in ipairs(info.plugins) do
    if not pl.managed then
      table.insert(plugins, plugin_node(p, module, pl))
    end
  end

  for _, extra in ipairs { 'maven-dependency-plugin', 'versions-maven-plugin' } do
    local present = vim.iter(info.plugins):any(function(x)
      return x.a == extra
    end)

    if not present then
      local g = extra == 'versions-maven-plugin' and 'org.codehaus.mojo' or 'org.apache.maven.plugins'
      table.insert(
        plugins,
        plugin_node(p, module, { g = g, a = extra, node = info.root, managed = false, plugin = true })
      )
    end
  end

  local profiles = vim.tbl_map(function(prof)
    local on = vim.list_contains(s.profiles, prof.id)
    return {
      label = (on and '* ' or '  ') .. prof.id,
      hl = on and 'DiagnosticOk' or nil,
      detail = prof.active_by_default and 'active by default' or nil,
      data = { kind = 'profile', id = prof.id },
    }
  end, info.profiles)

  local deps = {}

  for _, d in ipairs(info.deps) do
    if not d.managed then
      table.insert(deps, {
        label = d.g .. ':' .. d.a,
        icon = '',
        detail = table.concat(
          vim.tbl_filter(function(x)
            return x ~= nil
          end, { pom.resolve(info, d.v), d.scope }),
          ' '
        ),
        data = { kind = 'dep', dep = d, file = file },
      })
    end
  end

  table.insert(deps, {
    label = 'Resolved tree',
    icon = '󰙅',
    hl = 'Title',
    children = function(done)
      actions.dependency_tree(p, false, function(roots, err)
        if not roots then
          done { { label = 'Failed: ' .. (err or ''):gsub('\n', ' '), hl = 'DiagnosticError' } }
          return
        end

        local function convert(node)
          local kids = vim.tbl_map(convert, node.children)
          return {
            label = node.g .. ':' .. node.a,
            detail = node.v .. (node.scope and node.scope ~= 'compile' and (' ' .. node.scope) or ''),
            children = #kids > 0 and kids or nil,
          }
        end

        -- Only this module's tree.
        local mine = roots[1]

        for _, r in ipairs(roots) do
          if r.a == info.a then
            mine = r
          end
        end

        done(mine and vim.tbl_map(convert, mine.children) or {})
      end)
    end,
  })

  local groups = {
    { label = 'Lifecycle', icon = '', children = lifecycle },
    { label = 'Plugins', icon = '', children = plugins },
  }

  if #profiles > 0 then
    table.insert(groups, { label = 'Profiles', icon = '', children = profiles, expanded = true })
  end

  table.insert(groups, { label = 'Dependencies', icon = '', children = deps })

  return {
    label = info.a or vim.fs.basename(dir),
    icon = '',
    hl = 'Title',
    detail = info.packaging ~= 'jar' and info.packaging or nil,
    children = groups,
    expanded = module == '',
    data = { kind = 'module', file = file, module = module },
  }
end

---@param p java-tools.Project
---@return java-tools.TreeNode[]
local function build_roots(p)
  local roots = {}

  for _, f in ipairs(p.build_files) do
    if vim.fs.basename(f) == 'pom.xml' then
      table.insert(roots, module_node(p, f))
    end
  end

  return roots
end

---Opens the panel for the project of the current buffer.
function M.open()
  local p = actions.current()

  if not p then
    return
  end

  local function header()
    local s = actions.settings(p.root)
    return {
      ' Maven  ' .. vim.fs.basename(p.root),
      (' offline %s · skip tests %s · %s'):format(
        s.offline and 'on' or 'off',
        s.skip_tests and 'on' or 'off',
        #s.profiles > 0 and ('-P' .. table.concat(s.profiles, ',')) or 'no profiles'
      ),
      ' ? keys',
      '',
    }
  end

  local function reopen_roots(view)
    view.roots = build_roots(require('java-tools.core.project').get(p.root))
    treeview.render(view)
  end

  local function from_source(fn)
    return function(node, view)
      local prev = vim.fn.win_getid(vim.fn.winnr('#'))

      if vim.api.nvim_win_is_valid(prev) then
        vim.api.nvim_set_current_win(prev)
      end

      fn(node, view)
    end
  end

  treeview.open('maven:' .. p.root, {
    title = 'Maven',
    roots = build_roots(p),
    header = header,
    refresh = reopen_roots,
    keys = {
      {
        '<Space>',
        'Toggle the profile under the cursor',
        function(node, view)
          if not (node and node.data and node.data.kind == 'profile') then
            return
          end

          local s = actions.settings(p.root)
          local id = node.data.id

          if vim.list_contains(s.profiles, id) then
            s.profiles = vim.tbl_filter(function(x)
              return x ~= id
            end, s.profiles)
          else
            table.insert(s.profiles, id)
          end

          local on = vim.list_contains(s.profiles, id)
          node.label = (on and '* ' or '  ') .. id
          node.hl = on and 'DiagnosticOk' or nil
          actions.save_settings()
          treeview.render(view)
        end,
      },
      {
        'r',
        'Run goals',
        from_source(function()
          actions.run {}
        end),
      },
      {
        'R',
        'Run the last goals again',
        from_source(function()
          actions.rerun()
        end),
      },
      {
        'a',
        'Add a dependency',
        from_source(function()
          actions.add {}
        end),
      },
      {
        'x',
        'Remove the dependency under the cursor',
        function(node, view)
          if not (node and node.data and node.data.kind == 'dep') then
            util.warn('Put the cursor on a declared dependency')
            return
          end

          local d = node.data.dep
          local e = pom.remove_dependency(edit.text(node.data.file), d.g, d.a)

          if e and edit.apply(node.data.file, { e }) then
            util.notify('Removed ' .. d.g .. ':' .. d.a)
            reopen_roots(view)
          end
        end,
      },
      {
        'gd',
        'Go to the line in pom.xml',
        function(node)
          local data = node and node.data

          if not data then
            return
          end

          local file = data.file or vim.fs.joinpath(p.root, 'pom.xml')
          local target = data.dep and data.dep.node

          vim.cmd.wincmd('p')
          vim.cmd.edit(vim.fn.fnameescape(file))

          if target then
            local text = edit.text(file)
            local row = util.offset_to_pos(text, target.open_s)
            vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
            vim.cmd('normal! zz')
          end
        end,
      },
      {
        'u',
        'Upgrades',
        from_source(function()
          actions.upgrade()
        end),
      },
      {
        'e',
        'Effective POM',
        from_source(function()
          actions.effective_pom()
        end),
      },
      {
        't',
        'Dependency tree',
        from_source(function()
          actions.tree()
        end),
      },
      {
        'c',
        'Dependency conflicts',
        from_source(function()
          actions.analyze()
        end),
      },
      {
        'O',
        'Offline on/off',
        function(_, view)
          local s = actions.settings(p.root)
          s.offline = not s.offline
          actions.save_settings()
          treeview.render(view)
        end,
      },
      {
        'S',
        'Skip tests on/off',
        function(_, view)
          local s = actions.settings(p.root)
          s.skip_tests = not s.skip_tests
          actions.save_settings()
          treeview.render(view)
        end,
      },
      {
        'gr',
        'Reload the project in jdtls',
        function()
          edit.reload(vim.fs.joinpath(p.root, 'pom.xml'))
          edit.reload_all()
        end,
      },
    },
  })
end

return M
