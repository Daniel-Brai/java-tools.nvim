local fixture = require('spec.support.fixture')
local support = require('spec.support.testcontainers')

local PLAIN_TEST = support.PLAIN_TEST
local SERVICE_CONNECTION = fixture.text('testcontainers/inspect/ServiceConnection.java')
local by_code, check, codes, swap = support.by_code, support.check, support.codes, support.swap

describe('testcontainers checks', function()
  it('reports nothing when nothing is declared', function()
    assert.same({}, check(fixture.text('testcontainers/Plain.java'), true))
  end)

  it('reports nothing for a well formed shared container', function()
    assert.same({}, check(PLAIN_TEST, true))
  end)

  it('rejects @ServiceConnection on Spring Boot below 3.1 and offers @DynamicPropertySource', function()
    local text = fixture.text('testcontainers/inspect/ServiceConnection.java')
    local problem = by_code(check(text, false), 'tc-service-connection-boot')

    assert.equals(1, problem.severity)
    assert.truthy(problem.message:find('3.1', 1, true))

    local fixed = problem.fix.apply(text)

    assert.equal(fixture.text('testcontainers/inspect/ServiceConnection.java.expected'), fixed)
    assert.same({}, check(fixed, false))
  end)

  it('explains, with no fix, a @ServiceConnection bean of a configuration class below Boot 3.1', function()
    local text = fixture.text('testcontainers/inspect/BeanInConfig.java')
    local problem = by_code(check(text, false), 'tc-service-connection-boot')

    assert.truthy(problem)
    assert.is_nil(problem.fix)
  end)

  it('moves a @ServiceConnection bean of a test class to a static container below Boot 3.1', function()
    local text = fixture.text('testcontainers/inspect/BeanInTest.java')
    local problem = by_code(check(text, false), 'tc-service-connection-boot')
    local fixed = problem.fix.apply(text)

    assert.equal(fixture.text('testcontainers/inspect/BeanInTest.java.expected'), fixed)
    assert.same({}, check(fixed, false))
  end)

  it('keeps @ServiceConnection quiet on Boot 3.1 and newer', function()
    local text = SERVICE_CONNECTION

    assert.is_nil(by_code(check(text, true), 'tc-service-connection-boot'))
  end)

  it('does not guess the Boot version when it is unknown', function()
    local text = SERVICE_CONNECTION

    assert.same({}, check(text, nil))
  end)

  it('hints that @ServiceConnection can replace a @DynamicPropertySource, and does it', function()
    local text = fixture.text('testcontainers/inspect/DynamicPropertySource.java')
    local problem = by_code(check(text, true), 'tc-dynamic-property')

    assert.equals(4, problem.severity)
    assert.is_nil(by_code(check(text, false), 'tc-dynamic-property'))

    local fixed = problem.fix.apply(text)

    assert.equal(fixture.text('testcontainers/inspect/DynamicPropertySource.java.expected'), fixed)
    assert.same({}, check(fixed, true))
  end)

  it('leaves a @DynamicPropertySource alone when it sets something the container does not give', function()
    local text = fixture.text('testcontainers/inspect/CustomProperty.java')

    assert.is_nil(by_code(check(text, true), 'tc-dynamic-property'))
  end)

  it('warns about an image without a tag or with latest, and pins it', function()
    for _, image in ipairs { 'postgres', 'postgres:latest' } do
      local text = swap(PLAIN_TEST, 'postgres:17', image)
      local problem = by_code(check(text, true), 'tc-image-tag')

      assert.equals(2, problem.severity)
      assert.truthy(problem.fix.apply(text):find('"postgres:17"', 1, true))
    end
  end)

  it('accepts a pinned tag, a digest and a registry with a port', function()
    for _, image in ipairs { 'postgres:17-alpine', 'postgres@sha256:abc', 'localhost:5000/postgres:17' } do
      assert.is_nil(by_code(check(swap(PLAIN_TEST, 'postgres:17', image), true), 'tc-image-tag'))
    end
  end)

  it('warns that a @Container never starts without @Testcontainers, and adds it', function()
    local text = fixture.text('testcontainers/inspect/NoExtension.java')
    local problem = by_code(check(text, true), 'tc-extension-missing')

    assert.equals(2, problem.severity)

    local fixed = problem.fix.apply(text)

    assert.equal(fixture.text('testcontainers/inspect/NoExtension.java.expected'), fixed)
    assert.same({}, check(fixed, true))
  end)

  it('warns about a container in a @Testcontainers class that is not marked @Container', function()
    local text = fixture.text('testcontainers/inspect/UnmarkedContainer.java')
    local problem = by_code(check(text, true), 'tc-container-missing')

    assert.equals(2, problem.severity)
    assert.same({}, check(problem.fix.apply(text), true))
  end)

  it('accepts a container that the test starts itself', function()
    local text = fixture.text('testcontainers/inspect/ManualStart.java')

    assert.is_nil(by_code(check(text, true), 'tc-container-missing'))
  end)

  it('explains that a container which is not static restarts for each test', function()
    local text = swap(PLAIN_TEST, 'static ', '')
    local problem = by_code(check(text, true), 'tc-container-static')

    assert.equals(3, problem.severity)
    assert.truthy(problem.message:find('every test method', 1, true))
    assert.truthy(problem.fix.apply(text):find('    static PostgreSQLContainer', 1, true))
  end)

  it('warns harder when a static @DynamicPropertySource reads a container that is not static', function()
    local text = fixture.text('testcontainers/inspect/InstanceContainer.java')
    local problem = by_code(check(text, false), 'tc-container-static')

    assert.equals(2, problem.severity)
    assert.truthy(problem.message:find('has to be static', 1, true))
  end)

  it('does not ask a nested class for static fields', function()
    local text = fixture.text('testcontainers/inspect/NestedContainer.java')

    assert.is_nil(by_code(check(text, true), 'tc-container-static'))
  end)

  it('does not report in code that has no containers at all', function()
    assert.same({}, codes(check(fixture.text('testcontainers/TestcontainersOnly.java'), true)))
  end)
end)
