local fixture = require('spec.support.fixture')
local format = require('java-tools.tools.spring.http.format')
local env = require('java-tools.tools.spring.http.env')
local writer = require('java-tools.tools.spring.http.writer')
local util = require('java-tools.core.util')
local support = require('spec.support.stub')
local stub, dir, json = support.stub, support.dir, support.json

describe('the environment file and a token placeholder', function()
  local function local_env(folder)
    return vim.json.decode(table.concat(vim.fn.readfile(folder .. '/http-client.env.json'), '\n'))['local']
  end

  it('drops the empty token once the API is no longer secured, and keeps one you filled in', function()
    local open, filled = vim.fn.tempname(), vim.fn.tempname()
    vim.fn.mkdir(open, 'p')
    vim.fn.mkdir(filled, 'p')

    env.update(open, { host = 'http://localhost:8080', token = '' })
    env.update(open, { host = 'http://localhost:8080' })
    assert.is_nil(local_env(open).token)

    env.update(filled, { host = 'http://localhost:8080', token = '' })
    local mine = '{"local": {"host": "http://localhost:8080", "token": "abc"}}'
    vim.fn.writefile({ mine }, filled .. '/http-client.env.json')
    env.update(filled, { host = 'http://localhost:8080' })
    assert.equal('abc', local_env(filled).token)
  end)
end)

describe('http request text', function()
  it('writes the block kulala reads, with name, headers and a JSON body', function()
    local lines = format.block {
      name = 'OrderController#create',
      title = 'OrderController#create',
      verb = 'POST',
      url = '{{host}}/orders/{{id}}',
      headers = { { 'Authorization', 'Bearer {{token}}' }, { 'Content-Type', 'application/json' } },
      body = { '{', '  "total": 0', '}' },
    }

    assert.same(fixture.lines('spring/http/create-order.http.expected'), lines)
  end)

  it('turns names into identifiers', function()
    assert.equal('get_orders_id', format.name('get /orders/{id}'))
    assert.equal('a_b', format.name('--a b--'))
  end)

  it('leaves out the blank line and body when there is none', function()
    local lines = format.block { name = 'ping', verb = 'GET', url = '{{host}}/ping' }
    assert.same({ '### ping', '# @name ping', 'GET {{host}}/ping' }, lines)
  end)

  it('adds a request after the ones in the file, separated by a blank line', function()
    local text = format.upsert(
      fixture.raw('spring/http/single-request.http'),
      { name = 'two', verb = 'GET', url = '{{host}}/two' }
    )

    assert.equal(fixture.raw('spring/http/single-request.http.expected'), text)
  end)

  it('replaces the request of the same name and keeps the others', function()
    local text = fixture.raw('spring/http/requests.http')
    local out = format.upsert(text, { name = 'two', verb = 'POST', url = '{{host}}/new' })

    assert.equal(fixture.raw('spring/http/requests.http.expected'), out)
  end)

  it('gives the same file when the same request is written twice', function()
    local req = { name = 'one', verb = 'GET', url = '{{host}}/one', body = nil }
    local once = format.upsert(nil, req)

    assert.equal(once, format.upsert(once, req))
  end)

  it('finds the request line of a named request', function()
    local text = fixture.raw('spring/http/named.http')

    assert.equal(3, format.row_of(text, 'one'))
    assert.equal(7, format.row_of(text, 'two'))
    assert.is_nil(format.row_of(text, 'missing'))
  end)
end)

