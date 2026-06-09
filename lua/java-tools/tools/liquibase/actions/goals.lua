---@mod java-tools.tools.liquibase.actions.goals Liquibase through Maven or Gradle

local async = require('java-tools.core.async')
local changelog = require('java-tools.tools.liquibase.changelog')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

---The master changelog as Liquibase's search path sees it: relative to its resource root.
---@param root string
---@return string|nil rel, string|nil search
local function classpath_master(root)
  local m = changelog.master(root)

  if not m then
    return nil
  end

  for _, kind in ipairs { 'resources', 'test-resources' } do
    for _, dir in ipairs(require('java-tools.core.project').source_dirs(root, kind)) do
      if m:sub(1, #dir + 1) == dir .. '/' then
        return m:sub(#dir + 2), dir
      end
    end
  end

  return m, vim.fs.dirname(m)
end

---Runs a Liquibase command through the build tool in a terminal, with the datasource
---of application.properties when it has plain values.
---@param root string
---@param goal 'update'|'status'|'validate'|'rollbackCount'|'updateSQL'|'history'
---@param count? integer For rollbackCount.
function M.run(root, goal, count)
  local project = require('java-tools.core.project')
  local schema_mod = require('java-tools.tools.flyway.schema')
  local p = project.get(root)
  local cmd = project.build_cmd(root)

  if not cmd then
    util.error('No Maven or Gradle build here')
    return
  end

  local props = {
    url = schema_mod.app_property(root, 'spring.liquibase.url')
      or schema_mod.app_property(root, 'spring.datasource.url'),
    username = schema_mod.app_property(root, 'spring.liquibase.user')
      or schema_mod.app_property(root, 'spring.datasource.username'),
    password = schema_mod.app_property(root, 'spring.liquibase.password')
      or schema_mod.app_property(root, 'spring.datasource.password'),
  }
  local rel, search = classpath_master(root)
  local args

  if p.build == 'maven' then
    local maven_goal = ({ rollbackCount = 'rollback', updateSQL = 'updateSQL' })[goal] or goal
    args = { cmd, 'liquibase:' .. maven_goal }

    for k, v in pairs(props) do
      if v and not v:find('${', 1, true) then
        table.insert(args, ('-Dliquibase.%s=%s'):format(k, v))
      end
    end

    if rel then
      table.insert(args, '-Dliquibase.changeLogFile=' .. rel)
      table.insert(args, '-Dliquibase.searchPath=' .. search)
    end

    if goal == 'rollbackCount' then
      table.insert(args, '-Dliquibase.rollbackCount=' .. tostring(count or 1))
    end
  else
    args = { cmd, goal }

    if goal == 'rollbackCount' then
      table.insert(args, '-PliquibaseCommandValue=' .. tostring(count or 1))
    end
  end

  vim.cmd('botright 15new')
  vim.fn.jobstart(args, { term = true, cwd = root })
  vim.cmd('startinsert')
end

---Asks how many change sets to roll back, then runs rollbackCount.
---@param root string
function M.rollback(root)
  async.run(function()
    local n = tonumber(ui.input('Change sets to roll back', '1') or '')

    if n and n > 0 and ui.confirm(('Roll back the last %d change set(s) in the database?'):format(n)) then
      M.run(root, 'rollbackCount', n)
    end
  end)
end

return M
