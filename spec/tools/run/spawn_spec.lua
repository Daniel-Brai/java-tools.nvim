local spawn = require('java-tools.tools.run.process.spawn')
local support = require('spec.support.stub')
local util = require('java-tools.core.util')

describe('run tool start notices', function()
  local said, restores

  ---Runs a fixture script as an app and waits until `cond` holds or the app has ended.
  local function run(name, script, cond)
    local app = { id = 1, name = name, status = 'starting', cmd = { 'sh', 'spec/fixtures/run/apps/' .. script } }

    spawn.spawn(app, {}, vim.fn.getcwd())
    vim.wait(4000, function()
      return cond(app)
    end, 50)

    return app
  end

  before_each(function()
    said = {}
    restores = {
      support.stub(util, {
        notify = function(msg)
          said[#said + 1] = msg
        end,
      }),
      support.stub(require('java-tools.tools.run.panel'), { render = function() end }),
      support.stub(spawn, { UP_AFTER_MS = 300 }),
    }
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('never calls an app up when it exits right after starting', function()
    local app = run('BatchApplication', 'batch.sh', function(a)
      return a.status == 'exited' and #said > 0
    end)

    vim.wait(500, function()
      return false
    end)

    assert.equal('exited', app.status)
    assert.same({ 'BatchApplication started, ran and exited' }, said)
  end)

  it('calls a web app up on its port once it keeps running', function()
    local app = run('OrdersApplication', 'web.sh', function()
      return #said > 0
    end)

    app.stopping = true
    vim.fn.jobstop(app.job)
    vim.wait(2000, function()
      return app.status ~= 'running'
    end, 50)

    assert.same({ 'OrdersApplication is up on port 8081' }, said)
    assert.equal('exited', app.status)
  end)
end)
