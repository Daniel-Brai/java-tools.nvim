-- The config in use: the defaults with `vim.g.java_tools` merged over them.
-- An invalid `vim.g.java_tools` is reported and the defaults are used instead.

---@class java-tools.Config
---@field install { dir: string, auto: boolean, versions: table<string, string> }
---@field java string|nil
---@field runtimes 'auto'|java-tools.Runtime[]
---@field trusted string[]|boolean
---@field jdtls java-tools.JdtlsConfig
---@field keymaps table<string, string|false>|false
---@field tools table<string, table>

---@class java-tools.JdtlsConfig
---@field jvm_args string[]
---@field settings table
---@field root_markers string[]
---@field workspace_dir string
---@field lombok boolean
---@field build? string
---@field protobuf 'ask'|'generate'|'skip'

---@type java-tools.Config
local default_config = {
  install = {
    dir = vim.fs.joinpath(vim.fn.stdpath('data') --[[@as string]], 'java-tools'),
    auto = true,
    versions = {},
  },

  java = nil,
  runtimes = 'auto',
  trusted = {},

  jdtls = {
    jvm_args = {},
    settings = {},
    root_markers = {
      'mvnw',
      'gradlew',
      'settings.gradle',
      'settings.gradle.kts',
      'pom.xml',
      'build.gradle',
      'build.gradle.kts',
      '.git',
    },
    workspace_dir = vim.fs.joinpath(vim.fn.stdpath('cache') --[[@as string]], 'java-tools', 'workspaces'),
    lombok = true,
    protobuf = 'ask',
  },

  keymaps = {
    prefix = '<leader>j',
  },

  tools = {},
}

local opts = vim.g.java_tools

if type(opts) == 'function' then
  local ok, result = pcall(opts)
  opts = ok and result or nil
end

local config = vim.tbl_deep_extend('force', vim.deepcopy(default_config), opts or {})

-- A list in the user's table replaces ours instead of merging index by index.
if opts and opts.jdtls and opts.jdtls.root_markers then
  config.jdtls.root_markers = opts.jdtls.root_markers
end

if opts and opts.jdtls and opts.jdtls.jvm_args then
  config.jdtls.jvm_args = opts.jdtls.jvm_args
end

if opts and opts.keymaps == false then
  config.keymaps = false
end

local err = require('java-tools.config.check').validate(config)

if err then
  vim.notify(err, vim.log.levels.ERROR, { title = 'Java' })
  config = vim.deepcopy(default_config)
end

---Options of one tool, `{}` when unset.
---@param name string
---@return table
function config.tool(name)
  config.tools[name] = config.tools[name] or {}
  return config.tools[name]
end

return config
