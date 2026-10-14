local fixture = require('spec.support.fixture')
local report = require('java-tools.tools.liquibase.actions.report')
local support = require('spec.support.liquibase')

local lines = support.lines
local project = support.project

local GRADLE_STATUS = fixture.text('liquibase/output/status.txt')
local GRADLE_MISMATCH = fixture.text('liquibase/output/checksum-mismatch.txt')
local GRADLE_UPDATE_FAILED = fixture.text('liquibase/output/update-failed.txt')
local HISTORY = fixture.text('liquibase/output/history.txt')

local SETS = { { id = '1', author = 'shop' }, { id = '2', author = 'shop' }, { id = '3', author = 'shop' } }

describe('liquibase gradle output', function()
  it('knows nothing from a build that failed before Liquibase ran', function()
    local r = report.parse(lines(fixture.text('liquibase/output/build-failed-early.txt')))
    assert.is_false(r.status_ok)
    assert.is_nil(report.state_of(r, '1', 'shop'))
    assert.is_false(report.blocked(r))
  end)

  it('reads pending change sets from status, and the rest as applied', function()
    local r = report.parse(lines(GRADLE_STATUS))
    assert.are.equal('applied', report.state_of(r, '1', 'shop'))
    assert.are.equal('pending', report.state_of(r, '2', 'shop'))
    assert.are.equal('pending', report.state_of(r, '3', 'shop'))
  end)

  it('reads a checksum mismatch and says status was blocked', function()
    local r = report.parse(lines(GRADLE_MISMATCH))
    assert.are.equal('mismatch', report.state_of(r, '2', 'shop'))
    assert.is_nil(report.state_of(r, '1', 'shop'))
    assert.is_true(report.blocked(r))
    assert.is_truthy(r.error:find('Validation Failed', 1, true))
  end)

  it('keeps the database message of a failed change set and does not count it as run', function()
    local r = report.parse(lines(GRADLE_UPDATE_FAILED))
    local failure = 'ERROR: relation "public.nope" does not exist'
      .. ' [Failed SQL: (0) ALTER TABLE public.nope ADD x INTEGER]'

    assert.are.same({ ['3::shop'] = true }, r.ran)
    assert.are.equal(failure, r.failed['4::shop'])

    local state, detail = report.state_of(r, '4', 'shop')
    assert.are.equal('failed', state)
    assert.is_truthy(detail:find('relation "public.nope"', 1, true))
  end)
end)

describe('liquibase history', function()
  it('reads nothing from output that is not a history table', function()
    assert.are.same({}, report.history(lines(fixture.text('liquibase/output/not-a-history.txt'))))
  end)

  it('lists the change sets the database holds, without the header', function()
    assert.are.same({ ['1::shop'] = true, ['2::shop'] = true }, report.history(lines(HISTORY)))
  end)

  it('takes a Maven table with log prefixes the same way', function()
    local prefixed = lines(HISTORY)
    prefixed[1] = '[INFO] ' .. prefixed[1]
    assert.are.same({ ['1::shop'] = true, ['2::shop'] = true }, report.history(prefixed))
  end)

  it('fills in what a blocked status could not say: the rest is applied or pending', function()
    local r = report.parse(lines(GRADLE_MISMATCH))
    report.with_history(r, report.history(lines(HISTORY)), SETS)
    assert.are.equal('applied', report.state_of(r, '1', 'shop'))
    assert.are.equal('mismatch', report.state_of(r, '2', 'shop'))
    assert.are.equal('pending', report.state_of(r, '3', 'shop'))
    assert.are.equal('Liquibase: 1 applied, 1 pending, 1 checksum mismatch', report.summary(r, SETS))
  end)
end)

describe('liquibase change sets that run more than once', function()
  local function sets(files)
    local _, log = require('java-tools.tools.liquibase.replay').get(project(files))
    return log.changesets
  end

  local function volatile(found)
    return vim.tbl_map(function(cs)
      return cs.volatile
    end, found)
  end

  it('are volatile with runAlways, runOnChange or a context, in every format', function()
    local yaml = sets {
      ['pom.xml'] = support.POM,
      [support.MASTER] = fixture.text('liquibase/setup/changelog-volatile.yaml'),
    }
    local xml = sets {
      ['pom.xml'] = support.POM,
      [support.DIR .. 'db.changelog-master.xml'] = fixture.text('liquibase/setup/changelog-volatile.xml'),
    }
    local sql = sets {
      ['pom.xml'] = support.POM,
      [support.DIR .. 'db.changelog-master.sql'] = fixture.text('liquibase/setup/changelog-volatile.sql'),
    }

    assert.same({ true, true, false }, volatile(yaml))
    assert.same({ true, true, false }, volatile(xml))
    assert.same({ true, false }, volatile(sql))
  end)

  it('stay unknown, not pending, while a checksum mismatch blocks status', function()
    local r = report.parse(lines(GRADLE_MISMATCH))
    local all = {
      { id = '1', author = 'shop' },
      { id = '2', author = 'shop' },
      { id = '3', author = 'shop', volatile = true },
      { id = '4', author = 'shop' },
    }
    report.with_history(r, report.history(lines(HISTORY)), all)
    assert.is_nil(report.state_of(r, '3', 'shop'))
    assert.are.equal('pending', report.state_of(r, '4', 'shop'))
    assert.are.equal('Liquibase: 1 applied, 1 pending, 1 checksum mismatch, 1 unknown', report.summary(r, all))
  end)
end)