describe('http environment file', function()
  it('does not touch a file that is not JSON', function()
    local d = dir()
    util.write_file(vim.fs.joinpath(d, env.FILE), '{ not json')

    local ok, why = env.update(d, { host = 'http://localhost:8080' })

    assert.is_false(ok)
    assert.truthy(why:find('left it as it is', 1, true) or why:find('left as it is', 1, true))
    assert.equal('{ not json', util.read_file(vim.fs.joinpath(d, env.FILE)))
  end)

  it('creates a local environment with the host and a token to fill in', function()
    local d = dir()

    assert.is_true((env.update(d, { host = 'http://localhost:9090', token = '' })))
    assert.same({ ['local'] = { host = 'http://localhost:9090', token = '' } }, json(vim.fs.joinpath(d, env.FILE)))
  end)

  it('keeps the file readable by its owner only, new or old, since a token goes in it', function()
    local d = dir()
    local path = d .. '/http-client.env.json'
    local function mode()
      return vim.uv.fs_stat(path).mode % 512
    end

    assert.is_true((env.update(d, { host = 'http://localhost:8080', token = '' })))
    assert.equals(tonumber('600', 8), mode())

    vim.uv.fs_chmod(path, tonumber('644', 8))
    assert.is_true((env.update(d, { host = 'http://localhost:9090', token = '' })))
    assert.equals(tonumber('600', 8), mode())
  end)

  it('keeps the other environments and the keys the user added', function()
    local d = dir()
    local path = vim.fs.joinpath(d, env.FILE)
    util.write_file(path, fixture.raw('spring/http/http-client.env.json'))

    assert.is_true((env.update(d, { host = 'http://localhost:8080', token = '', page = '1' })))

    local doc = json(path)
    assert.equal('https://dev.example.com', doc['local'].host)
    assert.equal('abc', doc['local'].token)
    assert.equal('mine', doc['local'].apiKey)
    assert.equal('1', doc['local'].page)
    assert.equal('https://example.com', doc.prod.host)
    assert.equal('https://getkulala.net/http-client.env.schema.json', doc['$schema'])
  end)

  it('follows the app to a new port but not a host the user chose', function()
    local d = dir()
    local path = vim.fs.joinpath(d, env.FILE)

    env.update(d, { host = 'http://localhost:8080' })
    env.update(d, { host = 'http://localhost:9191' })
    assert.equal('http://localhost:9191', json(path)['local'].host)

    util.write_file(path, '{ "local": { "host": "http://staging.internal:80" } }')
    env.update(d, { host = 'http://localhost:9191' })
    assert.equal('http://staging.internal:80', json(path)['local'].host)
  end)

  it('takes the host from the running app, else from server.port', function()
    local process = require('java-tools.tools.run.process')
    local config = require('java-tools.tools.spring.actions.config')
    local apps = { { root = '/p', port = 9099, status = 'running' } }
    local restore = stub(process, {
      list = function()
        return apps
      end,
    })
    local restore_port = stub(config, {
      port = function()
        return '8123'
      end,
    })

    assert.equal('http://localhost:9099', env.host('/p'))
    assert.equal('http://localhost:8123', env.host('/other'))

    apps[1].status = 'exited'
    assert.equal('http://localhost:8123', env.host('/p'))

    restore()
    restore_port()
  end)

  it('reads the local environment back as plain strings', function()
    local d = dir()
    util.write_file(vim.fs.joinpath(d, env.FILE), fixture.raw('spring/http/env-extras.json'))

    assert.same({ host = 'http://localhost:1' }, env.vars(d))
    assert.same({}, env.vars(dir()))
  end)

  it('writes empty arrays back as arrays and keeps null and empty objects', function()
    local d = dir()
    local path = vim.fs.joinpath(d, env.FILE)
    util.write_file(path, fixture.raw('spring/http/env-nested.json'))

    env.update(d, { host = 'http://localhost:8080' })
    local text = util.read_file(path)

    assert.truthy(text:find('"tags": []', 1, true))
    assert.truthy(text:find('"none": null', 1, true))
    assert.truthy(text:find('"empty": {}', 1, true))
    assert.same({ 1, 2 }, json(path)['local'].nested.list)
  end)
end)

describe('http writer', function()
  it('keeps requests the user wrote and does not repeat an endpoint', function()
    local d = dir()
    local path = vim.fs.joinpath(d, 'Orders.http')
    local req = { name = 'Orders_list', verb = 'GET', url = '{{host}}/orders' }
    util.write_file(path, fixture.raw('spring/http/own-request.http'))

    writer.write(path, { req }, { host = 'http://localhost:8080' })
    local row = writer.write(path, { req }, { host = 'http://localhost:8080' })
    local text = util.read_file(path)

    assert.equal(7, row)
    assert.truthy(text:find('# @name mine', 1, true))
    assert.equal(1, select(2, text:gsub('# @name Orders_list', '')))
  end)

  it('writes the request file and the environment without any runner installed', function()
    local d = dir()
    local path = vim.fs.joinpath(d, 'http', 'Orders.http')
    local req = { name = 'Orders_list', verb = 'GET', url = '{{host}}/orders' }

    assert.equal(3, writer.write(path, { req }, { host = 'http://localhost:8080' }))
    assert.truthy(util.read_file(path):find('GET {{host}}/orders', 1, true))
    assert.equal('http://localhost:8080', json(vim.fs.joinpath(d, 'http', env.FILE))['local'].host)
  end)
end)
