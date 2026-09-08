-- Helpers for the MapStruct specs: small indexed projects, the tool's answers for a file,
-- fixes applied to a buffer, and javac with MapStruct's processor to compare against.
local context = require('java-tools.core.server.context')
local idx = require('java-tools.java.index')
local provider = require('java-tools.tools.mapstruct.provider')
local fixture = require('spec.support.fixture')

local M = {}

M.POM = fixture.text('mapstruct/pom.xml')

M.EVERYWHERE = { start = { line = 0, character = 0 }, ['end'] = { line = 999, character = 0 } }

local SOURCES = '/src/main/java/com/shop/'

---Writes a small project and returns its root.
---@param files table<string, string> Java sources by file name.
---@param pom? string Text of the pom, MapStruct and Lombok by default.
---@return string
function M.project(files, pom)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  vim.fn.writefile(vim.split(pom or M.POM, '\n'), root .. '/pom.xml')

  for name, text in pairs(files) do
    local path = root .. SOURCES .. name
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(text, '\n'), path)
  end

  idx.wait(root, 10000)

  return root
end

---The Java sources of a mapper case, a folder of spec/fixtures/mapstruct/mappers, with the person
---classes of spec/fixtures/mapstruct/person and the sources of any more folders given.
---@param case string
---@param ... string Other folders under spec/fixtures/mapstruct, taking the place of same named files.
---@return table<string, string>
function M.case_files(case, ...)
  local files = fixture.dir('mapstruct/person')
  local folders = { ... }

  folders[#folders + 1] = 'mapstruct/mappers/' .. case

  for _, folder in ipairs(folders) do
    for name, text in pairs(fixture.dir(folder)) do
      if name:match('%.java$') then
        files[name] = text
      end
    end
  end

  return files
end

---A project of a mapper case, see `case_files`.
---@param case string
---@param ... string
---@return string
function M.with_mapper(case, ...)
  return M.project(M.case_files(case, ...))
end

---The diagnostics of the PersonMapper of a mapper case, see `case_files`.
---@param case string
---@param ... string
---@return lsp.Diagnostic[]
function M.mapper_diagnostics(case, ...)
  return M.diagnostics(M.with_mapper(case, ...), 'PersonMapper.java')
end

---@param root string
---@param name string
---@return string
function M.path(root, name)
  return root .. SOURCES .. name
end

---The server context of a file as it is on disk, at an optional 0-based position.
---@param root string
---@param name string
---@param row? integer
---@param col? integer
---@return java-tools.server.Ctx
function M.open(root, name, row, col)
  local path = M.path(root, name)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.fn.readfile(path))
  vim.bo[buf].filetype = 'java'
  idx.update(path)

  return context.of(vim.uri_from_fname(path), row and { line = row, character = col } or nil)
end

---@param root string
---@param name string
---@return lsp.Diagnostic[]
function M.diagnostics(root, name)
  return provider.diagnostics(M.open(root, name)) or {}
end

---@param root string
---@param name string
---@return lsp.CodeAction[]
function M.actions(root, name)
  return provider.code_actions(M.open(root, name), M.EVERYWHERE) or {}
end

---@param list { message: string }[]
---@return string[]
function M.messages(list)
  return vim.tbl_map(function(d)
    return d.message
  end, list)
end

---The first action whose title starts with `start`.
---@param list lsp.CodeAction[]
---@param start string
---@return lsp.CodeAction|nil
function M.titled(list, start)
  for _, a in ipairs(list) do
    if vim.startswith(a.title, start) then
      return a
    end
  end
end

---Applies edits to the buffer of a file and returns its new text.
---@param root string
---@param name string
---@param edits lsp.TextEdit[]
---@return string
function M.edit(root, name, edits)
  local buf = vim.fn.bufnr(M.path(root, name))
  vim.lsp.util.apply_text_edits(edits, buf, 'utf-16')

  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
end

---Applies the edit of a code action to the buffer of a file and returns its new text.
---@param root string
---@param name string
---@param action lsp.CodeAction
---@return string
function M.apply(root, name, action)
  return M.edit(root, name, action.edit.changes[vim.uri_from_fname(M.path(root, name))])
end

---Replaces the text of a file on disk.
---@param root string
---@param name string
---@param text string
function M.write(root, name, text)
  vim.fn.writefile(vim.split(text, '\n'), M.path(root, name))
end

local REPO = vim.fn.expand('~/.m2/repository/org/mapstruct/')

---The newest MapStruct jars in the local Maven repository, or nil when they are not there.
---@return { api: string, processor: string }|nil
function M.jars()
  local found = vim.tbl_filter(function(path)
    return not path:find('sources', 1, true)
  end, vim.fn.glob(REPO .. 'mapstruct-processor/*/mapstruct-processor-*.jar', false, true))

  local processor = found[#found]
  local version = processor and processor:match('mapstruct%-processor%-(.-)%.jar$')
  local api = version and ('%smapstruct/%s/mapstruct-%s.jar'):format(REPO, version, version)

  return api and vim.uv.fs_stat(api) and { api = api, processor = processor } or nil
end

---Every `javac` the machine has: the one on the path, and those SDKMAN installed.
---@return string[]
function M.javacs()
  local out = {}

  local installed = vim.fn.glob('~/.sdkman/candidates/java/*/bin/javac', false, true)
  local found = vim.list_extend({ vim.fn.exepath('javac') }, installed)

  for _, path in ipairs(found) do
    if path ~= '' and vim.uv.fs_stat(path) then
      out[#out + 1] = path
    end
  end

  return out
end

---@class java-tools.spec.JavacMessage
---@field file string
---@field line integer 1-based
---@field kind 'error'|'warning'
---@field message string

---Compiles every source of a project with javac, and returns what it reported.
---@param root string
---@param opts { javac?: string, release?: integer, processor?: boolean }
---@return java-tools.spec.JavacMessage[] messages, integer code
function M.compile(root, opts)
  local jars = assert(M.jars(), 'MapStruct jars are not in ~/.m2')
  local out = root .. '/out'
  vim.fn.mkdir(out, 'p')

  local java_files = vim.fn.glob(root .. '/src/**/*.java', false, true)
  local cmd = { opts.javac or 'javac', '-d', out, '-cp', jars.api }

  if opts.release then
    vim.list_extend(cmd, { '--release', tostring(opts.release) })
  end

  vim.list_extend(cmd, opts.processor and { '-processorpath', jars.processor } or { '-proc:none' })
  vim.list_extend(cmd, java_files)

  local done = vim.system(cmd, { text = true }):wait(120000)
  local found = {}

  for file, line, kind, message in (done.stderr or ''):gmatch('([^\n]-%.java):(%d+): (%a+): ([^\n]*)') do
    found[#found + 1] = { file = vim.fs.basename(file), line = tonumber(line), kind = kind, message = message }
  end

  return found, done.code
end

return M
