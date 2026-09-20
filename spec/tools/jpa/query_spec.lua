-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local fixture = require('spec.support.fixture')
local scanner = require('java-tools.java.scanner')

-- A model built the way the index builds it, from in-memory sources.
local function model(sources)
  local index = require('java-tools.java.index')
  local root = vim.fn.tempname()

  for name, text in pairs(sources) do
    local path = vim.fs.joinpath(root, 'src', 'main', 'java', 'app', name .. '.java')
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(text, '\n'), path)
  end

  vim.fn.writefile(vim.split(fixture.text('jpa/shelf/pom.xml'), '\n'), root .. '/pom.xml')
  index.wait(root)

  return index.model(root), root
end

-- A model of a fixture project, copied so the index has a folder of its own.
local function model_of(rel)
  local index = require('java-tools.java.index')
  local root = fixture.project(rel)

  index.wait(root)

  return index.model(root), root
end

local m, m_root = model_of('jpa/accounts')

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
    assert.equal(15, def.row)
  end)

  it('maps query offsets back to the buffer across concatenated strings', function()
    local queries = require('java-tools.tools.jpa.queries')
    local text = fixture.text('jpa/queries/UserRepository.java')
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
    local mm = model_of('jpa/bad-entity')
    local inspect = require('java-tools.tools.jpa.inspect')
    local file = scanner.scan(fixture.text('jpa/bad-entity/src/main/java/app/Bad.java'))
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

describe('Lombok on entities', function()
  local inspect = require('java-tools.tools.jpa.inspect')

  local function lombok(name)
    local found = {}
    local src = fixture.text('jpa/lombok/' .. name .. '.java')
    local mm = model {
      [name] = src,
      Customer = fixture.text('jpa/lombok/Customer.java'),
    }

    for _, d in ipairs(inspect.file(mm, scanner.scan(src), {})) do
      if d.code == 'jpa.lombok' then
        table.insert(found, d.message)
      end
    end

    return found
  end

  it('leaves @ToString alone on an entity without relations, or with them excluded', function()
    assert.same({}, lombok('PersonWithToString'))
    assert.same({}, lombok('OrderWithExcludedToString'))
  end)

  it('flags @ToString that walks relations, and @Data even without them', function()
    assert.equal(1, #lombok('OrderWithToString'))

    local data = lombok('PersonWithData')
    assert.equal(1, #data)
    assert.truthy(data[1]:find('lost in sets', 1, true))
    assert.falsy(data[1]:find('lazy', 1, true))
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
    assert.same({}, kinds(fixture.text('jpa/queries/LookalikeCalls.java')))
    assert.same({}, kinds(fixture.text('jpa/queries/ConstantSql.java')))
  end)

  it('reads SQL from JdbcTemplate, NamedParameterJdbcTemplate and JdbcClient', function()
    local text = fixture.text('jpa/queries/JdbcCalls.java')

    assert.same({
      'jdbc:sql=select * from book',
      'jdbc:sql=update book set title = :t',
      'jdbc:sql=select count(*) from book',
    }, kinds(text))
  end)

  it('reads each @Sql statement as its own SQL', function()
    assert.same(
      { 'Sql:sql=delete from book', 'Sql:sql=insert into book(id) values (1)' },
      kinds(fixture.text('jpa/queries/SqlStatements.java'))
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
    vim.api.nvim_buf_set_name(buf, m_root .. '/src/main/java/app/RoleRepository.java')
    local source = fixture.lines('jpa/queries/SpelRepository.java')
    local row
    for i, text in ipairs(source) do
      if text:find('#na', 1, true) then
        row = i - 1
      end
    end
    local line = source[row + 1]
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
    local ctx = {
      buf = buf,
      filetype = 'java',
      lines = source,
      text = table.concat(source, '\n'),
      root = m_root,
      row = row,
      col = line:find('#na', 1, true) + 2,
      position = { line = row, character = line:find('#na', 1, true) + 2 },
    }
    ctx.line = line
    ctx.before = line:sub(1, ctx.col)

    assert.is_nil(provider.completion(ctx))
  end)

  it('takes the name given to createNamedQuery', function()
    assert.same({ 'named-ref:jpql=Book.byTitle' }, kinds('em.createNamedQuery("Book.byTitle", Book.class)'))
  end)
end)
