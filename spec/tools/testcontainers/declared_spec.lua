local declared = require('java-tools.tools.testcontainers.declared')
local fixture = require('spec.support.fixture')
local scanner = require('java-tools.java.scanner')

describe('containers a file declares', function()
  local text = fixture.text('testcontainers/declared/OrderIT.java')

  local found = declared.of_text(text, scanner.scan(text)).containers

  it('reads images, ports, settings and environment from the initializer', function()
    assert.equals(2, #found)
    assert.equals('postgres:17', found[1].image)
    assert.same({ 5432, 9187 }, found[1].ports)
    assert.equals('shop', found[1].settings.database)
    assert.same({ A = 'b' }, found[2].env)
  end)

  it('tells the kind by class, and for a generic container by image', function()
    assert.equals('postgres', found[1].kind.name)
    assert.equals('redis', found[2].kind.name)
  end)

  it('keeps the annotations and whether the field is static', function()
    assert.truthy(found[1].connection)
    assert.truthy(found[1].container)
    assert.is_true(found[1].static)
  end)

  it('reads container beans of a test configuration', function()
    local config_text = fixture.text('testcontainers/declared/ContainersConfig.java')
    local c = declared.of_text(config_text, scanner.scan(config_text)).containers[1]

    assert.is_true(c.bean)
    assert.equals('mysql:8.4', c.image)
    assert.equals('mysql', c.kind.name)
  end)

  it('finds the dev application and the configurations it runs with', function()
    local app_text = fixture.text('testcontainers/declared/TestShopApplication.java')
    local app = declared.of_text(app_text, scanner.scan(app_text)).apps[1]

    assert.equals('ShopApplication', app.main)
    assert.same({ 'ContainersConfig', 'Other' }, app.configs)
  end)

  it('declares nothing for a class without containers', function()
    local none = fixture.text('testcontainers/Plain.java')
    local result = declared.of_text(none, scanner.scan(none))

    assert.same({}, result.containers)
    assert.same({}, result.apps)
  end)
end)
