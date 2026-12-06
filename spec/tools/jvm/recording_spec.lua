local fixture = require('spec.support.fixture')
local jvms = require('java-tools.core.jvms')
local recording = require('java-tools.tools.jvm.recording')
local stub = require('spec.support.stub')

describe('recording summary', function()
  local restore, ran

  before_each(function()
    ran = {}
    restore = stub.stub(jvms, {
      run = function(cmd)
        table.insert(ran, table.concat(cmd, ' '))

        if cmd[2] == 'print' then
          return fixture.text('jvm/jfr-gc-pauses.txt')
        elseif cmd[3] == 'gc' then
          return nil, 'no such view'
        end

        return 'line one\nline two'
      end,
    })
  end)

  after_each(function()
    restore()
  end)

  it('says when a jfr command fails and goes on', function()
    local lines = recording.summarise('jfr', '/x.jfr', 21)

    assert.is_truthy(vim.tbl_contains(lines, 'jfr failed: no such view'))
    assert.is_truthy(vim.tbl_contains(lines, '== Hot methods =='))
    assert.equal(3, #ran)
  end)

  it('shows the GC pause numbers and not the events before Java 21', function()
    local lines = recording.summarise('jfr', '/x.jfr', 17)

    assert.equal('jfr print --events jdk.GCPhasePause /x.jfr', ran[2])
    assert.is_truthy(vim.tbl_contains(lines, '3 pauses, 815.7 ms in total, 800.0 ms the longest.'))
    assert.is_false(vim.tbl_contains(lines, 'jdk.GCPhasePause {'))
  end)

  it('starts with the file and the summary', function()
    local lines = recording.summarise('jfr', '/x.jfr', 21)

    assert.equal('Flight recording /x.jfr', lines[1])
    assert.equal('== Summary ==', lines[3])
    assert.equal('line one', lines[5])
  end)
end)
