local flyway = require('java-tools.tools.flyway.report')
local liquibase = require('java-tools.tools.liquibase.actions.report')
local term = require('java-tools.core.term')
local fixture = require('spec.support.fixture')

local FLYWAY_INFO = fixture.text('migration/flyway-info-validate.txt')
local FLYWAY_FAILED = fixture.text('migration/flyway-failed.txt')
local LIQUIBASE_UPDATE = fixture.text('migration/liquibase-update.txt')

local function lines(s)
  return vim.split(s, '\n', { plain = true })
end

describe('flyway output', function()
  it('reads nothing from unrelated output', function()
    local r = flyway.parse(lines(fixture.text('migration/not-flyway-table.txt')))
    assert.are.same({}, r.rows)
    assert.are.same({}, r.failed)
    assert.are.same({}, r.mismatches)
    assert.is_false(r.clean_disabled)
  end)

  it('reports a clean that cleanDisabled refused', function()
    local r = flyway.parse { fixture.text('migration/flyway-clean-refused.txt') }
    assert.is_true(r.clean_disabled)
    assert.is_truthy(r.error:find('Unable to execute clean', 1, true))
  end)

  it('keeps the database message of a failed migration', function()
    local r = flyway.parse(lines(FLYWAY_FAILED))
    assert.are.equal('ERROR: relation "nope" does not exist', r.failed['3'])
  end)

  it('reads applied, pending and checksum mismatches from info and validate', function()
    local r = flyway.parse(lines(FLYWAY_INFO))
    assert.are.equal(3, #r.rows)
    assert.are.same(
      { version = '1', description = 'create customer', state = 'Success', installed = '2026-12-03 22:08:29' },
      r.rows[1]
    )
    assert.is_nil(r.rows[3].installed)
    assert.are.same({ applied = '-924527217', resolved = '-1238066248' }, r.mismatches['1'])
    assert.are.equal('Flyway: 2 applied, 1 pending, 1 checksum mismatch', flyway.summary(r))
  end)

  it('counts a migration the history marks as failed', function()
    local r = flyway.parse(lines(fixture.text('migration/flyway-failed-history-row.txt')))
    assert.are.equal('failed', r.failed['4'])
  end)
end)

describe('liquibase output', function()
  it('knows nothing when status did not run', function()
    local r = liquibase.parse(lines('[INFO] BUILD FAILURE'))
    assert.is_false(r.status_ok)
    assert.is_nil(liquibase.state_of(r, '1', 'shop'))
    assert.are.equal('Liquibase: 1 unknown', liquibase.summary(r, { { id = '1', author = 'shop' } }))
  end)

  it('reads a checksum mismatch from a failed validation', function()
    local r = liquibase.parse(lines(fixture.raw('migration/liquibase-validation-failed.txt')))
    local state, detail = liquibase.state_of(r, '1', 'shop')
    assert.are.equal('mismatch', state)
    assert.are.equal('checksum mismatch: 9:a6a1 in the database, 9:e4a9 here', detail)
  end)

  it('reads failed change sets with their reason from update', function()
    local r = liquibase.parse(lines(LIQUIBASE_UPDATE))
    assert.are.same({ ['3::shop'] = true }, r.ran)
    assert.are.equal(
      'ERROR: relation "nope" does not exist [Failed SQL: (0) ALTER TABLE nope ADD x INTEGER]',
      r.failed['4::shop']
    )
  end)

  it('reads pending change sets, and the rest as applied', function()
    local r = liquibase.parse(lines(fixture.text('migration/liquibase-pending.txt')))
    assert.are.equal('pending', liquibase.state_of(r, '3', 'shop'))
    assert.are.equal('applied', liquibase.state_of(r, '1', 'shop'))
    local sets = { { id = '1', author = 'shop' }, { id = '3', author = 'shop' }, { id = '4', author = 'shop' } }
    assert.are.equal('Liquibase: 1 applied, 2 pending', liquibase.summary(r, sets))
  end)

  it('takes an up to date database as all applied', function()
    local r = liquibase.parse { 'shop@jdbc:postgresql://localhost:5432/shop is up to date' }
    assert.are.equal('applied', liquibase.state_of(r, '9', 'me'))
  end)
end)

describe('terminal output', function()
  it('leaves rows shorter than the terminal alone', function()
    assert.are.same({ 'ab', 'cd' }, term.unwrap({ 'ab', 'cd' }, 4))
  end)

  it('joins the rows the terminal wrapped', function()
    assert.are.same({ 'abcdefghij', 'k' }, term.unwrap({ 'abcd', 'efgh', 'ij', 'k' }, 4))
  end)
end)

describe('flyway clean', function()
  local goals = require('java-tools.tools.flyway.goals')

  local function project(pom)
    local root = vim.fn.resolve(vim.fn.tempname())
    vim.fn.mkdir(root .. '/app', 'p')
    vim.fn.writefile({ '<project><modules><module>app</module></modules></project>' }, root .. '/pom.xml')
    vim.fn.writefile(vim.split(pom, '\n'), root .. '/app/pom.xml')
    return root
  end

  it('lets clean run when cleanDisabled is false or only the default', function()
    assert.is_nil(goals.clean_disabled_in(project('<project><cleanDisabled>false</cleanDisabled></project>')))
    assert.is_nil(goals.clean_disabled_in(project('<project></project>')))
  end)

  it('finds the build file that turns clean off on purpose', function()
    local root = project(fixture.text('migration/pom-clean-disabled.xml'))
    assert.are.equal('app/pom.xml', goals.clean_disabled_in(root))
  end)
end)
