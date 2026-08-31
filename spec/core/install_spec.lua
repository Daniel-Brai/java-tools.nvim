local config = require('java-tools.config.internal')
local install = require('java-tools.core.install')
local util = require('java-tools.core.util')
local version = require('java-tools.core.version')

local function tmpdir()
  local dir = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(dir, 'p')
  return dir
end

local function wait(start)
  local finished, a = false, nil

  start(function(x)
    finished, a = true, x
  end)

  assert.is_true(
    vim.wait(5000, function()
      return finished
    end, 10),
    'timed out'
  )

  return a
end

local function component(name)
  for _, c in ipairs(install.components) do
    if c.name == name then
      return c
    end
  end
end

local function fake_http(pages)
  local real = util.http

  util.http = function(url, cb, opts)
    vim.schedule(function()
      local body = pages[url]

      if not body then
        return cb(nil, 'HTTP 404')
      end

      if opts and opts.output then
        util.write_file(opts.output, body)
        return cb('')
      end

      cb(body)
    end)
  end

  return function()
    util.http = real
  end
end

describe('versions from outside', function()
  it('accepts plain versions and refuses anything that can climb out of a folder', function()
    assert.is_true(version.safe('1.18.48'))
    assert.is_true(version.safe('3.5.0-M1+build.2'))
    assert.is_false(version.safe('../../.ssh'))
    assert.is_false(version.safe('1.0/../x'))
    assert.is_false(version.safe('.hidden'))
    assert.is_false(version.safe('-rf'))
    assert.is_false(version.safe(''))
    assert.is_false(version.safe(nil))
  end)

  it('takes the release of maven-metadata.xml only when it is a safe version', function()
    assert.equals('1.2.3', version.maven_release('<metadata><release>1.2.3</release></metadata>'))
    assert.is_nil(version.maven_release('<release>../../etc</release>'))
    assert.is_nil(version.maven_release(nil))
  end)

  describe('in the installer', function()
    local saved, saved_dir

    before_each(function()
      saved, saved_dir = config.install.versions, config.install.dir
    end)

    after_each(function()
      config.install.versions, config.install.dir = saved, saved_dir
    end)

    it('does not delete or fetch anything for an unusable version', function()
      local dir = tmpdir()
      config.install.dir = dir
      util.write_file(dir .. '/lombok/keep/lombok.jar', 'x')

      local err = wait(function(done)
        install.install_one('lombok', '../keep', done)
      end)

      assert.truthy(err:find('not a usable version'))
      assert.is_true(util.exists(dir .. '/lombok/keep/lombok.jar'))
    end)

    it('ignores a pinned version that is not safe and falls back to the default', function()
      config.install.versions = { lombok = '../../x' }

      assert.equals(component('lombok').version, install.wanted('lombok'))
    end)

    it('rejects such a pinned version in the config check', function()
      local cfg = vim.deepcopy(config)
      cfg.install.versions = { jdtls = '1/../2' }

      assert.truthy(require('java-tools.config.check').validate(cfg):find('install.versions.jdtls'))
    end)

    it('refuses to update to a latest version that is not safe', function()
      local c = component('lombok')
      local latest = c.latest
      local warned, installed = nil, false
      local warn, one = util.warn, install.install_one

      c.latest = function(cb)
        cb('../../evil')
      end
      util.warn = function(msg)
        warned = msg
      end
      install.install_one = function()
        installed = true
      end

      install.update { 'lombok' }

      c.latest, util.warn, install.install_one = latest, warn, one

      assert.truthy(warned)
      assert.is_false(installed)
    end)
  end)
end)

describe('installed checks', function()
  it('never takes a half-downloaded .part for the real file', function()
    local dir = tmpdir()
    util.write_file(dir .. '/lombok.jar.part', 'half')
    util.write_file(dir .. '/lemminx.jar.part', 'half')

    assert.is_false(component('lombok').check(dir))
    assert.is_false(component('lemminx').check(dir))

    util.write_file(dir .. '/lombok.jar', 'whole')

    assert.is_true(component('lombok').check(dir))
  end)
end)

