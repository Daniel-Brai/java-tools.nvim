local central = require('java-tools.tools.maven.central')
local complete = require('java-tools.tools.gradle.complete')
local depview = require('java-tools.tools.gradle.depview')
local effective = require('java-tools.tools.gradle.effective')
local gradle_wrapper = require('java-tools.tools.gradle.wrapper')
local maven_wrapper = require('java-tools.tools.maven.wrapper')
local portal = require('java-tools.tools.gradle.portal')
local settings = require('java-tools.tools.gradle.actions.settings')
local tasks = require('java-tools.tools.gradle.tasks')
local tree = require('java-tools.tools.gradle.tree')
local wrapper = require('java-tools.core.wrapper')
local fixture = require('spec.support.fixture')
local support = require('spec.support.gradle')

local CATALOG = fixture.text('gradle/catalog/libs.versions.toml')
local KTS = fixture.text('gradle/scripts/flyway-and-guava.build.gradle.kts')

local ctx_for = support.ctx_for
local labels = support.labels
local project_dir = support.project_dir

describe('completion in Gradle build files', function()
  local search, versions

  before_each(function()
    search, versions = central.peek_search, central.peek_versions
    central.peek_search = function()
      return { { g = 'com.google.guava', a = 'guava', v = '33.0' } }
    end
    central.peek_versions = function()
      return { '2.0', '1.0' }
    end
  end)

  after_each(function()
    central.peek_search, central.peek_versions = search, versions
  end)

  it('offers nothing in a string that is not a dependency, a plugin or a catalog value', function()
    local ctx = ctx_for(project_dir {}, 'build.gradle', "    description = 'com.goo", 0)
    assert.is_nil(complete.script(ctx))
  end)

  it('completes plugin versions from the portal and not from Central', function()
    local seen
    central.peek_versions = function(_, a, _, repo)
      seen = { a = a, repo = repo }
      return { '2.0' }
    end

    local found = complete.script(ctx_for(project_dir {}, 'build.gradle', "    id 'org.flywaydb.flyway' version '"))

    assert.are.same({ '2.0' }, labels(found))
    assert.are.same({ a = 'org.flywaydb.flyway.gradle.plugin', repo = central.PORTAL }, seen)
  end)

  it('completes dependency coordinates inside a dependency call', function()
    local found = complete.script(ctx_for(project_dir {}, 'build.gradle.kts', '    implementation("com.google.guava:'))
    assert.are.same({ 'guava' }, labels(found))
  end)

  it('completes toml module coordinates but not a version after the artifact', function()
    local text = fixture.text('gradle/catalog/partial-version.versions.toml')
    assert.are.same({}, complete.catalog(ctx_for(project_dir {}, 'gradle/libs.versions.toml', text, 1)))

    local module = fixture.text('gradle/catalog/partial-module.versions.toml')
    local ok = complete.catalog(ctx_for(project_dir {}, 'gradle/libs.versions.toml', module, 1))
    assert.are.same({ 'guava' }, labels(ok))
  end)

  it('completes version.ref names and the libraries of a bundle', function()
    local root = project_dir {}
    local ref = CATALOG:gsub('version.ref = "guava"', 'version.ref = "', 1)
    local row = 6
    local ctx = ctx_for(root, 'gradle/libs.versions.toml', ref, row)

    assert.are.same({ 'guava', 'spring-boot' }, labels(complete.catalog(ctx)))

    local bundle = ctx_for(root, 'gradle/libs.versions.toml', CATALOG:gsub('  "guava",', '  "', 1), 13)
    assert.are.same({ 'spring-boot-starter-web', 'guava', 'jsoup_core', 'junit' }, labels(complete.catalog(bundle)))
  end)

  it('completes the versions of the library a [versions] entry belongs to', function()
    local text = CATALOG:gsub('guava = "30.0%-jre"', 'guava = "', 1)
    local ctx = ctx_for(project_dir {}, 'gradle/libs.versions.toml', text, 2)
    assert.are.same({ '2.0', '1.0' }, labels(complete.catalog(ctx)))
  end)

  it('offers project folders for include and skips the ones already included', function()
    local root = project_dir {
      ['settings.gradle'] = "include ':app'",
      ['app/build.gradle'] = '',
      ['libs/util/build.gradle'] = '',
      ['libs/empty/readme.txt'] = '',
    }
    local found = labels(complete.settings(ctx_for(root, 'settings.gradle', 'include("')))

    assert.are.same({ 'libs:util' }, found)
    assert.is_nil(complete.settings(ctx_for(root, 'settings.gradle', 'rootProject.name = "')))
  end)
end)

