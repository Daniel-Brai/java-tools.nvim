local handlers = require('java-tools.core.jdtls.handlers')
local jdtls = require('java-tools.core.jdtls')
local support = require('spec.support.stub')

describe('jdtls shutting down', function()
  it('ignores a capability jdtls registers after its client has gone', function()
    local result

    assert.has_no.errors(function()
      result = handlers.handlers['client/registerCapability'](nil, { registrations = {} }, { client_id = 99999 })
    end)

    assert.equal(vim.NIL, result)
  end)

  it('stops a jdtls that does not stop by itself once the grace period ends', function()
    local calls = {}
    local client = {
      stop = function(_, force)
        calls[#calls + 1] = force and 'force' or 'ask'
      end,
      is_stopped = function()
        return false
      end,
    }
    local restore = support.stub(vim.lsp, {
      get_clients = function()
        return { client }
      end,
    })
    local grace = jdtls.STOP_GRACE_MS
    jdtls.STOP_GRACE_MS = 20

    jdtls.stop()
    vim.wait(500, function()
      return #calls == 2
    end)

    jdtls.STOP_GRACE_MS = grace
    restore()

    assert.same({ 'ask', 'force' }, calls)
  end)

  it('leaves a jdtls alone once it has stopped by itself', function()
    local calls = {}
    local client = {
      stop = function(_, force)
        calls[#calls + 1] = force and 'force' or 'ask'
      end,
      is_stopped = function()
        return true
      end,
    }
    local restore = support.stub(vim.lsp, {
      get_clients = function()
        return { client }
      end,
    })
    local grace = jdtls.STOP_GRACE_MS
    jdtls.STOP_GRACE_MS = 20

    jdtls.stop()
    vim.wait(100, function()
      return false
    end)

    jdtls.STOP_GRACE_MS = grace
    restore()

    assert.same({ 'ask' }, calls)
  end)
end)
