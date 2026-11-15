local discover = require('java-tools.tools.test.runner.discover')
local handlers = require('java-tools.core.jdtls.handlers')
local jdtls = require('java-tools.core.jdtls')
local runner = require('java-tools.tools.test.runner')
local util = require('java-tools.core.util')

describe('running tests while jdtls indexes', function()
  local client = { id = 9, root_dir = '/work/big-build' }
  local warned, saved

  before_each(function()
    warned = {}
    saved = { util.warn, discover.find_items, jdtls.client }
    util.warn = function(msg)
      table.insert(warned, msg)
    end
    discover.find_items = function()
      return {}
    end
    jdtls.client = function()
      return client
    end
    -- A run writes every modified buffer first, so earlier specs' buffers must be gone.
    vim.cmd('silent! %bwipeout!')
    vim.cmd('enew')
    vim.bo.filetype = 'java'
  end)

  after_each(function()
    util.warn, discover.find_items, jdtls.client = unpack(saved)
    handlers.status[client.root_dir] = nil
    vim.cmd('bwipeout!')
  end)

  it('says jdtls is still indexing when it finds no tests yet', function()
    handlers.status[client.root_dir] = 'indexing'
    runner.run('class')
    vim.wait(200, function()
      return #warned > 0
    end, 5)

    assert.same({ 'No tests found yet: jdtls is still indexing' }, warned)
  end)

  it('keeps the plain message once jdtls is ready', function()
    handlers.status[client.root_dir] = 'ready'
    runner.run('class')
    vim.wait(200, function()
      return #warned > 0
    end, 5)

    assert.same({ 'No tests found here' }, warned)
  end)
end)
