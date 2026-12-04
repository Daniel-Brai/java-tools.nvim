local async = require('java-tools.core.async')
local support = require('spec.support.stub')

describe('picking from a list', function()
  local restores

  before_each(function()
    restores = {}
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('leaves insert mode a picker answered from, so the next file opens in normal mode', function()
    local stopped = 0

    restores[#restores + 1] = support.stub(vim.ui, {
      select = function(items, _, cb)
        vim.schedule(function()
          cb(items[2])
        end)
      end,
    })
    restores[#restores + 1] = support.stub(vim.fn, {
      mode = function()
        return 'i'
      end,
    })
    restores[#restores + 1] = support.stub(vim.cmd, {
      stopinsert = function()
        stopped = stopped + 1
      end,
    })

    local picked

    async.run(function()
      picked = async.select({ 'Synchronous', 'Asynchronous' }, { prompt = 'Logging' })
    end)

    vim.wait(500, function()
      return picked ~= nil
    end)

    assert.equal('Asynchronous', picked)
    assert.equal(1, stopped)
  end)

  it('stays in normal mode when the picker answered from it', function()
    local stopped = 0

    restores[#restores + 1] = support.stub(vim.ui, {
      select = function(items, _, cb)
        vim.schedule(function()
          cb(items[1])
        end)
      end,
    })
    restores[#restores + 1] = support.stub(vim.cmd, {
      stopinsert = function()
        stopped = stopped + 1
      end,
    })

    local picked

    async.run(function()
      picked = async.select({ 'Synchronous', 'Asynchronous' }, { prompt = 'Logging' })
    end)

    vim.wait(500, function()
      return picked ~= nil
    end)

    assert.equal('Synchronous', picked)
    assert.equal(0, stopped)
  end)
end)
