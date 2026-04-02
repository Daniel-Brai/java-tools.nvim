local meta = require('java-tools.tools.initializr.metadata')
local conflicts = require('java-tools.tools.maven.conflicts')
local pom = require('java-tools.tools.maven.pom')
local term = require('java-tools.tools.maven.term')

local function lines(s)
  return vim.split(s, '\n', { plain = true })
end

describe('initializr version ranges', function()
  it('understands bare and bracketed ranges', function()
    assert.is_true(meta.in_range(nil, '4.0.0'))
    assert.is_true(meta.in_range('4.0.0', '4.2.0'))
    assert.is_false(meta.in_range('4.0.0', '3.5.9'))
    assert.is_true(meta.in_range('[4.0.0,4.3.0-M1)', '4.2.1-SNAPSHOT'))
    assert.is_false(meta.in_range('[4.0.0,4.3.0-M1)', '4.3.0'))
    assert.is_false(meta.in_range('(4.0.0,4.1.0]', '4.0.0'))
    assert.is_true(meta.in_range('(4.0.0,4.1.0]', '4.1.0'))
  end)

  it('builds the build-file URL for Maven and Gradle', function()
    local req = {
      type = 'gradle-project-kotlin',
      bootVersion = '4.2.0',
      javaVersion = '25',
      packaging = 'jar',
      groupId = 'g',
      artifactId = 'a',
      name = 'a',
      description = '',
      packageName = 'g.a',
      version = '1',
      dependencies = { 'web', 'data-jpa' },
    }
    local url = meta.build_url(req)
    assert.truthy(url:find('/build.gradle?', 1, true))
    assert.truthy(url:find('type=gradle-build', 1, true))
    assert.truthy(url:find('dependencies=web%2Cdata-jpa', 1, true))
  end)
end)

describe('conflict fixes', function()
  local POM = [[
<project>
  <dependencies>
    <dependency>
      <groupId>com.google.inject</groupId>
      <artifactId>guice</artifactId>
      <version>7.0.0</version>
    </dependency>
  </dependencies>
</project>]]

  it('adds an exclusion to the dependency that brings the artifact', function()
    local e = conflicts.pom_exclude(POM, 'com.google.inject', 'guice', 'com.google.guava', 'guava')
    local out = table.concat(pom.apply(lines(POM), e), '\n')
    assert.truthy(out:find(
      [[
      <version>7.0.0</version>
      <exclusions>
        <exclusion>
          <groupId>com.google.guava</groupId>
          <artifactId>guava</artifactId>
        </exclusion>
      </exclusions>
    </dependency>]],
      1,
      true
    ))
  end)

  it('pins a transitive version in a new dependencyManagement', function()
    local e = conflicts.pom_pin(POM, 'com.google.guava', 'guava', '33.0-jre')
    local out = table.concat(pom.apply(lines(POM), e), '\n')
    local info = pom.read(out)
    local managed = vim.tbl_filter(function(d)
      return d.managed
    end, info.deps)
    assert.are.equal(1, #managed)
    assert.are.equal('33.0-jre', managed[1].v)
    assert.are.equal(1, #vim.tbl_filter(function(d)
      return not d.managed
    end, info.deps))
  end)

  it('adds a Gradle constraint inside dependencies', function()
    local g = { 'dependencies {', "    implementation 'a:b:1'", '}' }
    local out = pom.apply(g, conflicts.gradle_constraint(g, false, 'x', 'y', '2'))
    assert.are.same({
      'dependencies {',
      "    implementation 'a:b:1'",
      '',
      '    constraints {',
      "        implementation('x:y:2') { because 'aligned by java-tools' }",
      '    }',
      '}',
    }, out)
  end)

  it('pins in the Spring dependency-management block', function()
    local g = { 'dependencyManagement {', '    dependencies {', "        dependency 'q:r:1'", '    }', '}' }
    local out = pom.apply(g, conflicts.gradle_dm_pin(g, false, 'x', 'y', '2'))
    assert.are.equal("        dependency 'x:y:2'", out[3])
  end)

  it('reads maven verbose conflicts with the declaring dependency', function()
    local tree = require('java-tools.tools.maven.tree')
    local roots = tree.parse(lines([[
[INFO] x:clash:jar:1.0
[INFO] +- com.google.inject:guice:jar:7.0.0:compile
[INFO] |  \- (com.google.guava:guava:jar:31.0.1-jre:compile - omitted for conflict with 30.0-jre)
[INFO] \- com.google.guava:guava:jar:30.0-jre:compile
]]))
    local c = conflicts.from_maven(roots)
    assert.are.equal(1, #c)
    assert.are.equal('30.0-jre', c[1].selected)
    assert.are.equal('com.google.inject:guice', c[1].requests[1].direct)
  end)
end)

describe('build output to quickfix', function()
  it('reads Maven, javac and Kotlin errors', function()
    local items = term.parse({
      '[ERROR] /p/src/main/java/A.java:[12,5] cannot find symbol',
      '[WARNING] /p/src/main/java/B.java:[3,1] deprecated',
      '/p/src/main/java/C.java:7: error: ; expected',
      'e: file:///p/build.gradle.kts:4:9 Unresolved reference: foo',
      'noise',
    }, '/p')
    assert.are.equal(4, #items)
    assert.are.equal('E', items[1].type)
    assert.are.equal(12, items[1].lnum)
    assert.are.equal('W', items[2].type)
    assert.are.equal('/p/src/main/java/C.java', items[3].filename)
    assert.are.equal('/p/build.gradle.kts', items[4].filename)
  end)
end)
