local fixture = require('spec.support.fixture')
local meta = require('java-tools.tools.spring.initializr.metadata')
local conflicts = require('java-tools.tools.maven.conflicts')
local pom = require('java-tools.tools.maven.pom')
local term = require('java-tools.core.term')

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
  local POM = fixture.text('spring/initializr/pom.xml')

  it('adds an exclusion to the dependency that brings the artifact', function()
    local e = conflicts.pom_exclude(POM, 'com.google.inject', 'guice', 'com.google.guava', 'guava')
    local out = table.concat(pom.apply(lines(POM), e), '\n')
    assert.truthy(out:find(fixture.text('spring/initializr/pom.xml.excluded'), 1, true))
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
    local g = fixture.lines('spring/initializr/dependencies.gradle')
    local out = pom.apply(g, conflicts.gradle_constraint(g, false, 'com.google.guava', 'guava', '33.0-jre'))

    assert.are.same(fixture.lines('spring/initializr/dependencies.gradle.expected'), out)
  end)

  it('pins in the Spring dependency-management block', function()
    local g = fixture.lines('spring/initializr/dependency-management.gradle')
    local out = pom.apply(g, conflicts.gradle_dm_pin(g, false, 'com.google.guava', 'guava', '33.0-jre'))

    assert.are.same(fixture.lines('spring/initializr/dependency-management.gradle.expected'), out)
  end)

  it('reads maven verbose conflicts with the declaring dependency', function()
    local tree = require('java-tools.tools.maven.tree')
    local roots = tree.parse(fixture.lines('spring/initializr/dependency-tree.txt'))
    local c = conflicts.from_maven(roots)
    assert.are.equal(1, #c)
    assert.are.equal('30.0-jre', c[1].selected)
    assert.are.equal('com.google.inject:guice', c[1].requests[1].direct)
  end)
end)

describe('build output to quickfix', function()
  it('reads Maven, javac and Kotlin errors', function()
    local items = term.parse(fixture.lines('spring/initializr/build-output.txt'), '/p')
    assert.are.equal(4, #items)
    assert.are.equal('E', items[1].type)
    assert.are.equal(12, items[1].lnum)
    assert.are.equal('W', items[2].type)
    assert.are.equal('/p/src/main/java/C.java', items[3].filename)
    assert.are.equal('/p/build.gradle.kts', items[4].filename)
  end)
end)

describe('initializr: BOMs that follow Spring Boot', function()
  local boms = require('java-tools.tools.spring.initializr.boms')
  local ranges = { ['spring-cloud'] = { ['2025.1.5'] = 'Spring Boot >=4.0.0 and <4.2.0-M1' } }

  it('knows nothing about a BOM version it has never seen', function()
    assert.is_nil(boms.range_of(ranges, 'spring-cloud', '1999.0.0'))
    assert.same({}, boms.declared('<project></project>', { 'spring-cloud' }))
  end)

  it('finds a release train from its listed patch or from past trains', function()
    assert.equal('>=4.0.0 and <4.2.0-M1', boms.range_of(ranges, 'spring-cloud', '2025.1.2'))
    assert.equal('>=3.5.0 and <4.0.0', boms.range_of(ranges, 'spring-cloud', '2025.0.1'))
    assert.equal('2025.1.5', boms.fitting(ranges, 'spring-cloud', '4.0.3'))
  end)

  it('reads BOM versions from Maven properties, Gradle and catalogs', function()
    local maven = '<spring-cloud.version>2025.0.0</spring-cloud.version>'
    local gradle = 'set("springCloudVersion", "2024.0.1")'
    local catalog = 'mavenBom "org.springframework.modulith:spring-modulith-bom:2.0.1"'

    assert.same({ ['spring-cloud'] = '2025.0.0' }, boms.declared(maven, { 'spring-cloud' }))
    assert.same({ ['spring-cloud'] = '2024.0.1' }, boms.declared(gradle, { 'spring-cloud' }))
    assert.same({ ['spring-modulith'] = '2.0.1' }, boms.declared(catalog, { 'spring-modulith' }))
  end)
end)