describe('plugin portal', function()
  it('reads plugin ids from a search page, once each', function()
    local html = fixture.text('gradle/output/plugin-search.html')

    assert.are.same({ 'org.springframework.boot', 'org.springframework.cloud.contract' }, portal.parse_search(html))
    assert.are.same({}, portal.parse_search('<html>nothing</html>'))
  end)
end)

describe('gradle tasks', function()
  it('reads task names and qualifies subproject tasks', function()
    local found = tasks.parse(fixture.lines('gradle/output/tasks.txt'))

    assert.are.same(
      { 'assemble', ':app:build', 'compileJava' },
      vim.tbl_map(function(t)
        return t.name
      end, found)
    )
    assert.are.equal('Build', found[1].group)
    assert.are.same({}, tasks.parse { 'nothing useful' })
  end)

  it('completes nothing outside a Gradle project', function()
    vim.cmd.enew()
    assert.are.same({}, tasks.complete())
  end)
end)

describe('gradle toggles', function()
  it('skips tests unless the run asks for them', function()
    assert.are.same({}, settings.skip_tests_args({ skip_tests = false }, { 'build' }))
    assert.are.same({ '-x', 'test' }, settings.skip_tests_args({ skip_tests = true }, { 'build' }))
    assert.are.same({}, settings.skip_tests_args({ skip_tests = true }, { ':app:test' }))
    assert.are.same({}, settings.skip_tests_args({ skip_tests = true }, { 'test', '--tests', 'X' }))
  end)

  it('adds the cache flags that are on', function()
    local root = project_dir { ['build.gradle'] = '' }
    local p = { root = root }
    local s = settings.settings(root)
    s.build_cache, s.config_cache = true, true
    local cmd = settings.base(p)

    assert.is_true(vim.list_contains(cmd, '--build-cache'))
    assert.is_true(vim.list_contains(cmd, '--configuration-cache'))

    s.build_cache, s.config_cache = false, false
    assert.are.equal(1, #settings.base(p))
  end)
end)

describe('effective Gradle build', function()
  local OUT = fixture.text('gradle/output/effective-build.txt')

  it('splits the output by section markers', function()
    local sections = effective.parse(OUT)

    assert.are.equal('org.gradle.api.plugins.JavaPlugin', sections.plugins[1])
    assert.are.equal('MavenRepo  https://repo.maven.apache.org/maven2/', sections.repositories[1])
    assert.are.same({}, effective.parse('no markers at all'))
  end)

  it('renders every section, with a placeholder for an empty one', function()
    local text = table.concat(effective.render(':app', effective.parse(OUT)), '\n')

    assert.is_truthy(text:find('# Effective Gradle build: :app', 1, true))
    assert.is_truthy(text:find('group: com.example', 1, true))
    assert.is_truthy(text:find('## Resolved properties', 1, true))
    assert.is_truthy(table.concat(effective.render('', {}), '\n'):find('(none)', 1, true))
  end)
end)

describe('interactive dependency tree', function()
  local OUT = fixture.lines('gradle/output/dependencies-view.txt')

  it('marks a resolved version that differs from the requested one, and failures', function()
    local nodes = depview.convert(tree.parse(OUT).runtimeClasspath)
    local slf4j = nodes[1].children[1]

    assert.are.equal('⚠ 2.0.9 → 2.0.12', slf4j.detail)
    assert.are.equal('DiagnosticWarn', slf4j.hl)
    assert.is_true(slf4j.data.conflict)
    assert.are.same({ 'org.slf4j:slf4j-api', 'org.springframework.boot:spring-boot-starter-web' }, slf4j.data.coords)
    assert.is_truthy(nodes[2].detail:find('FAILED', 1, true))
    assert.are.equal('DiagnosticError', nodes[2].hl)
    assert.is_false(nodes[1].data.conflict)
  end)

  it('finds the line that declares a dependency, in a script or the catalog', function()
    local root = project_dir { ['gradle/libs.versions.toml'] = CATALOG, ['build.gradle.kts'] = KTS }
    local p = { root = root, build_files = { root .. '/build.gradle.kts', root .. '/gradle/libs.versions.toml' } }

    assert.are.same({ file = root .. '/build.gradle.kts', row = 7 }, depview.declaration(p, 'org.jsoup:jsoup'))
    assert.are.same(
      { file = root .. '/gradle/libs.versions.toml', row = 5 },
      depview.declaration(p, 'org.springframework.boot:spring-boot-starter-web')
    )
    assert.is_nil(depview.declaration(p, 'org.slf4j:slf4j-api'))
  end)
end)

describe('wrapper updates', function()
  it('accepts release versions and nothing else', function()
    assert.is_false(wrapper.valid('latest'))
    assert.is_false(wrapper.valid('8'))
    assert.is_false(wrapper.valid('8.14; rm'))
    assert.is_true(wrapper.valid('8.14'))
    assert.is_true(wrapper.valid('9.0.0-rc-1'))
  end)

  it('says where the wrapper stands', function()
    assert.are.equal('Gradle wrapper: current 8.5, latest release 9.0', wrapper.summary('Gradle', '8.5', '9.0'))
    assert.is_truthy(wrapper.summary('Maven', nil, nil):find('none in this project yet', 1, true))
    assert.is_truthy(wrapper.summary('Maven', nil, nil):find('unknown', 1, true))
  end)

  it('warns when no installed JDK can run a Gradle version', function()
    assert.are.same({}, gradle_wrapper.warnings('8.14', { 17, 21 }, nil))
    assert.are.same({}, gradle_wrapper.warnings('7.0', {}, nil))
    assert.is_truthy(gradle_wrapper.warnings('7.0', { 21 }, nil)[1]:find('none of the installed JDKs (21)', 1, true))
    assert.are.equal(1, #gradle_wrapper.warnings('9.0', { 8 }, nil))
  end)

  it('warns when a Gradle version is older than Spring Boot supports', function()
    assert.is_truthy(gradle_wrapper.warnings('7.5', { 17 }, '3.4.1')[1]:find('needs Gradle 7.6.4', 1, true))
    assert.is_truthy(gradle_wrapper.warnings('8.2', { 17 }, '3.4.1')[1]:find('needs Gradle 8.4', 1, true))
    assert.is_truthy(gradle_wrapper.warnings('8.5', { 17 }, '4.0.0')[1]:find('needs Gradle 8.14', 1, true))
    assert.are.same({}, gradle_wrapper.warnings('8.14', { 21 }, '4.0.0'))
    assert.are.same({}, gradle_wrapper.warnings('6.8', { 11 }, '2.7.18'))
  end)

  it('warns when a Maven version needs a newer JDK or is older than Spring Boot supports', function()
    assert.is_truthy(maven_wrapper.warnings('4.0.0', { 11 }, nil)[1]:find('needs Java 17', 1, true))
    assert.are.same({}, maven_wrapper.warnings('3.9.9', { 8 }, nil))
    assert.is_truthy(maven_wrapper.warnings('3.6.0', { 17 }, '3.2.0')[1]:find('needs Maven 3.6.3', 1, true))
    assert.are.same({}, maven_wrapper.warnings('3.6.0', { 11 }, '2.7.0'))
  end)

  it('reads the Maven version from the wrapper properties', function()
    local root = project_dir {
      ['.mvn/wrapper/maven-wrapper.properties'] = fixture.raw('gradle/maven-wrapper.properties'),
    }

    assert.are.equal('3.9.9', maven_wrapper.current(root))
    assert.is_nil(maven_wrapper.current(project_dir {}))
  end)
end)
