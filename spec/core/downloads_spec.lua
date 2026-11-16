local archive = require('java-tools.core.archive')
local download = require('java-tools.core.download')
local fixture = require('spec.support.fixture')
local http = require('java-tools.core.http')
local util = require('java-tools.core.util')

local function tmpdir()
  local dir = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(dir, 'p')
  return dir
end

---Runs `start(done)` on the loop and waits for done.
local function wait(start)
  local finished, a, b = false, nil, nil

  start(function(x, y)
    finished, a, b = true, x, y
  end)

  assert.is_true(
    vim.wait(5000, function()
      return finished
    end, 10),
    'timed out'
  )

  return a, b
end

---Replaces util.http with a fake serving `pages`, a table of url to body.
---A request with an output file writes that file.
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

local function sha256(text)
  return vim.fn.sha256(text)
end

describe('util.write_file', function()
  local function mode(path)
    return bit.band(vim.uv.fs_stat(path).mode, tonumber('777', 8))
  end

  it('writes a plain file the usual way', function()
    local dir = tmpdir()
    util.write_file(dir .. '/a/b.txt', 'x')

    assert.equals('x', util.read_file(dir .. '/a/b.txt'))
  end)

  it('keeps a private file and the folders it creates to the owner', function()
    local dir = tmpdir()
    util.write_file(dir .. '/one/two/secret.json', '{}', { private = true })

    assert.equals(tonumber('600', 8), mode(dir .. '/one/two/secret.json'))
    assert.equals(tonumber('700', 8), mode(dir .. '/one/two'))
    assert.equals(tonumber('700', 8), mode(dir .. '/one'))
  end)

  it('tightens a private file that already exists with wider permissions', function()
    local dir = tmpdir()
    util.write_file(dir .. '/s', 'old')
    vim.uv.fs_chmod(dir .. '/s', tonumber('644', 8))
    util.write_file(dir .. '/s', 'new', { private = true })

    assert.equals(tonumber('600', 8), mode(dir .. '/s'))
    assert.equals('new', util.read_file(dir .. '/s'))
  end)

  it('appends when asked, still private', function()
    local dir = tmpdir()
    util.write_file(dir .. '/h', 'a\n', { private = true, append = true })
    util.write_file(dir .. '/h', 'b\n', { private = true, append = true })

    assert.equals('a\nb\n', util.read_file(dir .. '/h'))
    assert.equals(tonumber('600', 8), mode(dir .. '/h'))
  end)
end)

describe('http.cmd', function()
  it('refuses a scheme that is not https, file:// included', function()
    local cmd, err = http.cmd('file:///etc/passwd')
    assert.is_nil(cmd)
    assert.truthy(err:find('only https'))
    assert.is_nil((http.cmd('http://example.com/x')))
    assert.is_nil((http.cmd('ftp://example.com/x')))
  end)

  it('pins https, redirects included, and sets timeouts', function()
    local cmd = http.cmd('https://example.com/x')
    local joined = table.concat(cmd, ' ')

    assert.truthy(joined:find('--proto =https --proto-redir =https', 1, true))
    assert.truthy(joined:find('--connect-timeout 15', 1, true))
    assert.truthy(joined:find('--max-time 120', 1, true))
  end)

  it('takes a longer time for big downloads', function()
    local cmd = table.concat(http.cmd('https://example.com/x', { max_time = 900 }), ' ')

    assert.truthy(cmd:find('--max-time 900', 1, true))
  end)

  it('allows plain http to this machine only', function()
    assert.truthy(http.cmd('http://localhost:8080/actuator'))
    assert.truthy(http.cmd('http://127.0.0.1:8080/x'))
    assert.is_nil((http.cmd('http://localhost.evil.example/x')))
  end)

  it('does not take a host that hides behind a local name in the user part of the URL', function()
    assert.is_nil((http.cmd('http://localhost:80@evil.example/x')))
    assert.is_nil((http.cmd('http://127.0.0.1@evil.example/x')))
    assert.is_nil((http.cmd('http://localhost\\@evil.example/x')))
    assert.is_false(http.is_local('http://localhost:80@evil.example/'))
    assert.is_true(http.is_local('http://localhost/'))
  end)

  it('sends a body on stdin, so a body that starts with @ is not a file and a secret is not an argument', function()
    local cmd = http.cmd('https://example.com/x', { data = '@/etc/passwd secret' })
    local joined = table.concat(cmd, ' ')

    assert.is_nil(joined:find('/etc/passwd', 1, true))
    assert.is_nil(joined:find('secret', 1, true))
    assert.truthy(joined:find('--data-binary @-', 1, true))
  end)

  it('hands the body to curl as its stdin', function()
    local children = require('java-tools.core.children')
    local system = children.system
    local seen

    children.system = function(_, opts)
      seen = opts.stdin
    end
    http.get('https://example.com/x', function() end, { data = '{"a":1}' })
    children.system = system

    assert.equals('{"a":1}', seen)
  end)

  it('reports a refused URL to the callback', function()
    local _, err = wait(function(done)
      util.http('file:///etc/passwd', done)
    end)

    assert.truthy(err:find('only https'))
  end)
end)

