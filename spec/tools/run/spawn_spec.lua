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

describe('the log window of an app', function()
  local process = require('java-tools.tools.run.process')
  local code

  ---An app with a log buffer of its own.
  local function app(id, name)
    local a = { id = id, name = name, buf = vim.api.nvim_create_buf(false, true) }
    process.apps[id] = a

    return a
  end

  before_each(function()
    vim.cmd('silent only')
    code = vim.api.nvim_get_current_win()
  end)

  after_each(function()
    process.apps = {}
    vim.cmd('silent only')
  end)

  describe('after a TermOpen autocmd starts insert mode', function()
    local stopped, restores

    ---Insert mode as a TermOpen `startinsert` leaves it, in a terminal or in the code.
    local function insert_in(terminal)
      restores = {
        support.stub(spawn, {
          KEEP_NORMAL_MS = 50,
          in_terminal = function()
            return terminal
          end,
        }),
        support.stub(vim.fn, {
          mode = function()
            return 'i'
          end,
        }),
        support.stub(vim.cmd, {
          stopinsert = function()
            stopped = stopped + 1
          end,
        }),
      }
    end

    local function settle()
      vim.wait(100, function()
        return false
      end)

      for _, restore in ipairs(restores) do
        restore()
      end
    end

    before_each(function()
      stopped = 0
    end)

    it('leaves insert mode the user was already in', function()
      insert_in(false)
      spawn.keep_normal(false)
      settle()

      assert.equal(0, stopped)
    end)

    it('leaves insert mode in a terminal the user is in', function()
      insert_in(true)
      spawn.keep_normal(true)
      settle()

      assert.equal(0, stopped)
    end)

    it('ends insert mode that starts a moment after the terminal', function()
      insert_in(false)
      spawn.keep_normal(true)
      vim.wait(20, function()
        return false
      end)

      local before = stopped
      vim.api.nvim_exec_autocmds('ModeChanged', { pattern = 'n:i' })
      settle()

      assert.is_true(stopped > before)
    end)

    it('ends insert mode that started by itself in the code', function()
      insert_in(false)
      spawn.keep_normal(true)
      settle()

      assert.equal(1, stopped)
    end)
  end)

  it('never enters the log, so a BufEnter autocmd on terminals cannot fire', function()
    local entered = 0
    local group = vim.api.nvim_create_augroup('spawn_spec_enter', { clear = true })

    vim.api.nvim_create_autocmd('BufEnter', {
      group = group,
      callback = function(ev)
        if ev.buf ~= vim.api.nvim_win_get_buf(code) then
          entered = entered + 1
        end
      end,
    })

    spawn.show(app(1, 'Shop'))
    vim.api.nvim_del_augroup_by_id(group)

    assert.equal(0, entered)
    assert.equal(code, vim.api.nvim_get_current_win())
  end)

  it('opens at the bottom and leaves the cursor in the code', function()
    spawn.show(app(1, 'Shop'))

    assert.equal(2, #vim.api.nvim_tabpage_list_wins(0))
    assert.equal(code, vim.api.nvim_get_current_win())

    local log = vim.tbl_filter(function(w)
      return w ~= code
    end, vim.api.nvim_tabpage_list_wins(0))[1]

    assert.is_true(vim.fn.win_screenpos(log)[1] > vim.fn.win_screenpos(code)[1])
  end)

  it('is taken over by the next run of the same app', function()
    local first, second = app(1, 'Shop'), app(2, 'Shop')

    spawn.show(first)
    spawn.show(second)

    local wins = vim.api.nvim_tabpage_list_wins(0)

    assert.equal(2, #wins)
    assert.equal(code, vim.api.nvim_get_current_win())
    assert.is_true(vim.tbl_contains(vim.tbl_map(vim.api.nvim_win_get_buf, wins), second.buf))
  end)

  it('is not taken over by another app', function()
    spawn.show(app(1, 'Shop'))
    spawn.show(app(2, 'Orders'))

    assert.equal(3, #vim.api.nvim_tabpage_list_wins(0))
    assert.equal(code, vim.api.nvim_get_current_win())
  end)
end)
