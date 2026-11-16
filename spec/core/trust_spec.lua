local fixture = require('spec.support.fixture')
local term = require('java-tools.core.term')
local trust = require('java-tools.core.trust')
local util = require('java-tools.core.util')

describe('trust: commands in a project folder', function()
  local trusted

  before_each(function()
    trusted = trust.trusted
  end)

  after_each(function()
    trust.trusted = trusted
  end)

  it('are refused in the folder of a build whose project is not trusted', function()
    local root = fixture.project('trust/project')

    trust.trusted = function()
      return false
    end

    assert.is_false(trust.allows(root))
    assert.is_false(trust.allows(vim.fs.joinpath(root, 'src')))
  end)

  it('are allowed in a trusted project and in a folder with no build', function()
    local root = fixture.project('trust/project')
    local plain = vim.fn.tempname()
    vim.fn.mkdir(plain, 'p')

    trust.trusted = function()
      return false
    end

    assert.is_true(trust.allows(plain))

    trust.trusted = function()
      return true
    end

    assert.is_true(trust.allows(root))
  end)

  it('never reach the build terminal of an untrusted project', function()
    local root = fixture.project('trust/project')
    local jobstart, error_ = vim.fn.jobstart, util.error
    local started, errors = 0, {}

    trust.trusted = function()
      return false
    end
    vim.fn.jobstart = function()
      started = started + 1
      return 0
    end
    util.error = function(msg)
      table.insert(errors, msg)
    end

    local ok = pcall(term.run, { './mvnw', 'package' }, { cwd = root, title = 'mvn package' })
    vim.fn.jobstart, util.error = jobstart, error_

    assert.is_true(ok)
    assert.equal(0, started)
    assert.equal(1, #errors)
    assert.truthy(errors[1]:find('not trusted', 1, true))
  end)

  it('never start in the background in an untrusted project, and the caller still hears back', function()
    local root = fixture.project('trust/project')
    local system = vim.system
    local started = 0
    local code, err

    trust.trusted = function()
      return false
    end
    vim.system = function()
      started = started + 1
    end

    term.background({ 'mvn', 'dependency:tree' }, root, function(c, _, e)
      code, err = c, e
    end)
    vim.wait(1000, function()
      return code ~= nil
    end)
    vim.system = system

    assert.equal(0, started)
    assert.equal(-1, code)
    assert.truthy(err:find('not trusted', 1, true))
  end)
end)

describe('trust: running project code', function()
  local trusted, warn, said

  before_each(function()
    trusted, warn, said = trust.trusted, util.warn, {}
    util.warn = function(msg)
      said[#said + 1] = msg
    end
  end)

  after_each(function()
    trust.trusted, util.warn = trusted, warn
  end)

  it('refuses an app, a debug session or tests of an untrusted project, and says how to allow it', function()
    local root = fixture.project('trust/project')

    trust.trusted = function()
      return false
    end

    assert.is_false(trust.permit(root, 'Running ShopApplication'))
    assert.truthy(said[1]:find('Running ShopApplication runs code from this project', 1, true))
    assert.truthy(said[1]:find(':Java trust yes', 1, true))
  end)

  it('never starts an app of an untrusted project', function()
    local root = fixture.project('trust/project')
    local process = require('java-tools.tools.run.process')
    local started = false

    trust.trusted = function()
      return false
    end

    local restore = require('spec.support.stub').stub(require('java-tools.tools.run.process.spawn'), {
      spawn = function()
        started = true
      end,
    })

    process.start({ name = 'ShopApplication', type = 'application', main = 'com.shop.ShopApplication' }, root)
    restore()

    assert.is_false(started)
    assert.equal(1, #said)
  end)

  it('lets a trusted project and a folder with no build run', function()
    local plain = vim.fn.tempname()
    vim.fn.mkdir(plain, 'p')

    trust.trusted = function()
      return true
    end

    assert.is_true(trust.permit(fixture.project('trust/project'), 'Running tests'))
    assert.is_true(trust.permit(plain, 'Running Hello'))
    assert.same({}, said)
  end)
end)
