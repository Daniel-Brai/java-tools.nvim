---@mod java-tools.tools.security.roles roles a project uses
---
---@brief [[
---Role and authority names already written somewhere in the project: in method
---security annotations and in the HTTP security configuration, like
---`.hasRole("ADMIN")` or `.roles("USER")`. They feed completion inside hasRole('...').
---
---Cached until the project index changes.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---@class java-tools.security.Roles
---@field roles string[] Role names without the ROLE_ prefix.
---@field authorities string[] Authorities as written, ROLE_ ones included.

local cache = {} ---@type table<string, { generation: integer, value: java-tools.security.Roles }>

-- Calls whose string arguments are roles, and calls whose arguments are authorities.
local ROLE_CALLS = { hasRole = true, hasAnyRole = true, hasAllRoles = true, roles = true }
local AUTHORITY_CALLS = { hasAuthority = true, hasAnyAuthority = true, hasAllAuthorities = true, authorities = true }

---Role and authority names in Java source text.
---@param text string
---@return java-tools.security.Roles
function M.in_text(text)
  local roles, authorities = {}, {}

  for fn, args in text:gmatch('([%w_]+)%s*%(([^()]*)%)') do
    local is_role, is_authority = ROLE_CALLS[fn], AUTHORITY_CALLS[fn]

    if is_role or is_authority or fn == 'Secured' or fn == 'RolesAllowed' or fn == 'SimpleGrantedAuthority' then
      for name in args:gmatch('[\'"]([%w_%-:.]+)\\?[\'"]') do
        local bare = name:gsub('^ROLE_', '')

        if is_role or fn == 'RolesAllowed' then
          roles[bare] = true
        else
          authorities[name] = true

          if name:match('^ROLE_') then
            roles[bare] = true
          end
        end
      end
    end
  end

  return { roles = vim.tbl_keys(roles), authorities = vim.tbl_keys(authorities) }
end

---Roles and authorities of a project.
---@param root string
---@return java-tools.security.Roles
function M.of(root)
  local idx = require('java-tools.java.index').get(root)
  local hit = cache[root]

  if hit and hit.generation == idx.generation then
    return hit.value
  end

  local roles, authorities = {}, {}

  for path in pairs(idx.files or {}) do
    local found = M.in_text(util.file_text(path) or '')

    for _, r in ipairs(found.roles) do
      roles[r] = true
    end

    for _, a in ipairs(found.authorities) do
      authorities[a] = true
    end
  end

  local value = { roles = vim.tbl_keys(roles), authorities = vim.tbl_keys(authorities) }
  table.sort(value.roles)
  table.sort(value.authorities)
  cache[root] = { generation = idx.generation, value = value }

  return value
end

return M
