local support = require('spec.support.stub')
local config = require('java-tools.config.internal')
local keys = require('java-tools.core.commands.keys')
local tools = require('java-tools.core.tools')

describe('keymaps from the config', function()
  local restores

  ---A tool with one keyed action and one without a key.
  local TOOL = {
    name = 'run',
    keys = { { 'xx', 'run' } },
    actions = {
      run = { desc = 'Run', impl = function() end },
      import = { desc = 'Import run configurations', impl = function() end },
    },
  }

  ---@param keymaps table|false
  local function with(keymaps)
    restores[#restores + 1] = support.stub(config, { keymaps = keymaps })
    restores[#restores + 1] = support.stub(tools, {
      all = function()
        return { TOOL }
      end,
    })

    local by = {}

    for _, k in ipairs(keys.key_list()) do
      by[k.id] = k.lhs
    end

    return by
  end

  before_each(function()
    restores = {}
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('sets no keys at all when keymaps is false', function()
    assert.same({}, with(false))
  end)

  it('drops a key set to false', function()
    assert.same({}, with { ['run.run'] = false })
  end)

  it('ignores a name that is not an action', function()
    assert.same({ ['run.run'] = '<leader>jxx' }, with { ['run.nothing'] = '<F9>' })
  end)

  it('puts every default key under the prefix', function()
    assert.same({ ['run.run'] = '<M-r>xx' }, with { prefix = '<M-r>' })
  end)

  it('moves a key the config names', function()
    assert.same({ ['run.run'] = '<F5>' }, with { ['run.run'] = '<F5>' })
  end)

  it('gives a key to an action that has none by default', function()
    local by = with { ['run.import'] = '<leader>ri' }

    assert.equal('<leader>ri', by['run.import'])
    assert.equal('<leader>jxx', by['run.run'])
  end)
end)

describe('keys that are not under the prefix', function()
  local restores

  local TOOL = {
    name = 'test',
    keys = { { ']t', 'next', absolute = true }, { 'tt', 'run' } },
    actions = {
      next = { desc = 'Next', impl = function() end },
      run = { desc = 'Run', impl = function() end },
    },
  }

  local function with(keymaps)
    restores = {
      support.stub(config, { keymaps = keymaps }),
      support.stub(tools, {
        all = function()
          return { TOOL }
        end,
      }),
    }

    local by = {}

    for _, k in ipairs(keys.key_list()) do
      by[k.id] = k.lhs
    end

    return by
  end

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('stays as it is with any prefix', function()
    assert.same({ ['test.next'] = ']t', ['test.run'] = '<M-r>tt' }, with { prefix = '<M-r>' })
  end)

  it('moves when the config names it, and drops when set to false', function()
    assert.same({ ['test.next'] = '<F7>', ['test.run'] = '<leader>jtt' }, with { ['test.next'] = '<F7>' })
    assert.same({ ['test.run'] = '<leader>jtt' }, with { ['test.next'] = false })
  end)
end)
