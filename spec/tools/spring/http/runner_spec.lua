local support = require('spec.support.stub')
local env = require('java-tools.tools.spring.http.env')
local runner = require('java-tools.tools.spring.http.runner')
local util = require('java-tools.core.util')
local stub, dir = support.stub, support.dir

describe('http runner', function()
  local calls, warned, restores, plugins

  ---Installs fake plugins and a configured runner for one test.
  ---@param installed { rest?: boolean, kulala?: boolean }
  ---@param chosen? string
  local function setup(installed, chosen)
    for _, restore in ipairs(plugins) do
      restore()
    end

    plugins = {}
    plugins[#plugins + 1] = support.modules {
      ['rest-nvim'] = installed.rest and {} or false,
      ['rest-nvim.request'] = installed.rest and {
        run = function(name)
          calls[#calls + 1] = 'rest:' .. (name or 'cursor')
        end,
      } or false,
      ['rest-nvim.parser'] = installed.rest and {
        get_request_names = function()
          return { 'one', 'two' }
        end,
      } or false,
      kulala = installed.kulala and {
        run = function()
          calls[#calls + 1] = 'kulala:run'
        end,
        run_all = function()
          calls[#calls + 1] = 'kulala:run_all'
        end,
      } or false,
    }
    plugins[#plugins + 1] = stub(require('java-tools.config.internal'), {
      tool = function()
        return { runner = chosen }
      end,
    })
  end

  before_each(function()
    calls, warned, restores, plugins = {}, {}, {}, {}
    restores[1] = stub(util, {
      warn = function(msg)
        warned[#warned + 1] = msg
      end,
      error = function(msg)
        warned[#warned + 1] = msg
      end,
    })
  end)

  after_each(function()
    for _, restore in ipairs(plugins) do
      restore()
    end

    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('has no runner when neither plugin is installed, and says what to install', function()
    setup {}

    assert.is_nil(runner.pick())
    assert.is_false(runner.available())
    assert.has_no.errors(runner.run)
    assert.has_no.errors(runner.run_all)
    assert.same({}, calls)
    assert.equal(2, #warned)
    assert.truthy(warned[1]:find('Install rest.nvim or kulala.nvim', 1, true))
  end)

  it('uses only the runner the config names, even when the other is installed', function()
    setup({ rest = true }, 'kulala')
    assert.is_nil(runner.pick())

    setup({ kulala = true }, 'rest')
    assert.is_nil(runner.pick())
  end)

  it('ignores a runner name it does not know', function()
    setup({ kulala = true }, 'curl')
    assert.equal('kulala', runner.pick().NAME)
  end)

  it('picks the runner the config names when both are installed', function()
    setup({ rest = true, kulala = true }, 'kulala')
    runner.run()
    assert.same({ 'kulala:run' }, calls)
  end)

  it('prefers rest.nvim, then kulala.nvim, by default', function()
    setup { rest = true, kulala = true }
    assert.equal('rest', runner.pick().NAME)

    setup { kulala = true }
    assert.equal('kulala', runner.pick().NAME)
  end)

  it('reports a runner that fails instead of raising', function()
    setup { rest = true }
    plugins[#plugins + 1] = support.modules {
      ['rest-nvim.request'] = {
        run = function()
          error('curl is missing')
        end,
      },
    }

    assert.has_no.errors(runner.run)
    assert.truthy(warned[1]:find('rest failed', 1, true))
  end)

  it('runs the request under the cursor and the whole file through the runner', function()
    setup { rest = true }
    runner.run()
    runner.run_all()

    assert.same({ 'rest:cursor', 'rest:one', 'rest:two' }, calls)

    setup({ kulala = true }, 'kulala')
    calls = {}
    runner.run()
    runner.run_all()

    assert.same({ 'kulala:run', 'kulala:run_all' }, calls)
  end)

  it('keeps an env file you picked for rest.nvim', function()
    local d = dir()
    env.update(d, { host = 'http://localhost:9191' })
    vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(d, 'Mine.http')))
    vim.b._rest_nvim_env_file = '/my/own.env'
    setup { rest = true }

    runner.run()

    assert.equal('/my/own.env', vim.b._rest_nvim_env_file)
  end)

  it('gives rest.nvim the local environment for this buffer only, never the session', function()
    local d = dir()
    env.update(d, { host = 'http://localhost:9191', token = '' })
    vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(d, 'Orders.http')))
    local saved = vim.env.host
    vim.env.host = 'mine'
    setup { rest = true }

    runner.run()

    local file = vim.b._rest_nvim_env_file
    assert.truthy(file, 'rest.nvim got no env file')
    assert.equal('mine', vim.env.host)
    assert.truthy(vim.list_contains(vim.fn.readfile(file), 'host=http://localhost:9191'))
    assert.equal('rw-------', vim.fn.getfperm(file))
    vim.env.host = saved
  end)

  it('selects the local environment for kulala unless the user picked one', function()
    local d = dir()
    env.update(d, { host = 'http://localhost:8080' })
    vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(d, 'Orders.http')))
    local saved = vim.g.kulala_selected_env
    setup { kulala = true }

    vim.g.kulala_selected_env = nil
    runner.run()
    assert.equal('local', vim.g.kulala_selected_env)

    vim.g.kulala_selected_env = 'prod'
    runner.run()
    assert.equal('prod', vim.g.kulala_selected_env)

    vim.g.kulala_selected_env = saved
  end)
end)

describe('http code lens', function()
  local lens = require('java-tools.tools.spring.http.lens')
  local index = require('java-tools.java.index')

  local restores

  before_each(function()
    restores = {}
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  local function setup(installed, built)
    local mapping = {
      verb = 'GET',
      path = '/orders',
      path_file = '/p/Orders.java',
      method = { row = 1, col = 4 },
    }
    local other = vim.tbl_extend('force', mapping, { path_file = '/p/Other.java' })

    restores[#restores + 1] = support.modules {
      kulala = installed and { run = function() end },
      ['rest-nvim'] = false,
    }
    restores[#restores + 1] = stub(index, {
      is_built = function()
        return built
      end,
      model = function()
        return { mappings = { mapping, other } }
      end,
    })
  end

  local ctx = { filetype = 'java', root = '/p', path = '/p/Orders.java', lines = { '@GetMapping', '  list()' } }

  it('shows nothing without a runner', function()
    setup(false, true)
    assert.is_nil(lens.code_lens(ctx))
  end)

  it('waits for the index instead of guessing', function()
    setup(true, false)
    assert.is_nil(lens.code_lens(ctx))
  end)

  it('shows nothing in files that are not Java', function()
    setup(true, true)
    assert.is_nil(lens.code_lens(vim.tbl_extend('force', ctx, { filetype = 'yaml' })))
  end)

  it('puts a Send request lens on the controller methods of the buffer only', function()
    setup(true, true)
    local found = lens.code_lens(ctx)

    assert.equal(1, #found)
    assert.equal('Send request', found[1].command.title)
    assert.equal(1, found[1].range.start.line)
    assert.same({ root = '/p', path = '/p/Orders.java', row = 1 }, found[1].command.arguments[1])
  end)
end)
