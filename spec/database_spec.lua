local props = require('java-tools.tools.database.props')
local sources = require('java-tools.tools.database.sources')
local sql = require('java-tools.tools.database.sql')
local grid = require('java-tools.tools.database.grid')
local resp = require('java-tools.tools.database.resp')

describe('database props', function()
  it('leaves a placeholder alone when nothing defines it', function()
    assert.equals('${MISSING}', props.resolve('${MISSING}', function() end))
  end)

  it('resolves nested placeholders and their defaults', function()
    local lookup = function(n)
      return ({ C = 'c', REF = '${C}x' })[n]
    end

    assert.equals('jdbc:fallback/c', props.resolve('jdbc:${A:${B:fallback}}/${C}', lookup))
    assert.equals('cx', props.resolve('${REF}', lookup))
  end)

  it('lets environment variables override files with relaxed names', function()
    local read = function(p)
      return p == '/r/application.properties' and 'spring.datasource.url=jdbc:h2:mem:x' or nil
    end

    local cfg = props.load('/r', {}, { SPRING_DATASOURCE_URL = 'jdbc:h2:file:/tmp/y' }, read)
    assert.equals('jdbc:h2:file:/tmp/y', cfg.props['spring.datasource.url'])
  end)

  it('reads .properties with separators, continuations and escapes', function()
    local p = props.parse_properties(table.concat({
      '# comment',
      '! also a comment',
      'a.b=1',
      'c : two\\',
      '    three',
      'd e\\u0041',
      'k\\=x=y',
      'empty=',
    }, '\n'))

    assert.same({ ['a.b'] = '1', c = 'twothree', d = 'eA', ['k=x'] = 'y', empty = '' }, p)
  end)

  it('reads YAML maps, lists, quoting and several documents', function()
    local docs = props.parse_yaml(table.concat({
      'spring:',
      '  datasource:',
      '    url: jdbc:postgresql://${DB_HOST:localhost}/app   # trailing comment',
      "    username: 'it''s'",
      '    password: "p#ss"',
      'servers:',
      '  - name: one',
      '  - name: two',
      '---',
      'spring.config.activate.on-profile: dev',
    }, '\n'))

    assert.equals(2, #docs)
    assert.equals('jdbc:postgresql://${DB_HOST:localhost}/app', docs[1]['spring.datasource.url'])
    assert.equals("it's", docs[1]['spring.datasource.username'])
    assert.equals('p#ss', docs[1]['spring.datasource.password'])
    assert.equals('two', docs[1]['servers[1].name'])
    assert.equals('dev', docs[2]['spring.config.activate.on-profile'])
  end)

  it('merges profile files and documents like Spring Boot', function()
    local files = {
      ['/r/application.yml'] = table.concat({
        'spring:',
        '  profiles:',
        '    active: dev',
        '  datasource:',
        '    url: jdbc:postgresql://${DB_HOST:localhost}/base',
        '    username: base',
        '---',
        'spring:',
        '  config:',
        '    activate:',
        '      on-profile: dev',
        '  datasource:',
        '    username: devuser',
      }, '\n'),
      ['/r/application-dev.properties'] = 'spring.datasource.url=jdbc:postgresql://${DB_HOST:localhost}/dev',
    }
    local read = function(p)
      return files[p]
    end

    local dev = props.load('/r', nil, { DB_HOST = 'db.local' }, read)
    assert.same({ 'dev' }, dev.profiles)
    assert.equals('jdbc:postgresql://db.local/dev', dev.props['spring.datasource.url'])
    assert.equals('devuser', dev.props['spring.datasource.username'])

    local base = props.load('/r', {}, {}, read)
    assert.equals('jdbc:postgresql://localhost/base', base.props['spring.datasource.url'])
    assert.equals('base', base.props['spring.datasource.username'])
  end)
end)

describe('database sources', function()
  it('skips a URL that still has an unresolved placeholder', function()
    assert.same({}, sources.from_props({ ['spring.datasource.url'] = 'jdbc:mysql://${DB_HOST}/x' }, 'x'))
  end)

  it('explains that in-memory H2 lives inside the running app', function()
    local list = sources.from_props({ ['spring.datasource.url'] = 'jdbc:h2:mem:testdb' }, 'x')
    assert.truthy(list[1].note:find('running app', 1, true))
  end)

  it('only converts R2DBC URLs', function()
    assert.is_nil(sources.r2dbc_to_jdbc('jdbc:h2:mem:x'))
    assert.equals(
      'jdbc:postgresql://h:5432/db?ssl=true',
      sources.r2dbc_to_jdbc('r2dbc:postgresql://h:5432/db?ssl=true')
    )
    assert.equals('jdbc:mysql://h/db', sources.r2dbc_to_jdbc('r2dbc:pool:mysql://h/db'))
  end)

  it('reads Redis URLs with and without credentials', function()
    assert.same({ host = 'localhost', port = 6379 }, sources.parse_redis_url('rediss://localhost'))
    assert.same(
      { host = 'h', port = 6390, user = 'u', password = 'p', db = 3 },
      sources.parse_redis_url('redis://u:p@h:6390/3')
    )
  end)

  it('finds JDBC and Redis datasources in Spring properties', function()
    local list = sources.from_props({
      ['spring.datasource.url'] = 'jdbc:mysql://localhost:3306/shop',
      ['spring.datasource.username'] = 'root',
      ['spring.data.redis.host'] = 'cache',
      ['spring.data.redis.port'] = '6380',
      ['spring.data.redis.database'] = '2',
    }, 'application.properties')

    assert.equals('MySQL localhost:3306/shop', list[1].name)
    assert.equals('root', list[1].user)
    assert.same({ 'redis', 'cache', 6380, 2 }, { list[2].kind, list[2].host, list[2].port, list[2].db })
  end)

  it('names file databases by their file and servers by host and database', function()
    assert.equals('demodb', sources.short_name('jdbc:h2:file:/very/long/path/demodb;MODE=PostgreSQL'))
    assert.equals('localhost:5432/app', sources.short_name('jdbc:postgresql://localhost:5432/app?x=1'))
  end)

  describe('compose', function()
    it('warns when a service publishes no fixed host port, and ignores non-database services', function()
      local doc = props.parse_yaml('services:\n  cache:\n    image: redis:7-alpine\n  web:\n    image: nginx\n')[1]
      local list = sources.from_compose(doc, {}, 'compose.yaml')

      assert.equals(1, #list)
      assert.equals(6379, list[1].port)
      assert.truthy(list[1].note)
    end)

    it('fills variables from the environment, with defaults for unset or empty ones', function()
      local env = { A = 'x', EMPTY = '' }
      assert.equals('x-def-def-', sources.compose_interpolate('${A}-${B:-def}-${EMPTY:-def}-${EMPTY-def}', env))
      assert.same({ A = '1', B = 'two words', C = 'x' }, sources.parse_dotenv('# c\nA=1\nB="two words"\nexport C=x\n'))
    end)

    it('connects to Postgres and MySQL services the way Spring Boot does', function()
      local doc = props.parse_yaml(table.concat({
        'services:',
        '  db:',
        '    image: postgres:17',
        '    environment:',
        '      POSTGRES_USER: app',
        '      POSTGRES_PASSWORD: ${PG_PASSWORD:-secret}',
        '    ports:',
        '      - "127.0.0.1:55432:5432"',
        '  mysql:',
        '    image: docker.io/library/mysql:9',
        '    environment:',
        '      - MYSQL_ROOT_PASSWORD=rootpw',
        '      - MYSQL_DATABASE=shop',
        '    ports:',
        '      - target: 3306',
        '        published: 13306',
      }, '\n'))[1]

      local by_origin = {}

      for _, s in ipairs(sources.from_compose(doc, {}, 'compose.yaml')) do
        by_origin[s.origin] = s
      end

      local pg = by_origin['compose.yaml service db']
      assert.same({ 'jdbc:postgresql://localhost:55432/app', 'app', 'secret' }, { pg.url, pg.user, pg.password })

      local my = by_origin['compose.yaml service mysql']
      assert.same({ 'jdbc:mysql://localhost:13306/shop', 'root', 'rootpw' }, { my.url, my.user, my.password })
    end)
  end)
end)

describe('database sql', function()
  local text = table.concat({
    '-- first',
    "select * from users u where u.name = 'a;b';",
    '',
    "insert into t values ('it''s; fine');",
    'create function f() returns int as $$ begin return 1; end $$ language plpgsql;',
    '/* only a comment; */',
    'select 1',
  }, '\n')

  it('keeps a PL/SQL block, procedure or trigger whole, with the semicolon after END', function()
    local stmts = sql.split(table.concat({
      'DECLARE x NUMBER; BEGIN x := 1; IF x = 1 THEN NULL; END IF; END;',
      'CREATE TRIGGER t BEFORE INSERT ON a FOR EACH ROW BEGIN SET NEW.x = CASE WHEN 1=1 THEN 1 END; END;',
      'select 1',
    }, '\n'))

    assert.equals(3, #stmts)
    assert.equals('DECLARE x NUMBER; BEGIN x := 1; IF x = 1 THEN NULL; END IF; END;', stmts[1].text)
    assert.truthy(stmts[2].text:find('END; END;$'))
  end)

  it('treats BEGIN; and BEGIN TRANSACTION as plain statements', function()
    assert.equals(3, #sql.split('BEGIN;\nupdate a set x = 1;\nCOMMIT;'))
    assert.equals(2, #sql.split('BEGIN TRANSACTION;\nupdate a set x = 1'))
  end)

  it('ends a statement at a line holding only / or GO', function()
    local stmts = sql.split('CREATE PROCEDURE p AS SELECT 1\nGO\nbegin\n  null;\nend;\n/\nselect 7 from dual')

    assert.same({ 'CREATE PROCEDURE p AS SELECT 1', 'begin\n  null;\nend;', 'select 7 from dual' }, {
      stmts[1].text,
      stmts[2].text,
      stmts[3].text,
    })
  end)

  it('does not split on semicolons inside strings, comments or dollar quotes', function()
    local stmts = sql.split(text)

    assert.equals(4, #stmts)
    assert.equals("insert into t values ('it''s; fine')", stmts[2].text)
    assert.truthy(stmts[3].text:find('return 1; end', 1, true))
  end)

  it('keeps the rows of each statement for running the one under the cursor', function()
    local stmts = sql.split(text)
    local lines = vim.split(text, '\n')

    assert.equals(3, stmts[2].srow)
    assert.equals(6, stmts[4].erow)
    assert.equals("insert into t values ('it''s; fine')", sql.at(lines, 3).text)
    assert.truthy(sql.at(lines, 2).text:find('from users', 1, true))
  end)

  it('maps aliases to tables, with and without AS and commas', function()
    local a = sql.aliases('select u.id from public.users u join orders as o on o.uid = u.id where x')
    assert.same({ 'public.users', 'orders' }, { a.u, a.o })

    local b = sql.aliases('select * from a, b bb, c as cc where 1=1')
    assert.same({ 'b', 'c' }, { b.bb, b.cc })
  end)

  it('tells completion whether tables or columns fit', function()
    assert.same({ kind = 'any' }, sql.context('select na'))
    assert.same({ kind = 'columns', qualifier = 'u' }, sql.context('select u.na'))
    assert.same({ kind = 'tables' }, sql.context('select * from us'))
    assert.same({ kind = 'tables' }, sql.context('select * from a join '))
  end)
end)

describe('database grid', function()
  local cols =
    { { name = 'id', type = 'INTEGER' }, { name = 'name', type = 'VARCHAR' }, { name = 'note', type = 'CLOB' } }
  local rows = { { 1, 'Ada', vim.NIL }, { 22, 'Zoë "Z"', 'line1\nline2 is quite a bit longer than the cap' } }

  it('refuses to write UPDATEs for a table without a primary key', function()
    local stmts, err = grid.updates('person', cols, rows, { ['1:2'] = 'x' }, {})
    assert.is_nil(stmts)
    assert.truthy(err)
  end)

  it('shows NULL dimmed, keeps unicode aligned and cuts wide values', function()
    local l = grid.layout(cols, rows, { max_width = 20 })

    assert.equals('  1 │ Ada     │ NULL                ', l.lines[3])
    assert.equals(' 22 │ Zoë "Z" │ line1↵line2 is quit…', l.lines[4])
    assert.same({ { 2, 20, 24 } }, l.nulls)
  end)

  it('finds the column under the cursor', function()
    local l = grid.layout(cols, rows, { max_width = 20 })
    assert.same({ 1, 2, 3 }, { grid.column_at(l, 1, 1), grid.column_at(l, 1, 8), grid.column_at(l, 1, 22) })
  end)

  it('turns edited cells into UPDATE statements keyed by the primary key', function()
    local stmts = grid.updates('person', cols, rows, { ['2:2'] = "O'Neil", ['1:3'] = vim.NIL }, { 'id' })

    assert.same({
      'UPDATE person SET note = NULL WHERE id = 1',
      "UPDATE person SET name = 'O''Neil' WHERE id = 22",
    }, stmts)
  end)

  it('writes SQL Server literals so unicode and booleans survive', function()
    local stmts = grid.updates(
      'person',
      cols,
      rows,
      { ['1:2'] = 'Zoë ✓' },
      { 'id' },
      grid.dialect('Microsoft SQL Server')
    )

    assert.same({ "UPDATE person SET name = N'Zoë ✓' WHERE id = 1" }, stmts)
    assert.equals('1', grid.literal(true, 'mssql'))
    assert.equals('TRUE', grid.literal(true, grid.dialect('PostgreSQL')))
  end)

  it('yanks rows as CSV, JSON and INSERT statements', function()
    assert.equals(
      'id,name,note\n1,Ada,\n22,"Zoë ""Z""","line1\nline2 is quite a bit longer than the cap"',
      grid.csv(cols, rows)
    )
    assert.same({ id = 1, name = 'Ada', note = vim.NIL }, vim.json.decode(grid.json(cols, { rows[1] })))
    assert.equals(
      "INSERT INTO person (id, name, note) VALUES (1, 'Ada', NULL);",
      grid.inserts('person', cols, { rows[1] })
    )
  end)
end)

describe('database edits', function()
  local edit = require('java-tools.tools.database.results.edit')
  local unnamed = { { name = 'id', table = '' }, { name = 'name', table = vim.NIL } }

  it('refuses edits on joins and on results from several tables', function()
    assert.is_nil(edit.source_table { columns = unnamed, sql = 'select * from a join b on a.x = b.x' })
    assert.is_nil(edit.source_table { columns = unnamed, sql = 'select * from a, b' })
    assert.is_nil(edit.source_table { columns = { { table = 'a' }, { table = 'b' } }, sql = 'select * from a' })
  end)

  it("reads the table from FROM when the driver doesn't name it", function()
    assert.equals(
      'jt_items',
      edit.source_table { columns = unnamed, sql = 'SELECT id, name FROM jt_items WHERE id < 3' }
    )
    assert.equals('dbo.jt_items', edit.source_table { columns = unnamed, sql = 'SELECT * FROM [dbo].[jt_items]' })
  end)
end)

describe('database resp', function()
  it('decodes replies that arrive one byte at a time', function()
    local d = resp.decoder()
    local payload = '+OK\r\n:42\r\n$5\r\nhello\r\n$-1\r\n*2\r\n$1\r\na\r\n*1\r\n:7\r\n-ERR bad\r\n'
    local got = {}

    for i = 1, #payload do
      vim.list_extend(got, d.feed(payload:sub(i, i)))
    end

    assert.same({ 'OK', 42, 'hello', vim.NIL, { 'a', { 7 } }, { err = 'ERR bad' } }, got)
  end)

  it('keeps CRLF inside bulk strings', function()
    assert.same({ 'a\r\nb' }, resp.decoder().feed('$4\r\na\r\nb\r\n'))
  end)

  it('shows errors and nils like redis-cli', function()
    assert.same({ '(error) ERR x' }, resp.format { err = 'ERR x' })
    assert.same({ '1) "a"', '2) (integer) 2', '3) (nil)' }, resp.format { 'a', 2, vim.NIL })
  end)

  it('decodes RESP3 maps, sets, booleans, doubles and nulls', function()
    local got = resp.decoder().feed('%2\r\n+a\r\n:1\r\n+b\r\n#t\r\n~2\r\n+x\r\n+y\r\n,3.5\r\n_\r\n=9\r\ntxt:hello\r\n')

    assert.equals(1, got[1].a)
    assert.is_true(got[1].b)
    assert.same({ 'x', 'y' }, got[2])
    assert.equals(3.5, got[3])
    assert.equals(vim.NIL, got[4])
    assert.equals('hello', got[5])
  end)

  it('sends commands with quoted arguments like redis-cli', function()
    assert.same({ 'set', 'a b', 'c d', 'e"f', 'g' }, resp.split_command([[set "a b" 'c d' "e\"f" g]]))
    assert.equals('*3\r\n$3\r\nSET\r\n$1\r\nk\r\n$5\r\nv a l\r\n', resp.encode { 'SET', 'k', 'v a l' })
  end)
end)
