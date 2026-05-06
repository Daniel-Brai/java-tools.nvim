local props = require('java-tools.tools.database.props')
local sources = require('java-tools.tools.database.sources')
local sql = require('java-tools.tools.database.sql')
local grid = require('java-tools.tools.database.grid')
local resp = require('java-tools.tools.database.resp')

describe('database props', function()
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

  it('flattens YAML maps, lists and documents', function()
    local docs = props.parse_yaml(table.concat({
      'spring:',
      '  datasource:',
      '    url: jdbc:postgresql://${DB_HOST:localhost}/app   # trailing comment',
      "    username: 'it''s'",
      '    password: "p#ss"',
      'servers:',
      '  - name: one',
      '    port: 1',
      '  - name: two',
      'tags:',
      '- a',
      '- b',
      '---',
      'spring.config.activate.on-profile: dev',
      'spring.datasource.url: jdbc:h2:mem:dev',
    }, '\n'))

    assert.equals(2, #docs)
    assert.equals('jdbc:postgresql://${DB_HOST:localhost}/app', docs[1]['spring.datasource.url'])
    assert.equals("it's", docs[1]['spring.datasource.username'])
    assert.equals('p#ss', docs[1]['spring.datasource.password'])
    assert.equals('one', docs[1]['servers[0].name'])
    assert.equals('1', docs[1]['servers[0].port'])
    assert.equals('two', docs[1]['servers[1].name'])
    assert.equals('b', docs[1]['tags[1]'])
    assert.equals('dev', docs[2]['spring.config.activate.on-profile'])
  end)

  it('resolves nested placeholders with defaults', function()
    local lookup = function(n)
      return ({ C = 'c', REF = '${C}x' })[n]
    end

    assert.equals('jdbc:fallback/c', props.resolve('jdbc:${A:${B:fallback}}/${C}', lookup))
    assert.equals('cx', props.resolve('${REF}', lookup))
    assert.equals('${MISSING}', props.resolve('${MISSING}', lookup))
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

    local cfg = props.load('/r', nil, { DB_HOST = 'db.local' }, read)
    assert.same({ 'dev' }, cfg.profiles)
    assert.equals('jdbc:postgresql://db.local/dev', cfg.props['spring.datasource.url'])
    assert.equals('devuser', cfg.props['spring.datasource.username'])

    local base = props.load('/r', {}, {}, read)
    assert.equals('jdbc:postgresql://localhost/base', base.props['spring.datasource.url'])
    assert.equals('base', base.props['spring.datasource.username'])
  end)

  it('lets environment variables override files with relaxed names', function()
    local read = function(p)
      return p == '/r/application.properties' and 'spring.datasource.url=jdbc:h2:mem:x' or nil
    end

    local cfg = props.load('/r', {}, { SPRING_DATASOURCE_URL = 'jdbc:h2:file:/tmp/y' }, read)
    assert.equals('jdbc:h2:file:/tmp/y', cfg.props['spring.datasource.url'])
  end)
end)

describe('database sources', function()
  it('finds JDBC and Redis datasources in Spring properties', function()
    local list = sources.from_props({
      ['spring.datasource.url'] = 'jdbc:mysql://localhost:3306/shop',
      ['spring.datasource.username'] = 'root',
      ['spring.datasource.password'] = 'pw',
      ['spring.data.redis.host'] = 'cache',
      ['spring.data.redis.port'] = '6380',
      ['spring.data.redis.database'] = '2',
    }, 'application.properties')

    assert.equals(2, #list)
    assert.equals('jdbc', list[1].kind)
    assert.equals('MySQL localhost:3306/shop', list[1].name)
    assert.equals('redis', list[2].kind)
    assert.equals('cache', list[2].host)
    assert.equals(6380, list[2].port)
    assert.equals(2, list[2].db)
  end)

  it('turns R2DBC URLs into JDBC ones', function()
    assert.equals(
      'jdbc:postgresql://h:5432/db?ssl=true',
      sources.r2dbc_to_jdbc('r2dbc:postgresql://h:5432/db?ssl=true')
    )
    assert.equals('jdbc:mysql://h/db', sources.r2dbc_to_jdbc('r2dbc:pool:mysql://h/db'))
    assert.is_nil(sources.r2dbc_to_jdbc('jdbc:h2:mem:x'))
  end)

  it('parses Redis URLs', function()
    assert.same(
      { host = 'h', port = 6390, user = 'u', password = 'p', db = 3 },
      sources.parse_redis_url('redis://u:p@h:6390/3')
    )
    assert.same({ host = 'localhost', port = 6379 }, sources.parse_redis_url('rediss://localhost'))
  end)

  it('warns about in-memory H2', function()
    local list = sources.from_props({ ['spring.datasource.url'] = 'jdbc:h2:mem:testdb' }, 'x')
    assert.truthy(list[1].note)
  end)

  it('names file databases by their file', function()
    assert.equals('demodb', sources.short_name('jdbc:h2:file:/very/long/path/demodb;MODE=PostgreSQL'))
    assert.equals('localhost:5432/app', sources.short_name('jdbc:postgresql://localhost:5432/app?x=1'))
    assert.equals('mem:testdb', sources.short_name('jdbc:h2:mem:testdb'))
  end)

  it('reads database services of a compose file', function()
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
      '  cache:',
      '    image: redis:7-alpine',
      '  web:',
      '    image: nginx',
    }, '\n'))[1]

    local list = sources.from_compose(doc, {}, 'compose.yaml')
    assert.equals(3, #list)

    local by_name = {}

    for _, s in ipairs(list) do
      by_name[s.origin] = s
    end

    local pg = by_name['compose.yaml service db']
    assert.equals('jdbc:postgresql://localhost:55432/app', pg.url)
    assert.equals('app', pg.user)
    assert.equals('secret', pg.password)

    local my = by_name['compose.yaml service mysql']
    assert.equals('jdbc:mysql://localhost:13306/shop', my.url)
    assert.equals('root', my.user)
    assert.equals('rootpw', my.password)

    local redis = by_name['compose.yaml service cache']
    assert.equals('redis', redis.kind)
    assert.equals(6379, redis.port)
    assert.truthy(redis.note)
  end)

  it('interpolates compose variables', function()
    local env = { A = 'x', EMPTY = '' }
    assert.equals('x-def-def-', sources.compose_interpolate('${A}-${B:-def}-${EMPTY:-def}-${EMPTY-def}', env))
  end)

  it('reads .env files', function()
    assert.same({ A = '1', B = 'two words', C = 'x' }, sources.parse_dotenv('# c\nA=1\nB="two words"\nexport C=x\n'))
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

  it('splits statements around strings, comments and dollar quotes', function()
    local stmts = sql.split(text)
    assert.equals(4, #stmts)
    assert.equals("insert into t values ('it''s; fine')", stmts[2].text)
    assert.equals(3, stmts[2].srow)
    assert.truthy(stmts[3].text:find('return 1; end', 1, true))
    assert.equals(6, stmts[4].erow)
  end)

  it('finds the statement under the cursor, or the one above', function()
    local lines = vim.split(text, '\n')
    assert.equals("insert into t values ('it''s; fine')", sql.at(lines, 3).text)
    assert.truthy(sql.at(lines, 2).text:find('from users', 1, true))
  end)

  it('maps aliases to tables', function()
    local a = sql.aliases('select u.id from public.users u join orders as o on o.uid = u.id where x')
    assert.equals('public.users', a.u)
    assert.equals('orders', a.o)
    assert.equals('public.users', a.users)

    local b = sql.aliases('select * from a, b bb, c as cc where 1=1')
    assert.equals('b', b.bb)
    assert.equals('c', b.cc)
  end)

  it('tells completion what fits', function()
    assert.same({ kind = 'columns', qualifier = 'u' }, sql.context('select u.na'))
    assert.same({ kind = 'tables' }, sql.context('select * from us'))
    assert.same({ kind = 'tables' }, sql.context('select * from a join '))
    assert.same({ kind = 'any' }, sql.context('select na'))
  end)
end)

describe('database grid', function()
  local cols =
    { { name = 'id', type = 'INTEGER' }, { name = 'name', type = 'VARCHAR' }, { name = 'note', type = 'CLOB' } }
  local rows = { { 1, 'Ada', vim.NIL }, { 22, 'Zoë "Z"', 'line1\nline2 is quite a bit longer than the cap' } }

  it('aligns columns, right-aligns numbers and cuts wide values', function()
    local l = grid.layout(cols, rows, { max_width = 20 })
    assert.equals(' id │ name    │ note                ', l.lines[1])
    assert.equals('  1 │ Ada     │ NULL                ', l.lines[3])
    assert.equals(' 22 │ Zoë "Z" │ line1↵line2 is quit…', l.lines[4])
    assert.same({ { 2, 20, 24 } }, l.nulls)
  end)

  it('finds the column under a byte column', function()
    local l = grid.layout(cols, rows, { max_width = 20 })
    assert.equals(1, grid.column_at(l, 1, 1))
    assert.equals(2, grid.column_at(l, 1, 8))
    assert.equals(3, grid.column_at(l, 1, 22))
  end)

  it('writes CSV, JSON and INSERT statements', function()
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

  it('turns edited cells into UPDATE statements keyed by the primary key', function()
    local stmts = grid.updates('person', cols, rows, { ['2:2'] = "O'Neil", ['1:3'] = vim.NIL }, { 'id' })
    assert.same({
      'UPDATE person SET note = NULL WHERE id = 1',
      "UPDATE person SET name = 'O''Neil' WHERE id = 22",
    }, stmts)

    local none, err = grid.updates('person', cols, rows, { ['1:2'] = 'x' }, {})
    assert.is_nil(none)
    assert.truthy(err)
  end)
end)

describe('database resp', function()
  it('encodes commands as bulk strings', function()
    assert.equals('*3\r\n$3\r\nSET\r\n$1\r\nk\r\n$5\r\nv a l\r\n', resp.encode { 'SET', 'k', 'v a l' })
  end)

  it('decodes replies split across reads', function()
    local d = resp.decoder()
    local payload = '+OK\r\n:42\r\n$5\r\nhello\r\n$-1\r\n*2\r\n$1\r\na\r\n*1\r\n:7\r\n-ERR bad\r\n'
    local got = {}

    -- One byte at a time is the worst case.
    for i = 1, #payload do
      vim.list_extend(got, d.feed(payload:sub(i, i)))
    end

    assert.same({ 'OK', 42, 'hello', vim.NIL, { 'a', { 7 } }, { err = 'ERR bad' } }, got)
  end)

  it('decodes RESP3 maps, sets, booleans, doubles and nulls', function()
    local d = resp.decoder()
    local got = d.feed('%2\r\n+a\r\n:1\r\n+b\r\n#t\r\n~2\r\n+x\r\n+y\r\n,3.5\r\n_\r\n=9\r\ntxt:hello\r\n')
    assert.equals(1, got[1].a)
    assert.is_true(got[1].b)
    assert.same({ 'a', 'b' }, got[1].__map)
    assert.same({ 'x', 'y' }, got[2])
    assert.equals(3.5, got[3])
    assert.equals(vim.NIL, got[4])
    assert.equals('hello', got[5])
  end)

  it('keeps binary-safe bulk strings with CRLF inside', function()
    local d = resp.decoder()
    assert.same({ 'a\r\nb' }, d.feed('$4\r\na\r\nb\r\n'))
  end)

  it('splits command lines like redis-cli', function()
    assert.same({ 'set', 'a b', 'c d', 'e"f', 'g' }, resp.split_command([[set "a b" 'c d' "e\"f" g]]))
  end)

  it('formats replies like redis-cli', function()
    assert.same({ '1) "a"', '2) (integer) 2', '3) (nil)' }, resp.format { 'a', 2, vim.NIL })
    assert.same({ '(error) ERR x' }, resp.format { err = 'ERR x' })
  end)
end)
