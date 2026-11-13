---Reads the files under spec/fixtures, so specs keep Java, XML, SQL and YAML sources in
---real files their editors can check, instead of in Lua strings.
local M = {}

local ROOT = 'spec/fixtures/'

---The bytes of a fixture file, final line break included.
---@param rel string Path under spec/fixtures.
---@return string
function M.raw(rel)
  local f = assert(io.open(ROOT .. rel, 'rb'), 'no fixture ' .. rel)
  local text = f:read('*a')
  f:close()

  return text
end

---The text of a fixture file, without its final line break.
---@param rel string Path under spec/fixtures.
---@return string
function M.text(rel)
  return (M.raw(rel):gsub('\n$', ''))
end

---The lines of a fixture file.
---@param rel string Path under spec/fixtures.
---@return string[]
function M.lines(rel)
  return vim.split(M.text(rel), '\n', { plain = true })
end

---Every file of a fixture folder by its path inside the folder, each read with `text`.
---@param rel string Folder under spec/fixtures.
---@return table<string, string>
function M.dir(rel)
  local files = {}

  for name, kind in vim.fs.dir(ROOT .. rel, { depth = 12 }) do
    if kind == 'file' then
      files[name] = M.text(rel .. '/' .. name)
    end
  end

  return files
end

---A fresh copy of a fixture folder in a temp directory, for specs that change files.
---@param rel string Folder under spec/fixtures.
---@return string root
function M.project(rel)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  vim.system({ 'cp', '-R', ROOT .. rel .. '/.', root }):wait()

  return root
end

return M
