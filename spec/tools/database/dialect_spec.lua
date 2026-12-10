-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local dialect = require('java-tools.tools.database.dialect')
local fixture = require('spec.support.fixture')

describe('database dialect', function()
  describe('kind', function()
    it('is other for a URL and product it does not know', function()
      assert.equals('other', dialect.kind('jdbc:firebirdsql://localhost/db', 'Firebird'))
      assert.equals('other', dialect.kind(nil, nil))
    end)

    it('trusts the product over the URL, as a MySQL URL can reach MariaDB', function()
      assert.equals('MariaDB', dialect.kind('jdbc:mysql://localhost/db', 'MariaDB'))
      assert.equals('MySQL', dialect.kind('jdbc:mysql://localhost/db', 'MySQL', '8.4.3'))
      assert.equals('MariaDB', dialect.kind('jdbc:mysql://localhost/db', 'MySQL', '11.4.2-MariaDB-ubu2404'))
    end)

    it('falls back to the URL', function()
      assert.equals('PostgreSQL', dialect.kind('jdbc:postgresql://localhost/db'))
      assert.equals('SQL Server', dialect.kind('jdbc:sqlserver://localhost;databaseName=db'))
      assert.equals('Oracle', dialect.kind('jdbc:oracle:thin:@localhost:1521/FREEPDB1'))
      assert.equals('H2', dialect.kind('jdbc:h2:mem:db'))
      assert.equals('DB2', dialect.kind('jdbc:db2://localhost:50000/db'))
    end)

    it('reads the product names drivers report', function()
      assert.equals('PostgreSQL', dialect.kind(nil, 'PostgreSQL'))
      assert.equals('SQL Server', dialect.kind(nil, 'Microsoft SQL Server'))
      assert.equals('Oracle', dialect.kind(nil, 'Oracle'))
      assert.equals('HSQLDB', dialect.kind(nil, 'HSQL Database Engine'))
    end)
  end)

  describe('literal', function()
    it('has none for a value of an unknown type', function()
      assert.is_nil(dialect.literal('PostgreSQL', 'o', 'com.shop.Money@1f'))
    end)

    it('has none for a number or bytes that are not', function()
      assert.is_nil(dialect.literal('PostgreSQL', 'n', '1; drop table book'))
      assert.is_nil(dialect.literal('PostgreSQL', 'n', '1--'))
      assert.is_nil(dialect.literal('PostgreSQL', 'n', 'e'))
      assert.is_nil(dialect.literal('PostgreSQL', 'n', 'NaN'))
      assert.is_nil(dialect.literal('PostgreSQL', 'x', "ca'fe"))
    end)

    it('has none for a typed value that does not look like one, so it cannot leave its quotes', function()
      assert.is_nil(dialect.literal('MySQL', 'ts', "x\\' OR 1=1 -- "))
      assert.is_nil(dialect.literal('MySQL', 'd', "2026-12-10' OR '1"))
      assert.is_nil(dialect.literal('PostgreSQL', 'u', "a' OR 'a"))
    end)

    it('doubles quotes, and escapes backslashes where the server reads them', function()
      assert.equals("'It''s \\ here'", dialect.literal('PostgreSQL', 's', "It's \\ here"))
      assert.equals("'It''s \\\\ here'", dialect.literal('MySQL', 's', "It's \\ here"))
      assert.equals("N'It''s'", dialect.literal('SQL Server', 's', "It's"))
    end)

    it('writes null, booleans and numbers', function()
      assert.equals('NULL', dialect.literal('Oracle', 'z'))
      assert.equals('TRUE', dialect.literal('PostgreSQL', 'b', 'true'))
      assert.equals('1', dialect.literal('SQL Server', 'b', 'true'))
      assert.equals('0', dialect.literal('Oracle', 'b', 'false'))
      assert.equals('-12.50', dialect.literal('MySQL', 'n', '-12.50'))
    end)

    it('writes dates, times, UUIDs and bytes the way each database reads them', function()
      local cases = {
        { 'PostgreSQL', 'd', '2026-12-10', "DATE '2026-12-10'" },
        { 'SQL Server', 'd', '2026-12-10', "CAST('2026-12-10' AS date)" },
        { 'Oracle', 'ts', '2026-12-10T09:30', "TIMESTAMP '2026-12-10 09:30'" },
        { 'PostgreSQL', 'tz', '2026-12-10T09:30Z', "TIMESTAMP WITH TIME ZONE '2026-12-10 09:30+00:00'" },
        { 'MySQL', 'tz', '2026-12-10T09:30Z', "'2026-12-10 09:30+00:00'" },
        {
          'PostgreSQL',
          'u',
          '3f2504e0-4f89-11d3-9a0c-0305e82c3301',
          "CAST('3f2504e0-4f89-11d3-9a0c-0305e82c3301' AS uuid)",
        },
        { 'H2', 'u', '3f2504e0-4f89-11d3-9a0c-0305e82c3301', "UUID '3f2504e0-4f89-11d3-9a0c-0305e82c3301'" },
        { 'PostgreSQL', 'x', 'cafe', "'\\xcafe'::bytea" },
        { 'Oracle', 'x', 'cafe', "HEXTORAW('cafe')" },
        { 'SQL Server', 'x', 'cafe', '0xcafe' },
        { 'MySQL', 'x', 'cafe', "X'cafe'" },
      }

      for _, c in ipairs(cases) do
        assert.equals(c[4], dialect.literal(c[1], c[2], c[3]), table.concat(c, ' '))
      end
    end)
  end)

  describe('placeholders', function()
    it('skips question marks in strings, quoted names and comments', function()
      local sql = fixture.text('database/dialect/placeholders.sql')

      assert.equals(2, #dialect.placeholders(sql, 'PostgreSQL'))
    end)

    it('skips Postgres dollar-quoted bodies, and MySQL backquoted names', function()
      assert.equals(1, #dialect.placeholders('select $$ ? $$, ? from t', 'PostgreSQL'))
      assert.equals(1, #dialect.placeholders('select `a?` from t where b = ?', 'MySQL'))
      assert.equals(1, #dialect.placeholders('select [a?] from t where b = ?', 'SQL Server'))
    end)
  end)

  describe('inline', function()
    it('refuses values that do not match the placeholders', function()
      local sql, err = dialect.inline('select * from book where id = ? and title = ?', { { 'n', '1' } }, 'H2')

      assert.is_nil(sql)
      assert.matches('2 placeholders and 1 values', err)
    end)

    it('refuses a value without a literal', function()
      local sql, err = dialect.inline('select * from book where price = ?', { { 'o', 'Money@1f' } }, 'H2')

      assert.is_nil(sql)
      assert.matches('no literal in H2', err)
    end)

    it('puts each value in its place', function()
      assert.equals(
        "update book set title = 'Don''t' where id = 7 and note = '?'",
        dialect.inline(
          "update book set title = ? where id = ? and note = '?'",
          { { 's', "Don't" }, { 'n', '7' } },
          'H2'
        )
      )
    end)
  end)

  describe('explain', function()
    it('refuses to analyze a statement that writes', function()
      local plan, err = dialect.explain('PostgreSQL', 'delete from book', true)

      assert.is_nil(plan)
      assert.matches('only done for statements that read', err)
    end)

    it('measures an Oracle plan by running the statement with row statistics on', function()
      local e = dialect.explain('Oracle', 'select 1 from dual;', true)

      assert.same({
        'ALTER SESSION SET statistics_level = ALL',
        'select 1 from dual',
        "SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'))",
      }, e.run)
      assert.equals(3, e.show)
      assert.same({ 'ALTER SESSION SET statistics_level = TYPICAL' }, e.cleanup)
    end)

    it('refuses what a database has no plan for', function()
      assert.is_nil(dialect.explain('Derby', 'select 1'))
      assert.is_nil(dialect.explain('HSQLDB', 'select 1', true))
      assert.matches('8.0.18', select(2, dialect.explain('MySQL', 'select 1', true, '8.0.17')))
    end)

    it('asks each database the way it answers', function()
      local sql = 'select * from book where id = 1'

      assert.same(
        { run = { 'EXPLAIN (ANALYZE, BUFFERS) ' .. sql }, show = 1 },
        dialect.explain('PostgreSQL', sql, true)
      )
      assert.same({ run = { 'EXPLAIN FORMAT=TREE ' .. sql }, show = 1 }, dialect.explain('MySQL', sql, false, '8.4.3'))
      assert.same({ run = { 'EXPLAIN ' .. sql }, show = 1 }, dialect.explain('MySQL', sql, false, '5.7.44-log'))
      assert.same({ run = { 'ANALYZE ' .. sql }, show = 1 }, dialect.explain('MariaDB', sql, true))
      assert.same({
        run = { 'EXPLAIN PLAN FOR ' .. sql, 'SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY())' },
        show = 2,
      }, dialect.explain('Oracle', sql .. ';'))
      assert.same({
        run = { 'SET SHOWPLAN_TEXT ON', sql },
        show = 2,
        cleanup = { 'SET SHOWPLAN_TEXT OFF' },
      }, dialect.explain('SQL Server', sql))
    end)

    it('counts anything that may write as writing', function()
      assert.is_false(dialect.reads('insert into book values (1)'))
      assert.is_false(dialect.reads('WITH d AS (DELETE FROM book RETURNING *) SELECT * FROM d'))
      assert.is_false(dialect.reads('SELECT * INTO copy FROM book'))
      assert.is_false(dialect.reads('SELECT 1; DELETE FROM book'))
      assert.is_false(dialect.reads('select * from book for update'))
      assert.is_nil(dialect.explain('PostgreSQL', 'WITH d AS (DELETE FROM book RETURNING *) SELECT 1', true))
    end)

    it('tells statements that only read', function()
      assert.is_true(dialect.reads("  /* hint */ WITH x AS (select 1) select * from x where note = 'delete me';"))
      assert.is_true(dialect.reads('select id -- not an update\nfrom book'))
    end)
  end)
end)
