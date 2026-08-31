---Helpers the specs share.
local util = require('java-tools.core.util')

local M = {}

---Replaces fields of a module for the length of a test.
---@param mod table
---@param fields table
---@return fun() restore
function M.stub(mod, fields)
  local saved = {}

  for k, v in pairs(fields) do
    saved[k] = mod[k]
    mod[k] = v
  end

  return function()
    for k, v in pairs(saved) do
      mod[k] = v
    end
  end
end

function M.dir()
  local d = vim.fn.tempname()
  vim.fn.mkdir(d, 'p')
  return d
end

function M.json(path)
  local text = util.read_file(path)
  local doc = vim.json.decode(text or '{}')
  return doc
end

---Makes modules load as the given tables, or fail like a plugin that is not installed when
---the value is false.
---@param map table<string, table|false>
---@return fun() restore
function M.modules(map)
  for name, mod in pairs(map) do
    package.loaded[name] = nil
    package.preload[name] = function()
      if not mod then
        error(("module '%s' not found"):format(name))
      end

      return mod
    end
  end

  return function()
    for name in pairs(map) do
      package.preload[name] = nil
      package.loaded[name] = nil
    end
  end
end

return M
