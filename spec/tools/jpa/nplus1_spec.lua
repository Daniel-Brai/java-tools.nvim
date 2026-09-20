local support = require('spec.support.jpa')

local PROPERTIES = support.PROPERTIES
local project = support.project

describe('jpql console', function()
  describe('N+1 detection', function()
    local nplus1 = require('java-tools.tools.jpa.console.nplus1')

    local function line(thread, level, logger, msg)
      return ('10:00:00.100 [%s] %s %s : %s'):format(thread, level, logger, msg)
    end

    local CHILDREN = 'select b1_0.id from book b1_0 where b1_0.shelf_id=?'

    local function log(shelves)
      local out = {
        line('exec-1', 'DEBUG', 'o.s.web.servlet.DispatcherServlet', 'GET "/shelves", parameters={}'),
        line('exec-1', 'DEBUG', 'org.hibernate.SQL', 'select s1_0.id,s1_0.name from shelf s1_0'),
      }

      for id = 1, shelves do
        table.insert(out, line('exec-1', 'INFO', 'app.ShelfController', 'counting the books of shelf-' .. id))
        table.insert(out, line('exec-1', 'DEBUG', 'org.hibernate.SQL', CHILDREN))
      end

      table.insert(out, line('exec-1', 'DEBUG', 'o.s.web.servlet.DispatcherServlet', 'Completed 200 OK'))

      return out
    end

    it('flags a select that repeats by id within one request', function()
      local root = project(PROPERTIES)
      local model = require('java-tools.java.index').model(root)
      local requests = nplus1.analyze(log(4), model)

      assert.equals(1, #requests)
      assert.equals('GET /shelves', requests[1].label)
      assert.equals(5, #requests[1].statements)

      local f = requests[1].findings[1]
      assert.equals(4, f.count)
      assert.equals('shelf_id', f.column)
      assert.equals('Book', f.entity)
      assert.equals('app.ShelfController', f.place)
    end)

    it('does not flag a select that repeats less than the threshold', function()
      assert.same({}, nplus1.analyze(log(2))[1].findings)
    end)

    it('does not flag repeats that are not looked up by id', function()
      local out = {
        line('t', 'DEBUG', 'o.s.web.servlet.DispatcherServlet', 'GET "/a", parameters={}'),
      }

      for _ = 1, 5 do
        table.insert(out, line('t', 'DEBUG', 'org.hibernate.SQL', 'select 1 from book where title=?'))
      end

      assert.same({}, nplus1.analyze(out)[1].findings)
    end)

    it('treats statements that differ only by the literal id as the same', function()
      local out = { line('t', 'DEBUG', 'o.s.web.servlet.DispatcherServlet', 'GET "/a", parameters={}') }

      for id = 1, 3 do
        table.insert(out, line('t', 'DEBUG', 'org.hibernate.SQL', 'select * from book where shelf_id = ' .. id))
      end

      assert.equals(3, nplus1.analyze(out)[1].findings[1].count)
    end)

    it('keeps two requests on different threads apart', function()
      local out = log(4)
      table.insert(out, 3, line('exec-2', 'DEBUG', 'o.s.web.servlet.DispatcherServlet', 'GET "/other", parameters={}'))
      table.insert(out, 4, line('exec-2', 'DEBUG', 'org.hibernate.SQL', 'select 1 from shelf'))
      local requests = nplus1.analyze(out)

      assert.equals(2, #requests)
      assert.equals(1, #requests[2].statements)
    end)

    it('turns the logging on through the environment of the run only', function()
      local env = require('java-tools.tools.jpa.console.sqllog').env('/tmp/x.log')
      local json = vim.json.decode(env.SPRING_APPLICATION_JSON)

      assert.equals('DEBUG', json.logging.level['org.hibernate.SQL'])
      assert.equals('/tmp/x.log', json.logging.file.name)
      assert.same({ 'SPRING_APPLICATION_JSON' }, vim.tbl_keys(env))
    end)
  end)
end)
