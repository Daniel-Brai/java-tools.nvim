local build = require('java-tools.tools.gradle.build')
local fixture = require('spec.support.fixture')
local gradle_actions = require('java-tools.tools.gradle.actions')
local modules = require('java-tools.tools.maven.modules')
local pom = require('java-tools.tools.maven.pom')
local script = require('java-tools.tools.gradle.script')

local function lines(s)
  return vim.split(s, '\n', { plain = true })
end

local PARENT = fixture.text('build_modules/maven-project/pom.xml')

local CHILD = fixture.text('build_modules/maven-project/app/pom.xml')

local function managed(text, g, a)
  for _, d in ipairs(pom.read(text).deps) do
    if d.managed and d.g == g and d.a == a then
      return d
    end
  end
end

local function maven_build()
  local root = vim.fn.resolve(fixture.project('build_modules/maven-project'))

  return {
    root = root,
    build_files = {
      vim.fs.joinpath(root, 'pom.xml'),
      vim.fs.joinpath(root, 'core/pom.xml'),
      vim.fs.joinpath(root, 'app/pom.xml'),
    },
  }
end

describe('maven modules', function()
  it('falls back to the root for paths outside the build', function()
    local p = maven_build()
    assert.are.equal('', modules.of(p, '/elsewhere/Foo.java').rel)
    assert.are.equal('', modules.of(p, '').rel)
  end)

  it('finds the module of a source file', function()
    local p = maven_build()
    local m = modules.of(p, vim.fs.joinpath(p.root, 'app/src/main/java/com/shop/app/ShopApp.java'))
    assert.are.equal('app', m.rel)
    assert.are.equal('app', m.a)
    assert.are.same(
      { '', 'core', 'app' },
      vim.tbl_map(function(x)
        return x.rel
      end, modules.all(p))
    )
  end)

  it('says nothing manages a version the parent does not list', function()
    local p = maven_build()
    local app = vim.fs.joinpath(p.root, 'app/pom.xml')
    assert.is_nil(modules.managed_above(p, app, 'org.jsoup', 'jsoup'))
  end)

  it('finds the parent that manages a version, and where new versions go', function()
    local p = maven_build()
    local app = vim.fs.joinpath(p.root, 'app/pom.xml')
    local parent = vim.fs.joinpath(p.root, 'pom.xml')
    assert.are.same({ parent }, modules.ancestors(p, app))
    assert.are.equal(parent, modules.managed_above(p, app, 'com.google.guava', 'guava'))
    assert.are.equal(parent, modules.version_home(p, app))
    assert.are.same({}, modules.ancestors(p, parent))
  end)
end)

describe('pom.add_managed', function()
  it('refuses a coordinate that is already managed', function()
    local e, why = pom.add_managed(PARENT, { g = 'com.google.guava', a = 'guava', v = '34.0-jre' })
    assert.is_nil(e)
    assert.is_string(why)
  end)

  it('appends to an existing dependencyManagement', function()
    local e = pom.add_managed(PARENT, { g = 'org.jsoup', a = 'jsoup', v = '1.17.2' })
    local found = managed(table.concat(pom.apply(lines(PARENT), e), '\n'), 'org.jsoup', 'jsoup')
    assert.are.equal('1.17.2', found and found.v)
  end)

  it('creates dependencyManagement when the pom has none', function()
    local text = CHILD
    local e = pom.add_managed(text, { g = 'org.jsoup', a = 'jsoup', v = '1.17.2' })
    local out = table.concat(pom.apply(lines(text), e), '\n')
    assert.is_truthy(out:find('<dependencyManagement>', 1, true))
    assert.is_truthy(managed(out, 'org.jsoup', 'jsoup'))
    assert.is_nil(pom.find_dep(pom.read(out), 'org.jsoup', 'jsoup'))
  end)
end)

