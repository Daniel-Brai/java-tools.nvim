---@mod java-tools.tools.debug debugging
---
---@brief [[
---Debugs Java with nvim-dap and the vscode-java-debug adapter running inside jdtls.
---
---It registers the `java` adapter and fills in the main class, classpath, module
---path and java executable of each launch, so a launch config needs no more than
---`{ type = 'java', request = 'launch', name = 'App' }`. Main classes of the
---project show up as configurations on their own.
---
---Actions:
---  `:Java debug start`      debug a main class
---  `:Java debug attach`     attach to a JVM started with -agentlib:jdwp (port 5005)
---  `:Java debug hotswap`    push changed classes into the running JVM
---
---Saved files are hot swapped into a running debug session by default. Set
---`tools.debug.hotswap = false` to turn it off.
---
---Breakpoints, stepping and the rest are nvim-dap's own keys.
---@brief ]]

local M = {
  desc = 'Debug with nvim-dap',
}

function M.bundles()
  return require('java-tools.core.install').java_extensions('java_debug')
end

function M.settings(java)
  java.debug = vim.tbl_deep_extend('keep', java.debug or {}, {
    settings = {
      hotCodeReplace = 'auto',
      enableRunDebugCodeLens = false,
      showStaticVariables = false,
      showQualifiedNames = false,
      maxStringLength = 0,
      numericFormat = 'decimal',
      showLogicalStructure = true,
      showToString = true,
    },
  })
end

M.actions = {
  start = {
    desc = 'Debug a main class',
    impl = function()
      require('java-tools.tools.debug.dap').start()
    end,
  },
  attach = {
    desc = 'Attach to a running JVM',
    impl = function(args)
      require('java-tools.tools.debug.dap').attach(args[1], args[2])
    end,
  },
  hotswap = {
    desc = 'Hot swap changed classes into the debugged JVM',
    impl = function()
      require('java-tools.tools.debug.dap').hotswap()
    end,
  },
}

M.keys = {
  { 'dd', 'start' },
  { 'da', 'attach' },
  { 'dh', 'hotswap' },
}

function M.setup()
  if package.loaded.dap or pcall(require, 'dap') then
    require('java-tools.tools.debug.dap').register()
  end
end

function M.on_attach()
  -- nvim-dap may load after java-tools; register once it is there.
  if not M.registered and pcall(require, 'dap') then
    M.registered = true
    require('java-tools.tools.debug.dap').register()
  end
end

function M.health()
  local h = vim.health

  if pcall(require, 'dap') then
    h.ok('nvim-dap found')
  else
    h.warn('nvim-dap not found. Debugging needs it.', { 'Install mfussenegger/nvim-dap' })
  end

  if #M.bundles() > 0 then
    h.ok('vscode-java-debug bundle installed')
  else
    h.error('vscode-java-debug is not installed', { 'Run :Java install java_debug' })
  end
end

return M
