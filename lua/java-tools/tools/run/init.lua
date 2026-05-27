---@mod java-tools.tools.run run configurations
---
---@brief [[
---IntelliJ-style run configurations: main class, VM options, program arguments,
---environment variables, active Spring profiles, working directory, JDK and
---"build before launch". IntelliJ's own configurations (.idea/workspace.xml and
---.idea/runConfigurations) are imported the first time you run.
---
---Apps start with java directly, with the classpath jdtls already resolved, so they
---start as fast as from IntelliJ. Set `runner: build` in a config to go through
---`mvn spring-boot:run` or `gradle bootRun` instead.
---
---Actions:
---  `:Java run run [name]`    run a config, or pick one; main classes appear too
---  `:Java run debug [name]`  the same in the debugger
---  `:Java run last`          run the last config again
---  `:Java run stop`          stop an app
---  `:Java run restart`       restart the last app
---  `:Java run edit [name]`   edit a config in a buffer, :w saves it
---  `:Java run new`           new config from a main class
---  `:Java run delete`        delete a config
---  `:Java run import`        import IntelliJ configurations again
---  `:Java run apps`          panel of running apps (logs, stop, restart, metrics)
---  `:Java run log`           log of the last app
---@brief ]]

local function act(fn)
  return function(args)
    require('java-tools.tools.run.actions')[fn](args)
  end
end

local function complete_configs()
  local ok, list = pcall(function()
    return require('java-tools.tools.run.actions').names()
  end)

  return ok and list or {}
end

local M = {
  desc = 'Run configurations, running apps and their logs',
}

function M.bundles()
  -- resolveMainClass and resolveClasspath live in the debug bundle.
  return require('java-tools.core.install').java_extensions('java_debug')
end

M.actions = {
  run = { desc = 'Run a configuration or main class', impl = act('run'), complete = complete_configs },
  debug = { desc = 'Debug a configuration or main class', impl = act('debug'), complete = complete_configs },
  last = { desc = 'Run the last configuration again', impl = act('last') },
  stop = { desc = 'Stop a running app', impl = act('stop') },
  restart = { desc = 'Restart the last app', impl = act('restart') },
  edit = { desc = 'Edit a run configuration', impl = act('edit'), complete = complete_configs },
  new = { desc = 'New run configuration', impl = act('new') },
  delete = { desc = 'Delete a run configuration', impl = act('delete'), complete = complete_configs },
  import = { desc = 'Import IntelliJ run configurations', impl = act('import') },
  apps = { desc = 'Panel of running apps', impl = act('apps') },
  log = { desc = 'Log of the last app', impl = act('log') },
}

-- Running and stopping work from any project file, not only Java.
local ANY = { 'java', 'jproperties', 'yaml', 'xml', 'html', 'sql', 'groovy', 'kotlin', 'toml' }

M.keys = {
  { 'xx', 'run', ft = ANY },
  { 'xd', 'debug', ft = ANY },
  { 'xl', 'last', ft = ANY },
  { 'xs', 'stop', ft = ANY },
  { 'xr', 'restart', ft = ANY },
  { 'xe', 'edit', ft = ANY },
  { 'xn', 'new' },
  { 'xD', 'delete' },
  { 'xi', 'import' },
  { 'xa', 'apps', ft = ANY },
  { 'xo', 'log', ft = ANY },
}

return M
