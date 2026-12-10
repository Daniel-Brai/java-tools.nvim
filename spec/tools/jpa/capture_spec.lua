-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local fixture = require('spec.support.fixture')

local FIXTURES = 'jpa/capture/'

---Messages as the helper sends them, from a fixture of JSON lines.
---@param name string
---@return table[]
local function messages(name)
  return vim.tbl_map(function(line)
    return vim.json.decode(line, { luanil = { object = true, array = true } })
  end, fixture.lines(FIXTURES .. name))
end

describe('capture', function()
  describe('hook', function()
    local hook = require('java-tools.tools.jpa.capture.hook')

    it('refuses a class without the method it hooks', function()
      local line, err = hook.parse(fixture.text(FIXTURES .. 'javap-no-method.txt'))

      assert.is_nil(line)
      assert.matches('no acquireConnectionIfNeeded', err)
    end)

    it('refuses a method that stores its connection some other way', function()
      local line, err = hook.parse(fixture.text(FIXTURES .. 'javap-no-store.txt'))

      assert.is_nil(line)
      assert.matches('does not know', err)
    end)

    it('finds the line after the connection is stored, in every Hibernate from 5.6 to 7.4', function()
      local expected = {
        ['5.6.15.Final'] = 114,
        ['6.5.3.Final'] = 132,
        ['6.6.53.Final'] = 132,
        ['7.2.19.Final'] = 88,
        ['7.4.15.Final'] = 88,
      }

      for version, want in pairs(expected) do
        assert.equals(want, hook.parse(fixture.text(FIXTURES .. 'javap-' .. version .. '.txt')), version)
      end
    end)

    it('picks hibernate-core among the jars', function()
      assert.is_nil(hook.jar { '/m2/hibernate-commons-annotations-7.0.3.jar', '/m2/jakarta.persistence-api.jar' })
      assert.equals(
        '/m2/hibernate-core-6.6.53.Final.jar',
        hook.jar { '/m2/hibernate-commons-annotations-7.0.3.jar', '/m2/hibernate-core-6.6.53.Final.jar' }
      )
    end)

    it('writes a placeholder source with a statement on the hooked line', function()
      local lines = vim.fn.readfile(hook.stub(88))

      assert.equals(
        'package org.hibernate.resource.jdbc.internal; class LogicalConnectionManagedImpl { void hook() {',
        lines[1]
      )
      assert.equals('hook();', lines[88])
      assert.equals(90, #lines)
    end)
  end)

  describe('store', function()
    local store = require('java-tools.tools.jpa.capture.store')

    it('does not flag a select that runs twice', function()
      local st = store.new()
      local msgs = messages('twice.jsonl')
      store.add(st, msgs)

      assert.equals(0, st.nplus1)
      assert.is_false(store.is_nplus1(st.records[2]))
    end)

    it('does not flag the same select across transactions', function()
      local st = store.new()
      store.add(st, messages('across-transactions.jsonl'))

      assert.equals(0, st.nplus1)
    end)

    it('flags a select that runs a third time in one transaction, the first two with it', function()
      local st = store.new()
      local msgs = messages('nplus1.jsonl')
      local _, _, flagged = store.add(st, vim.list_slice(msgs, 1, 3))

      assert.same({}, flagged)

      _, _, flagged = store.add(st, vim.list_slice(msgs, 4))

      assert.equals(1, st.nplus1)
      assert.same(
        { 2, 3 },
        vim.tbl_map(function(r)
          return r.n
        end, flagged)
      )
      assert.is_true(store.is_nplus1(st.records[4]))
      assert.is_false(store.is_nplus1(st.records[1]))
      assert.equals('commit', st.records[4].end_tx)
    end)

    it('keeps the newest statements up to its cap', function()
      local cap = store.CAP
      store.CAP = 3
      local st = store.new()
      local _, removed = store.add(st, messages('nplus1.jsonl'))
      store.CAP = cap

      assert.equals(1, removed)

      local numbers = {}

      for _, r in store.each(st) do
        numbers[#numbers + 1] = r.n
      end

      assert.same({ 2, 3, 4 }, numbers)

      local newer = {}

      for _, r in store.since(st, 3) do
        newer[#newer + 1] = r.n
      end

      assert.same({ 4 }, newer)
    end)

    it('names the nearest place of the project with a line', function()
      local st = store.new()
      store.add(st, messages('nplus1.jsonl'))

      assert.equals('LoanView.of:10', store.place(st.records[2]))
      assert.is_nil(store.place(st.records[1]))
    end)
  end)

  describe('server', function()
    local server = require('java-tools.tools.jpa.capture.server')

    ---Connects to a server and sends raw bytes, then waits for the loop to settle.
    local function send(port, chunks)
      local client = vim.uv.new_tcp()
      local done = false

      client:connect('127.0.0.1', port, function()
        for _, c in ipairs(chunks) do
          client:write(c)
        end

        done = true
      end)

      vim.wait(2000, function()
        return done
      end, 10)
      vim.wait(200)

      return client
    end

    it('closes a connection whose first line is not its token', function()
      local got, closed = {}, false
      local s = assert(server.listen(function(msgs)
        vim.list_extend(got, msgs)
      end, function()
        closed = true
      end))
      local client = send(s.port, { 'guess\n{"t":"stmt"}\n' })

      assert.is_true(vim.wait(2000, function()
        return closed
      end, 10))
      assert.same({}, got)
      client:close()
    end)

    it('closes a connection that sends a long line before its token', function()
      local closed = false
      local s = assert(server.listen(function() end, function()
        closed = true
      end))
      local client = send(s.port, { string.rep('x', 4096) })

      assert.is_true(vim.wait(2000, function()
        return closed
      end, 10))
      client:close()
    end)

    it('decodes lines that arrive split across reads, after its token', function()
      local got = {}
      local s = assert(server.listen(function(msgs)
        vim.list_extend(got, msgs)
      end, function() end))
      local client = send(s.port, { s.token .. '\n{"t":"stmt","n', '":1}\n{"t":"tx"}', '\nnot json\n' })

      assert.is_true(vim.wait(2000, function()
        return #got == 2
      end, 10))
      assert.same({ { t = 'stmt', n = 1 }, { t = 'tx' } }, got)
      client:close()
      s.close()
    end)
  end)

  describe('the helper inside an application', function()
    local L = require('spec.support.logging')

    ---Runs the harness in one mode, answering it like Neovim does, and returns what it printed
    ---and the messages it sent.
    local function run(mode, token_override)
      local h2 = L.jar('com.h2database', 'h2', '2.2.224')

      if not h2 then
        return pending('com.h2database:h2:2.2.224 is not in ~/.m2')
      end

      local dir, err = nil, nil
      require('java-tools.tools.jpa.capture.build').classes(function(d, e)
        dir, err = d, e or false
      end)
      assert.is_true(vim.wait(60000, function()
        return err ~= nil or dir ~= nil
      end, 50))
      assert.is_not_nil(dir, err)

      local java = assert(require('java-tools.core.runtimes').server_java())
      local javac = vim.fs.joinpath(vim.fs.dirname(java), 'javac')
      local out = vim.fn.tempname()
      local compiled = vim
        .system({
          javac,
          '--release',
          '11',
          '-nowarn',
          '-cp',
          dir .. ':' .. h2,
          '-d',
          out,
          'spec/fixtures/' .. FIXTURES .. 'Harness.java',
        }, { text = true })
        :wait()
      assert.equals(0, compiled.code, compiled.stderr)

      local got, closed = {}, false
      local s = assert(require('java-tools.tools.jpa.capture.server').listen(function(msgs)
        vim.list_extend(got, msgs)
      end, function()
        closed = true
      end))

      local printed = ''
      local address = ('%d:%s:Harness'):format(s.port, token_override or s.token)
      local proc = vim.system({ java, '-cp', table.concat({ out, dir, h2 }, ':'), 'Harness', mode, address }, {
        text = true,
        stdout = function(_, data)
          printed = printed .. (data or '')
        end,
      })

      assert.is_true(
        vim.wait(30000, function()
          return printed:find('ran') ~= nil or closed
        end, 20),
        printed
      )
      vim.wait(30000, function()
        return closed or #got >= 12
      end, 20)
      s.send('stop')
      vim.wait(500)
      s.close()
      proc:wait(30000)

      return printed, got
    end

    it('puts the provider back after a capture Neovim refused', function()
      local printed, got = run('datasource', 'not-the-token')

      if not printed then
        return
      end

      assert.same({}, got)
      assert.matches('restored true', printed)
    end)

    it('records statements through the DataSource of the provider and puts it back', function()
      local printed, got = run('datasource')

      if not printed then
        return
      end

      assert.matches('java%-tools%-capture installed', printed)
      assert.matches('restored true', printed)

      local hello = got[1]
      assert.equals('hello', hello.t)
      assert.equals('datasource', hello.wrapped)
      assert.equals('H2', hello.product)

      local stmts = vim.tbl_filter(function(m)
        return m.t == 'stmt'
      end, got)
      local insert = stmts[2]
      assert.equals('insert into book values (?, ?, ?, ?, ?)', insert.sql)
      assert.same(
        { { 'n', '1' }, { 's', "It's here" }, { 'n', '12.50' }, { 'ts', '2026-12-10T09:30' }, { 'z' } },
        insert.values
      )
      assert.equals(1, insert.rows)
      assert.equals('Harness|run|150', insert.frames[1])

      local selects = vim.tbl_filter(function(m)
        return m.sql == 'select title from book where id = ?'
      end, stmts)
      assert.same(
        { '1', '2', '3' },
        vim.tbl_map(function(m)
          return m.values[1][2]
        end, selects)
      )

      local batch = stmts[6]
      assert.equals('executeBatch', batch.kind)
      assert.equals(3, batch.batched)
      assert.same({ 'n', '4' }, batch.batch[3][1])
      assert.same({ 'x', 'cafe' }, batch.batch[3][3])

      local failed = stmts[7]
      assert.equals('select nope from book', failed.sql)
      assert.matches('NOPE', failed.error)

      assert.matches('batch 2', printed)

      local plain = stmts[8]
      assert.equals('-- a batch of statements', plain.sql)
      assert.equals(2, plain.batched)

      local ends = vim.tbl_map(
        function(m)
          return m.kind
        end,
        vim.tbl_filter(function(m)
          return m.t == 'tx'
        end, got)
      )
      assert.same({ 'commit', 'rollback', 'commit' }, ends)
    end)

    it('records through the provider when it has no DataSource, and puts it back', function()
      local printed, got = run('provider')

      if not printed then
        return
      end

      assert.matches('restored true', printed)
      assert.equals('provider', got[1].wrapped)
      assert.is_true(#vim.tbl_filter(function(m)
        return m.t == 'stmt'
      end, got) >= 7)
    end)
  end)

  it('loads nothing until it is used', function()
    local probe = table.concat({
      "vim.opt.rtp:prepend('.')",
      "require('java-tools.tools.jpa')",
      'local found = {}',
      'for name in pairs(package.loaded) do',
      "  if name:find('capture', 1, true) or name:find('dialect', 1, true) then found[#found + 1] = name end",
      'end',
      "io.write(table.concat(found, ','))",
    }, '\n')
    local res = vim
      .system({ vim.v.progpath, '--headless', '-u', 'NONE', '-l', '-' }, { stdin = probe, text = true })
      :wait()

    assert.equals(0, res.code, res.stderr)
    assert.equals('', vim.trim(res.stdout or '') .. vim.trim(res.stderr or ''))
  end)
end)
