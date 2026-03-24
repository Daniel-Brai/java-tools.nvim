-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local buildfile = require('java-tools.tools.jdk.buildfile')

describe('jdk: pom.xml', function()
  it('changes <java.version> in a Spring Boot POM', function()
    local text, what = buildfile.pom('<properties>\n  <java.version>17</java.version>\n</properties>', '21')
    assert.equal('<properties>\n  <java.version>21</java.version>\n</properties>', text)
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
    local text = buildfile.pom('<project>\n    <properties>\n        <a>1</a>\n    </properties>\n</project>', '21')
    assert.truthy(
      text:find(
        '    <properties>\n        <maven.compiler.release>21</maven.compiler.release>\n        <a>1</a>',
        1,
        true
      ),
      text
    )
  end)

  it('creates <properties> before <dependencies>', function()
    local text = buildfile.pom(
      '<project>\n    <artifactId>x</artifactId>\n    <dependencies>\n    </dependencies>\n</project>',
      '21'
    )
    local props = text:find('<properties>', 1, true)
    local deps = text:find('<dependencies>', 1, true)
    assert.truthy(props and props < deps, text)
    assert.truthy(text:find('<maven.compiler.release>21</maven.compiler.release>', 1, true))
  end)
end)

describe('jdk: build.gradle', function()
  it('changes a toolchain', function()
    local text, what =
      buildfile.gradle('java {\n  toolchain {\n    languageVersion = JavaLanguageVersion.of(17)\n  }\n}', '21', false)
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
        .gradle('sourceCompatibility = 1.8\ntargetCompatibility = 1.8', '17', false)
        :find('targetCompatibility = 17', 1, true)
    )
  end)

  it('adds a toolchain when the build says nothing', function()
    local text = buildfile.gradle("plugins {\n  id 'java'\n}\n\n", '25', false)
    assert.truthy(text:find("id 'java'\n}\n\njava {", 1, true), text)
    assert.truthy(text:find('JavaLanguageVersion.of(25)', 1, true))
  end)
end)

describe('jdk: sdk list java', function()
  it('reads vendors, versions and identifiers, carrying the vendor down', function()
    local out = table.concat({
      '================================================================================',
      ' Vendor         | Use | Version            | Identifier',
      '--------------------------------------------------------------------------------',
      ' Corretto       |     | 25.0.5.1.2         | 25.0.5.1.2-amzn',
      '                |     | 8.514.1.1          | 8.514.1.1-amzn',
      ' Temurin        | >>> | 21.0.5             | 21.0.5-tem',
    }, '\n')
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
