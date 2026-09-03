local project = require('java-tools.core.project')
local util = require('java-tools.core.util')

local M = {}

---A file under spec/fixtures/analysis, final line break included.
---@param name string
---@return string
function M.fixture(name)
  return require('spec.support.fixture').raw('analysis/' .. name)
end

---A temporary project with these files, relative path to text.
---@param files table<string, string>
---@return string root
function M.make_project(files)
  local root = vim.fn.resolve(vim.fn.tempname())

  for rel, text in pairs(files) do
    util.write_file(vim.fs.joinpath(root, rel), text)
  end

  project.clear()

  return root
end

---Runs `fn` and gives back the messages it notified, scheduled ones included.
---@param fn fun()
---@return string[]
function M.notices(fn)
  local seen = {}
  local notify = vim.notify

  vim.notify = function(msg)
    table.insert(seen, msg)
  end

  local ok, err = pcall(fn)
  vim.wait(20, function()
    return false
  end)
  vim.notify = notify

  assert(ok, err)

  return seen
end

---@param list java-tools.analysis.Finding[]
---@return table<string, java-tools.analysis.Finding>
function M.by_code(list)
  local out = {}

  for _, f in ipairs(list) do
    out[f.code] = f
  end

  return out
end

---The Account source the reports and suppressions of the specs talk about.
M.ACCOUNT = require('spec.support.fixture').raw('analysis/Account.java')

return M
