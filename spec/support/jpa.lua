-- Helpers for the JPA console specs: the shelf project from spec/fixtures/jpa/shelf with a
-- datasource of the spec's choosing, and a buffer opened with the cursor on a query.
local fixture = require('spec.support.fixture')
local util = require('java-tools.core.util')

local M = {}

---Datasource properties of a local H2 file.
M.PROPERTIES = fixture.raw('jpa/application.properties')

---A copy of the shelf project with these properties. Returns its root and the repository path.
---@param properties? string The application.properties, none by default.
---@return string root
---@return string repository
function M.project(properties)
  local root = vim.fn.resolve(fixture.project('jpa/shelf'))

  if properties then
    vim.fn.mkdir(root .. '/src/main/resources', 'p')
    util.write_file(root .. '/src/main/resources/application.properties', properties)
  end

  require('java-tools.java.index').wait(root)

  return root, root .. '/src/main/java/app/BookRepository.java'
end

---Opens a file with the cursor on the first line containing `text`.
---@param path string
---@param text string
---@return integer buf
function M.open_at(path, text)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)

  for i, line in ipairs(lines) do
    local col = line:find(text, 1, true)

    if col then
      vim.api.nvim_win_set_cursor(0, { i, col - 1 })
      return vim.api.nvim_get_current_buf()
    end
  end

  error('no line with ' .. text)
end

return M
