---@mod java-tools.tools.ssr.catalog built-in templates
---
---@brief [[
---Common inspections and their fixes, written as structural templates.
---Each entry has one or more rules. A rule without `replace` only searches.
---
---Hooks:
---  filter(m)    drop a match. `m` has `text`, `binds` (name to text), `file_text`,
---               `before` and `method` (the enclosing method's text)
---  post(text, info)  edit the whole file after the replacements, e.g. add an import
---@brief ]]

local edits = require('java-tools.tools.ssr.catalog.edits')

local M = {
  annotate_class = edits.annotate_class,
  entries = require('java-tools.tools.ssr.catalog.entries'),
}

---@param id string
---@return java-tools.ssr.Entry|nil
function M.get(id)
  for _, e in ipairs(M.entries) do
    if e.id == id then
      return e
    end
  end
end

return M
