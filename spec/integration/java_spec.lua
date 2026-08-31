-- Runs the plugin against a real jdtls and Spring Boot language server, on a copy of
-- spec/fixtures/shelf. jdtls takes a minute and a gigabyte to start, so this only runs
-- when asked: JAVA_TOOLS_INTEGRATION=1 busted spec/integration. It's skipped when jdtls
-- isn't installed, and the Spring checks are skipped when the Spring Boot server isn't.

-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local install = require('java-tools.core.install')

if os.getenv('JAVA_TOOLS_INTEGRATION') ~= '1' then
  describe('jdtls', function()
    pending('set JAVA_TOOLS_INTEGRATION=1 to run against a real jdtls', function() end)
  end)
  return
end

if not install.path('jdtls') then
  describe('jdtls', function()
    pending('jdtls is not installed, run :Java install', function() end)
  end)
  return
end

-- A small heap keeps the run light, and the fixture needs nothing bigger.
vim.g.java_tools = { jdtls = { jvm_args = { '-Xmx1g' } } }

local repo = vim.fn.getcwd()
vim.opt.rtp:prepend(repo)
vim.cmd('filetype plugin on')
vim.cmd('runtime plugin/java-tools.lua')

local root = vim.fn.tempname() .. '/shelf'
vim.fn.mkdir(vim.fs.dirname(root), 'p')
vim.system({ 'cp', '-r', repo .. '/spec/fixtures/shelf', root }):wait()

local function wait(ms, cond)
  return vim.wait(ms, cond, 100)
end

local function path(rel)
  return root .. '/src/' .. rel
end

local function open(rel)
  vim.cmd.edit(path(rel))
  return vim.api.nvim_get_current_buf()
end

local function at(row, col)
  vim.api.nvim_win_set_cursor(0, { row, col })
end

local function text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf or 0, 0, -1, false), '\n')
end

---Diagnostics jdtls reported in a buffer, as `row: message`.
local function errors(buf)
  local out = {}

  for _, d in ipairs(vim.diagnostic.get(buf, { severity = vim.diagnostic.severity.ERROR })) do
    table.insert(out, (d.lnum + 1) .. ': ' .. d.message)
  end

  return out
end

---Labels of the completion items every client offers at the cursor.
local function completion(buf)
  local params = vim.lsp.util.make_position_params(0, 'utf-16')
  local labels = {}

  for _, res in pairs(vim.lsp.buf_request_sync(buf, 'textDocument/completion', params, 10000) or {}) do
    local items = res.result and (res.result.items or res.result) or {}

    for _, item in ipairs(items) do
      table.insert(labels, item.label)
    end
  end

  return labels
end

---Markdown of every hover answer at the cursor, joined.
local function hover(buf)
  local params = vim.lsp.util.make_position_params(0, 'utf-16')
  local parts = {}

  for _, res in pairs(vim.lsp.buf_request_sync(buf, 'textDocument/hover', params, 10000) or {}) do
    local contents = res.result and res.result.contents

    if type(contents) == 'table' then
      table.insert(parts, contents.value or vim.inspect(contents))
    elseif contents then
      table.insert(parts, contents)
    end
  end

  return table.concat(parts, '\n')
end

