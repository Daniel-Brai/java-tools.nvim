---@mod java-tools.tools.security.provider security language features
---
---@brief [[
---Method security expressions go through the shared SpEL engine of the spring tool
---with the security context. Request matcher paths are this tool's own.
---@brief ]]

local M = {}

local spel = require('java-tools.tools.spring.spel').provider { require('java-tools.tools.security.context') }

---@param ctx java-tools.server.Ctx
local function uses_security(ctx)
  return ctx.filetype == 'java' and require('java-tools.core.project').get(ctx.root).uses.security == true
end

---@param ctx java-tools.server.Ctx
function M.completion(ctx)
  if not uses_security(ctx) then
    return nil
  end

  return require('java-tools.tools.security.matchers').complete(ctx) or spel.completion(ctx)
end

---@param ctx java-tools.server.Ctx
function M.hover(ctx)
  return uses_security(ctx) and spel.hover(ctx) or nil
end

---@param ctx java-tools.server.Ctx
function M.diagnostics(ctx)
  return uses_security(ctx) and spel.diagnostics(ctx) or nil
end

return M