describe('component downloads', function()
  local restore

  after_each(function()
    if restore then
      restore()
      restore = nil
    end
  end)

  local URL = 'https://repo1.maven.org/maven2/org/projectlombok/lombok/1.0/lombok-1.0.jar'

  it('installs a jar only when it matches the checksum Maven Central publishes', function()
    local dir = tmpdir()
    restore = fake_http { [URL] = 'jar', [URL .. '.sha256'] = vim.fn.sha256('jar') }

    local err = wait(function(done)
      component('lombok').fetch('1.0', dir .. '/lombok/1.0', done)
    end)

    assert.is_nil(err)
    assert.equals('jar', util.read_file(dir .. '/lombok/1.0/lombok.jar'))
  end)

  it('leaves nothing when the jar does not match', function()
    local dir = tmpdir()
    restore = fake_http { [URL] = 'evil', [URL .. '.sha256'] = vim.fn.sha256('jar') }

    local err = wait(function(done)
      component('lombok').fetch('1.0', dir .. '/lombok/1.0', done)
    end)

    assert.truthy(err:find('did not match'))
    assert.is_false(util.exists(dir .. '/lombok/1.0/lombok.jar'))
    assert.is_false(util.exists(dir .. '/lombok/1.0/lombok.jar.part'))
  end)

  local function vsix(dir)
    vim.fn.mkdir(dir .. '/src/extension/server', 'p')
    util.write_file(dir .. '/src/extension/server/x.jar', 'jar')
    vim.fn.system { 'sh', '-c', ('cd %s/src && zip -qr ../e.vsix extension'):format(dir) }

    return util.read_file(dir .. '/e.vsix')
  end

  local META = 'https://open-vsx.org/api/vscjava/vscode-java-test/1.0'

  local function pages(bytes, sum)
    return {
      [META] = vim.json.encode {
        files = { download = 'https://open-vsx.org/f.vsix', sha256 = 'https://open-vsx.org/f.vsix.sha256' },
      },
      ['https://open-vsx.org/f.vsix'] = bytes,
      ['https://open-vsx.org/f.vsix.sha256'] = sum,
    }
  end

  it('installs an extension after checking the SHA-256 Open VSX lists', function()
    if vim.fn.executable('zip') == 0 then
      return pending('zip is not installed')
    end

    local dir = tmpdir()
    local bytes = vsix(dir)
    restore = fake_http(pages(bytes, vim.fn.sha256(bytes)))

    local err = wait(function(done)
      component('java_test').fetch('1.0', dir .. '/out/java_test/1.0', done)
    end)

    assert.is_nil(err)
    assert.is_true(component('java_test').check(dir .. '/out/java_test/1.0'))
    assert.is_false(util.exists(dir .. '/out/java_test/1.0.vsix'))
  end)

  it('discards an extension whose checksum is wrong and removes the .vsix', function()
    if vim.fn.executable('zip') == 0 then
      return pending('zip is not installed')
    end

    local dir = tmpdir()
    local bytes = vsix(dir)
    restore = fake_http(pages(bytes, vim.fn.sha256('something else')))

    local err = wait(function(done)
      component('java_test').fetch('1.0', dir .. '/out/java_test/1.0', done)
    end)

    assert.truthy(err:find('did not match'))
    assert.is_false(util.exists(dir .. '/out/java_test/1.0'))
    assert.is_false(util.exists(dir .. '/out/java_test/1.0.vsix'))
    assert.is_false(util.exists(dir .. '/out/java_test/1.0.vsix.part'))
  end)

  it('refuses a jdtls latest.txt that names anything but a tar.gz', function()
    restore = fake_http { ['https://download.eclipse.org/jdtls/milestones/1.0/latest.txt'] = '../../x.sh\n' }

    local err = wait(function(done)
      component('jdtls').fetch('1.0', tmpdir() .. '/jdtls/1.0', done)
    end)

    assert.truthy(err:find('tar.gz'))
  end)
end)

describe('children', function()
  local children = require('java-tools.core.children')

  it('stops a tracked process when Neovim is about to exit', function()
    local obj = children.track(vim.system { 'sleep', '30' })

    vim.api.nvim_exec_autocmds('VimLeavePre', { group = 'java-tools.children' })

    local res = obj:wait(3000)

    assert.equals(15, res.signal)
  end)

  it('stops a process started through system too', function()
    local obj = children.system { 'sleep', '30' }

    children.kill_all()

    assert.equals(15, obj:wait(3000).signal)
  end)
end)
