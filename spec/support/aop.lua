-- Helpers for the Spring AOP specs: a small shop project from spec/fixtures/spring/aop, server
-- contexts of its files, and what the AOP tools find in them.
local fixture = require('spec.support.fixture')
local idx = require('java-tools.java.index')

local M = {}

local SOURCES = '/src/main/java/com/shop/'

---Copies the shop project, with the Spring Boot version in its pom, and adds files to it.
---@param files table<string, string> Extra sources by path under com/shop.
---@param boot? string
---@return string root
---@return fun(name: string): string at The path of a source.
function M.project(files, boot)
  local root = fixture.project('spring/aop/shop')
  local pom = root .. '/pom.xml'

  vim.fn.writefile(vim.split(fixture.text('spring/aop/shop/pom.xml'):gsub('@BOOT@', boot or '3.2.0'), '\n'), pom)

  for name, text in pairs(files) do
    local path = root .. SOURCES .. name

    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(text, '\n'), path)
  end

  idx.wait(root, 10000)

  return root, function(name)
    return root .. SOURCES .. name
  end
end

---The sources of a case under spec/fixtures/spring/aop/cases, by path under com/shop.
---@param name string
---@return table<string, string>
function M.case(name)
  local files = {}

  for path, text in pairs(fixture.dir('spring/aop/cases/' .. name)) do
    if path:match('%.java$') then
      files[path] = text
    end
  end

  return files
end

---A server context for a file, with the cursor at `|` when the text has one.
---@param path string
---@param cursor_text? string
---@return java-tools.server.Ctx
function M.ctx_of(path, cursor_text)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = 'java'
  local position

  if cursor_text then
    local lines = vim.split(cursor_text, '\n')

    for row, line in ipairs(lines) do
      local col = line:find('|', 1, true)

      if col then
        lines[row] = line:gsub('|', '', 1)
        position = { line = row - 1, character = col - 1 }
      end
    end

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  end

  local ctx = require('java-tools.core.server').ctx(vim.uri_from_bufnr(buf), position)
  idx.wait(ctx.root, 10000)
  idx.update(path)

  return ctx
end

---@param list { message: string }[]
---@return string[]
function M.messages(list)
  return vim.tbl_map(function(d)
    return d.message
  end, list)
end

---Whether a message of the list has the text.
---@param list { message: string }[]
---@param text string
---@return boolean
function M.has(list, text)
  for _, m in ipairs(M.messages(list)) do
    if m:find(text, 1, true) then
      return true
    end
  end

  return false
end

---The problems the AOP tools find in a file.
---@param path string
---@return table[]
function M.problems(path)
  local ctx = M.ctx_of(path)
  local env = require('java-tools.tools.spring.aop.env').of(ctx)
  local found = require('java-tools.tools.spring.aop.inspect').expressions(env)
  vim.list_extend(found, require('java-tools.tools.spring.aop.advice').problems(env))

  return found
end

---The methods an advice matches, as `Type.method`, with `?` for a possible match.
---@param root string
---@param class string The aspect.
---@param method_name string The advice method.
---@return string[]? names
---@return table? result
function M.matched(root, class, method_name)
  local model = idx.model(root)
  local facts = require('java-tools.tools.spring.aop.facts').of(model)
  local match = require('java-tools.tools.spring.aop.match')
  local names = {}

  for _, advice in ipairs(facts.advices) do
    if advice.method.name == method_name and advice.entry.type.name == class then
      local result = match.run(model, advice)

      for _, hit in ipairs(result.hits) do
        table.insert(names, hit.jp.entry.type.name .. '.' .. hit.jp.method.name .. (hit.maybe and '?' or ''))
      end

      table.sort(names)

      return names, result
    end
  end
end

return M
