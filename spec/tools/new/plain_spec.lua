local new = require('java-tools.tools.new')
local stub = require('spec.support.stub')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

---Runs the plain Java action with these answers and returns the folders it wrote and the errors it showed.
---@param name string
---@param parent string
---@return string[] errors
local function run_plain(name, parent)
  local errors = {}
  local answers = { name, parent }
  local n = 0

  local restore = stub.stub(ui, {
    input = function()
      n = n + 1

      return answers[n]
    end,
  })
  local restore_util = stub.stub(util, {
    error = function(msg)
      table.insert(errors, msg)
    end,
    notify = function() end,
  })
  local restore_new = stub.stub(new, { open_project = function() end })

  new.actions.plain.impl {}
  vim.wait(500, function()
    return false
  end, 20)
  restore()
  restore_util()
  restore_new()

  return errors
end

describe('new plain Java project', function()
  it('refuses a name that would leave the folder it was asked for', function()
    local outer = stub.dir()
    local parent = vim.fs.joinpath(outer, 'projects')
    vim.fn.mkdir(parent, 'p')

    local errors = run_plain('../escaped', parent)

    assert.equals(1, #errors)
    assert.is_false(util.exists(vim.fs.joinpath(outer, 'escaped')))
    assert.same({}, vim.fn.readdir(parent))
  end)

  it('refuses a name that would break the Java string it is printed in', function()
    local parent = stub.dir()

    local errors = run_plain('hi"); Runtime.getRuntime().exec("x', parent)

    assert.equals(1, #errors)
    assert.same({}, vim.fn.readdir(parent))
  end)

  it('writes the project for a plain name', function()
    local parent = stub.dir()

    assert.same({}, run_plain('hello-world_1.0', parent))
    assert.is_true(util.exists(vim.fs.joinpath(parent, 'hello-world_1.0', 'src', 'Main.java')))
  end)

  it('names only plain folder names', function()
    assert.is_true(new.plain_name('demo'))
    assert.is_false(new.plain_name('.hidden'))
    assert.is_false(new.plain_name('a/b'))
    assert.is_false(new.plain_name('-rf'))
    assert.is_false(new.plain_name(''))
  end)
end)
