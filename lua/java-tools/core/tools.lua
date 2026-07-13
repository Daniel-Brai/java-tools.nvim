---@mod java-tools.tools the tool registry
---
---@brief [[
---Every feature is a tool: a folder under `lua/java-tools/tools/<name>/` whose
---`init.lua` returns a |java-tools.Tool|. The registry finds them on the
---runtimepath, so a new tool is a new folder, in this plugin or in your own config.
---
---A tool can give:
---
---  actions          `:Java <tool> <action>` subcommands, each with a <Plug> mapping
---  keys             buffer keys for its actions, under `keymaps.prefix`
---  bundles          jars jdtls loads as extensions
---  settings         changes to the `java` settings jdtls gets
---  client_commands  commands servers ask the editor to run
---  handlers         jdtls notifications and requests it handles
---  server           completion, hover, definitions, diagnostics, code actions and
---                   code lenses through the in-process `java-tools` server
---  setup            runs once, on the first Java buffer
---  on_attach        runs when jdtls attaches to a buffer
---  health           its part of `:checkhealth java-tools`
---
---Set `tools.<name>.enabled = false` in |java-tools.config| to turn one off.
---@brief ]]

local config = require('java-tools.config.internal')

local M = {}

---@class java-tools.Action
---@field desc string
---@field impl fun(args: string[], opts: { range: integer, line1: integer, line2: integer, bang: boolean })
---@field complete? fun(arg_lead: string, args: string[]): string[]
---@field ft? string[] Filetypes where its key applies. Java by default.

---@class java-tools.Key
---@field [1] string Key after the prefix, like `tn`.
---@field [2] string Action name.
---@field mode? string|string[] Default `n`.
---@field ft? string[] Filetypes. The action's, or java.

---@class java-tools.ServerProvider
---@field filetypes? string[] Filetypes where the provider runs.
---@field completion? fun(ctx: java-tools.server.Ctx): lsp.CompletionItem[]|nil
---@field trigger_characters? string[]
---@field hover? fun(ctx: java-tools.server.Ctx): string|nil|fun(done: fun(markdown: string|nil)) Markdown, or a function that calls back with it.
---@field definition? fun(ctx: java-tools.server.Ctx): lsp.Location[]|nil
---@field references? fun(ctx: java-tools.server.Ctx): lsp.Location[]|nil
---@field code_actions? fun(ctx: java-tools.server.Ctx, range: lsp.Range): lsp.CodeAction[]|nil
---@field code_lens? fun(ctx: java-tools.server.Ctx): lsp.CodeLens[]|nil
---@field diagnostics? fun(ctx: java-tools.server.Ctx): lsp.Diagnostic[]|nil
---@field commands? table<string, fun(args: any[], ctx: table)>

---@class java-tools.Tool
---@field name string Folder name, filled in by the registry.
---@field desc string
---@field enabled_by_default? boolean Default true.
---@field actions? table<string, java-tools.Action>
---@field keys? java-tools.Key[]
---@field bundles? fun(): string[]
---@field settings? fun(java: table, root: string)
---@field client_commands? table<string, fun(args: any, ctx: table): any>
---@field handlers? table<string, lsp.Handler>
---@field server? java-tools.ServerProvider
---@field setup? fun()
---@field on_attach? fun(client: vim.lsp.Client, buf: integer)
---@field health? fun()

local loaded ---@type java-tools.Tool[]|nil
local by_name = {} ---@type table<string, java-tools.Tool>

---Names of every tool folder on the runtimepath.
---@return string[]
function M.names()
  local names = {}
  local seen = {}

  for _, path in ipairs(vim.api.nvim_get_runtime_file('lua/java-tools/tools/*/init.lua', true)) do
    local name = vim.fs.basename(vim.fs.dirname(path))

    if not seen[name] then
      seen[name] = true
      table.insert(names, name)
    end
  end

  table.sort(names)

  return names
end

---@param name string
---@return boolean
function M.enabled(name)
  local opts = config.tools[name]

  if opts and opts.enabled ~= nil then
    return opts.enabled
  end

  local tool = by_name[name]

  return not tool or tool.enabled_by_default ~= false
end

---Every enabled tool, loaded once.
---@return java-tools.Tool[]
function M.all()
  if loaded then
    return loaded
  end

  loaded = {}

  for _, name in ipairs(M.names()) do
    local ok, tool = pcall(require, 'java-tools.tools.' .. name)

    if not ok then
      -- One broken tool must not take the others or the FileType event down with it.
      require('java-tools.core.util').error(('tool %s failed to load: %s'):format(name, tool))
    elseif type(tool) == 'table' then
      tool.name = name
      by_name[name] = tool

      if M.enabled(name) then
        table.insert(loaded, tool)
      end
    end
  end

  return loaded
end

---@param name string
---@return java-tools.Tool|nil
function M.get(name)
  M.all()

  if M.enabled(name) then
    return by_name[name]
  end
end

---Calls `fn` for each enabled tool that has `field`, reporting errors per tool.
---@param field string
---@param fn fun(tool: java-tools.Tool, value: any)
function M.each(field, fn)
  for _, tool in ipairs(M.all()) do
    local value = tool[field]

    if value ~= nil then
      local ok, err = pcall(fn, tool, value)

      if not ok then
        require('java-tools.core.util').error(('%s.%s: %s'):format(tool.name, field, err))
      end
    end
  end
end

local did_setup = false

---Runs every tool's `setup` once.
function M.setup()
  if did_setup then
    return
  end

  did_setup = true

  M.each('setup', function(_, setup)
    setup()
  end)

  M.each('client_commands', function(_, commands)
    for id, fn in pairs(commands) do
      vim.lsp.commands[id] = fn
    end
  end)
end

return M
