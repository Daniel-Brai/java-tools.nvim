-- Helpers for the specs of the logging tool: a project made from a pom fixture, a Java buffer in it,
-- the fixes of the server applied to it, and javac and java over the jars of ~/.m2.
local fixture = require('spec.support.fixture')

local M = {}

local M2 = vim.fn.expand('~/.m2/repository')

M.WHOLE = { start = { line = 0, character = 0 }, ['end'] = { line = 10000, character = 0 } }

---The lines of a text for `writefile`, which adds the last line break itself.
---@param text string
---@return string[]
local function lines_of(text)
  local lines = vim.split(text, '\n', { plain = true })

  if lines[#lines] == '' then
    table.remove(lines)
  end

  return lines
end

---A project folder with the pom fixture `poms/<pom>.xml` and the files given by their path.
---@param pom string
---@param files? table<string, string>
---@param change? fun(pom: string): string Changes the text of the pom, to try another version.
---@return string root
function M.project(pom, files, change)
  local root = vim.fn.tempname()

  vim.fn.mkdir(root .. '/src/main/java', 'p')
  vim.fn.mkdir(root .. '/src/main/resources', 'p')

  local text = fixture.text('logging/poms/' .. pom .. '.xml')

  vim.fn.writefile(lines_of(change and change(text) or text), root .. '/pom.xml')

  for name, content in pairs(files or {}) do
    vim.fn.mkdir(vim.fs.dirname(root .. '/' .. name), 'p')
    vim.fn.writefile(lines_of(content), root .. '/' .. name)
  end

  return root
end

---A project with a class in `com.shop`, opened as the current buffer, the way the actions find their root.
---@param pom string
---@param files? table<string, string>
---@param change? fun(pom: string): string
---@return string root
function M.in_project(pom, files, change)
  local root = M.project(pom, files, change)
  local path = root .. '/src/main/java/com/shop/App.java'

  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  vim.fn.writefile({ 'package com.shop;', '', 'public class App {', '}' }, path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  vim.bo.filetype = 'java'

  return root
end

---Runs `fn` and gives what it told the user, in one string.
---@param fn fun()
---@return string
function M.notices(fn)
  local real, seen = vim.notify, {}

  vim.notify = function(msg)
    seen[#seen + 1] = msg
  end

  fn()
  vim.wait(30)
  vim.notify = real

  return table.concat(seen, '\n')
end

---The text of a file of a project, nil when it is not there.
---@param root string
---@param rel string
---@return string|nil
function M.read(root, rel)
  local f = io.open(root .. '/' .. rel, 'rb')
  local text = f and f:read('*a')

  if f then
    f:close()
  end

  return text
end

---Opens a Java source of the project in a buffer, and gives the context the server would.
---@param root string
---@param text string
---@param name? string Path under the sources, `com/shop/Sample.java` by default.
---@return integer buf, java-tools.server.Ctx ctx
function M.open(root, text, name)
  local path = ('%s/src/main/java/%s'):format(root, name or 'com/shop/Sample.java')

  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  vim.fn.writefile(vim.split(text, '\n'), path)

  local buf = vim.fn.bufadd(path)

  vim.fn.bufload(buf)
  vim.bo[buf].filetype = 'java'

  return buf, require('java-tools.core.server.context').of(vim.uri_from_bufnr(buf))
end

---The text of a buffer after a workspace edit.
---@param buf integer
---@param edit lsp.WorkspaceEdit
---@return string
function M.applied(buf, edit)
  vim.lsp.util.apply_workspace_edit(edit, 'utf-16')

  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
end

---The source after "fix the logging of this file", nil when there is nothing to fix.
---@param pom string
---@param text string
---@return string|nil
function M.fixed(pom, text)
  local buf, ctx = M.open(M.project(pom), text)
  local fix = require('java-tools.tools.logging.check').fix_all(ctx)

  return fix and M.applied(buf, fix.edit) or nil
end

---The source after every quick fix of the buffer, all taken from the one text.
---@param pom string
---@param text string
---@return string
function M.quick_fixed(pom, text)
  local buf, ctx = M.open(M.project(pom), text)
  local edits = {}

  for _, action in ipairs(require('java-tools.tools.logging.check').code_actions(ctx, M.WHOLE)) do
    if action.kind == 'quickfix' then
      vim.list_extend(edits, action.edit.changes[vim.uri_from_bufnr(buf)])
    end
  end

  vim.lsp.util.apply_text_edits(edits, buf, 'utf-16')

  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
end

---A build file text after line edits, the last row first as the build tools apply them.
---@param text string
---@param edits java-tools.pom.Edit[]
---@return string
function M.edited(text, edits)
  local pom = require('java-tools.tools.maven.pom')
  local lines = vim.split(text, '\n', { plain = true })

  table.sort(edits, function(a, b)
    return a.row > b.row
  end)

  for _, e in ipairs(edits) do
    lines = pom.apply(lines, e)
  end

  return table.concat(lines, '\n')
end

---The path of a jar in the local Maven repository, nil when it is not cached.
---@param group string
---@param artifact string
---@param version string
---@return string|nil
function M.jar(group, artifact, version)
  local path = ('%s/%s/%s/%s/%s-%s.jar'):format(M2, group:gsub('%.', '/'), artifact, version, artifact, version)

  return vim.uv.fs_stat(path) and path or nil
end

---The class path of jars, nil when one of them is missing.
---@param coordinates string[] `group:artifact:version`
---@return string|nil
function M.classpath(coordinates)
  local jars = {}

  for _, c in ipairs(coordinates) do
    local group, artifact, version = c:match('^([^:]+):([^:]+):([^:]+)$')
    local jar = M.jar(group, artifact, version)

    if not jar then
      return nil
    end

    jars[#jars + 1] = jar
  end

  return table.concat(jars, ':')
end

---Jars a Spring Boot 3 class compiles against.
M.BOOT3 = {
  'org.slf4j:slf4j-api:2.0.17',
  'jakarta.servlet:jakarta.servlet-api:6.0.0',
  'org.springframework:spring-web:6.2.7',
  'org.springframework:spring-core:6.2.7',
  'org.springframework:spring-context:6.2.7',
  'org.springframework:spring-beans:6.2.7',
  'org.springframework:spring-jcl:6.2.7',
  'io.projectreactor:reactor-core:3.7.6',
  'org.reactivestreams:reactive-streams:1.0.4',
}

---Jars a Spring Boot 2 class compiles against.
M.BOOT2 = {
  'org.slf4j:slf4j-api:1.7.36',
  'jakarta.servlet:jakarta.servlet-api:4.0.4',
  'org.springframework:spring-web:5.3.31',
  'org.springframework:spring-core:5.3.31',
  'org.springframework:spring-context:5.3.31',
  'org.springframework:spring-beans:5.3.31',
  'org.springframework:spring-jcl:5.3.31',
}

---Compiles Java sources with javac on a class path.
---@param sources table<string, string> Source by its path under the root, like `com/shop/A.java`.
---@param classpath string
---@param release integer
---@param extra? string[] More javac arguments, like `-processorpath`.
---@return boolean ok, string errors, string dir
function M.javac(sources, classpath, release, extra)
  local dir = vim.fn.tempname()
  local paths = {}

  for name, text in pairs(sources) do
    local path = dir .. '/src/' .. name

    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(text, '\n'), path)
    paths[#paths + 1] = path
  end

  local cmd = { 'javac', '-J-Xmx256m', '--release', tostring(release), '-cp', classpath, '-d', dir .. '/out' }
  local done = vim.system(vim.list_extend(vim.list_extend(cmd, extra or {}), paths), { text = true }):wait()

  return done.code == 0, done.stderr or '', dir .. '/out'
end

return M
