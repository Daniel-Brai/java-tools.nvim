local session = require('java-tools.tools.debug.session')
local support = require('spec.support.stub')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

describe('the debug keys', function()
  local restores, said, calls, running, dap

  ---A stand-in for nvim-dap that records what it is asked.
  local function fake()
    local listeners = { after = { event_initialized = {} }, before = { event_terminated = {}, event_exited = {} } }
    local d = { listeners = listeners }

    d.session = function()
      return running and {} or nil
    end

    local steps = { 'toggle_breakpoint', 'continue', 'step_over', 'step_into', 'step_out', 'run_to_cursor' }
    table.insert(steps, 'terminate')

    for _, name in ipairs(steps) do
      d[name] = function()
        calls[#calls + 1] = name
      end
    end

    d.set_breakpoint = function(condition, hit, log)
      calls[#calls + 1] = { 'set_breakpoint', condition, hit, log }
    end

    return d
  end

  before_each(function()
    said, calls, running = {}, {}, false
    dap = fake()
    restores = {
      support.modules { dap = dap },
      support.stub(util, {
        warn = function(msg)
          said[#said + 1] = msg
        end,
      }),
    }
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  describe('without nvim-dap', function()
    before_each(function()
      restores[#restores + 1] = support.modules { dap = false }
    end)

    it('says nvim-dap is needed, whatever key was pressed', function()
      session.toggle_breakpoint()
      session.continue()
      session.terminate()
      session.toggle_ui()

      assert.same({
        'Debugging needs nvim-dap. Install mfussenegger/nvim-dap.',
        'Debugging needs nvim-dap. Install mfussenegger/nvim-dap.',
        'Debugging needs nvim-dap. Install mfussenegger/nvim-dap.',
        'Debugging needs nvim-dap. Install mfussenegger/nvim-dap.',
      }, said)
    end)

    it('has no session', function()
      assert.is_false(session.active())
    end)
  end)

  describe('with nvim-dap and no session', function()
    it('toggles a breakpoint, which needs no session', function()
      session.toggle_breakpoint()

      assert.same({ 'toggle_breakpoint' }, calls)
    end)

    it('says there is nothing to step when no program is being debugged', function()
      session.continue()
      session.step_over()
      session.step_into()
      session.step_out()
      session.run_to_cursor()
      session.terminate()
      session.evaluate { range = 0 }

      assert.same({}, calls)
      assert.equal(7, #said)
      assert.truthy(said[1]:find('No debug session', 1, true))
    end)
  end)

  describe('with a session', function()
    before_each(function()
      running = true
    end)

    it('steps, continues and ends the session', function()
      session.continue()
      session.step_over()
      session.step_into()
      session.step_out()
      session.run_to_cursor()
      session.terminate()

      assert.same({ 'continue', 'step_over', 'step_into', 'step_out', 'run_to_cursor', 'terminate' }, calls)
      assert.same({}, said)
      assert.is_true(session.active())
    end)

    it('sets a conditional breakpoint from what is typed', function()
      restores[#restores + 1] = support.stub(ui, {
        prompt = function(_, done)
          done('count > 2')
        end,
      })
      session.conditional_breakpoint()

      assert.same({ { 'set_breakpoint', 'count > 2' } }, calls)
    end)

    it('sets a logpoint from what is typed, and nothing from an empty answer', function()
      local answers = { 'value is {x}', '' }

      restores[#restores + 1] = support.stub(ui, {
        prompt = function(_, done)
          done(table.remove(answers, 1))
        end,
      })
      session.logpoint()
      session.logpoint()

      assert.same({ { 'set_breakpoint', nil, nil, 'value is {x}' } }, calls)
    end)

    it('shows the value of the word under the cursor in nvim-dap-ui when it is there', function()
      local asked = {}

      restores[#restores + 1] = support.modules {
        dapui = {
          eval = function(expr)
            asked[#asked + 1] = expr or 'cursor'
          end,
        },
      }
      session.evaluate { range = 0 }

      assert.same({ 'cursor' }, asked)
    end)

    it("evaluates the selection with nvim-dap's own hover without nvim-dap-ui", function()
      local asked = {}

      restores[#restores + 1] = support.modules {
        dapui = false,
        ['dap.ui.widgets'] = {
          hover = function(expr)
            asked[#asked + 1] = expr or 'cursor'
          end,
        },
      }
      restores[#restores + 1] = support.stub(vim.fn, {
        getregion = function()
          return { 'a + b' }
        end,
      })
      session.evaluate { range = 2 }
      session.evaluate { range = 0 }

      assert.same({ 'a + b', 'cursor' }, asked)
    end)
  end)

  describe('showing the values', function()
    local opened

    before_each(function()
      opened = {}
      restores[#restores + 1] = support.modules {
        dapui = {
          open = function()
            opened[#opened + 1] = 'open'
          end,
          close = function()
            opened[#opened + 1] = 'close'
          end,
        },
        ['nvim-dap-virtual-text'] = false,
      }
    end)

    it('clears the values nvim-dap-virtual-text left in the code when the program ends', function()
      local cleared = 0

      restores[#restores + 1] = support.modules {
        ['nvim-dap-virtual-text.virtual_text'] = {
          clear_virtual_text = function()
            cleared = cleared + 1
          end,
        },
      }

      session.watch()
      dap.listeners.before.event_terminated['java-tools.debug.ui']()

      assert.equal(1, cleared)
    end)

    it('opens nvim-dap-ui when the program starts and closes it when it ends', function()
      session.watch()
      dap.listeners.after.event_initialized['java-tools.debug.ui']()
      dap.listeners.before.event_terminated['java-tools.debug.ui']()
      dap.listeners.before.event_exited['java-tools.debug.ui']()

      assert.same({ 'open', 'close', 'close' }, opened)
    end)

    it('sets nvim-dap-ui up with its defaults when nobody did', function()
      local setup = 0
      local first = true

      restores[#restores + 1] = support.modules {
        dapui = {
          open = function()
            if first then
              first = false
              error('not set up')
            end

            opened[#opened + 1] = 'open'
          end,
          setup = function()
            setup = setup + 1
          end,
        },
      }
      session.watch()
      dap.listeners.after.event_initialized['java-tools.debug.ui']()

      assert.equal(1, setup)
      assert.same({ 'open' }, opened)
    end)

    it('opens the scopes in a sidebar without nvim-dap-ui, and closes them when the program ends', function()
      local events = {}

      restores[#restores + 1] = support.modules {
        dapui = false,
        ['dap.ui.widgets'] = {
          scopes = {},
          sidebar = function()
            return {
              open = function()
                events[#events + 1] = 'open'
              end,
              close = function()
                events[#events + 1] = 'close'
              end,
            }
          end,
        },
      }
      session.watch()
      dap.listeners.after.event_initialized['java-tools.debug.ui']()
      dap.listeners.before.event_terminated['java-tools.debug.ui']()
      dap.listeners.before.event_exited['java-tools.debug.ui']()

      assert.same({ 'open', 'close' }, events)
    end)

    it('toggles nvim-dap-ui, or else the sidebar', function()
      local toggled = 0

      restores[#restores + 1] = support.modules {
        dapui = {
          toggle = function()
            toggled = toggled + 1
          end,
        },
      }
      session.toggle_ui()
      assert.equal(1, toggled)

      local events = {}

      restores[#restores + 1] = support.modules {
        dapui = false,
        ['dap.ui.widgets'] = {
          scopes = {},
          sidebar = function()
            return {
              open = function()
                events[#events + 1] = 'open'
              end,
              close = function()
                events[#events + 1] = 'close'
              end,
            }
          end,
        },
      }
      session.toggle_ui()
      session.toggle_ui()

      assert.same({ 'open', 'close' }, events)
    end)

    it('sets nvim-dap-virtual-text up when it is installed and nobody did', function()
      local setup = 0

      dap.listeners.before.event_stopped = {}
      restores[#restores + 1] = support.modules {
        ['nvim-dap-virtual-text'] = {
          setup = function()
            setup = setup + 1
          end,
        },
      }
      session.watch()
      dap.listeners.before.event_stopped['nvim-dap-virtual-text'] = function() end
      session.watch()

      assert.equal(1, setup)
    end)
  end)
end)