describe('download', function()
  local restore

  after_each(function()
    if restore then
      restore()
      restore = nil
    end
  end)

  it('reads a published checksum file and rejects a wrong length', function()
    assert.equals(('a'):rep(64), download.parse(('A'):rep(64) .. '  file.tar.gz\n', 'sha256'))
    assert.is_nil(download.parse(('a'):rep(40), 'sha256'))
    assert.is_nil(download.parse('not a hash', 'sha1'))
  end)

  it('discards a file that does not match its checksum and leaves nothing behind', function()
    local dir = tmpdir()
    restore = fake_http {
      ['https://h/f.jar'] = 'tampered',
      ['https://h/f.jar.sha256'] = sha256('original'),
    }

    local err = wait(function(done)
      download.file('https://h/f.jar', dir .. '/f.jar', { checksum = download.maven_sums('https://h/f.jar') }, done)
    end)

    assert.truthy(err:find('did not match'))
    assert.is_false(util.exists(dir .. '/f.jar'))
    assert.is_false(util.exists(dir .. '/f.jar.part'))
  end)

  it('refuses a download that has no published checksum', function()
    local dir = tmpdir()
    restore = fake_http { ['https://h/f.jar'] = 'data' }

    local err = wait(function(done)
      download.file('https://h/f.jar', dir .. '/f.jar', { checksum = download.maven_sums('https://h/f.jar') }, done)
    end)

    assert.truthy(err:find('no checksum'))
    assert.is_false(util.exists(dir .. '/f.jar'))
    assert.is_false(util.exists(dir .. '/f.jar.part'))
  end)

  it('removes the partial file when the transfer fails', function()
    local dir = tmpdir()
    local real = util.http

    util.http = function(_, cb, opts)
      util.write_file(opts.output, 'half')
      vim.schedule(function()
        cb(nil, 'curl: (28) timed out')
      end)
    end
    restore = function()
      util.http = real
    end

    local err = wait(function(done)
      download.file('https://h/f.jar', dir .. '/f.jar', { checksum = { algo = 'sha1', value = ('0'):rep(40) } }, done)
    end)

    assert.truthy(err:find('timed out'))
    assert.is_false(util.exists(dir .. '/f.jar.part'))
    assert.is_false(util.exists(dir .. '/f.jar'))
  end)

  it('renames a verified file into place, using SHA-1 when SHA-256 is not published', function()
    local dir = tmpdir()
    restore = fake_http {
      ['https://h/f.jar'] = 'payload',
      ['https://h/f.jar.sha1'] = vim.fn.system({ 'sha1sum' }, 'payload'):match('^%x+'),
    }

    local err = wait(function(done)
      download.file('https://h/f.jar', dir .. '/f.jar', { checksum = download.maven_sums('https://h/f.jar') }, done)
    end)

    assert.is_nil(err)
    assert.equals('payload', util.read_file(dir .. '/f.jar'))
    assert.is_false(util.exists(dir .. '/f.jar.part'))
  end)

  it('accepts a checksum given by value', function()
    local dir = tmpdir()
    restore = fake_http { ['https://h/x'] = 'abc' }

    local err = wait(function(done)
      download.file('https://h/x', dir .. '/x', { checksum = { algo = 'sha256', value = sha256('abc') } }, done)
    end)

    assert.is_nil(err)
    assert.equals('abc', util.read_file(dir .. '/x'))
  end)
end)

