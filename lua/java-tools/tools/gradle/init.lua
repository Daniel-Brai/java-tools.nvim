---@mod java-tools.tools.gradle Gradle
---
---@brief [[
---Gradle without leaving Neovim: a panel of tasks and dependencies, tasks run in a
---terminal with errors in quickfix, Maven Central search to add a dependency (to
---the version catalog when the project has one), upgrades, the resolved
---dependencies and conflicts, offline mode, and `gradle init` for new projects.
---
---Keys are shared with the Maven tool (`mm`, `mr`, `ma`, ...): in a Gradle project
---they run the actions here. See |java-tools.tools.maven|.
---
---Actions: `:Java gradle {panel|run|rerun|add|remove|upgrade|dependencies|analyze|
---offline|reload|init}`
---@brief ]]

local function actions()
  return require('java-tools.tools.gradle.actions')
end

local M = {
  desc = 'Gradle: tasks panel, Maven Central, catalogs, upgrades, dependencies',
}

M.actions = {
  panel = {
    desc = 'Gradle panel: tasks and dependencies',
    impl = function()
      require('java-tools.tools.gradle.panel').open()
    end,
  },
  run = {
    desc = 'Run tasks (picker of recent and all tasks, or the arguments)',
    impl = function(args)
      actions().run(args)
    end,
  },
  rerun = {
    desc = 'Run the last tasks again',
    impl = function()
      actions().rerun()
    end,
  },
  add = {
    desc = 'Search Maven Central and add a dependency',
    impl = function(args)
      actions().add(args)
    end,
  },
  remove = {
    desc = 'Remove dependencies',
    impl = function()
      actions().remove()
    end,
  },
  upgrade = {
    desc = 'Dependencies and catalog entries with newer versions; upgrade some or all',
    impl = function()
      actions().upgrade()
    end,
  },
  dependencies = {
    desc = 'Resolved dependencies of a configuration (runtimeClasspath by default)',
    impl = function(args)
      actions().dependencies(args)
    end,
    complete = function()
      return {
        'runtimeClasspath',
        'compileClasspath',
        'testRuntimeClasspath',
        'testCompileClasspath',
        'annotationProcessor',
      }
    end,
  },
  analyze = {
    desc = 'Artifacts requested with different versions',
    impl = function(args)
      actions().analyze(args)
    end,
  },
  offline = {
    desc = 'Offline mode on/off',
    impl = function()
      actions().toggle_offline()
    end,
  },
  reload = {
    desc = 'Sync the project in jdtls',
    impl = function()
      actions().reload()
    end,
  },
  init = {
    desc = 'New Java application or library with gradle init',
    impl = function(args)
      actions().init(args[1] == 'library' and 'java-library' or 'java-application')
    end,
    complete = function()
      return { 'application', 'library' }
    end,
  },
}

M.health = function()
  local h = vim.health

  if vim.fn.executable('gradle') == 1 then
    h.ok('gradle on PATH')
  else
    h.info('gradle not on PATH. Projects with ./gradlew still work. `gradle init` needs it: sdk install gradle')
  end
end

return M
