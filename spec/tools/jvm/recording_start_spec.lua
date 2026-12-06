local fixture = require('spec.support.fixture')
local jvms = require('java-tools.core.jvms')
local recording = require('java-tools.tools.jvm.recording')
local stub = require('spec.support.stub')
local target = require('java-tools.tools.jvm.target')
local util = require('java-tools.core.util')

describe('starting a recording by the Java of the JVM', function()
  local restore, ran, warnings, t

  before_each(function()
    ran, warnings = {}, {}

    local undo = {
      stub.stub(target, {
        pick = function()
          return t
        end,
      }),
      stub.stub(jvms, {
        run = function(cmd)
          table.insert(ran, cmd[3])
          return 'Started recording 1'
        end,
      }),
      stub.stub(util, {
        warn = function(msg)
          table.insert(warnings, msg)
        end,
        notify = function() end,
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

  it('refuses Java 8 before update 262 and Java 9 and 10', function()
    for _, jvm in ipairs { { major = 8, update = 252 }, { major = 9 }, { major = 10 } } do
      t = vim.tbl_extend('force', { root = '/w', pid = 1, jcmd = 'jcmd' }, jvm)
      recording.start()
    end

    assert.same({}, ran)
    assert.equal(3, #warnings)
  end)

  it('starts on Java 8 from 262, 17 and 25', function()
    for _, jvm in ipairs { { major = 8, update = 262 }, { major = 17 }, { major = 25 } } do
      t = vim.tbl_extend('force', { root = '/w', pid = 1, jcmd = 'jcmd' }, jvm)
      recording.start()
    end

    assert.same({ 'JFR.start', 'JFR.start', 'JFR.start' }, ran)
    assert.same({}, warnings)
  end)

  it('opens a recording with the jfr of the project JDK, gating views on its major', function()
    local steps = {}
    local undo = stub.stub(jvms, {
      jdk = function()
        return { major = 17 }
      end,
      tool = function()
        return 'jfr'
      end,
      run = function(cmd)
        table.insert(steps, cmd[2])
        return fixture.text('jvm/jfr-gc-pauses.txt')
      end,
    })
    local shown
    local undo_util = stub.stub(util, {
      scratch = function(name)
        shown = name
      end,
    })

    recording.open('/x/rec.jfr')
    assert.is_true(vim.wait(500, function()
      return shown ~= nil
    end))
    undo()
    undo_util()

    assert.same({ 'summary', 'print' }, steps)
  end)
end)