describe('archive', function()
  it('refuses absolute paths, parent folders and links', function()
    assert.truthy(archive.unsafe { { name = '/etc/cron.d/x', kind = '-' } })
    assert.truthy(archive.unsafe { { name = 'a/../../x', kind = '-' } })
    assert.truthy(archive.unsafe { { name = '..\\x', kind = '-' } })
    assert.truthy(archive.unsafe { { name = 'C:/x', kind = '-' } })
    assert.truthy(archive.unsafe { { name = 'a/link', kind = 'l' } })
    assert.is_nil(archive.unsafe { { name = 'a/b/..c', kind = '-' }, { name = 'a/', kind = 'd' } })
  end)

  it('accepts a listing that accounts for every entry its summary counts', function()
    local entries = archive.zip_entries(fixture.raw('archive/zipinfo-plain.txt'))

    assert.equals(2, #entries)
    assert.equals('proj/g.txt', entries[2].name)
  end)

  it('refuses a listing with an entry the parser could not read, like a name with a line break', function()
    local entries, err = archive.zip_entries(fixture.raw('archive/zipinfo-hidden-entry.txt'))

    assert.is_nil(entries)
    assert.truthy(err:find('entry by entry', 1, true))
  end)

  local function zip_of(dir, link)
    vim.fn.mkdir(dir .. '/src/proj', 'p')
    util.write_file(dir .. '/src/proj/f.txt', 'hi')

    if link then
      vim.uv.fs_symlink('/etc/passwd', dir .. '/src/proj/link')
    end

    vim.fn.system { 'sh', '-c', ('cd %s/src && zip -qry ../a.zip proj'):format(dir) }

    return dir .. '/a.zip'
  end

  it('refuses a zip that holds a symlink and writes nothing', function()
    if vim.fn.executable('zip') == 0 then
      return pending('zip is not installed')
    end

    local zip = zip_of(tmpdir(), true)
    local tmp, err = wait(function(done)
      archive.extract(zip, nil, done)
    end)

    assert.is_nil(tmp)
    assert.truthy(err:find('link'))
  end)

  it('unpacks a clean zip into a fresh folder and finds its one top folder', function()
    if vim.fn.executable('zip') == 0 then
      return pending('zip is not installed')
    end

    local zip = zip_of(tmpdir(), false)
    local tmp = wait(function(done)
      archive.extract(zip, nil, done)
    end)

    assert.equals('proj', archive.single_folder(tmp))
    assert.equals('hi', util.read_file(tmp .. '/proj/f.txt'))
  end)

  it('refuses a tar.gz that holds a symlink', function()
    local dir = tmpdir()
    vim.fn.mkdir(dir .. '/src/p', 'p')
    vim.uv.fs_symlink('/etc/passwd', dir .. '/src/p/link')
    vim.fn.system { 'tar', '-czf', dir .. '/a.tar.gz', '-C', dir .. '/src', 'p' }

    local tmp, err = wait(function(done)
      archive.extract(dir .. '/a.tar.gz', nil, done)
    end)

    assert.is_nil(tmp)
    assert.truthy(err:find('link'))
  end)

  it('moves a folder across to a new path', function()
    local dir = tmpdir()
    vim.fn.mkdir(dir .. '/from', 'p')
    util.write_file(dir .. '/from/x', '1')

    assert.is_nil(archive.move(dir .. '/from', dir .. '/to/deep'))
    assert.equals('1', util.read_file(dir .. '/to/deep/x'))
  end)
end)
