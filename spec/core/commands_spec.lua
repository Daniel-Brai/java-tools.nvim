local support = require('spec.support.stub')
local commands = require('java-tools.core.commands')
local tools = require('java-tools.core.tools')
local util = require('java-tools.core.util')

describe(':Java {tool}', function()
  local ran, picked, restores

  ---Registers one fake tool for the test.
  ---@param default? string
  local function tool(default)
    local fake = {
      name = 'fake',
      default = default,
      actions = {
        upgrade = {
          desc = 'Upgrade',
          impl = function(args)
            ran[#ran + 1] = 'upgrade:' .. table.concat(args, ' ')
          end,
        },
        review = {
          desc = 'Review',
          impl = function()
            ran[#ran + 1] = 'review'
          end,
        },
      },
    }

    restores[#restores + 1] = support.stub(tools, {
      get = function(name)
        return name == 'fake' and fake or nil
      end,
    })
  end

  local function run(...)
    commands.run { fargs = { ... }, range = 0, line1 = 1, line2 = 1, bang = false }
  end

  before_each(function()
    ran, picked, restores = {}, {}, {}
    restores[1] = support.stub(vim.ui, {
      select = function(items)
        picked[#picked + 1] = items
      end,
    })
    restores[2] = support.stub(util, { error = function() end })
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('picks among the actions when the default names no action', function()
    tool('missing')
    run('fake')

    assert.same({}, ran)
    assert.same({ { 'review', 'upgrade' } }, picked)
  end)

  it('picks among the actions of a tool without a default', function()
    tool()
    run('fake')

    assert.same({}, ran)
    assert.equal(1, #picked)
  end)

  it('runs the default action of a tool named alone', function()
    tool('upgrade')
    run('fake')

    assert.same({ 'upgrade:' }, ran)
    assert.same({}, picked)
  end)

  it('runs a named action instead of the default, with its arguments', function()
    tool('upgrade')
    run('fake', 'review')
    run('fake', 'upgrade', 'boot-3')

    assert.same({ 'review', 'upgrade:boot-3' }, ran)
  end)

  it('opens the upgrade picker for :Java migrate', function()
    assert.equal('upgrade', require('java-tools.tools.migrate').default)
  end)
end)
