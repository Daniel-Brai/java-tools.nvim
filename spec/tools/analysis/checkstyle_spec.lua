-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local checkstyle = require('java-tools.tools.analysis.checkstyle')
local suppress = require('java-tools.tools.analysis.suppress')
local support = require('spec.support.analysis')
local util = require('java-tools.core.util')
local fixture = support.fixture

local make_project = support.make_project

local CONFIG = fixture('checkstyle-config.xml')

local finding = { tool = 'checkstyle', code = 'MagicNumber', row = 3 }

---@param extra table<string, string>
---@return string root
local function root_with(extra)
  return make_project(vim.tbl_extend('force', { ['pom.xml'] = '<project></project>' }, extra))
end

describe('analysis: Checkstyle without a way to suppress', function()
  it('explains when no configuration file is found', function()
    local root = root_with {}
    local actions = suppress.checkstyle_actions(root, finding)

    assert.equal('missing', checkstyle.state(root).kind)
    assert.equal(1, #actions)
    assert.equal(suppress.EXPLAIN_COMMAND, actions[1].command.command)
    assert.is_nil(actions[1].edit)
    assert.truthy(actions[1].command.arguments[1]:find('No Checkstyle configuration file', 1, true))
  end)

  it('explains instead of editing the built-in Sun configuration', function()
    local root = root_with {
      ['pom.xml'] = '<project><configLocation>sun_checks.xml</configLocation></project>',
    }
    local actions = suppress.checkstyle_actions(root, finding)

    assert.equal('builtin', checkstyle.state(root).kind)
    assert.equal(suppress.EXPLAIN_COMMAND, actions[1].command.command)
    assert.truthy(actions[1].command.arguments[1]:find("can't be edited", 1, true))
    assert.is_nil(suppress.option(root, finding))
  end)

  it('has nothing to add for the built-in Google configuration, which allows annotations', function()
    local root = root_with {
      ['pom.xml'] = '<project><configLocation>google_checks.xml</configLocation></project>',
    }

    assert.same({}, suppress.checkstyle_actions(root, finding))
    assert.equal('annotation', suppress.option(root, finding).kind)
  end)

  it('refuses a configuration that has no TreeWalker', function()
    local edits, why = checkstyle.allow_edits('<module name="Checker"></module>')

    assert.is_nil(edits)
    assert.truthy(why:find('TreeWalker', 1, true))
    assert.is_nil(checkstyle.allow_edits('not xml at all'))
  end)

  it('only offers other tools nothing', function()
    local root = root_with { ['checkstyle.xml'] = CONFIG }

    assert.same({}, suppress.checkstyle_actions(root, { tool = 'pmd', code = 'X' }))
  end)
end)

describe('analysis: allowing @SuppressWarnings in the Checkstyle configuration', function()
  it('offers the action on a configuration with neither filter', function()
    local root = root_with { ['checkstyle.xml'] = CONFIG }
    local actions = suppress.checkstyle_actions(root, finding)

    assert.equal('allow', checkstyle.state(root).kind)
    assert.equal('Allow @SuppressWarnings in checkstyle.xml', actions[1].title)
    assert.same({ vim.fs.joinpath(root, 'checkstyle.xml') }, actions[1].command.arguments)
    assert.is_nil(suppress.option(root, finding))
  end)

  it('adds the filter under Checker and the holder under TreeWalker, then suppressing works', function()
    local root = root_with { ['checkstyle.xml'] = CONFIG }
    local path = vim.fs.joinpath(root, 'checkstyle.xml')

    assert.is_true(checkstyle.allow(path))
    assert.equal(fixture('checkstyle-config.xml.expected'), util.read_file(path))
    assert.equal('checkstyle:magicnumber', suppress.option(root, finding).value)
    assert.same({}, suppress.checkstyle_actions(root, finding))
  end)

  it('adds only what is missing, and nothing the second time', function()
    local filter_only = fixture('checkstyle-config-filter-only.xml')
    local edits = checkstyle.allow_edits(filter_only)

    assert.equal(1, #edits)
    assert.truthy(edits[1].lines[1]:find('SuppressWarningsHolder', 1, true))

    local root = root_with { ['checkstyle.xml'] = CONFIG }
    local path = vim.fs.joinpath(root, 'checkstyle.xml')
    checkstyle.allow(path)

    assert.same({}, checkstyle.allow_edits(util.read_file(path)))
  end)

  it('follows the configLocation the build names', function()
    local root = root_with {
      ['pom.xml'] = '<project><configLocation>quality/rules.xml</configLocation></project>',
      ['quality/rules.xml'] = CONFIG,
    }

    assert.equal(vim.fs.joinpath(root, 'quality/rules.xml'), checkstyle.state(root).path)
  end)
end)
