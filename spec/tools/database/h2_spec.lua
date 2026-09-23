local fixture = require('spec.support.fixture')
local h2 = require('java-tools.tools.database.h2')
local sources = require('java-tools.tools.database.sources')

describe('in-memory H2 datasources', function()
  it('gives file and server H2 databases no H2 helper', function()
    local list = sources.from_props({ ['spring.datasource.url'] = 'jdbc:h2:file:./data/shop' }, 'x')
    assert.is_nil(list[1].h2)
  end)

  it('reads the database name and the console settings', function()
    local list = sources.from_props({
      ['spring.datasource.url'] = 'jdbc:h2:mem:shopdb;DB_CLOSE_DELAY=-1',
      ['spring.h2.console.enabled'] = 'true',
      ['server.port'] = '9000',
    }, 'x')
    assert.are.same({ db = 'shopdb', console = true, console_path = '/h2-console', port = 9000 }, list[1].h2)
    assert.are.equal('jdbc:h2:tcp://localhost:9092/mem:shopdb', h2.tcp_url(list[1].h2.db))
  end)

  it('defaults to the console off on port 8080', function()
    local list = sources.from_props({ ['spring.datasource.url'] = 'jdbc:h2:mem:testdb' }, 'x')
    assert.is_false(list[1].h2.console)
    assert.are.equal(8080, list[1].h2.port)
  end)
end)

describe('H2 TCP server configuration', function()
  it('finds neither without an application class', function()
    local root = fixture.project('database/h2/no-application-class')
    local found = h2.scan(vim.fs.joinpath(root, 'src/main/resources'))
    assert.is_nil(found.package)
    assert.is_nil(found.config)
  end)

  it('finds the application package and an existing configuration', function()
    local root = fixture.project('database/h2/with-config')
    local found = h2.scan(vim.fs.joinpath(root, 'src/main/resources'))
    assert.are.equal('com.shop', found.package)
    assert.are.equal(vim.fs.joinpath(root, 'src/main/java/com/shop/config/Tcp.java'), found.config)
  end)

  it('starts the server only for the dev profile and only with H2 present', function()
    local text = table.concat(h2.config_source('com.shop'), '\n')
    assert.is_truthy(text:find('^package com.shop;'))
    assert.is_truthy(text:find('@Profile("dev")', 1, true))
    assert.is_truthy(text:find('@ConditionalOnClass(name = "org.h2.tools.Server")', 1, true))
    assert.is_truthy(text:find('"-tcp", "-tcpPort", "9092"', 1, true))
  end)
end)
