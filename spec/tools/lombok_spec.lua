local fixture = require('spec.support.fixture')
local install = require('java-tools.core.install')
local jdtls = require('java-tools.core.jdtls')
local lombok = require('java-tools.tools.lombok')
local stub = require('spec.support.stub')
local trust = require('java-tools.core.trust')

describe('lombok delombok', function()
  local command, restores

  ---Runs delombok on the Person class of a project with jdtls running, and records the command.
  ---@param trusted boolean
  ---@return string[]|nil
  local function delombok(trusted)
    local root = fixture.project('lombok/project')
    local file = vim.fs.joinpath(root, 'src', 'main', 'java', 'demo', 'Person.java')

    -- A buffer with the file's name: opening the file would start the plugin for the specs after this one.
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, file)
    vim.api.nvim_set_current_buf(buf)
    command = nil
    restores = {
      stub.stub(trust, {
        trusted = function()
          return trusted
        end,
      }),
      stub.stub(install, {
        path = function()
          return '/opt/lombok'
        end,
      }),
      stub.stub(jdtls, {
        client = function()
          return {}
        end,
        execute = function(_, _, cb)
          cb(nil, { classpaths = { vim.fs.joinpath(root, 'lib', 'plugin.jar') } })
        end,
      }),
      stub.stub(vim, {
        system = function(cmd)
          command = cmd
        end,
      }),
    }

    lombok.actions.delombok.impl()

    for _, restore in ipairs(restores) do
      restore()
    end

    return command
  end

  it('puts the jars of a trusted project on the classpath', function()
    local cmd = delombok(true)

    assert.truthy(vim.iter(cmd):any(function(a)
      return a:find('--classpath=', 1, true) ~= nil
    end))
  end)

  it('leaves the jars of a project that is not trusted off it', function()
    local cmd = delombok(false)

    assert.is_nil(vim.iter(cmd):find(function(a)
      return a:find('--classpath', 1, true) ~= nil or a:find('plugin.jar', 1, true) ~= nil
    end))
  end)
end)
