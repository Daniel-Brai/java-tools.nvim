---@mod java-tools.tools.maven Maven
---
---@brief [[
---Maven without leaving Neovim: a panel like IntelliJ's Maven tool window, goals
---run in a terminal with errors in quickfix, Maven Central search to add a
---dependency, upgrades, the dependency tree and conflicts, the effective POM,
---profiles, offline mode, archetypes, and completion in pom.xml.
---
---Adding, removing or upgrading a dependency edits pom.xml (the buffer when it is
---open, so `u` undoes it), saves it, and has jdtls reimport the project, which
---downloads and recompiles in the background.
---
---Keys, under `keymaps.prefix` (<leader>j). They work in Gradle projects too and
---run the Gradle version of the same action:
---  mm  panel             mr  run goals / task    mR  run the last again
---  ma  add dependency    mx  remove dependency   mu  upgrades
---  mt  dependency tree   mc  conflicts           me  effective POM (Maven)
---  mp  profiles (Maven)  mo  offline on/off      ms  skip tests on/off
---  ml  reload project      mC  conflicts panel with fixes
---
---Actions: `:Java maven {panel|run|rerun|add|remove|upgrade|tree|analyze|
---effective|profiles|offline|skiptests|reload|conflicts|archetype}`
---@brief ]]

local M = {
  desc = 'Maven: panel, goals, Maven Central, upgrades, dependency tree',
}

local function actions()
  return require('java-tools.tools.maven.actions')
end

---Runs the Gradle action of the same name in Gradle projects.
---@param name string Maven action
---@param gradle_name? string|false Gradle action, false when Maven only
---@param fn fun(args: string[], opts: table)
local function build_aware(name, gradle_name, fn)
  return function(args, opts)
    local p = require('java-tools.core.project').of()

    if p.build == 'gradle' and gradle_name ~= false then
      local gradle = require('java-tools.core.tools').get('gradle')
      local action = gradle and gradle.actions[gradle_name or name]

      if action then
        return action.impl(args, opts)
      end
    end

    return fn(args, opts)
  end
end

local BUILD_FT = { 'java', 'xml', 'groovy', 'kotlin', 'jproperties', 'yaml', 'toml', 'sql', 'html' }

M.actions = {
  panel = {
    desc = 'Maven panel: lifecycle, plugins, profiles, dependencies',
    ft = BUILD_FT,
    impl = build_aware('panel', nil, function()
      require('java-tools.tools.maven.panel').open()
    end),
  },
  run = {
    desc = 'Run goals (picker of recent and common ones, or the arguments)',
    ft = BUILD_FT,
    impl = build_aware('run', nil, function(args)
      actions().run(args)
    end),
    complete = function()
      return require('java-tools.tools.maven.actions').LIFECYCLE
    end,
  },
  rerun = {
    desc = 'Run the last goals again',
    ft = BUILD_FT,
    impl = build_aware('rerun', nil, function()
      actions().rerun()
    end),
  },
  add = {
    desc = 'Search Maven Central and add a dependency',
    ft = BUILD_FT,
    impl = build_aware('add', nil, function(args)
      actions().add(args)
    end),
  },
  remove = {
    desc = 'Remove dependencies',
    ft = BUILD_FT,
    impl = build_aware('remove', nil, function()
      actions().remove()
    end),
  },
  upgrade = {
    desc = 'Dependencies, plugins and parent with newer versions; upgrade some or all',
    ft = BUILD_FT,
    impl = build_aware('upgrade', nil, function()
      actions().upgrade()
    end),
  },
  tree = {
    desc = 'Resolved dependency tree',
    ft = BUILD_FT,
    impl = build_aware('tree', 'dependencies', function()
      actions().tree()
    end),
  },
  analyze = {
    desc = 'Artifacts pulled in with more than one version',
    ft = BUILD_FT,
    impl = build_aware('analyze', nil, function()
      actions().analyze()
    end),
  },
  effective = {
    desc = 'Show the effective POM',
    ft = BUILD_FT,
    impl = build_aware('effective', false, function()
      actions().effective_pom()
    end),
  },
  profiles = {
    desc = 'Pick the active profiles',
    ft = BUILD_FT,
    impl = build_aware('profiles', false, function()
      actions().profiles()
    end),
  },
  offline = {
    desc = 'Offline mode on/off',
    ft = BUILD_FT,
    impl = build_aware('offline', nil, function()
      actions().toggle_offline()
    end),
  },
  skiptests = {
    desc = 'Skip tests on/off',
    ft = BUILD_FT,
    impl = build_aware('skiptests', false, function()
      actions().toggle_skip_tests()
    end),
  },
  reload = {
    desc = 'Reimport the project in jdtls',
    ft = BUILD_FT,
    impl = build_aware('reload', nil, function()
      actions().reload()
    end),
  },
  conflicts = {
    desc = 'Dependency conflicts panel, with fixes (Maven and Gradle)',
    ft = BUILD_FT,
    impl = function()
      require('java-tools.tools.maven.conflicts_panel').open()
    end,
  },
  archetype = {
    desc = 'New project from a Maven archetype',
    ft = { '*' },
    impl = function(args)
      actions().archetype(args)
    end,
  },
}

