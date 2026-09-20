-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.jpa')

local PROPERTIES = support.PROPERTIES
local open_at, project = support.open_at, support.project

describe('jpql console', function()
  local console = require('java-tools.tools.jpa.console')
  local hibernate = require('java-tools.tools.jpa.console.hibernate')
  local classpath = require('java-tools.tools.jpa.console.classpath')
  local jtrust = require('java-tools.core.trust')
  local messages, real_notify, real_trusted, real_run, real_resolve, sent

  before_each(function()
    messages = {}
    sent = {}
    real_notify, real_trusted = vim.notify, jtrust.trusted
    real_run, real_resolve = hibernate.run, classpath.resolve

    vim.notify = function(msg)
      table.insert(messages, msg)
    end

    -- The helper is only reached by the live run. Here it records what it was asked.
    hibernate.run = function(_, _, _, query, cb)
      table.insert(sent, query)
      cb {
        ok = true,
        ms = 4,
        results = { { columns = { { name = 'title', type = 'String' } }, rows = { { 'Dune' } }, more = false } },
        sql = { 'select b1_0.title from book b1_0 where b1_0.author=?' },
      }
    end

    classpath.resolve = function(_, _, cb)
      cb { all = { '/x/hibernate-core-7.jar' }, classes = { '/x/classes' } }
    end
  end)

  after_each(function()
    vim.notify, jtrust.trusted = real_notify, real_trusted
    hibernate.run, classpath.resolve = real_run, real_resolve
    vim.cmd('silent! %bwipeout!')
  end)

  ---Whether a message with this pattern arrives. Messages are scheduled, so it waits a moment.
  local function said(pattern)
    return vim.wait(500, function()
      for _, m in ipairs(messages) do
        if m:find(pattern) then
          return true
        end
      end

      return false
    end, 10)
  end

  ---The form float, once it is open.
  local function form_buf()
    vim.wait(2000, function()
      return vim.api.nvim_win_get_config(0).relative ~= ''
    end)

    return vim.api.nvim_get_current_buf()
  end

  local function press(buf, key)
    vim.fn.maparg(key, 'n', false, true).callback()
    vim.wait(50)
    assert.is_true(buf ~= nil)
  end

  describe('when it cannot run', function()
    it('says so when the project has no datasource', function()
      local _, repo = project(nil)
      console.run(open_at(repo, 'select b from Book'))

      assert.is_true(said('No datasource found'), vim.inspect(messages))
      assert.equals(0, #sent)
    end)

    it('runs nothing in a project that is not trusted', function()
      local _, repo = project(PROPERTIES)
      jtrust.trusted = function()
        return false
      end

      console.run(open_at(repo, 'select b from Book'))

      assert.is_true(said('not trusted'), vim.inspect(messages))
      assert.equals(0, #sent)
    end)

    it('does not connect to a host of the project nobody answered for', function()
      local _, repo = project('spring.datasource.url=jdbc:postgresql://db.example.com:5432/app')
      console.run(open_at(repo, 'select b from Book'))
      vim.wait(200)

      assert.is_true(said('was not allowed'), vim.inspect(messages))
      assert.equals(0, #sent)
    end)

    it('refuses a datasource URL that runs code', function()
      local _, repo = project("spring.datasource.url=jdbc:h2:file:./d;INIT=RUNSCRIPT FROM 'x.sql'")
      console.run(open_at(repo, 'select b from Book'))
      vim.wait(200)

      assert.is_true(said('INIT'), vim.inspect(messages))
      assert.equals(0, #sent)
    end)

    it('explains why an in-memory H2 cannot be read from outside the app', function()
      local _, repo = project('spring.datasource.url=jdbc:h2:mem:shelf')
      console.run(open_at(repo, 'select b from Book'))
      vim.wait(200)

      assert.is_true(said('in%-memory H2'), vim.inspect(messages))
      assert.equals(0, #sent)
    end)

    it('names the property a derived method misspells', function()
      local _, repo = project(PROPERTIES)
      console.run(open_at(repo, 'findByPublisher'))

      assert.is_true(said("No property 'publisher' on Book"), vim.inspect(messages))
      assert.equals(0, #sent)
    end)

    it('does not run a method that deletes', function()
      local _, repo = project(PROPERTIES)
      console.run(open_at(repo, 'deleteByAuthor'))

      assert.is_true(said('deletes data'), vim.inspect(messages))
      assert.equals(0, #sent)
    end)

    it('sends native SQL to the database console instead', function()
      local _, repo = project(PROPERTIES)
      console.run(open_at(repo, 'select * from book'))

      assert.is_true(said('native SQL'), vim.inspect(messages))
      assert.equals(0, #sent)
    end)

    it('wants the cursor on a query', function()
      local _, repo = project(PROPERTIES)
      console.run(open_at(repo, 'import java.util'))

      assert.is_true(said('Put the cursor'), vim.inspect(messages))
    end)

    it('shows the error Hibernate answers with in the grid', function()
      local _, repo = project(PROPERTIES)
      hibernate.run = function(_, _, _, _, cb)
        cb { ok = false, error = 'Schema-validation: missing table [book]' }
      end

      local buf = open_at(repo, 'order by b.title')
      console.run(buf)
      vim.wait(500, function()
        return vim.b[buf].java_tools_db_results ~= nil
      end)
      local grid = vim.b[buf].java_tools_db_results

      assert.is_truthy(grid)
      vim.wait(500, function()
        return table.concat(vim.api.nvim_buf_get_lines(grid, 0, -1, false), '\n'):find('missing table') ~= nil
      end)
      assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(grid, 0, -1, false), '\n'):find('missing table'))
    end)
  end)

  describe('parameters', function()
    it('keeps the form open and names what is missing', function()
      local _, repo = project(PROPERTIES)
      console.run(open_at(repo, 'select b from Book'))
      local form = form_buf()

      assert.same({ 'author (String) = ', 'since (int) = ' }, vim.api.nvim_buf_get_lines(form, 0, -1, false))

      vim.api.nvim_buf_set_lines(form, 0, 1, false, { 'author (String) = Frank Herbert' })
      press(form, '<CR>')

      assert.is_true(said('Missing a value for since'), vim.inspect(messages))
      assert.is_true(vim.api.nvim_buf_is_valid(form))
      assert.equals(0, #sent)
    end)

    it('binds the typed values with the types of the method, and remembers them', function()
      local _, repo = project(PROPERTIES)
      local buf = open_at(repo, 'select b from Book')
      console.run(buf)
      local form = form_buf()

      vim.api.nvim_buf_set_lines(form, 0, -1, false, { 'author (String) = Frank Herbert', 'since (int) = 1970' })
      press(form, '<CR>')
      vim.wait(1000, function()
        return #sent == 1
      end)

      assert.same({
        { name = 'author', type = 'String', value = 'Frank Herbert' },
        { name = 'since', type = 'int', value = '1970' },
      }, sent[1].params)

      vim.api.nvim_set_current_buf(buf)
      console.run(buf)
      local again = form_buf()

      assert.same(
        { 'author (String) = Frank Herbert', 'since (int) = 1970' },
        vim.api.nvim_buf_get_lines(again, 0, -1, false)
      )
      press(again, 'q')
    end)

    it('binds NULL for the word null', function()
      local params = require('java-tools.tools.jpa.console.params')
      local list = params.of_jpql('select b from Book b where b.title = :title')
      local bound = params.bindings(list, { [':title'] = 'null' })

      assert.equals(vim.NIL, bound[1].value)
    end)

    it('finds named and numbered parameters and skips string literals and casts', function()
      local params = require('java-tools.tools.jpa.console.params')
      local found = params.of_jpql("select b from Book b where b.a = :a and b.b = ':no' and b.c = ?2 and b.d = :a")

      assert.same(
        { ':a', '?2' },
        vim.tbl_map(function(p)
          return p.key
        end, found)
      )
    end)
  end)

  describe('a run', function()
    it('shows the rows in the database grid and the generated SQL beside them', function()
      local _, repo = project(PROPERTIES)
      local buf = open_at(repo, 'findByAuthorContainingAndYearGreaterThan')
      console.run(buf)
      local form = form_buf()

      assert.same({ 'author (String) = ', 'year (int) = ' }, vim.api.nvim_buf_get_lines(form, 0, -1, false))

      vim.api.nvim_buf_set_lines(form, 0, -1, false, { 'author (String) = Herbert', 'year (int) = 1960' })
      press(form, '<CR>')
      vim.wait(1000, function()
        return #sent == 1
      end)

      local jpql = "select e from Book e where e.author like concat('%', ?1, '%') and e.year > ?2"
      assert.equals(jpql, sent[1].jpql)

      local grid = vim.b[buf].java_tools_db_results
      local text = table.concat(vim.api.nvim_buf_get_lines(grid, 0, -1, false), '\n')
      assert.is_truthy(text:find('Dune', 1, true), text)

      local sql
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_get_name(b):find('jpa/sql', 1, true) then
          sql = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), '\n')
        end
      end

      assert.is_truthy(sql and sql:find('select b1_0.title', 1, true), tostring(sql))
    end)

    it('limits a Top method to its count', function()
      local derive = require('java-tools.tools.jpa.console.derive')
      local idx = require('java-tools.java.index')
      local root = project(PROPERTIES)
      local model = idx.model(root)
      local d = derive.jpql(model, model.entities.Book, 'findTop3ByAuthor')

      assert.equals(3, d.limit)
    end)
  end)
end)
