local actions = require('java-tools.tools.testcontainers.actions')
local declared = require('java-tools.tools.testcontainers.declared')
local docker = require('java-tools.tools.testcontainers.docker')
local fixture = require('spec.support.fixture')
local modules = require('java-tools.tools.testcontainers.modules')
local provider = require('java-tools.tools.testcontainers.provider')
local source = require('java-tools.tools.testcontainers.source')
local sources = require('java-tools.tools.database.sources')
local support = require('spec.support.testcontainers')
local trust = require('java-tools.tools.database.sources.trust')

local PLAIN_TEST = support.PLAIN_TEST
local project = support.project

describe('testcontainers in a project', function()
  it('stays quiet in a project that does not use Testcontainers', function()
    local root = project({ ['OrderIT.java'] = PLAIN_TEST }, '3.4.0', false)

    assert.is_nil(require('java-tools.core.project').get(root).uses.testcontainers)

    local files = declared.of(root)

    assert.equals(1, #files.containers)
    assert.is_nil(source.discover(root)[1])
  end)

  it('knows which Boot versions have @ServiceConnection', function()
    assert.is_false(provider.supports_service_connection(project({}, '3.0.9')))
    assert.is_true(provider.supports_service_connection(project({}, '3.1.0')))
    assert.is_true(provider.supports_service_connection(project({}, '4.2.0')))
  end)

  it('lists the classes that declare containers and the dev application with its containers', function()
    local root = project {
      ['ContainersConfig.java'] = fixture.text('testcontainers/project/ContainersConfig.java'),
      ['TestShopApplication.java'] = fixture.text('testcontainers/project/TestShopApplication.java'),
    }

    local targets = actions.targets(declared.of(root))
    local names = vim.tbl_map(function(t)
      return t.name
    end, targets)

    assert.same({ 'ContainersConfig', 'TestShopApplication' }, names)
    assert.equals('com.shop.TestShopApplication', targets[2].app.type.qualified)
    assert.equals('db', targets[2].containers[1].name)
  end)
end)

describe('running containers as datasources', function()
  local root
  local original = docker.running

  before_each(function()
    root = project { ['OrderIT.java'] = PLAIN_TEST }
    docker.running = function(_, cb)
      cb {
        {
          name = 'jt-tc-shop-db',
          image = 'postgres:17',
          kind = modules.by_name('postgres'),
          field = 'db',
          env = { POSTGRES_USER = 'app', POSTGRES_PASSWORD = 'pw', POSTGRES_DB = 'shop' },
          ports = { [5432] = 49153 },
        },
        {
          name = 'jt-tc-shop-cache',
          image = 'redis:7',
          kind = modules.by_name('redis'),
          field = 'cache',
          env = {},
          ports = { [6379] = 49154 },
        },
      }
    end
    source.register()
    source.refresh(root)
  end)

  after_each(function()
    docker.running = original
    sources.providers = {}
  end)

  it('do not make the caller wait for Docker, and show up in the stamp once Docker answers', function()
    local answer
    docker.running = function(_, cb)
      answer = cb
    end
    local fresh = project { ['OrderIT.java'] = PLAIN_TEST }
    local before = sources.provider_stamp(fresh)

    assert.same({}, source.discover(fresh))
    assert.same({}, source.discover(fresh))

    answer { { name = 'jt-tc-shop-db', image = 'postgres:17', field = 'db', env = {}, ports = {} } }

    assert.are_not.equal(before, sources.provider_stamp(fresh))
  end)

  it('are listed with their mapped port and credentials', function()
    local list = vim.tbl_filter(function(s)
      return s.origin:find('Testcontainers', 1, true)
    end, sources.discover(root))

    assert.equals(2, #list)
    assert.equals('jdbc:postgresql://localhost:49153/shop', list[1].url)
    assert.equals('app', list[1].user)
    assert.equals('pw', list[1].password)
    assert.equals('redis', list[2].kind)
    assert.equals(49154, list[2].port)
  end)

  it('count as local for the database trust gate', function()
    for _, s in ipairs(sources.discover(root)) do
      if s.origin:find('Testcontainers', 1, true) then
        assert.same({}, trust.foreign_hosts(s))
        assert.is_true(trust.trusted(s))
      end
    end
  end)

  it('make the database tool look again after containers start or stop', function()
    local before = sources.provider_stamp(root)

    source.refresh(root)

    assert.are_not.equal(before, sources.provider_stamp(root))
  end)

  it('are not listed for a project that does not use Testcontainers', function()
    local other = project({}, '3.4.0', false)

    assert.same({}, source.discover(other))
  end)
end)
