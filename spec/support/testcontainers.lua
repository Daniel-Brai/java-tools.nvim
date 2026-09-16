-- Helpers for the Testcontainers specs: small Spring Boot projects, the checks of a source text,
-- and the messages shown while something runs.
local fixture = require('spec.support.fixture')
local idx = require('java-tools.java.index')
local inspect = require('java-tools.tools.testcontainers.inspect')
local scanner = require('java-tools.java.scanner')

local M = {}

local PACKAGE = 'com.shop'

---A test with one shared Postgres container.
M.PLAIN_TEST = fixture.raw('testcontainers/OrderIT.java')

---Writes a Spring Boot project that uses Testcontainers and returns its root.
---@param files table<string, string> Under src/test/java/com/shop.
---@param boot? string
---@param with_testcontainers? boolean
---@return string
function M.project(files, boot, with_testcontainers)
  local root = vim.fn.tempname()
  local pom = with_testcontainers == false and 'testcontainers/pom-plain.xml' or 'testcontainers/pom.xml'

  vim.fn.mkdir(root, 'p')
  vim.fn.writefile(vim.split(fixture.text(pom):gsub('@BOOT@', boot or '3.4.0'), '\n'), root .. '/pom.xml')

  for name, text in pairs(files) do
    local path = ('%s/src/test/java/%s/%s'):format(root, PACKAGE:gsub('%.', '/'), name)

    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(text, '\n'), path)
  end

  idx.wait(root, 10000)

  return root
end

---Problems of source text, for a Spring Boot that has `@ServiceConnection` or not.
---@param text string
---@param supported? boolean
---@return java-tools.tc.Problem[]
function M.check(text, supported)
  return inspect.check(text, scanner.scan(text), supported)
end

function M.codes(problems)
  return vim.tbl_map(function(p)
    return p.code
  end, problems)
end

function M.by_code(problems, code)
  for _, p in ipairs(problems) do
    if p.code == code then
      return p
    end
  end
end

---Messages shown while `fn` runs.
---@param fn fun()
---@return { msg: string, level: integer }[]
function M.messages(fn)
  local seen = {}
  local original = vim.notify

  vim.notify = function(msg, level)
    table.insert(seen, { msg = msg, level = level })
  end

  fn()
  vim.wait(500, function()
    return false
  end)
  vim.notify = original

  return seen
end

---`text` with every `from` replaced by `to`, plain text.
---@param text string
---@param from string
---@param to string
---@return string
function M.swap(text, from, to)
  return (text:gsub(vim.pesc(from), (to:gsub('%%', '%%%%'))))
end

return M
