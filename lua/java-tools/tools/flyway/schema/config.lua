---@mod java-tools.tools.flyway.schema.config application properties
---
---@brief [[
---Reads a setting from the project's application.properties or application.yml.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---Reads `key=value` from the project's application.properties or `key: value` from yml (flat keys only).
---@param root string
---@param key string
---@return string|nil
function M.app_property(root, key)
  for _, dir in ipairs(require('java-tools.core.project').source_dirs(root, 'resources')) do
    local props = util.read_file(vim.fs.joinpath(dir, 'application.properties'))

    if props then
      local v = props:match('\n%s*' .. util.pesc(key) .. '%s*[=:]%s*([^\n]+)')
        or props:match('^%s*' .. util.pesc(key) .. '%s*[=:]%s*([^\n]+)')

      if v then
        return vim.trim(v)
      end
    end

    for _, y in ipairs { 'application.yml', 'application.yaml' } do
      local yml = util.read_file(vim.fs.joinpath(dir, y))

      if yml then
        local last = key:match('([^.]+)$')
        local v = yml:match('\n%s*' .. util.pesc(last) .. ':%s*([^\n#]+)')

        if v and vim.trim(v) ~= '' then
          return vim.trim(v)
        end
      end
    end
  end
end

return M
