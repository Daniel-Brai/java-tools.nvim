local common = require('java-tools.tools.spring.openapi.actions.common')
local fixture = require('spec.support.fixture')
local stub = require('spec.support.stub')
local tools = require('java-tools.tools.spring.openapi.actions.tools')
local trust = require('java-tools.core.trust')
local util = require('java-tools.core.util')

describe('openapi validate', function()
  local root, restore_system, restore_root, runs

  before_each(function()
    root = fixture.project('trust/project')
    runs = {}
    restore_system = stub.stub(vim, {
      system = function(cmd, opts)
        table.insert(runs, { cmd = cmd, cwd = opts.cwd })
      end,
    })
    restore_root = stub.stub(common, {
      root = function()
        return root
      end,
    })
  end)

  after_each(function()
    restore_system()
    restore_root()
  end)

  it('does not start Redocly in a project that is not trusted, since it loads the plugins its config names', function()
    local restore_trust = stub.stub(trust, {
      trusted = function()
        return false
      end,
    })
    local restore_fn = stub.stub(vim.fn, {
      executable = function()
        return 1
      end,
    })
    local errors = {}
    local restore_util = stub.stub(util, {
      error = function(msg)
        table.insert(errors, msg)
      end,
    })

    tools.validate { vim.fs.joinpath(root, 'openapi.yaml') }
    restore_util()
    restore_fn()
    restore_trust()

    assert.same({}, runs)
    assert.equals(1, #errors)
    assert.truthy(errors[1]:find('not trusted', 1, true))
  end)

  it('runs Redocly in the folder of a trusted project', function()
    local restore_fn = stub.stub(vim.fn, {
      executable = function()
        return 1
      end,
    })

    tools.validate { vim.fs.joinpath(root, 'openapi.yaml') }
    restore_fn()

    assert.equals(1, #runs)
    assert.equals(root, runs[1].cwd)
    assert.equals('redocly', runs[1].cmd[1])
  end)
end)
