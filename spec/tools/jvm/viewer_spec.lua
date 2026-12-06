local config = require('java-tools.config.internal')
local dumps = require('java-tools.tools.jvm.dumps')
local stub = require('spec.support.stub')
local util = require('java-tools.core.util')

describe('heap dump viewer', function()
  local restore, messages, started

  before_each(function()
    messages, started = {}, {}

    local function say(msg)
      table.insert(messages, msg)
    end

    local undo_system = stub.stub(vim, {
      system = function(cmd)
        table.insert(started, cmd)
      end,
    })
    local undo_util = stub.stub(util, { notify = say, warn = say })

    restore = function()
      undo_system()
      undo_util()
      config.tool('jvm').hprof_viewer = nil
    end
  end)

  after_each(function()
    restore()
  end)

  it('only says where the file is when no viewer is set', function()
    dumps.open_file('/work/.java-tools/dumps/a.hprof')

    assert.same({}, started)
    assert.same({ 'The heap dump is at /work/.java-tools/dumps/a.hprof' }, messages)
  end)

  it('does not start a viewer that is not installed', function()
    config.tool('jvm').hprof_viewer = 'no-such-viewer-for-java-tools'
    dumps.open_file('/x/a.hprof')

    assert.same({}, started)
    assert.is_truthy(messages[1]:find("isn't installed", 1, true))
    assert.is_truthy(messages[1]:find('/x/a.hprof', 1, true))
  end)

  it('gives the file as the last argument to an installed viewer', function()
    config.tool('jvm').hprof_viewer = { 'sh', '-c' }
    dumps.open_file('/x/a.hprof')

    assert.same({ { 'sh', '-c', '/x/a.hprof' } }, started)
    assert.same({}, messages)
  end)

  it('splits a viewer written as a string into words', function()
    config.tool('jvm').hprof_viewer = 'sh -c'
    dumps.open_file('/x/a.hprof')

    assert.same({ { 'sh', '-c', '/x/a.hprof' } }, started)
  end)
end)

describe('jvm config', function()
  it('takes a string or a list as the viewer and nothing else', function()
    local check = require('java-tools.config.check')

    assert.is_nil(check.jvm {})
    assert.is_nil(check.jvm { hprof_viewer = 'mat' })
    assert.is_nil(check.jvm { hprof_viewer = { 'visualvm', '--openfile' } })
    assert.is_truthy(check.jvm { hprof_viewer = 5 })
  end)
end)
