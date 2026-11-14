local commands = require('java-tools.core.commands')
local config = require('java-tools.config.internal')
local keys = require('java-tools.core.commands.keys')
local support = require('spec.support.stub')
local tools = require('java-tools.core.tools')

---Every tool of the plugin, loaded from its folder, with the name the registry gives it.
---@return java-tools.Tool[]
local function all_tools()
  local list = {}

  for name, kind in vim.fs.dir('lua/java-tools/tools') do
    local tool = kind == 'directory' and require('java-tools.tools.' .. name)

    if tool then
      tool.name = name
      table.insert(list, tool)

      for _, child in ipairs(tool.tools or {}) do
        local sub = require(('java-tools.tools.%s.%s'):format(name, child))
        sub.name = child
        table.insert(list, sub)
      end
    end
  end

  return list
end

describe('the keys of running and debugging from the code', function()
  local restores

  ---Every key of the real tools, by action id.
  ---@param keymaps? table|false
  local function by_id(keymaps)
    if keymaps == nil then
      keymaps = { prefix = '<leader>j' }
    end

    restores[#restores + 1] = support.stub(config, { keymaps = keymaps })
    restores[#restores + 1] = support.stub(tools, { all = all_tools })
    local by = {}

    for _, k in ipairs(keys.key_list()) do
      by[k.id] = k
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

  it('has a key for every run and debug action, under the prefix', function()
    local by = by_id()
    local expected = {
      ['run.play'] = '<leader>jxp',
      ['run.play_debug'] = '<leader>jxP',
      ['run.debug'] = '<leader>jxd',
      ['debug.start'] = '<leader>jdd',
      ['debug.breakpoint'] = '<leader>jdb',
      ['debug.condition'] = '<leader>jdB',
      ['debug.logpoint'] = '<leader>jdl',
      ['debug.continue'] = '<leader>jdc',
      ['debug.step_over'] = '<leader>jdn',
      ['debug.step_into'] = '<leader>jdi',
      ['debug.step_out'] = '<leader>jdo',
      ['debug.run_to_cursor'] = '<leader>jdr',
      ['debug.evaluate'] = '<leader>jde',
      ['debug.ui'] = '<leader>jdu',
      ['debug.terminate'] = '<leader>jdx',
    }

    for id, lhs in pairs(expected) do
      assert.equal(lhs, by[id] and by[id].lhs, id)
    end
  end)

  it('clashes with no other key', function()
    local seen = {}

    for _, k in pairs(by_id()) do
      local at = ('%s %s'):format(k.lhs, table.concat(k.ft, ','))

      assert.is_nil(seen[at], at .. ' is taken by ' .. tostring(seen[at]) .. ' and ' .. k.id)
      seen[at] = k.id
    end
  end)

  it('lets the user move any of them', function()
    local by = by_id {
      prefix = '<leader>j',
      ['debug.step_over'] = '<F10>',
      ['debug.step_into'] = '<F11>',
      ['run.play'] = '<F5>',
      ['run.play_debug'] = '<S-F5>',
    }

    assert.equal('<F10>', by['debug.step_over'].lhs)
    assert.equal('<F11>', by['debug.step_into'].lhs)
    assert.equal('<F5>', by['run.play'].lhs)
    assert.equal('<S-F5>', by['run.play_debug'].lhs)
    assert.equal('<leader>jdc', by['debug.continue'].lhs)
  end)

  it('lets the user drop any of them', function()
    local by = by_id { prefix = '<leader>j', ['debug.logpoint'] = false, ['run.play'] = false }

    assert.is_nil(by['debug.logpoint'])
    assert.is_nil(by['run.play'])
    assert.is_truthy(by['debug.breakpoint'])
  end)

  it('moves them all with the prefix', function()
    local by = by_id { prefix = '<M-j>' }

    assert.equal('<M-j>dn', by['debug.step_over'].lhs)
    assert.equal('<M-j>xp', by['run.play'].lhs)
  end)

  it('sets no key at all when keymaps is false', function()
    assert.same({}, by_id(false))
  end)

  it('evaluates in normal and visual mode, and every other key in normal mode', function()
    local by = by_id()

    assert.same({ 'n', 'x' }, by['debug.evaluate'].mode)
    assert.equal('n', by['debug.step_over'].mode)
  end)

  it('applies in Java buffers, with a description which-key can show', function()
    local by = by_id()

    assert.same({ 'java' }, by['debug.step_over'].ft)
    assert.equal('Step over', by['debug.step_over'].desc)
    assert.equal('Debug', keys.GROUPS.d)
    assert.equal('Run and apps', keys.GROUPS.x)
  end)

  it('has a <Plug> mapping for each action, whatever the keys are', function()
    restores[#restores + 1] = support.stub(tools, { all = all_tools })
    commands.define_plugs()

    for _, name in ipairs { 'breakpoint', 'step_over', 'step_into', 'step_out', 'continue', 'terminate', 'ui' } do
      assert.is_truthy(vim.fn.maparg(keys.plug('debug', name), 'n') ~= '', name)
    end

    assert.is_truthy(vim.fn.maparg(keys.plug('debug', 'evaluate'), 'x') ~= '')
    assert.is_truthy(vim.fn.maparg(keys.plug('run', 'play'), 'n') ~= '')
    assert.is_truthy(vim.fn.maparg(keys.plug('run', 'play_debug'), 'n') ~= '')
  end)
end)