describe('gradle dependency notation', function()
  local SCRIPT = fixture.text('build_modules/notation.build.gradle.kts')

  it('ignores lines that are not dependencies', function()
    assert.are.same({}, build.deps(fixture.lines('build_modules/commented-dependency.build.gradle.kts')))
  end)

  it('reads platforms, projects, map notation and templates with quotes inside', function()
    local deps = build.deps(lines(SCRIPT))
    assert.are.equal(6, #deps)
    assert.is_truthy(deps[1].platform)
    assert.are.equal('3.3.0', deps[1].v)
    assert.are.equal('junit-bom', deps[2].a)
    assert.are.equal('${property("junitVersion")}', deps[2].v)
    assert.are.equal(':core', deps[3].project)
    assert.are.equal(':service', deps[4].project)
    assert.are.equal('jsoup', deps[5].a)
    assert.are.equal('1.17.1', deps[5].v)
    assert.are.equal('$jacksonVersion', deps[6].v)
  end)
end)

describe('gradle build model', function()
  local function gradle_build()
    return vim.fn.resolve(fixture.project('build_modules/gradle-project'))
  end

  it('reads no projects when there are no settings', function()
    local s = script.settings(vim.fn.resolve(fixture.project('build_modules/no-settings')))
    assert.are.same({ projects = {}, builds = {}, catalogs = {} }, s)
  end)

  it('reads subprojects and included builds', function()
    local root = gradle_build()
    local s = script.settings(root)
    assert.are.same({ ':core', ':service', ':libs:util' }, s.projects)
    assert.are.same({ 'tools-lib' }, s.builds)
    assert.are.equal(':libs:util', script.project_of(root, vim.fs.joinpath(root, 'libs/util/src/A.java')))
    assert.are.equal('', script.project_of(root, vim.fs.joinpath(root, 'build.gradle.kts')))
  end)

  it('leaves versions alone that are not variables', function()
    local root = gradle_build()
    local vars = script.variables(vim.fs.joinpath(root, 'core/build.gradle'), root)
    assert.is_nil(script.variable_of('1.0', vars))
    assert.is_nil(script.variable_of('$unknown', vars))
  end)

  it('resolves variables from the script, the root script and gradle.properties', function()
    local root = gradle_build()
    local vars = script.variables(vim.fs.joinpath(root, 'core/build.gradle'), root)
    assert.are.equal('2.16.1', script.variable_of('$jacksonVersion', vars).value)
    assert.are.equal('1.11.0', script.variable_of('${textVersion}', vars).value)
    assert.are.equal('3.14.0', script.variable_of('$lang3', vars).value)
    assert.are.equal('2.0.13', script.variable_of('$slf4jVersion', vars).value)
    assert.are.equal('33.0-jre', script.variable_of('${extra["guavaVersion"]}', vars).value)
    assert.are.equal('5.10.2', script.variable_of('${property("junitVersion")}', vars).value)
  end)

  it('upgrades the line that defines a variable', function()
    local root = gradle_build()
    local vars = script.variables(vim.fs.joinpath(root, 'core/build.gradle'), root)
    local e = script.set_variable(vars.jacksonVersion, '2.17.0')
    assert.are.same({ row = 0, del = 1, lines = { "def jacksonVersion = '2.17.0'" } }, e)
  end)

  it('runs tasks in a subproject, keeping qualified tasks and flags', function()
    assert.are.equal('build', gradle_actions.in_project('build', ''))
    assert.are.equal(':app:build --info :x:y', gradle_actions.in_project('build --info :x:y', ':app'))
  end)
end)

describe('gradle conflicts per project', function()
  local conflicts = require('java-tools.tools.maven.conflicts')
  local gtree = require('java-tools.tools.gradle.tree')

  local OUTPUT = fixture.lines('build_modules/dependencies-per-project.txt')

  it('does not take an included build for a version conflict', function()
    local core = gtree.split_projects(OUTPUT)[':core']
    assert.are.same({}, conflicts.from_gradle(gtree.parse(core).runtimeClasspath, ':core'))
  end)

  it('splits the output by project and keeps the project on each conflict', function()
    local by = gtree.split_projects(OUTPUT)
    assert.are.same({ ':core', ':service' }, vim.fn.sort(vim.tbl_keys(by)))

    local list = conflicts.from_gradle(gtree.parse(by[':service']).runtimeClasspath, ':service')
    assert.are.equal(1, #list)
    assert.are.equal(':service', list[1].module)
    assert.are.equal('33.0.0-jre', list[1].selected)
  end)
end)

describe('maven conflicts per module', function()
  local conflicts = require('java-tools.tools.maven.conflicts')

  local function node(g, a, v, children, omitted)
    return { g = g, a = a, v = v, children = children or {}, omitted = omitted }
  end

  it('finds none in a module whose versions agree', function()
    local core = node('com.acme', 'core', '1.0', { node('com.google.guava', 'guava', '33.0-jre') })
    assert.are.same({}, conflicts.from_maven { core })
  end)

  it('keeps a conflict in the module whose tree has it', function()
    local core = node('com.acme', 'core', '1.0', { node('org.apache.commons', 'commons-lang3', '3.14.0') })
    local service = node('com.acme', 'service', '1.0', {
      node('org.apache.commons', 'commons-lang3', '3.14.0'),
      node('org.apache.commons', 'commons-text', '1.10.0', {
        node('org.apache.commons', 'commons-lang3', '3.12.0', nil, 'omitted for conflict with 3.14.0'),
      }),
    })
    local list = conflicts.from_maven { core, service }
    assert.are.equal(1, #list)
    assert.are.equal('service', list[1].module)
    assert.are.equal('3.14.0', list[1].selected)
    assert.are.equal('org.apache.commons:commons-text', list[1].requests[1].direct)
  end)
end)
