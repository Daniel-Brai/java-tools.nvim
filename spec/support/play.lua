---Buffers of the Run and Debug lens specs: a fixture file under spec/fixtures/run/lens in a
---project of its own, with the server context the lens providers get.
local fixture = require('spec.support.fixture')
local server = require('java-tools.core.server')

local M = {}

---@class java-tools.spec.PlayOptions
---@field java? string The `java.version` of a Maven project. A file with none has no build.
---@field preview? boolean The Maven build compiles with `--enable-preview`.

---Copies a fixture file into a new project and opens it.
---@param case string File under run/lens, like `classic/Inventory.java`.
---@param opts? java-tools.spec.PlayOptions
---@return java-tools.server.Ctx ctx, string root
function M.open(case, opts)
  opts = opts or {}

  local root = vim.uv.fs_realpath(vim.fn.tempname() .. '') or vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  root = vim.uv.fs_realpath(root) --[[@as string]]

  local dir = root

  if opts.java then
    local preview = '<build><plugins><plugin><configuration><enablePreview>true</enablePreview>'
      .. '</configuration></plugin></plugins></build>'
    local plugin = opts.preview and preview or ''

    vim.fn.writefile(
      { ('<project><properties><java.version>%s</java.version></properties>%s</project>'):format(opts.java, plugin) },
      root .. '/pom.xml'
    )
    dir = root .. '/src/main/java/com/example/shelf'
    vim.fn.mkdir(dir, 'p')
  end

  local path = dir .. '/' .. vim.fs.basename(case)

  vim.fn.writefile(vim.split(fixture.text('run/lens/' .. case), '\n', { plain = true }), path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  vim.bo.filetype = 'java'

  return server.ctx(vim.uri_from_bufnr(0)), --[[@as java-tools.server.Ctx]]
    root
end

return M
