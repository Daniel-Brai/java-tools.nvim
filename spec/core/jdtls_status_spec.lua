local handlers = require('java-tools.core.jdtls.handlers')

describe('jdtls status while it indexes', function()
  local root = '/work/big-build'
  local client = { id = 7, root_dir = root }
  local get_client_by_id = vim.lsp.get_client_by_id
  local default_progress = vim.lsp.handlers['$/progress']
  local slow, quiet = handlers.SLOW_MS, handlers.QUIET_MS

  local function progress(kind, token)
    handlers.handlers['$/progress'](nil, { token = token, value = { kind = kind, title = 'Building' } }, {
      client_id = client.id,
    })
  end

  local function status_is(expected)
    return vim.wait(500, function()
      return handlers.status[root] == expected
    end, 5)
  end

  before_each(function()
    handlers.SLOW_MS, handlers.QUIET_MS = 40, 40
    handlers.status[root] = 'ready'
    handlers.busy[root] = nil
    vim.lsp.handlers['$/progress'] = function() end
    vim.lsp.get_client_by_id = function()
      return client
    end
  end)

  after_each(function()
    handlers.SLOW_MS, handlers.QUIET_MS = slow, quiet
    handlers.status[root] = nil
    handlers.busy[root] = nil
    vim.lsp.get_client_by_id = get_client_by_id
    vim.lsp.handlers['$/progress'] = default_progress
  end)

  it('says indexing while a job runs long and ready when none is left', function()
    progress('begin', 'build')
    assert.is_true(status_is('indexing'))

    progress('end', 'build')
    assert.is_true(status_is('ready'))
  end)

  it('stays indexing between two jobs that follow each other', function()
    progress('begin', 'import')
    assert.is_true(status_is('indexing'))

    progress('end', 'import')
    progress('begin', 'build')
    vim.wait(120, function()
      return false
    end, 10)

    assert.equal('indexing', handlers.status[root])

    progress('end', 'build')
    assert.is_true(status_is('ready'))
  end)

  it('keeps a small project ready when its jobs end quickly', function()
    progress('begin', 'validate')
    progress('end', 'validate')
    vim.wait(120, function()
      return false
    end, 10)

    assert.equal('ready', handlers.status[root])
  end)

  it('does not call a server that is still starting ready', function()
    handlers.status[root] = 'starting'
    progress('begin', 'init')
    progress('end', 'init')
    vim.wait(120, function()
      return false
    end, 10)

    assert.equal('starting', handlers.status[root])
  end)
end)
