local build = require('java-tools.tools.gradle.build')
local tree = require('java-tools.tools.gradle.tree')
local pom = require('java-tools.tools.maven.pom')

local function lines(s)
  return vim.split(s, '\n', { plain = true })
end

local GROOVY = [[
plugins {
    id 'java'
}

dependencies {
    implementation 'org.springframework.boot:spring-boot-starter-webmvc'
    // implementation 'commented:out:1.0'
    implementation 'com.google.guava:guava:30.0-jre'
    testImplementation 'org.junit.jupiter:junit-jupiter:5.10.0'
}

tasks.named('test') {
    useJUnitPlatform()
}]]

local KTS = [[
dependencies {
    implementation(libs.spring.boot.starter.web)
    implementation("org.jsoup:jsoup:1.17.1")
}]]

describe('gradle build scripts', function()
  it('reads dependencies and skips comments', function()
    local deps = build.deps(lines(GROOVY))
    assert.are.equal(3, #deps)
    assert.are.equal('guava', deps[2].a)
    assert.are.equal('30.0-jre', deps[2].v)
    assert.are.equal('testImplementation', deps[3].conf)

    local kdeps = build.deps(lines(KTS))
    assert.are.equal('libs.spring.boot.starter.web', kdeps[1].alias)
    assert.are.equal('jsoup', kdeps[2].a)
  end)

  it('adds after the last line of the same configuration', function()
    local e = build.add(lines(GROOVY), false, 'implementation', 'org.jsoup:jsoup:1.24.1')
    local out = pom.apply(lines(GROOVY), e)
    assert.are.equal("    implementation 'org.jsoup:jsoup:1.24.1'", out[9])
    assert.are.equal("    testImplementation 'org.junit.jupiter:junit-jupiter:5.10.0'", out[10])
  end)

  it('uses Kotlin syntax in .kts', function()
    local e = build.add(lines(KTS), true, 'runtimeOnly', 'org.postgresql:postgresql')
    local out = pom.apply(lines(KTS), e)
    assert.are.equal('    runtimeOnly("org.postgresql:postgresql")', out[4])
  end)

  it('refuses duplicates, with or without version', function()
    assert.is_nil((build.add(lines(GROOVY), false, 'implementation', 'com.google.guava:guava:31.0-jre')))
    assert.is_nil(
      (build.add(lines(GROOVY), false, 'implementation', 'org.springframework.boot:spring-boot-starter-webmvc'))
    )
  end)

  it('creates a dependencies block when missing', function()
    local e = build.add({ "plugins { id 'java' }" }, false, 'implementation', 'a:b:1')
    local out = pom.apply({ "plugins { id 'java' }" }, e)
    assert.are.same({ "plugins { id 'java' }", '', 'dependencies {', "    implementation 'a:b:1'", '}' }, out)
  end)

  it('sets a version in place', function()
    local d = build.deps(lines(GROOVY))[2]
    local e = build.set_version(d, '33.0-jre')
    assert.are.equal("    implementation 'com.google.guava:guava:33.0-jre'", e.lines[1])
  end)
end)

local TOML = [[
[versions]
jsoup = "1.17.1"

[libraries]
jsoup = { module = "org.jsoup:jsoup", version.ref = "jsoup" }
guava = "com.google.guava:guava:30.0-jre"

[plugins]
boot = { id = "org.springframework.boot", version = "4.0.6" }]]

describe('version catalogs', function()
  it('reads versions, libraries and plugins', function()
    local cat = build.catalog(lines(TOML))
    assert.are.equal('1.17.1', cat.versions.jsoup.value)
    assert.are.equal('jsoup', cat.libraries[1].ref)
    assert.are.equal('30.0-jre', cat.libraries[2].v)
    assert.are.equal('org.springframework.boot', cat.plugins[1].id)
  end)

  it('adds a library with its own version entry', function()
    local edits, key = build.catalog_add(lines(TOML), 'org.postgresql', 'postgresql', '42.7.4')
    local out = lines(TOML)

    table.sort(edits, function(a, b)
      return a.row > b.row
    end)

    for _, e in ipairs(edits) do
      out = pom.apply(out, e)
    end

    assert.are.equal('postgresql', key)
    assert.truthy(vim.list_contains(out, 'postgresql = "42.7.4"'))
    assert.truthy(
      vim.list_contains(out, 'postgresql = { module = "org.postgresql:postgresql", version.ref = "postgresql" }')
    )
    assert.are.equal('libs.spring.boot.starter.web', build.accessor('spring-boot-starter-web'))
  end)

  it('bumps a version.ref and a literal', function()
    local cat = build.catalog(lines(TOML))
    local e1 = build.catalog_set_version(lines(TOML), cat.libraries[1], '1.24.1')
    assert.are.equal('jsoup = "1.24.1"', e1.lines[1])
    local e2 = build.catalog_set_version(lines(TOML), cat.libraries[2], '33.0-jre')
    assert.are.equal('guava = "com.google.guava:guava:33.0-jre"', e2.lines[1])
  end)
end)

describe('gradle dependencies output', function()
  local OUT = [[
runtimeClasspath - Runtime classpath of source set 'main'.
+--- org.springframework.boot:spring-boot-starter-webmvc -> 4.0.6
|    \--- org.springframework.boot:spring-boot-starter:4.0.6
|         \--- commons-logging:commons-logging:1.3.5 -> 1.3.6
+--- com.google.inject:guice:7.0.0
|    \--- com.google.guava:guava:31.0.1-jre -> 30.0-jre
+--- com.google.guava:guava:30.0-jre (*)
\--- com.x:missing:1.0 FAILED

]]

  it('parses requested and selected versions', function()
    local roots = tree.parse(lines(OUT)).runtimeClasspath
    assert.are.equal(4, #roots)
    assert.is_nil(roots[1].requested)
    assert.are.equal('4.0.6', roots[1].v)
    local guava = roots[2].children[1]
    assert.are.equal('31.0.1-jre', guava.requested)
    assert.are.equal('30.0-jre', guava.v)
    assert.is_true(roots[3].repeated)
    assert.is_true(roots[4].failed)
  end)

  it('finds conflicts through the dependency that declares them', function()
    local c = require('java-tools.tools.maven.conflicts').from_gradle(tree.parse(lines(OUT)).runtimeClasspath)
    local ids = vim.tbl_map(function(x)
      return x.id .. ':' .. x.kind
    end, c)
    assert.are.same(
      { 'com.google.guava:guava:conflict', 'com.x:missing:failed', 'commons-logging:commons-logging:conflict' },
      ids
    )
    assert.are.equal('com.google.inject:guice', c[1].requests[1].direct)
  end)
end)
