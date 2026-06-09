---@mod java-tools.tools.liquibase Liquibase changelogs
---
---@brief [[
---What the flyway tool does for SQL migrations, for Liquibase changelogs in YAML, XML,
---JSON or formatted SQL. It finds the master changelog Spring Boot uses, follows its
---includes, and replays the change sets into a schema (see
---|java-tools.tools.liquibase.replay|). That schema drives:
---
---  - completion of change types, attributes, tables, columns and types in changelogs
---  - hover and go-to on table and column names: the change set that created them
---  - a change set generated from the entities, in the project's changelog format
---  - a panel of changelogs, change sets and changes
---  - update, status, validate and rollbackCount through Maven or Gradle
---
---Other tools can read the schema with `require('java-tools.tools.liquibase').schema(root)`.
---
---Actions (`:Java liquibase {action}`):
---  new       New changelog with an empty change set       <leader>jWn
---  generate  Change set from entity changes               <leader>jWg
---  panel     Changelogs panel                             <leader>jWp
---  update    liquibase update                             <leader>jWu
---  status    liquibase status                             <leader>jWs
---  validate  liquibase validate
---  rollback  rollbackCount, asks how many                 <leader>jWr
---@brief ]]

local M = {
  desc = 'Liquibase changelogs: schema model, completion, generated change sets',
}

local function root()
  return require('java-tools.core.jdtls').root(vim.api.nvim_buf_get_name(0))
end

local function actions()
  return require('java-tools.tools.liquibase.actions')
end

local function provider()
  return require('java-tools.tools.liquibase.provider')
end

local FT = { 'java', 'yaml', 'xml', 'sql' }

local function goal(name)
  return {
    desc = 'Run liquibase ' .. name .. ' through the build tool',
    impl = function()
      actions().run(root(), name)
    end,
    ft = FT,
  }
end

M.actions = {
  new = {
    desc = 'Create a changelog with an empty change set',
    impl = function(args)
      actions().new(root(), #args > 0 and table.concat(args, ' ') or nil)
    end,
    ft = FT,
  },
  generate = {
    desc = 'Generate a change set from entity changes',
    impl = function()
      actions().generate(root())
    end,
    ft = FT,
  },
  panel = {
    desc = 'Changelogs, change sets and their changes',
    impl = function()
      actions().panel(root())
    end,
    ft = FT,
  },
  update = goal('update'),
  status = goal('status'),
  validate = goal('validate'),
  rollback = {
    desc = 'Roll back the last change sets (rollbackCount)',
    impl = function()
      actions().rollback(root())
    end,
    ft = FT,
  },
}

M.keys = {
  { 'Wn', 'new', ft = FT },
  { 'Wg', 'generate', ft = FT },
  { 'Wp', 'panel', ft = FT },
  { 'Wu', 'update', ft = FT },
  { 'Ws', 'status', ft = FT },
  { 'Wr', 'rollback', ft = FT },
}

---The schema the project's changelogs build.
---@param root_dir string
---@return java-tools.sql.Schema
function M.schema(root_dir)
  return (require('java-tools.tools.liquibase.replay').get(root_dir))
end

---Whether a project uses Liquibase and has a master changelog.
---@param root_dir string
---@return boolean
function M.active(root_dir)
  return require('java-tools.core.project').get(root_dir).uses.liquibase == true
    and require('java-tools.tools.liquibase.changelog').master(root_dir) ~= nil
end

M.server = {
  filetypes = { 'yaml', 'xml' },
  trigger_characters = { ' ', ':', '<', '"' },
  completion = function(ctx)
    return provider().completion(ctx)
  end,
  hover = function(ctx)
    return provider().hover(ctx)
  end,
  definition = function(ctx)
    return provider().definition(ctx)
  end,
}

M.health = function()
  local cwd = vim.fn.getcwd()
  local project = require('java-tools.core.project')
  local dir = require('java-tools.core.jdtls').root(vim.fs.joinpath(cwd, 'x'))

  if not project.get(dir).uses.liquibase then
    vim.health.info('This project does not use Liquibase')
    return
  end

  local master = require('java-tools.tools.liquibase.changelog').master(dir)

  if master then
    local _, log = require('java-tools.tools.liquibase.replay').get(dir)
    vim.health.ok(('Master changelog %s: %d files, %d change sets'):format(master, #log.files, #log.changesets))

    for _, e in ipairs(log.errors) do
      vim.health.warn(e.file .. ': ' .. e.message)
    end
  else
    vim.health.warn('No master changelog found', { 'Set spring.liquibase.change-log, or :Java liquibase new' })
  end
end

return M