describe('a Spring Boot project', function()
  local service

  setup(function()
    service = open('main/java/com/example/shelf/BookService.java')

    -- The first import downloads nothing here, the fixture's dependencies come from ~/.m2.
    assert.is_true(
      wait(240000, function()
        local jdtls = require('java-tools.core.jdtls')
        local client = jdtls.client(service)
        return client ~= nil and client.initialized and jdtls.status[client.root_dir] == 'ready'
      end),
      vim.inspect(require('java-tools.core.jdtls').status)
    )
  end)

  teardown(function()
    require('java-tools.core.jdtls').stop()
  end)

  it('attaches jdtls and the java-tools server, and says so in the status line', function()
    local names = vim.tbl_map(function(c)
      return c.name
    end, vim.lsp.get_clients { bufnr = service })

    assert.truthy(vim.list_contains(names, 'jdtls'), vim.inspect(names))
    assert.truthy(vim.list_contains(names, 'java-tools'), vim.inspect(names))
    assert.truthy(require('java-tools').statusline():find('Java', 1, true))
  end)

  it('builds the project without errors', function()
    assert.is_true(
      wait(60000, function()
        return #errors(service) == 0
      end),
      vim.inspect(errors(service))
    )
  end)

  it('reports a compile error as you write it, and clears it once fixed', function()
    at(17, 0)
    vim.api.nvim_buf_set_lines(service, 16, 16, false, { '        int broken = "text";' })
    vim.cmd('silent write')

    assert.is_true(wait(30000, function()
      return #errors(service) > 0
    end))

    vim.api.nvim_buf_set_lines(service, 16, 17, false, {})
    vim.cmd('silent write')

    assert.is_true(
      wait(30000, function()
        return #errors(service) == 0
      end),
      vim.inspect(errors(service))
    )
  end)

  it('jumps to a definition in the project', function()
    at(8, 18)
    vim.lsp.buf.definition()

    assert.is_true(
      wait(15000, function()
        return vim.api.nvim_buf_get_name(0):find('BookRepository.java', 1, true) ~= nil
      end),
      vim.api.nvim_buf_get_name(0)
    )

    vim.cmd('buffer ' .. service)
  end)

  it('opens a library class as source', function()
    at(19, 22)
    vim.lsp.buf.definition()

    assert.is_true(
      wait(30000, function()
        local name = vim.api.nvim_buf_get_name(0)
        return name:find('^jdt://') ~= nil or name:find('String', 1, true) ~= nil
      end),
      vim.api.nvim_buf_get_name(0)
    )
    assert.truthy(text():find('class String', 1, true), text():sub(1, 200))

    vim.cmd('buffer ' .. service)
  end)

  it('adds the import for a class as soon as you use it', function()
    at(16, 0)
    vim.api.nvim_buf_set_lines(service, 15, 15, false, { '    private final List<Book> shelf = new ArrayList<>();' })
    vim.api.nvim_exec_autocmds('InsertLeave', { buffer = service })

    assert.is_true(
      wait(30000, function()
        local t = text(service)
        return t:find('import java.util.List;', 1, true) ~= nil
          and t:find('import java.util.ArrayList;', 1, true) ~= nil
      end),
      text(service)
    )
  end)

  it('generates a builder for an entity without Lombok, and the code compiles', function()
    local book = open('main/java/com/example/shelf/Book.java')
    local ui = require('java-tools.core.ui')
    local checklist = stub(ui, 'checklist', function(items, _, _, _, cb)
      cb(items)
    end)

    at(8, 0)
    vim.cmd('Java generate builder')
    checklist:revert()

    assert.truthy(text(book):find('public static final class Builder', 1, true), text(book))
    vim.cmd('silent write')

    assert.is_true(
      wait(30000, function()
        return #errors(book) == 0
      end),
      vim.inspect(errors(book))
    )
  end)

  it('generates getters and setters for an entity without Lombok, and the code compiles', function()
    local book = open('main/java/com/example/shelf/Book.java')
    local ui = require('java-tools.core.ui')
    local pick = stub(ui, 'pick_many', function(items)
      return items
    end)

    at(14, 0)
    vim.cmd('Java generate accessors')

    assert.is_true(
      wait(30000, function()
        return text(book):find('public String getTitle()', 1, true) ~= nil
      end),
      text(book)
    )
    pick:revert()

    assert.truthy(text(book):find('public void setAuthor(String author)', 1, true), text(book))
    vim.cmd('silent write')

    assert.is_true(
      wait(30000, function()
        return #errors(book) == 0
      end),
      vim.inspect(errors(book))
    )
  end)

  it('completes entity attributes inside a JPQL query', function()
    local repo_buf = open('main/java/com/example/shelf/BookRepository.java')
    local line = vim.api.nvim_buf_get_lines(repo_buf, 7, 8, false)[1]
    at(8, line:find('b%.%"') + 1)

    local labels

    assert.is_true(
      wait(15000, function()
        labels = completion(repo_buf)
        return vim.list_contains(labels, 'title')
      end),
      vim.inspect(labels)
    )
    assert.truthy(vim.list_contains(labels, 'author'), vim.inspect(labels))
  end)

  it('runs a test class and reports the result', function()
    open('test/java/com/example/shelf/BookServiceTest.java')
    vim.cmd('Java test class')

    local runner = require('java-tools.tools.test.runner')

    assert.is_true(wait(120000, function()
      return runner.last ~= nil and runner.last.summary ~= nil
    end))
    assert.same({ passed = 1, failed = 0, skipped = 0 }, runner.last.summary)
  end)

  describe('with the Spring Boot server', function()
    if not install.path('spring_boot') then
      pending('the Spring Boot language server is not installed', function() end)
      return
    end

    local props

    setup(function()
      props = open('main/resources/application.properties')

      wait(120000, function()
        return #vim.lsp.get_clients { bufnr = props, name = 'spring-boot' } > 0
      end)
    end)

    it('explains a property and lists its values', function()
      at(3, 20)
      local doc

      assert.is_true(
        wait(60000, function()
          doc = hover(props)
          return doc:find('ddl', 1, true) ~= nil
        end),
        doc
      )
      assert.truthy(doc:find('create-drop', 1, true), doc)
    end)

    it('completes property names', function()
      vim.api.nvim_buf_set_lines(props, -1, -1, false, { 'spring.datasource.ur' })
      at(vim.api.nvim_buf_line_count(props), 20)

      local labels

      assert.is_true(
        wait(30000, function()
          labels = completion(props)
          return vim.iter(labels):any(function(l)
            return l:find('spring.datasource.url', 1, true) ~= nil
          end)
        end),
        vim.inspect(labels)
      )
    end)
  end)
end)
