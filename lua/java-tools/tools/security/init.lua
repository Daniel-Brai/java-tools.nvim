---@mod java-tools.tools.security Spring Security
---
---@brief [[
---Method security expressions get completion, hover and checks: the functions and
---fields of @PreAuthorize, @PostAuthorize, @PreFilter and @PostFilter, the method's
---parameters as `#name`, `returnObject` and `filterObject` where they are set, beans
---as `@name`, and role names already used in the project. @Secured and @RolesAllowed
---complete role names, and @Secured warns when a role misses its ROLE_ prefix.
---
---requestMatchers("...") completes the paths of the project's request mappings.
---
---It only wakes up in projects that use Spring Security.
---
---Actions:
---  `:Java security roles`  roles and authorities the project uses
---@brief ]]

local M = {
  desc = 'Spring Security: method security expressions, roles and request matchers',
}

local function provider()
  return require('java-tools.tools.security.provider')
end

M.server = {
  filetypes = { 'java' },
  completion = function(ctx)
    return provider().completion(ctx)
  end,
  hover = function(ctx)
    return provider().hover(ctx)
  end,
  diagnostics = function(ctx)
    return provider().diagnostics(ctx)
  end,
}

M.actions = {
  roles = {
    desc = 'Roles and authorities the project uses',
    impl = function()
      local root = require('java-tools.core.jdtls').root(vim.api.nvim_buf_get_name(0))
      local found = require('java-tools.tools.security.roles').of(root)
      local lines = { '# Roles', '' }

      for _, r in ipairs(found.roles) do
        table.insert(lines, '- ' .. r)
      end

      vim.list_extend(lines, { '', '# Authorities', '' })

      for _, a in ipairs(found.authorities) do
        table.insert(lines, '- ' .. a)
      end

      require('java-tools.core.util').scratch('java-tools://security-roles', lines, { filetype = 'markdown' })
    end,
  },
}

M.keys = {
  { 'Ar', 'roles' },
}

return M
