---@mod java-tools.tools.spring.security.project facts read from every source file
---
---@brief [[
---Some answers need the whole project, like which roles it uses or whether any class
---turns method security on. They are folded over the text of every indexed file and
---kept until the index changes.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

local cache = {} ---@type table<string, { revision: integer, value: any }>

---Folds `step` over the text of each indexed file of a project, once per index revision.
---The revision counts edits inside method bodies too, where a fact like a role may sit.
---@generic T
---@param root string
---@param key string Names the fact, so different folds don't share a cache entry.
---@param init fun(): T
---@param step fun(acc: T, text: string, path: string)
---@param finish? fun(acc: T): T
---@return T
function M.fold(root, key, init, step, finish)
  local idx = require('java-tools.java.index').get(root)
  local id = root .. '\0' .. key
  local hit = cache[id]

  if hit and hit.revision == idx.revision then
    return hit.value
  end

  local acc = init()

  for path in pairs(idx.files or {}) do
    step(acc, util.file_text(path) or '', path)
  end

  if finish then
    acc = finish(acc)
  end

  cache[id] = { revision = idx.revision, value = acc }

  return acc
end

return M
