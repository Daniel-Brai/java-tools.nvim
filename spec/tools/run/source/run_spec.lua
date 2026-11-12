local async = require('java-tools.core.async')
local fixture = require('spec.support.fixture')
local runtimes = require('java-tools.core.runtimes')
local source = require('java-tools.tools.run.source')

---Runs a fixture file on the JDK of a major version for real. The result is nil when the
---JDK is not installed.
---@return { code: integer, stdout: string, stderr: string }|nil
local function run_on(major, case, name)
  local jdk = runtimes.jdk(major)

  if not jdk or jdk.major ~= major then
    return nil
  end

  local dir = fixture.project('run/source/' .. case)
  local cfg = { name = name, type = 'source', main = dir .. '/' .. name .. '.java', jdk = jdk.path }
  local cmd, cwd

  async.run(function()
    cmd, cwd = source.command(cfg)
    cmd = cmd or false
  end)

  vim.wait(60000, function()
    return cmd ~= nil
  end, 50)

  assert.is_truthy(cmd, 'no command')
  assert.equal(dir, cwd)

  return vim.system(cmd, { cwd = cwd, text = true }):wait(60000)
end

describe('running a source file on a real JDK', function()
  it('runs a compact file on Java 25 with IO.println', function()
    local res = run_on(25, 'compact', 'Hello')

    if not res then
      return pending('no JDK 25 installed')
    end

    assert.equal(0, res.code)
    assert.equal('hello from a compact file\n', res.stdout)
  end)

  it('runs a compact file on Java 21 with the preview flags', function()
    local res = run_on(21, 'compact-system', 'Main')

    if not res then
      return pending('no JDK 21 installed')
    end

    assert.equal(0, res.code)
    assert.equal('hello from compact\n', res.stdout)
  end)

  it('does not run a compact file on Java 21 without the preview flags', function()
    local jdk = runtimes.jdk(21)

    if not jdk or jdk.major ~= 21 then
      return pending('no JDK 21 installed')
    end

    local dir = fixture.project('run/source/compact-system')
    local res = vim.system({ jdk.java, dir .. '/Main.java' }, { text = true }):wait(60000)

    assert.not_equal(0, res.code)
    assert.is_truthy(res.stderr:find('--enable-preview', 1, true))
  end)

  it('runs a file with sibling files on Java 25 through the source launcher', function()
    local res = run_on(25, 'multi', 'Main')

    if not res then
      return pending('no JDK 25 installed')
    end

    assert.equal(0, res.code)
    assert.equal('hello multi!\n', res.stdout)
  end)

  it('runs a file with sibling files on Java 21 through javac, only the files it uses', function()
    local res = run_on(21, 'multi', 'Main')

    if not res then
      return pending('no JDK 21 installed')
    end

    assert.equal(0, res.code)
    assert.equal('hello multi!\n', res.stdout)
  end)

  it('runs a compact file and its sibling on Java 21 through javac with preview', function()
    local res = run_on(21, 'compact-siblings', 'Main')

    if not res then
      return pending('no JDK 21 installed')
    end

    assert.equal(0, res.code)
    assert.equal('hello compact\n', res.stdout)
  end)

  it('keeps the compiled classes out of the sources', function()
    local jdk = runtimes.jdk(21)

    if not jdk or jdk.major ~= 21 then
      return pending('no JDK 21 installed')
    end

    local dir = fixture.project('run/source/multi')
    local before = vim.fn.glob(dir .. '/*', false, true)
    local cmd

    async.run(function()
      cmd = source.command { name = 'Main', type = 'source', main = dir .. '/Main.java', jdk = jdk.path } or false
    end)
    vim.wait(60000, function()
      return cmd ~= nil
    end, 50)

    assert.same(before, vim.fn.glob(dir .. '/*', false, true))
  end)
end)

describe('a source file as an app', function()
  local process = require('java-tools.tools.run.process')
  local support = require('spec.support.stub')
  local util = require('java-tools.core.util')
  local said, restores

  before_each(function()
    said = {}
    restores = {
      support.stub(util, {
        notify = function(msg)
          said[#said + 1] = msg
        end,
      }),
      support.stub(require('java-tools.tools.run.panel'), { render = function() end }),
      support.stub(require('java-tools.tools.run.configs'), { set_last = function() end }),
    }
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('shows its output and its exit, and is never called up', function()
    local jdk = runtimes.jdk(25)

    if not jdk or jdk.major ~= 25 then
      return pending('no JDK 25 installed')
    end

    local dir = fixture.project('run/source/compact')
    local app

    async.run(function()
      app = process.start({ name = 'Hello', type = 'source', main = dir .. '/Hello.java', jdk = jdk.path }, dir)
    end)

    vim.wait(30000, function()
      return app ~= nil and app.status == 'exited'
    end, 50)

    assert.equal('exited', app.status)
    assert.equal(0, app.code)

    local log = table.concat(vim.api.nvim_buf_get_lines(app.buf, 0, -1, false), '\n')
    assert.is_truthy(log:find('hello from a compact file'))
    assert.same({ 'Starting Hello' }, said)
  end)
end)
