local config = require('java-tools.config.internal')
local jvms = require('java-tools.core.jvms')
local lint_on_run = require('java-tools.tools.jvm.lint_on_run')
local stub = require('spec.support.stub')
local util = require('java-tools.core.util')

describe('lint when an app starts', function()
  local restore, errors, warnings, major

  before_each(function()
    errors, warnings, major = {}, {}, 17
    lint_on_run.reset()

    local undo = {
      stub.stub(util, {
        error = function(msg)
          table.insert(errors, msg)
        end,
        warn = function(msg)
          table.insert(warnings, msg)
        end,
      }),
      stub.stub(jvms, {
        major = function()
          return major
        end,
      }),
    }

    restore = function()
      for _, f in ipairs(undo) do
        f()
      end

      config.tool('jvm').lint_on_run = nil
    end
  end)

  after_each(function()
    restore()
  end)

  it('says nothing for clean or missing options', function()
    lint_on_run.check({ name = 'a', vm_options = '-Xmx1g' }, '/w')
    lint_on_run.check({ name = 'b' }, '/w')
    lint_on_run.check({ name = 'c', vm_options = '' }, '/w')

    assert.same({}, errors)
    assert.same({}, warnings)
  end)

  it('says nothing when it is turned off', function()
    config.tool('jvm').lint_on_run = false
    lint_on_run.check({ name = 'a', vm_options = '-XX:+UseConcMarkSweepGC' }, '/w')

    assert.same({}, errors)
  end)

  it('says nothing when the jvm tool is disabled', function()
    config.tool('jvm').enabled = false
    lint_on_run.check({ name = 'a', vm_options = '-XX:+UseConcMarkSweepGC' }, '/w')
    config.tool('jvm').enabled = nil

    assert.same({}, errors)
  end)

  it('says nothing when the Java is unknown', function()
    major = nil
    lint_on_run.check({ name = 'a', vm_options = '-XX:+UseConcMarkSweepGC' }, '/w')

    assert.same({}, errors)
  end)

  it('tells once per configuration', function()
    local cfg = { name = 'a', vm_options = '-XX:+UseConcMarkSweepGC' }
    lint_on_run.check(cfg, '/w')
    lint_on_run.check(cfg, '/w')
    lint_on_run.check({ name = 'b', vm_options = '-XX:+UseConcMarkSweepGC' }, '/w')

    assert.equal(2, #errors)
  end)

  it('calls a refused flag an error that names the lint action', function()
    lint_on_run.check({ name = 'shop', vm_options = '-XX:+UseConcMarkSweepGC' }, '/w')

    assert.equal(1, #errors)
    assert.is_truthy(errors[1]:find("won't start", 1, true))
    assert.is_truthy(errors[1]:find(':Java jvm lint', 1, true))
    assert.same({}, warnings)
  end)

  it('puts the warnings in one message', function()
    lint_on_run.check({ name = 'shop', vm_options = '-XX:+PrintGCDetails -XX:MaxPermSize=1m' }, '/w')

    assert.same({}, errors)
    assert.equal(1, #warnings)
    assert.is_truthy(warnings[1]:find('PrintGCDetails', 1, true))
    assert.is_truthy(warnings[1]:find('MaxPermSize', 1, true))
  end)

  it('reports an error and warnings of one configuration separately', function()
    lint_on_run.check({ name = 'shop', vm_options = '-XX:+UseConcMarkSweepGC -XX:PermSize=1m' }, '/w')

    assert.equal(1, #errors)
    assert.equal(1, #warnings)
  end)
end)

describe('lint hook of the run tool', function()
  local process = require('java-tools.tools.run.process')
  local trust = require('java-tools.core.trust')
  local checked, restore

  before_each(function()
    checked = {}

    local undo = {
      stub.stub(trust, {
        permit = function()
          return true
        end,
      }),
      stub.stub(lint_on_run, {
        check = function(cfg)
          table.insert(checked, cfg.name)
        end,
      }),
      stub.stub(process, {
        start_junit = function() end,
        find = function()
          error('stop here')
        end,
      }),
    }

    restore = function()
      for _, f in ipairs(undo) do
        f()
      end
    end
  end)

  after_each(function()
    restore()
  end)

  it('does not lint a JUnit configuration', function()
    pcall(process.start, { name = 'tests', type = 'junit' }, '/w')

    assert.same({}, checked)
  end)

  it('lints a configuration before it launches', function()
    local ok, err = pcall(process.start, { name = 'shop', type = 'application' }, '/w')

    assert.is_false(ok)
    assert.is_truthy(tostring(err):find('stop here', 1, true))
    assert.same({ 'shop' }, checked)
  end)
end)