M.keys = {
  { 'mm', 'panel' },
  { 'mr', 'run' },
  { 'mR', 'rerun' },
  { 'ma', 'add' },
  { 'mx', 'remove' },
  { 'mu', 'upgrade' },
  { 'mt', 'tree' },
  { 'mc', 'analyze' },
  { 'me', 'effective' },
  { 'mp', 'profiles' },
  { 'mo', 'offline' },
  { 'ms', 'skiptests' },
  { 'ml', 'reload' },
  { 'mC', 'conflicts' },
}

local function is_pom(ctx)
  return vim.fs.basename(ctx.path) == 'pom.xml'
end

local function is_gradle_build(ctx)
  local base = vim.fs.basename(ctx.path)
  return base == 'build.gradle' or base == 'build.gradle.kts' or base:match('%.gradle%.kts$') ~= nil
end

local function is_build_file(ctx)
  return is_pom(ctx) or is_gradle_build(ctx) or vim.fs.basename(ctx.path) == 'libs.versions.toml'
end

local function conflicts()
  return require('java-tools.tools.maven.conflicts')
end

local function project_of(ctx)
  return require('java-tools.core.project').of(ctx.path)
end

M.server = {
  filetypes = { 'xml', 'groovy', 'kotlin', 'toml' },
  trigger_characters = { '>', ':', '"', "'" },
  completion = function(ctx)
    if is_pom(ctx) then
      return require('java-tools.tools.maven.complete').pom(ctx)
    elseif is_gradle_build(ctx) then
      return require('java-tools.tools.maven.complete').gradle(ctx)
    end
  end,
  diagnostics = function(ctx)
    if not is_build_file(ctx) then
      return nil
    end

    local p = project_of(ctx)
    local out = {}

    if is_pom(ctx) then
      vim.list_extend(out, require('java-tools.tools.maven.complete').pom_hints(ctx))
    end

    vim.list_extend(out, conflicts().diagnostics(ctx, p))
    vim.list_extend(out, conflicts().compat_diagnostics(ctx, p))

    return out
  end,
  hover = function(ctx)
    if not is_build_file(ctx) then
      return nil
    end

    local p = project_of(ctx)
    local parts = {}

    for _, d in ipairs(conflicts().diagnostics(ctx, p)) do
      if d.range.start.line == ctx.row then
        local c = conflicts().find(p, d.data.id)

        if c then
          table.insert(parts, conflicts().explain(c))
        end
      end
    end

    return #parts > 0 and table.concat(parts, '\n\n') or nil
  end,
  code_actions = function(ctx, range)
    if not is_build_file(ctx) then
      return nil
    end

    local out = conflicts().code_actions(ctx, project_of(ctx), range)

    if is_pom(ctx) then
      vim.list_extend(out, require('java-tools.tools.maven.complete').pom_actions(ctx, range))
    end

    return out
  end,
  commands = {
    ['java-tools.deps.pin'] = function(args)
      return conflicts().commands['java-tools.deps.pin'](args)
    end,
    ['java-tools.deps.exclude'] = function(args)
      return conflicts().commands['java-tools.deps.exclude'](args)
    end,
    ['java-tools.deps.force'] = function(args)
      return conflicts().commands['java-tools.deps.force'](args)
    end,
  },
}

M.health = function()
  local h = vim.health

  if vim.fn.executable('mvn') == 1 then
    h.ok('mvn on PATH')
  else
    h.info('mvn not on PATH. Projects with ./mvnw still work. Archetypes need mvn.')
  end
end

return M
