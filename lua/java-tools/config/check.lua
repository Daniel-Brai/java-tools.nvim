---@mod java-tools.config.check configuration check
---
---@brief [[
---Validates the merged config and reports the first wrong value.
---@brief ]]

local M = {}

---@param name string
---@param value unknown
---@param validator vim.validate.Validator
---@param optional? boolean
---@return string|nil err
local function validate(name, value, validator, optional)
  local ok, err = pcall(vim.validate, name, value, validator, optional)

  if ok then
    return nil
  end

  return 'java-tools: Invalid config: ' .. tostring(err)
end

---@param cfg java-tools.Config
---@return string|nil err Nil when the config is valid.
function M.validate(cfg)
  local checks = {
    { 'install', cfg.install, 'table' },
    { 'install.dir', cfg.install and cfg.install.dir, 'string' },
    { 'install.auto', cfg.install and cfg.install.auto, 'boolean' },
    { 'install.versions', cfg.install and cfg.install.versions, 'table' },
    { 'java', cfg.java, 'string', true },
    { 'runtimes', cfg.runtimes, { 'string', 'table' } },
    { 'jdtls', cfg.jdtls, 'table' },
    { 'jdtls.jvm_args', cfg.jdtls and cfg.jdtls.jvm_args, 'table' },
    { 'jdtls.settings', cfg.jdtls and cfg.jdtls.settings, 'table' },
    { 'jdtls.root_markers', cfg.jdtls and cfg.jdtls.root_markers, 'table' },
    { 'jdtls.workspace_dir', cfg.jdtls and cfg.jdtls.workspace_dir, 'string' },
    { 'jdtls.lombok', cfg.jdtls and cfg.jdtls.lombok, 'boolean' },
    { 'jdtls.build', cfg.jdtls and cfg.jdtls.build, 'string', true },
    { 'keymaps', cfg.keymaps, { 'table', 'boolean' } },
    { 'tools', cfg.tools, 'table' },
  }

  for _, c in ipairs(checks) do
    local err = validate(c[1], c[2], c[3], c[4])

    if err then
      return err
    end
  end

  if type(cfg.runtimes) == 'string' and cfg.runtimes ~= 'auto' then
    return "java-tools: Invalid config: runtimes: expected 'auto' or a list, got " .. vim.inspect(cfg.runtimes)
  end

  if cfg.keymaps == true then
    return 'java-tools: Invalid config: keymaps: expected a table or false, got true'
  end

  for name, tool in pairs(cfg.tools) do
    local err = validate('tools.' .. name, tool, 'table')
      or validate('tools.' .. name .. '.enabled', tool.enabled, 'boolean', true)

    if err then
      return err
    end
  end
end

return M
