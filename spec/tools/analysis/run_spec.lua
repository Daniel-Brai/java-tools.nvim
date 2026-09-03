-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local detect = require('java-tools.tools.analysis.detect')
local project = require('java-tools.core.project')
local store = require('java-tools.tools.analysis.store')
local support = require('spec.support.analysis')
local util = require('java-tools.core.util')

local fixture = support.fixture
local make_project = support.make_project

describe('analysis: setup', function()
  local setup = require('java-tools.tools.analysis.setup')
  local central = require('java-tools.tools.maven.central')
  local original_latest, original_http

  before_each(function()
    original_latest, original_http = central.latest, util.http
    central.latest = function(_, _, cb)
      cb('9.9.9')
    end
    util.http = function(_, cb)
      cb('<metadata><release>6.6.6</release></metadata>')
    end
  end)

  after_each(function()
    central.latest, util.http = original_latest, original_http
  end)

  ---@param tool string
  ---@param files table<string, string>
  ---@return string root, boolean|nil ok
  local function add(tool, files)
    local root = make_project(files)
    local ok

    setup.add(root, tool, function(result)
      ok = result
    end)

    return root, ok
  end

  it('adds SpotBugs to a pom at the latest version, keeping what is there', function()
    local pom = fixture('pom-minimal.xml')
    local root, ok = add('spotbugs', { ['pom.xml'] = pom })
    local text = util.read_file(root .. '/pom.xml')

    assert.is_true(ok)
    assert.equal(fixture('pom-minimal.spotbugs.expected'), text)
    assert.is_true(detect.tools(project.get(root)).spotbugs)
  end)

  it('adds PMD into an existing build/plugins', function()
    local root, ok = add('pmd', { ['pom.xml'] = fixture('pom-other-plugin.xml') })
    local text = util.read_file(root .. '/pom.xml')

    assert.is_true(ok)
    assert.truthy(text:find('<artifactId>other</artifactId>', 1, true))
    assert.truthy(text:find('<ruleset>/category/java/errorprone.xml</ruleset>', 1, true))
    assert.equal(1, select(2, text:gsub('<plugins>', '')))
    assert.is_true(detect.tools(project.get(root)).pmd)
  end)

  it('adds SpotBugs to a Groovy script with the portal version and an XML report', function()
    local root, ok = add('spotbugs', { ['build.gradle'] = fixture('plain-plugins.gradle') })
    local text = util.read_file(root .. '/build.gradle')

    assert.is_true(ok)
    assert.truthy(text:find("id 'com.github.spotbugs' version '6.6.6'", 1, true))
    assert.truthy(text:find('required = true', 1, true))
    assert.is_true(detect.tools(project.get(root)).spotbugs)
  end)

  it('adds Gradle PMD without a version, in Kotlin too', function()
    local root, ok = add('pmd', { ['build.gradle.kts'] = fixture('java-plugin.gradle.kts') })
    local text = util.read_file(root .. '/build.gradle.kts')

    assert.is_true(ok)
    assert.equal(fixture('java-plugin.gradle.kts.expected'), text)
    assert.is_nil(text:find('version', 1, true))
  end)

  it('fails with a message when the version cannot be looked up', function()
    central.latest = function(_, _, cb)
      cb(nil)
    end

    local ok
    local notices = support.notices(function()
      ok = select(2, add('spotbugs', { ['pom.xml'] = '<project></project>' }))
    end)

    assert.is_false(ok)
    local said = 'Could not look up the latest version on Maven Central'
    assert.truthy(vim.list_contains(notices, said), vim.inspect(notices))
  end)

  it('fails without a plugins block in a Gradle script', function()
    local root = make_project { ['build.gradle'] = fixture('apply-plugin.gradle') }
    local ok
    local notices = support.notices(function()
      setup.add(root, 'spotbugs', function(result)
        ok = result
      end)
    end)

    assert.is_false(ok)
    assert.truthy(notices[1]:find('plugins {}', 1, true))
    assert.equal(fixture('apply-plugin.gradle'), util.read_file(root .. '/build.gradle'))
  end)

  it('leaves a build alone that has the tool', function()
    local pom = fixture('pom-pmd-only.xml')
    local root, ok

    support.notices(function()
      root, ok = add('pmd', { ['pom.xml'] = pom })
    end)

    assert.is_false(ok)
    assert.equal(pom, util.read_file(root .. '/pom.xml'))
  end)
end)

