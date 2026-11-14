local async = require('java-tools.core.async')
local fixture = require('spec.support.fixture')
local process = require('java-tools.tools.run.process')
local runtimes = require('java-tools.core.runtimes')
local source = require('java-tools.tools.run.source')
local support = require('spec.support.stub')
local util = require('java-tools.core.util')

---Runs `fn` as java-tools runs a command, and waits for it.
local function within(fn)
  local done = false

  async.run(function()
    fn()
    done = true
  end)
  vim.wait(60000, function()
    return done
  end, 20)
end

describe('debugging a configuration', function()
  local restores, launched, said

  before_each(function()
    launched, said = {}, {}
    restores = {
      support.modules {
        dap = {
          run = function(launch)
            launched[#launched + 1] = launch
          end,
        },
      },
      support.stub(util, {
        warn = function(msg)
          said[#said + 1] = msg
        end,
      }),
    }
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('says nvim-dap is needed, and starts nothing', function()
    restores[#restores + 1] = support.modules { dap = false }
    within(function()
      process.debug({ name = 'Inventory', type = 'application', main = 'a.Inventory' }, '/p')
    end)

    assert.same({ 'Debugging needs nvim-dap. Install mfussenegger/nvim-dap.' }, said)
    assert.same({}, launched)
  end)

  it('launches a main of a build through the java adapter, with its terminal', function()
    restores[#restores + 1] = support.stub(require('java-tools.tools.run.process.command'), {
      java_of = function()
        return '/jdk/bin/java'
      end,
    })
    within(function()
      process.debug({
        name = 'Inventory',
        type = 'application',
        main = 'com.example.shelf.Inventory',
        project = 'shelf',
        vm_options = '-Xmx256m -Dx=1',
        args = '--a --b',
        profiles = 'dev',
        env = { K = 'v' },
      }, '/p')
    end)
    vim.wait(500, function()
      return #launched > 0
    end, 10)

    assert.same({
      type = 'java',
      request = 'launch',
      name = 'Inventory',
      mainClass = 'com.example.shelf.Inventory',
      projectName = 'shelf',
      vmArgs = '-Xmx256m -Dx=1',
      args = '--a --b --spring.profiles.active=dev',
      env = { K = 'v' },
      cwd = '/p',
      javaExec = '/jdk/bin/java',
      console = 'integratedTerminal',
    }, launched[1])
  end)

  it('launches a source file from the classes compiled with -g', function()
    restores[#restores + 1] = support.stub(source, {
      debug_config = function(cfg)
        return { type = 'java', request = 'launch', name = cfg.name, mainClass = 'Hello' }
      end,
    })
    within(function()
      process.debug({ name = 'Hello', type = 'source', main = '/p/Hello.java' }, '/p')
    end)
    vim.wait(500, function()
      return #launched > 0
    end, 10)

    assert.equal('Hello', launched[1].mainClass)
    assert.equal('integratedTerminal', launched[1].console)
  end)

  it('starts nothing for a source file that cannot compile', function()
    restores[#restores + 1] = support.stub(source, {
      debug_config = function()
        return nil
      end,
    })
    within(function()
      process.debug({ name = 'Hello', type = 'source', main = '/p/Hello.java' }, '/p')
    end)
    vim.wait(100)

    assert.same({}, launched)
  end)
end)

describe('debugging a source file', function()
  it('compiles with -g into the cache and launches the class from there', function()
    local jdk = runtimes.jdk(25)

    if not jdk or jdk.major ~= 25 then
      return pending('no JDK 25 installed')
    end

    local dir = fixture.project('run/source/compact')
    local cfg = { name = 'Hello', type = 'source', main = dir .. '/Hello.java', jdk = jdk.path, args = 'one two' }
    local launch

    within(function()
      launch = source.debug_config(cfg)
    end)

    assert.is_truthy(launch)

    local shown = vim.deepcopy(launch)
    shown.classPaths = nil

    assert.same({
      type = 'java',
      request = 'launch',
      name = 'Hello',
      mainClass = 'Hello',
      projectName = '',
      modulePaths = {},
      vmArgs = '',
      args = 'one two',
      cwd = dir,
      javaExec = jdk.java,
    }, shown)
    assert.equal(1, #launch.classPaths)
    assert.equal(1, vim.fn.filereadable(launch.classPaths[1] .. '/Hello.class'))

    -- Compiled with -g, the class file names its local variables.
    local javap = { jdk.path .. '/bin/javap', '-c', '-p', '-l', '-cp', launch.classPaths[1], 'Hello' }
    local out = vim.system(javap, { text = true }):wait()

    assert.truthy(out.stdout:find('LocalVariableTable', 1, true))
    assert.truthy(out.stdout:find('LHello;', 1, true))
  end)

  it('says why a file that cannot compile cannot be debugged', function()
    local said = {}
    local restore = support.stub(util, {
      warn = function(msg)
        said[#said + 1] = msg
      end,
    })
    local launch

    within(function()
      launch = source.debug_config { name = 'Gone', type = 'source', main = '/nonexistent/Gone.java' }
    end)
    restore()

    assert.is_nil(launch)
    assert.equal(1, #said)
  end)
end)
