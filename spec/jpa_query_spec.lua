-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local scanner = require('java-tools.java.scanner')

-- A model built the way the index builds it, from in-memory sources.
local function model(sources)
  local index = require('java-tools.java.index')
  local root = vim.fn.tempname()

  for name, lines in pairs(sources) do
    local path = vim.fs.joinpath(root, 'src', 'main', 'java', 'app', name .. '.java')
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(lines, path)
  end

  vim.fn.writefile({ '<project><artifactId>spring-boot-starter-data-jpa</artifactId></project>' }, root .. '/pom.xml')
  index.wait(root)

  return index.model(root), root
end

local m, m_root = model {
  User = {
    'package app;',
    '@Entity @Table(name = "users")',
    'public class User {',
    '  @Id Long id;',
    '  String email;',
    '  String displayName;',
    '  boolean enabled;',
    '  @ManyToMany Set<Role> roles;',
    '  @Embedded Address address;',
    '}',
  },
  Role = {
    'package app;',
    '@Entity class Role { @Id Long id; String name; @ManyToMany(mappedBy = "roles") Set<User> users; }',
  },
  Address = {
    'package app;',
    '@Embeddable class Address { String city; String zipCode; }',
  },
}

describe('JPQL analysis', function()
  local jpql = require('java-tools.tools.jpa.jpql')

  local function messages(q)
    return vim.tbl_map(function(d)
      return d.message
    end, jpql.analyze(m, q).diagnostics)
  end

  it('accepts a valid query with joins, embeddables and parameters', function()
    assert.same(
      {},
      messages('select u from User u join u.roles r where r.name = :role and u.address.city = ?1 order by u.email')
    )
  end)

  it('reports unknown entities, aliases and attributes', function()
    assert.same({ "Unknown entity 'Usr'" }, messages('select u from Usr u'))
    assert.same({ "'User' has no attribute 'emial'" }, messages('select u from User u where u.emial = 1'))
    assert.same({ "Unknown alias 'x'" }, messages('select u from User u where x.email = 1'))
    assert.same(
      { "'Role' has no attribute 'title'" },
      messages('select u from User u join u.roles r where r.title = 1')
    )
  end)

  it('completes attributes after an alias and entities after FROM', function()
    local q = 'select u from User u join u.roles r where r.'
    local items = jpql.complete(m, q, #q + 1)
    local labels = vim.tbl_map(function(i)
      return i.label
    end, items)
    table.sort(labels)
    assert.same({ 'id', 'name', 'users' }, labels)

    q = 'select x from '
    items = jpql.complete(m, q, #q + 1)
    labels = vim.tbl_map(function(i)
      return i.label
    end, items)
    table.sort(labels)
    assert.same({ 'Role', 'User' }, labels)
  end)

  it('finds where an attribute in a path is declared', function()
    local q = 'select u from User u where u.email = 1'
    local def = jpql.definition(m, q, q:find('email') + 1)
    assert.truthy(def and def.path:match('User%.java$'))
    assert.equal(4, def.row)
  end)

  it('maps query offsets back to the buffer across concatenated strings', function()
    local queries = require('java-tools.tools.jpa.queries')
    local text = 'interface R {\n  @Query("select u " +\n    "from User u")\n  List<User> all();\n}'
    local q = queries.find(text)[1]
    assert.equal('select u from User u', q.text)
    assert.equal('all', q.method)

    local off = q.text:find('User')
    local pos = queries.to_buffer(q, off)
    assert.equal('User', text:sub(pos, pos + 3))
  end)
end)

describe('Spring Data query methods', function()
  local derived = require('java-tools.tools.jpa.derived')
  local user = m.entities.User

  local function ok(name)
    local r = derived.check(m, user, name)
    return r and r.ok
  end

  it('accepts properties, nested properties, operators and ordering', function()
    assert.is_true(ok('findByEmail'))
    assert.is_true(ok('findDistinctTop3ByDisplayNameContainingIgnoreCaseOrderByEmailDesc'))
    assert.is_true(ok('countByRolesNameAndEnabledTrue'))
    assert.is_true(ok('existsByAddress_ZipCode'))
    assert.is_true(ok('findByAddressCityIn'))
    assert.is_true(ok('deleteByEmailIsNull'))
  end)

  it('reports unknown properties with their position', function()
    local r = derived.check(m, user, 'findByNicknameAndEmail')
    assert.is_false(r.ok)
    assert.equal("No property 'nickname' on User", r.problems[1].message)
    assert.equal('Nickname', ('findByNicknameAndEmail'):sub(r.problems[1].s, r.problems[1].e))
  end)

  it('ignores methods that are not derived queries', function()
    assert.is_nil(derived.check(m, user, 'findAll'))
    assert.is_nil(derived.check(m, user, 'save'))
  end)

  it('proposes how a method name goes on', function()
    local labels = vim.tbl_map(function(i)
      return i.label
    end, derived.complete(m, user, 'findByDis'))
    assert.same({ 'findByDisplayName' }, labels)

    labels = vim.tbl_map(function(i)
      return i.label
    end, derived.complete(m, user, 'findByEmail'))
    assert.truthy(vim.list_contains(labels, 'findByEmailAnd'))
    assert.truthy(vim.list_contains(labels, 'findByEmailIgnoreCase'))
  end)
end)

describe('entity inspections', function()
  it('flags a final entity without @Id and a bad mappedBy', function()
    local mm = model {
      Bad = {
        'package app;',
        '@Entity @Data public final class Bad {',
        '  String name;',
        '  @OneToMany(mappedBy = "owner") List<Item> items;',
        '  public Bad(String n) {}',
        '}',
      },
      Item = { 'package app;', '@Entity class Item { @Id Long id; @ManyToOne Bad bad; }' },
    }
    local inspect = require('java-tools.tools.jpa.inspect')
    local file = scanner.scan(table.concat({
      'package app;',
      '@Entity @Data public final class Bad {',
      '  String name;',
      '  @OneToMany(mappedBy = "owner") List<Item> items;',
      '  public Bad(String n) {}',
      '}',
    }, '\n'))
    local codes = {}

    for _, d in ipairs(inspect.file(mm, file, {})) do
      codes[d.code] = true
    end

    assert.is_true(codes['jpa.no-id'])
    assert.is_true(codes['jpa.final'])
    assert.is_true(codes['jpa.mapped-by'])
    assert.is_true(codes['jpa.lombok'])
  end)
end)

describe('reserved column names', function()
  local reserved = require('java-tools.sql.reserved')

  it('flags a name only on the databases that reject it', function()
    assert.same({ 'H2' }, reserved.rejected_by('year', { 'postgresql', 'h2' }))
    assert.same({}, reserved.rejected_by('year', { 'postgresql' }))
    assert.same({ 'PostgreSQL', 'H2' }, reserved.rejected_by('user', { 'postgresql', 'h2' }))
  end)

  it('leaves quoted names and ordinary words alone', function()
    assert.same({}, reserved.rejected_by('"year"', { 'h2' }))
    assert.same({}, reserved.rejected_by('title', { 'h2', 'postgresql', 'mysql', 'oracle', 'sqlserver' }))
  end)
end)

describe('queries by context', function()
  local queries = require('java-tools.tools.jpa.queries')

  local function kinds(text, opts)
    return vim.tbl_map(function(q)
      return q.kind .. (q.native and ':sql' or ':jpql') .. '=' .. q.text
    end, queries.find(text, opts))
  end

  it('leaves alone calls that only look like JDBC', function()
    assert.same({}, kinds('class A { void m() { repo.query("select 1"); list.update(sql); } }'))
    assert.same({}, kinds('class A { JdbcTemplate jdbc; void m() { jdbc.query(SQL, mapper); } }'))
  end)

  it('reads SQL from JdbcTemplate, NamedParameterJdbcTemplate and JdbcClient', function()
    local text = table.concat({
      'class A {',
      '  private final JdbcTemplate db;',
      '  void m(NamedParameterJdbcTemplate named) {',
      '    db.query("select * from book", mapper);',
      '    named.update("update book set title = :t", params);',
      '    jdbcClient.sql("select count(*) from book").query(Long.class);',
      '  }',
      '}',
    }, '\n')

    assert.same({
      'jdbc:sql=select * from book',
      'jdbc:sql=update book set title = :t',
      'jdbc:sql=select count(*) from book',
    }, kinds(text))
  end)

  it('reads each @Sql statement as its own SQL', function()
    assert.same(
      { 'Sql:sql=delete from book', 'Sql:sql=insert into book(id) values (1)' },
      kinds('@Sql(statements = { "delete from book", "insert into book(id) values (1)" }) class T {}')
    )
  end)

  it('reads @Query as SQL in Spring Data JDBC and as JPQL with JPA', function()
    local text = '@Query("select * from book") List<Book> all();'

    assert.same({ 'Query:sql=select * from book' }, kinds(text, { query_is_sql = true }))
    assert.same({ 'Query:jpql=select * from book' }, kinds(text))
  end)

  it('leaves completion inside :#{...} to SpEL', function()
    local provider = require('java-tools.tools.jpa.provider')
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, m_root .. '/src/main/java/app/R.java')
    local line = '  @Query("select r from Role r where r.name = :#{#na") List<Role> f(String name);'
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'interface R {', line, '}' })
    local ctx = {
      buf = buf,
      filetype = 'java',
      lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
      text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n'),
      root = m_root,
      row = 1,
      col = line:find('#na', 1, true) + 2,
      position = { line = 1, character = line:find('#na', 1, true) + 2 },
    }
    ctx.line = line
    ctx.before = line:sub(1, ctx.col)

    assert.is_nil(provider.completion(ctx))
  end)

  it('takes the name given to createNamedQuery', function()
    assert.same({ 'named-ref:jpql=Book.byTitle' }, kinds('em.createNamedQuery("Book.byTitle", Book.class)'))
  end)
end)
