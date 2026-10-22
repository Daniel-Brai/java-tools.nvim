local fixture = require('spec.support.fixture')
local groups = require('java-tools.tools.run.groups')
local process = require('java-tools.tools.run.process')

local KNOWN = {
  orders = { dir = '/w/orders', root = '/w/orders' },
  inventory = { dir = '/w/inventory', root = '/w/inventory' },
}

describe('run group text', function()
  it('needs a name', function()
    local group, err = groups.from_lines({ 'service: orders' }, KNOWN)

    assert.is_nil(group)
    assert.equal('A group needs a name', err)
  end)

  it('needs a dir for a service the workspace does not have', function()
    local group, err = groups.from_lines({ 'name: shop', 'service: billing' }, KNOWN)

    assert.is_nil(group)
    assert.truthy(err:find('No service billing', 1, true))
  end)

  it('reads services with profiles, port, env and compose services', function()
    local group = groups.from_lines(fixture.lines('run/group-shop.txt'), KNOWN)

    assert.equal('shop', group.name)
    assert.same({ 'postgres', 'kafka' }, group.compose)
    assert.equal(2, #group.members)
    assert.same({
      name = 'orders',
      dir = '/w/orders',
      root = '/w/orders',
      profiles = 'dev,local',
      port = 9081,
      env = { KAFKA = 'localhost:9092', DEBUG = 'true' },
    }, group.members[1])
  end)

  it('reads back what it writes', function()
    local group = {
      name = 'shop',
      compose = { 'kafka' },
      members = {
        {
          name = 'orders',
          dir = '/w/orders',
          root = '/w/orders',
          port = 9081,
          env = { A = '1' },
          main = 'com.shop.App',
        },
      },
    }

    assert.same(group, groups.from_lines(groups.to_lines(group), KNOWN))
  end)
end)

describe('run group ports', function()
  local function free()
    return true
  end

  after_each(function()
    process.apps = {}
  end)

  it('catches two services of the group on one port', function()
    local found = groups.conflicts({
      name = 'shop',
      members = {
        { name = 'orders', dir = '/w/orders', root = '/w/orders', port = 8081 },
        { name = 'inventory', dir = '/w/inventory', root = '/w/inventory', port = 8081 },
      },
    }, free)

    assert.equal(1, #found)
    assert.equal('inventory', found[1].member.name)
    assert.equal('orders', found[1].by)
  end)

  it('catches a port another process or app holds', function()
    process.apps[1] = { id = 1, name = 'billing', port = 8082, status = 'running', cfg = {} }

    local found = groups.conflicts({
      name = 'shop',
      members = {
        { name = 'orders', dir = '/w/orders', root = '/w/orders', port = 8081 },
        { name = 'inventory', dir = '/w/inventory', root = '/w/inventory', port = 8082 },
      },
    }, function(port)
      return port ~= 8081
    end)

    assert.equal(2, #found)
    assert.equal('another process', found[1].by)
    assert.equal('billing', found[2].by)
  end)

  it('lets a service take the port it already holds, since it restarts', function()
    process.apps[1] = { id = 1, name = 'orders', port = 8081, status = 'running', cfg = {} }

    local found = groups.conflicts({
      name = 'shop',
      members = { { name = 'orders', dir = '/w/orders', root = '/w/orders', port = 8081 } },
    }, function()
      return false
    end)

    assert.same({}, found)
  end)

  it('sees a port in use on this machine', function()
    local tcp = vim.uv.new_tcp()
    tcp:bind('127.0.0.1', 0)
    tcp:listen(1, function() end)
    local port = tcp:getsockname().port

    assert.is_false(groups.port_free(port))
    tcp:close()
    assert.is_true(groups.port_free(port))
  end)

  it('falls back to 8080 for a service without config', function()
    assert.equal(8080, groups.port_of { name = 'x', dir = vim.fn.tempname(), root = '/x' })
  end)

  it('reads the port of the active profiles', function()
    local dir = vim.fn.tempname()
    local resources = dir .. '/src/main/resources'
    vim.fn.mkdir(resources, 'p')
    vim.fn.writefile({ 'server:', '  port: 8081' }, resources .. '/application.yml')
    vim.fn.writefile({ 'server.port=9000' }, resources .. '/application-dev.properties')

    assert.equal(8081, groups.port_of { name = 'x', dir = dir, root = dir })
    assert.equal(9000, groups.port_of { name = 'x', dir = dir, root = dir, profiles = 'local, dev' })
  end)

  it('passes a port override as SERVER_PORT', function()
    local cfg = groups.config_of { name = 'orders-x', dir = '/w/orders', root = '/nowhere', port = 9090 }

    assert.equal('9090', cfg.env.SERVER_PORT)
    assert.equal('/w/orders', cfg.cwd)
  end)
end)

describe('run group start', function()
  local async = require('java-tools.core.async')
  local real_start = process.start
  local real_free = groups.port_free
  local calls

  before_each(function()
    calls = {}

    -- Real ports come and go with whatever else runs on the machine.
    groups.port_free = function()
      return true
    end

    -- inventory's start yields, like a jdtls build; orders' doesn't.
    process.start = function(cfg)
      table.insert(calls, cfg.name)

      if cfg.name == 'inventory' then
        async.sleep(50)
      end

      if cfg.name == 'broken' then
        return nil
      end

      return { id = #calls, name = cfg.name, cfg = cfg, status = 'starting' }
    end
  end)

  after_each(function()
    process.start = real_start
    groups.port_free = real_free
  end)

  local function start(group)
    local apps

    async.run(function()
      apps = groups.start('/w', group)
    end)

    vim.wait(2000, function()
      return apps ~= nil
    end, 10)

    return apps
  end

  it('starts nothing for an empty group', function()
    assert.same({}, start { name = 'empty', members = {} })
    assert.same({}, calls)
  end)

  it('leaves out a member that fails to start', function()
    local apps = start {
      name = 'shop',
      members = {
        { name = 'broken', dir = '/w/broken', root = '/w/broken', port = 45871, main = 'x.App' },
        { name = 'orders', dir = '/w/orders', root = '/w/orders', port = 45872, main = 'x.App' },
      },
    }

    assert.same(
      { 'orders' },
      vim.tbl_map(function(a)
        return a.name
      end, apps)
    )
  end)

  it('starts every member at once and tags them with the group', function()
    local apps = start {
      name = 'shop',
      members = {
        { name = 'inventory', dir = '/w/inventory', root = '/w/inventory', port = 45873, main = 'x.App' },
        { name = 'orders', dir = '/w/orders', root = '/w/orders', port = 45874, main = 'x.App' },
      },
    }

    assert.same({ 'inventory', 'orders' }, calls)
    assert.same(
      { 'inventory', 'orders' },
      vim.tbl_map(function(a)
        return a.name
      end, apps)
    )
    assert.equal('shop', apps[1].group)
    assert.equal('45874', apps[2].cfg.env.SERVER_PORT)
  end)
end)