describe('analysis: runs', function()
  local run = require('java-tools.tools.analysis.run')
  local term = require('java-tools.core.term')
  local trust = require('java-tools.core.trust')
  local background, trusted, check
  local calls

  before_each(function()
    background, trusted, check = term.background, trust.trusted, trust.check
    calls = {}
    store.clear()
  end)

  after_each(function()
    term.background, trust.trusted, trust.check = background, trusted, check
    store.clear()
  end)

  ---Runs in place of the build: records the command, writes a report and calls back.
  ---@param fake fun(cmd: string[], cb: function)
  local function stub_build(fake)
    term.background = function(cmd, _, cb)
      table.insert(calls, cmd)
      fake(cmd, cb)
    end
  end

  local POM = fixture('pom-pmd-spotbugs.xml')

  it('runs each configured tool in turn and keeps what it reports', function()
    local root = make_project { ['pom.xml'] = POM }
    local pmd = fixture('pmd-maven.xml'):gsub('/work/maven', root)

    stub_build(function(cmd, cb)
      if vim.list_contains(cmd, 'pmd:pmd') then
        util.write_file(root .. '/target/pmd.xml', pmd)
      end

      cb(0, '', '')
    end)

    local notices = support.notices(function()
      run.run(root)
    end)

    assert.equal(2, #calls)
    assert.is_true(vim.list_contains(calls[1], 'spotbugs:spotbugs'))
    assert.is_true(vim.list_contains(calls[2], 'pmd:pmd'))
    assert.equal(2, #store.all(root))
    assert.truthy(notices[1]:find('spotbugs: the build wrote no report', 1, true))
    assert.equal('Analysis: pmd 2', notices[2])
  end)

  it('says so, and keeps the old findings, when the build writes no report', function()
    local root = make_project { ['pom.xml'] = POM }
    local path = root .. '/src/Account.java'
    local old = { tool = 'pmd', path = path, row = 0, col = 0, severity = 1, code = 'R', message = 'm' }
    store.replace(root, 'pmd', { old })
    stub_build(function(_, cb)
      cb(1, fixture('build-failure-compilation.log'), '')
    end)

    local notices = support.notices(function()
      run.run(root)
    end)

    assert.truthy(notices[1]:find('the build wrote no report (exit 1)', 1, true))
    assert.truthy(notices[1]:find('Compilation error in Account.java', 1, true))
    assert.equal(1, #store.of(path))
  end)

  it('deletes an old report before the run, so a stale one is never read', function()
    local root = make_project { ['pom.xml'] = POM, ['target/pmd.xml'] = fixture('pmd-maven.xml') }
    local present = {}

    stub_build(function(cmd, cb)
      present[cmd[#cmd]] = util.exists(root .. '/target/pmd.xml')
      cb(0, '', '')
    end)

    support.notices(function()
      run.run(root)
    end)

    assert.is_false(present['pmd:pmd'])
    assert.same({}, store.all(root))
  end)

  it('reads Error Prone from the build output and reports a build that failed early', function()
    local root = make_project { ['pom.xml'] = fixture('pom-errorprone-args.xml') }

    stub_build(function(_, cb)
      cb(0, (fixture('errorprone-maven.log'):gsub('/work/maven', root)), '')
    end)
    support.notices(function()
      run.run(root)
    end)

    assert.equal(2, #store.all(root))

    stub_build(function(_, cb)
      cb(1, 'BUILD FAILURE', '')
    end)
    local notices = support.notices(function()
      run.run(root)
    end)

    assert.truthy(notices[1]:find('failed before it reported anything', 1, true))
  end)

  it('does nothing and says how to set up when the build configures no tool', function()
    local root = make_project { ['pom.xml'] = '<project></project>' }

    stub_build(function()
      error('no build should run')
    end)

    local notices = support.notices(function()
      run.run(root)
    end)

    assert.truthy(notices[1]:find(':Java analysis setup', 1, true))
    assert.equal(0, #calls)
  end)

  it('never runs by itself on a project that is not trusted', function()
    local root = make_project { ['pom.xml'] = POM }

    trust.trusted = function()
      return false
    end
    stub_build(function(_, cb)
      cb(0, '', '')
    end)
    run.run(root, { auto = true })

    assert.equal(0, #calls)
  end)

  it('asks once on a request and does not run when the answer is no', function()
    local root = make_project { ['pom.xml'] = POM }
    local asked = 0

    trust.check = function(_, cb)
      asked = asked + 1
      cb(false)
    end
    stub_build(function(_, cb)
      cb(0, '', '')
    end)
    run.run(root)

    assert.equal(1, asked)
    assert.equal(0, #calls)
  end)

  it('ignores a request while a run is going', function()
    local root = make_project { ['pom.xml'] = POM }
    local finish

    stub_build(function(_, cb)
      finish = finish or cb
    end)

    local notices = support.notices(function()
      run.run(root)
      run.run(root)
    end)

    assert.equal(1, #calls)
    assert.truthy(notices[1]:find('already running', 1, true))

    -- Let the run end, so it does not block the specs after this one.
    stub_build(function(_, cb)
      cb(0, '', '')
    end)
    support.notices(function()
      finish(0, '', '')
    end)
  end)
end)
