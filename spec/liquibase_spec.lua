local yaml = require('java-tools.tools.liquibase.yaml')
local xml = require('java-tools.tools.liquibase.xml')
local replay = require('java-tools.tools.liquibase.replay')

local function project(files)
  local dir = vim.fn.tempname()

  for name, text in pairs(files) do
    local p = dir .. '/' .. name
    vim.fn.mkdir(vim.fs.dirname(p), 'p')
    vim.fn.writefile(vim.split(text, '\n'), p)
  end

  return dir
end

local POM = '<project><artifactId>liquibase-core</artifactId></project>'
local DIR = 'src/main/resources/db/changelog/'

describe('liquibase yaml', function()
  it('gives nothing for empty or comment-only text', function()
    assert.is_nil((yaml.parse('')))
    assert.is_nil((yaml.parse('# only a comment\n\n')))
  end)

  it('skips lines that are not keys and reads only the first document', function()
    local v = yaml.parse('a: 1\njust words\nb: 2\n---\nc: 3\n')
    assert.same({ a = '1', b = '2' }, v)
  end)

  it('keeps quoted values with colons and hashes as they are', function()
    local v = yaml.parse([[url: "jdbc:h2:mem:x#1"
note: 'it''s here' # a comment]])
    assert.equal('jdbc:h2:mem:x#1', v.url)
    assert.equal("it's here", v.note)
  end)

  it('reads a changelog with nested lists, flow maps, block SQL and rows', function()
    local v, rows = yaml.parse([[
databaseChangeLog:
  - changeSet:
      id: 1
      author: dan
      changes:
        - createTable:
            tableName: users
            columns:
              - column: {name: id, type: bigint}
        - sql:
            sql: |
              insert into users (id) values (1);
              insert into users (id) values (2);
]])
    local entry = v.databaseChangeLog[1]
    local cs = entry.changeSet

    assert.equal(1, rows[entry].changeSet)
    assert.equal('users', cs.changes[1].createTable.tableName)
    assert.same({ name = 'id', type = 'bigint' }, cs.changes[1].createTable.columns[1].column)
    assert.equal('insert into users (id) values (1);\ninsert into users (id) values (2);', cs.changes[2].sql.sql)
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
    local doc = xml.parse([[<?xml version="1.0"?>
<db:databaseChangeLog xmlns:db="x">
  <db:changeSet id="2" author="O&apos;Neil"/>
</db:databaseChangeLog>]])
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
    local root = project {
      ['pom.xml'] = POM,
      [DIR .. 'db.changelog-master.yaml'] = [[
databaseChangeLog:
  - include:
      file: gone.yaml
      relativeToChangelogFile: true
  - include:
      file: broken.xml
      relativeToChangelogFile: true
  - changeSet:
      id: 1
      author: a
      changes:
        - createTable:
            tableName: kept
            columns:
              - column:
                  name: id
                  type: bigint
]],
      [DIR .. 'broken.xml'] = '<notAChangelog/>',
    }

    local schema, log = replay.get(root)
    local messages = vim.tbl_map(function(e)
      return e.message
    end, log.errors)

    assert.same({ 'missing gone.yaml', 'no databaseChangeLog' }, messages)
    assert.truthy(schema.tables.kept)
  end)

  it('follows includes across YAML, XML, JSON and SQL in run order', function()
    local root = project {
      ['pom.xml'] = POM,
      [DIR .. 'db.changelog-master.yaml'] = [[
databaseChangeLog:
  - include:
      file: db/changelog/001-users.yaml
  - include:
      file: 002-orders.xml
      relativeToChangelogFile: true
  - includeAll:
      path: more/
      relativeToChangelogFile: true
]],
      [DIR .. '001-users.yaml'] = [[
databaseChangeLog:
  - changeSet:
      id: 1
      author: dan
      changes:
        - createTable:
            tableName: users
            columns:
              - column:
                  name: id
                  type: bigint
                  autoIncrement: true
                  constraints:
                    primaryKey: true
              - column:
                  name: email
                  type: varchar(255)
                  constraints:
                    nullable: false
                    unique: true
]],
      [DIR .. '002-orders.xml'] = [[
<databaseChangeLog>
  <changeSet id="2" author="dan">
    <createTable tableName="orders">
      <column name="id" type="bigint"><constraints primaryKey="true"/></column>
      <column name="user_id" type="bigint"/>
      <column name="note" type="varchar(50)"/>
    </createTable>
    <addForeignKeyConstraint baseTableName="orders" baseColumnNames="user_id"
      constraintName="fk_orders_user" referencedTableName="users" referencedColumnNames="id"/>
    <renameColumn tableName="orders" oldColumnName="note" newColumnName="comment"/>
    <modifyDataType tableName="orders" columnName="comment" newDataType="text"/>
  </changeSet>
</databaseChangeLog>]],
      [DIR .. 'more/003-age.json'] = [[
{ "databaseChangeLog": [
  { "changeSet": { "id": "3", "author": "dan", "changes": [
    { "addColumn": { "tableName": "users", "columns": [ { "column": { "name": "age", "type": "int" } } ] } }
  ] } }
] }]],
      [DIR .. 'more/004-drop.sql'] = [[
--liquibase formatted sql
--changeset dan:4
alter table users drop column age;
--rollback alter table users add column age int;
--changeset dan:5
create index idx_orders_user on orders (user_id);
]],
    }

    local schema, log = replay.get(root)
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
