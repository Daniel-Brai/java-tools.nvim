local yaml = require('java-tools.tools.liquibase.yaml')
local xml = require('java-tools.tools.liquibase.xml')
local replay = require('java-tools.tools.liquibase.replay')
local fixture = require('spec.support.fixture')
local support = require('spec.support.liquibase')

local project = support.project
local DIR = support.DIR

local POM = support.POM

describe('liquibase yaml', function()
  it('gives nothing for empty or comment-only text', function()
    assert.is_nil((yaml.parse('')))
    assert.is_nil((yaml.parse(fixture.raw('liquibase/yaml/comment-only.yaml'))))
  end)

  it('skips lines that are not keys and reads only the first document', function()
    local v = yaml.parse(fixture.raw('liquibase/yaml/not-keys-two-documents.yaml'))
    assert.same({ a = '1', b = '2' }, v)
  end)

  it('keeps quoted values with colons and hashes as they are', function()
    local v = yaml.parse(fixture.text('liquibase/yaml/quoted-values.yaml'))
    assert.equal('jdbc:h2:mem:x#1', v.url)
    assert.equal("it's here", v.note)
  end)

  it('reads a changelog with nested lists, flow maps, block SQL and rows', function()
    local v, rows = yaml.parse(fixture.text('liquibase/yaml/nested-changelog.yaml'))
    local entry = v.databaseChangeLog[1]
    local cs = entry.changeSet

    assert.equal(1, rows[entry].changeSet)
    assert.equal('users', cs.changes[1].createTable.tableName)
    assert.same({ name = 'id', type = 'bigint' }, cs.changes[1].createTable.columns[1].column)
    assert.equal(fixture.text('liquibase/yaml/nested-changelog-block.sql.expected'), cs.changes[2].sql.sql)
  end)
end)

describe('liquibase xml', function()
  it('keeps the elements read so far when a document is cut off', function()
    local doc = xml.parse('<databaseChangeLog><changeSet id="1" author="a"><createTable tableName="t">')
    local cs = xml.find(doc, 'changeSet')
    assert.equal('t', cs.children[1].attrs.tableName)
  end)

  it('skips comments and keeps CDATA as text', function()
    local doc = xml.parse([==[<sql><!-- not this --><![CDATA[select 1 where a > 0]]></sql>]==])
    assert.equal('select 1 where a > 0', doc.children[1].text)
  end)

  it('reads elements, unprefixed names, unescaped attributes and rows', function()
    local doc = xml.parse(fixture.text('liquibase/xml/prefixed-changelog.xml'))
    local cs = xml.find(doc, 'changeSet')
    assert.equal("O'Neil", cs.attrs.author)
    assert.equal(2, cs.row)
  end)
end)

describe('liquibase replay', function()
  it('gives an empty schema when the project has no master changelog', function()
    local schema, log = replay.get(project { ['pom.xml'] = POM })
    assert.is_nil(log.master)
    assert.same({}, schema.tables)
  end)

  it('reports a missing include and a broken changelog, and keeps the rest', function()
    local schema, log = replay.get(fixture.project('liquibase/replay/missing-includes'))
    local messages = vim.tbl_map(function(e)
      return e.message
    end, log.errors)

    assert.same({ 'missing gone.yaml', 'no databaseChangeLog' }, messages)
    assert.truthy(schema.tables.kept)
  end)

  it('follows includes across YAML, XML, JSON and SQL in run order', function()
    local schema, log = replay.get(fixture.project('liquibase/replay/mixed-formats'))
    local ids = vim.tbl_map(function(cs)
      return cs.id
    end, log.changesets)

    assert.same({}, log.errors)
    assert.same({ '1', '2', '3', '4', '5' }, ids)

    local users = schema.tables.users
    assert.is_true(users.by_name.id.pk)
    assert.is_true(users.by_name.id.identity)
    assert.is_false(users.by_name.email.nullable)
    assert.is_nil(users.by_name.age)

    -- Go-to lands on the column's own line: `name: email` is row 15 of its file.
    assert.truthy(users.by_name.email.origin.file:find('001%-users%.yaml$'))
    assert.equal(15, users.by_name.email.origin.row)

    local orders = schema.tables.orders
    assert.equal('users', orders.by_name.user_id.references.table)
    assert.is_nil(orders.by_name.note)
    assert.equal('text', orders.by_name.comment.type)
    assert.equal(1, #orders.indexes)
  end)
end)

describe('liquibase generated change sets', function()
  local actions = require('java-tools.tools.liquibase.actions')

  local expected = {
    {
      name = 'orders',
      columns = {
        { name = 'id', type = 'bigint', pk = true, identity = true, nullable = false },
        { name = 'customer_id', type = 'bigint', nullable = false, references = 'customers' },
      },
    },
    {
      name = 'customers',
      columns = {
        { name = 'id', type = 'bigint', pk = true, identity = true, nullable = false },
        { name = 'email', type = 'varchar(255)', nullable = false, unique = true },
      },
    },
  }

  local changes = {
    { kind = 'create_table', table = 'orders' },
    { kind = 'create_table', table = 'customers' },
  }

  for _, fmt in ipairs { 'yaml', 'xml' } do
    it('replays to the schema the entities expect, in ' .. fmt, function()
      local set = { id = '1', author = 'a', changes = actions.from_diff(changes, expected) }
      local root = project {
        ['pom.xml'] = POM,
        [DIR .. 'db.changelog-master.' .. fmt] = table.concat(actions[fmt]({ set }, true), '\n'),
      }

      local schema, log = replay.get(root)
      assert.same({}, log.errors)

      -- The foreign key comes after both tables, so it resolves.
      assert.equal('customers', schema.tables.orders.by_name.customer_id.references.table)
      assert.is_false(schema.tables.orders.by_name.customer_id.nullable)
      assert.is_true(schema.tables.customers.by_name.email.unique)
      assert.is_true(schema.tables.customers.by_name.id.identity)
    end)
  end
end)
