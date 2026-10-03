-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local buildfile = require('java-tools.tools.jdk.buildfile')
local fixture = require('spec.support.fixture')

describe('jdk: pom.xml', function()
  it('changes <java.version> in a Spring Boot POM', function()
    local text, what = buildfile.pom(fixture.text('jdk/buildfile/spring-boot-java-17.pom.xml'), '21')
    assert.equal(fixture.text('jdk/buildfile/spring-boot-java-17.pom.xml.expected'), text)
    assert.equal('java.version', what)
  end)

  it('changes maven.compiler.release when there is no java.version', function()
    local text = buildfile.pom('<maven.compiler.release>11</maven.compiler.release>', '25')
    assert.equal('<maven.compiler.release>25</maven.compiler.release>', text)
  end)

  it('changes source and target together', function()
    local text = buildfile.pom(
      '<maven.compiler.source>1.8</maven.compiler.source><maven.compiler.target>1.8</maven.compiler.target>',
      '17'
    )
    assert.equal(
      '<maven.compiler.source>17</maven.compiler.source><maven.compiler.target>17</maven.compiler.target>',
      text
    )
  end)

  it('adds the release to an existing <properties>', function()
    local text = buildfile.pom(fixture.text('jdk/buildfile/with-properties.pom.xml'), '21')
    assert.truthy(text:find(fixture.text('jdk/buildfile/release-added.expected'), 1, true), text)
  end)

  it('creates <properties> before <dependencies>', function()
    local text = buildfile.pom(fixture.text('jdk/buildfile/with-dependencies.pom.xml'), '21')
    local props = text:find('<properties>', 1, true)
    local deps = text:find('<dependencies>', 1, true)
    assert.truthy(props and props < deps, text)
    assert.truthy(text:find('<maven.compiler.release>21</maven.compiler.release>', 1, true))
  end)
end)

describe('jdk: build.gradle', function()
  it('changes a toolchain', function()
    local text, what = buildfile.gradle(fixture.text('jdk/buildfile/toolchain-java-17.build.gradle'), '21', false)
    assert.truthy(text:find('JavaLanguageVersion.of(21)', 1, true))
    assert.equal('toolchain', what)
  end)

  it('changes sourceCompatibility in every spelling', function()
    assert.truthy(
      buildfile.gradle("sourceCompatibility = '11'", '21', false):find("sourceCompatibility = '21'", 1, true)
    )
    assert.truthy(
      buildfile.gradle('sourceCompatibility = JavaVersion.VERSION_11', '21', false):find('VERSION_21', 1, true)
    )
    assert.truthy(
      buildfile
        .gradle(fixture.text('jdk/buildfile/compatibility.build.gradle'), '17', false)
        :find('targetCompatibility = 17', 1, true)
    )
  end)

  it('adds a toolchain when the build says nothing', function()
    local text = buildfile.gradle(fixture.raw('jdk/buildfile/plugins-only.build.gradle'), '25', false)
    assert.truthy(text:find(fixture.text('jdk/buildfile/toolchain-added.expected'), 1, true), text)
    assert.truthy(text:find('JavaLanguageVersion.of(25)', 1, true))
  end)
end)

describe('jdk: sdk list java', function()
  it('reads vendors, versions and identifiers, carrying the vendor down', function()
    local out = fixture.text('jdk/sdk-list.txt')
    local list = buildfile.parse_sdk_list(out)

    assert.equal(3, #list)
    assert.same({
      vendor = 'Corretto',
      version = '8.514.1.1',
      id = '8.514.1.1-amzn',
      major = 8,
      installed = false,
      current = false,
    }, list[2])
    assert.equal('Temurin', list[3].vendor)
    assert.is_true(list[3].current)
    assert.equal(21, list[3].major)
  end)
end)

describe('jdk: newest release', function()
  local impl = require('java-tools.tools.jdk.impl')

  local list = fixture.text('jdk/sdk-list-newest.txt')

  it('finds nothing in an empty list', function()
    assert.is_nil(impl.newest_release(''))
  end)

  it('takes the newest release and skips early-access builds', function()
    assert.equal(27, impl.newest_release(list))
  end)
end)
