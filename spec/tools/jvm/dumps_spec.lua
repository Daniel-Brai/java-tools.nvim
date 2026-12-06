local config = require('java-tools.config.internal')
local dumps = require('java-tools.tools.jvm.dumps')
local fixture = require('spec.support.fixture')
local jvms = require('java-tools.core.jvms')
local stub = require('spec.support.stub')
local target = require('java-tools.tools.jvm.target')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

describe('heap dump', function()
  local restore, root, ran, asked, answer, started, messages

  before_each(function()
    root = vim.fn.tempname()
    ran, asked, started, messages = {}, {}, {}, {}
    answer = false

    local function say(msg)
      table.insert(messages, msg)
    end

    local undo = {
      stub.stub(target, {
        pick = function()
          return { root = root, pid = 4242, jcmd = 'jcmd', major = 25 }
        end,
      }),
      stub.stub(jvms, {
        run = function(cmd)
          table.insert(ran, cmd[3])

          if cmd[3] == 'GC.heap_info' then
            return fixture.text('jvm/heap-info-g1-25.txt')
          end

          return 'done'
        end,
      }),
      stub.stub(ui, {
        confirm = function(question)
          table.insert(asked, question)
          return answer
        end,
      }),
      stub.stub(vim, {
        system = function(cmd)
          table.insert(started, cmd)
        end,
      }),
      stub.stub(util, { notify = say, warn = say, error = say }),
    }

    restore = function()
      for _, f in ipairs(undo) do
        f()
      end

      config.tool('jvm').hprof_viewer = nil
    end
  end)

  after_each(function()
    restore()
  end)

  it('does not dump when the answer is no', function()
    dumps.heap_dump()

    assert.equal(1, #asked)
    assert.same({ 'GC.heap_info' }, ran)
    assert.is_nil(vim.uv.fs_stat(root))
    assert.same({}, started)
  end)

  it('shows the heap size in the question', function()
    dumps.heap_dump()

    assert.is_truthy(asked[1]:find('The heap uses 8.9 MB of 64.0 MB.', 1, true))
    assert.is_truthy(asked[1]:find('pauses pid 4242', 1, true))
  end)

  it('dumps to .java-tools/dumps when the answer is yes, and only names the file without a viewer', function()
    answer = true
    dumps.heap_dump()

    assert.same({ 'GC.heap_info', 'GC.heap_dump' }, ran)
    assert.is_true(vim.wait(500, function()
      return #messages > 0 and messages[#messages]:find('The heap dump is at', 1, true) ~= nil
    end))
    assert.is_truthy(messages[#messages]:find(root .. '/.java-tools/dumps/', 1, true))
    assert.same({}, started)
  end)

  it('starts the viewer of the config with the dump after it', function()
    answer = true
    config.tool('jvm').hprof_viewer = { 'sh', '-c' }
    dumps.heap_dump()

    assert.is_true(vim.wait(500, function()
      return #started > 0
    end))
    assert.equal('sh', started[1][1])
    assert.is_truthy(started[1][3]:find('%.hprof$'))
    assert.is_truthy(started[1][3]:find(root .. '/.java-tools/dumps/', 1, true))
  end)
end)
