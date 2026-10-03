local build = require('java-tools.tools.gradle.build')
local catalog = require('java-tools.tools.gradle.catalog')
local depview = require('java-tools.tools.gradle.depview')
local fixture = require('spec.support.fixture')
local support = require('spec.support.gradle')

local CATALOG = fixture.text('gradle/catalog/libs.versions.toml')
local TOOLS_TOML = fixture.text('gradle/catalog/tools.versions.toml')
local KTS_SETTINGS = fixture.text('gradle/settings/kotlin.settings.gradle.kts')
local GROOVY_SETTINGS = fixture.text('gradle/settings/groovy.settings.gradle')

local ctx_for = support.ctx_for
local labels = support.labels
local project_dir = support.project_dir

describe('catalog accessors', function()
  local root, model

  before_each(function()
    root = project_dir { ['gradle/libs.versions.toml'] = CATALOG }
    model = assert(catalog.read(root))
  end)

  it('has no model for a project without a catalog', function()
    assert.is_nil(catalog.read(project_dir { ['build.gradle'] = '' }))
  end)

  it('matches no alias for an unknown accessor', function()
    local entry, partial = catalog.resolve(model, 'libs.spring.boot.starter.webflux')
    assert.is_nil(entry)
    assert.is_false(partial)
  end)

  it('treats the start of an alias as a group, not a mistake', function()
    local entry, partial = catalog.resolve(model, 'libs.spring.boot')
    assert.is_nil(entry)
    assert.is_true(partial)
  end)

  it('turns dashes, underscores and dots of an alias into dots', function()
    assert.are.equal('spring-boot-starter-web', catalog.resolve(model, 'libs.spring.boot.starter.web').key)
    assert.are.equal('jsoup_core', catalog.resolve(model, 'libs.jsoup.core').key)
  end)

  it('ignores calls chained on an accessor', function()
    assert.are.equal('guava', catalog.resolve(model, 'libs.guava.get').key)
    assert.are.equal('version', catalog.resolve(model, 'libs.versions.guava.get').kind)
  end)

  it('resolves bundles, plugins and versions under their own namespace', function()
    local bundle = catalog.resolve(model, 'libs.bundles.web')
    assert.are.equal('bundle', bundle.kind)
    assert.are.same({ 'libs.spring.boot.starter.web', 'libs.guava' }, bundle.members)
    assert.are.equal('org.springframework.boot:3.2.0', catalog.resolve(model, 'libs.plugins.spring.boot').detail)
    assert.are.equal('3.2.0', catalog.resolve(model, 'libs.versions.spring.boot').detail)
  end)

  it('shows the coordinates with the version a ref points at', function()
    assert.are.equal('com.google.guava:guava:30.0-jre', catalog.resolve(model, 'libs.guava').detail)
    assert.are.equal('org.junit.jupiter:junit-jupiter', catalog.resolve(model, 'libs.junit').detail)
  end)

  it('reports an accessor that matches no alias, but not a URL or a known one', function()
    local text = fixture.text('gradle/accessors/unknown-libs-alias.build.gradle.kts')
    local found = catalog.diagnostics(ctx_for(root, 'build.gradle.kts', text))

    assert.are.equal(1, #found)
    assert.are.equal(2, found[1].range.start.line)
    assert.is_truthy(found[1].message:find('libs.nope.nothing', 1, true))
  end)

  it('completes accessors in all four namespaces', function()
    local found = labels(catalog.completion(ctx_for(root, 'build.gradle.kts', '    implementation(libs.')))

    assert.is_true(vim.list_contains(found, 'spring.boot.starter.web'))
    assert.is_true(vim.list_contains(found, 'bundles.web'))
    assert.is_true(vim.list_contains(found, 'plugins.flyway'))
    assert.is_true(vim.list_contains(found, 'versions.guava'))
  end)

  it('does not complete after something that is not the catalog', function()
    assert.is_nil(catalog.completion(ctx_for(root, 'build.gradle.kts', '    project.libs.')))
  end)

  it('goes from an accessor to its toml line, and hovers with the version', function()
    local ctx = ctx_for(root, 'build.gradle.kts', '    implementation(libs.guava)', 0, 24)
    local at = assert(catalog.definition(ctx))

    assert.are.equal(vim.uri_from_fname(root .. '/gradle/libs.versions.toml'), at[1].uri)
    assert.are.equal(6, at[1].range.start.line)
    assert.is_truthy(catalog.hover(ctx):find('com.google.guava:guava:30.0-jre', 1, true))
  end)

  it('has nothing to say off an accessor', function()
    local ctx = ctx_for(root, 'build.gradle.kts', '    implementation(libs.guava)', 0, 6)
    assert.is_nil(catalog.definition(ctx))
    assert.is_nil(catalog.hover(ctx))
  end)
end)

local function names_of(refs)
  return vim.tbl_map(function(ref)
    return ref.name .. (ref.path and ('=' .. vim.fs.basename(ref.path)) or '')
  end, refs)
end

describe('named version catalogs in settings', function()
  local toml = require('java-tools.tools.gradle.toml')
  local scripts = require('java-tools.tools.gradle.script')

  it('has only the default catalog when settings declare none', function()
    local root = project_dir {
      ['settings.gradle.kts'] = 'rootProject.name = "x"',
      ['gradle/libs.versions.toml'] = CATALOG,
    }

    assert.are.same({ 'libs=libs.versions.toml' }, names_of(toml.declared(root)))
    assert.are.same({}, toml.declared(project_dir { ['build.gradle'] = '' }))
  end)

  it('reads Kotlin declarations and keeps a published catalog without a file', function()
    local root = project_dir {
      ['settings.gradle.kts'] = KTS_SETTINGS,
      ['gradle/tools.versions.toml'] = TOOLS_TOML,
      ['gradle/libs.versions.toml'] = CATALOG,
    }

    assert.are.same({ 'libs=libs.versions.toml', 'tools=tools.versions.toml', 'shared' }, names_of(toml.declared(root)))
    assert.are.same(
      { 'libs', 'tools' },
      vim.tbl_map(function(ref)
        return ref.name
      end, toml.files(root))
    )
  end)

  it('reads Groovy declarations, skips comments and lets settings redefine libs', function()
    local root = project_dir {
      ['settings.gradle'] = GROOVY_SETTINGS,
      ['gradle/tools.versions.toml'] = TOOLS_TOML,
      ['gradle/other.toml'] = CATALOG,
      ['gradle/libs.versions.toml'] = 'ignored = "1"',
    }

    assert.are.same({ 'tools=tools.versions.toml', 'libs=other.toml', 'shared' }, names_of(toml.declared(root)))
  end)

  it('treats a declared file that does not exist as unreadable', function()
    local root = project_dir { ['settings.gradle.kts'] = KTS_SETTINGS }

    assert.are.same({ 'tools', 'shared' }, names_of(toml.declared(root)))
    assert.are.same({}, toml.files(root))
  end)

  it('keeps the settings parser to its own block', function()
    local settings_file = fixture.raw('gradle/settings/kotlin-with-core.settings.gradle.kts')
    local root = project_dir { ['settings.gradle.kts'] = settings_file }
    local parsed = scripts.settings(root)

    assert.are.same({ ':core' }, parsed.projects)
    assert.are.same(
      { 'tools', 'shared' },
      vim.tbl_map(function(c)
        return c.name
      end, parsed.catalogs)
    )
    assert.is_nil(parsed.catalogs[2].file)
    assert.are.equal('gradle/tools.versions.toml', parsed.catalogs[1].file)
  end)

  it('knows a declared file as a catalog whatever its name', function()
    local root = project_dir { ['settings.gradle'] = GROOVY_SETTINGS, ['gradle/other.toml'] = CATALOG }

    assert.is_true(toml.is_catalog(root, root .. '/gradle/other.toml'))
    assert.is_true(toml.is_catalog(root, root .. '/gradle/any.versions.toml'))
    assert.is_false(toml.is_catalog(root, root .. '/pyproject.toml'))
  end)

  it('parses catalog accessors of any name in a dependency line', function()
    local found = build.deps(fixture.lines('gradle/scripts/tools-accessors.build.gradle.kts'))

    assert.are.equal('tools.okhttp', found[1].alias)
    assert.are.equal('tools.net.get', found[2].alias)
  end)
end)

describe('accessors across catalogs', function()
  local root

  before_each(function()
    root = project_dir {
      ['settings.gradle.kts'] = KTS_SETTINGS,
      ['gradle/libs.versions.toml'] = CATALOG,
      ['gradle/tools.versions.toml'] = TOOLS_TOML,
    }
  end)

  it('never flags anything under a catalog imported from an artifact', function()
    local text = fixture.text('gradle/accessors/shared-catalog.build.gradle.kts')
    local set = assert(catalog.read(root))
    local entry, partial = catalog.resolve(set, 'shared.anything.at.all')

    assert.is_nil(entry)
    assert.is_true(partial)
    assert.are.same({}, catalog.diagnostics(ctx_for(root, 'build.gradle.kts', text)))
    assert.is_nil(catalog.completion(ctx_for(root, 'build.gradle.kts', '    implementation(shared.')))
    assert.is_nil(catalog.definition(ctx_for(root, 'build.gradle.kts', '    implementation(shared.foo)', 0, 24)))
  end)

  it('never flags a catalog whose source is not a literal file', function()
    local dynamic = project_dir {
      ['settings.gradle.kts'] = fixture.text('gradle/settings/dynamic-catalog.settings.gradle.kts'),
    }
    local found = catalog.diagnostics(ctx_for(dynamic, 'build.gradle.kts', '    implementation(x.a.b)'))

    assert.are.same({}, found)
  end)

  it('reports an unknown alias under a named catalog, naming its file', function()
    local text = fixture.text('gradle/accessors/unknown-tools-alias.build.gradle.kts')
    local found = catalog.diagnostics(ctx_for(root, 'build.gradle.kts', text))

    assert.are.equal(2, #found)
    assert.are.equal(1, found[1].range.start.line)
    assert.is_truthy(found[1].message:find('tools.nope matches no alias in tools.versions.toml', 1, true))
    assert.is_truthy(found[2].message:find('libs.okhttp matches no alias in libs.versions.toml', 1, true))
  end)

  it('resolves the same alias differently in each catalog', function()
    local set = assert(catalog.read(root))

    assert.are.equal('com.google.guava:guava:30.0-jre', catalog.resolve(set, 'libs.guava').detail)
    assert.are.equal('com.google.guava:guava:31.0-jre', catalog.resolve(set, 'tools.guava').detail)
    assert.are.equal('okhttp', catalog.resolve(set, 'tools.bundles.net').members[1]:match('[^.]+$'))
    assert.are.equal('tools', catalog.resolve(set, 'tools.versions.okhttp').model.name)
  end)

  it('completes under the typed catalog name only', function()
    local tools = labels(catalog.completion(ctx_for(root, 'build.gradle.kts', '    implementation(tools.')))

    assert.is_true(vim.list_contains(tools, 'okhttp'))
    assert.is_true(vim.list_contains(tools, 'bundles.net'))
    assert.is_false(vim.list_contains(tools, 'spring.boot.starter.web'))
  end)

  it('goes to the file of the catalog an accessor belongs to', function()
    local ctx = ctx_for(root, 'build.gradle.kts', '    implementation(tools.okhttp)', 0, 24)
    local at = assert(catalog.definition(ctx))

    assert.are.equal(vim.uri_from_fname(root .. '/gradle/tools.versions.toml'), at[1].uri)
    assert.are.equal(4, at[1].range.start.line)
    assert.is_truthy(catalog.hover(ctx):find('in tools.versions.toml', 1, true))
  end)

  it('finds declarations of every catalog in the dependency view', function()
    local p = { root = root, build_files = {} }

    assert.are.equal(root .. '/gradle/tools.versions.toml', depview.declaration(p, 'com.squareup.okhttp3:okhttp').file)
    assert.are.equal(root .. '/gradle/libs.versions.toml', depview.declaration(p, 'com.google.guava:guava').file)
    assert.is_nil(depview.declaration(p, 'nope:nothing'))
  end)
end)

describe('conflict fixes for catalog accessors', function()
  it('pins the version in the file of the catalog the accessor belongs to', function()
    local script = fixture.text('gradle/accessors/tools-okhttp.build.gradle.kts')
    local root = project_dir {
      ['settings.gradle.kts'] = KTS_SETTINGS,
      ['build.gradle.kts'] = script,
      ['gradle/libs.versions.toml'] = CATALOG,
      ['gradle/tools.versions.toml'] = TOOLS_TOML,
    }
    local fixes = require('java-tools.tools.maven.conflicts.fixes')
    local fix = assert(fixes.pin_edit(root .. '/build.gradle.kts', 'com.squareup.okhttp3', 'okhttp', '4.12.0'))

    assert.are.equal(root .. '/gradle/tools.versions.toml', fix.file)
    assert.are.equal('okhttp = "4.12.0"', fix.lines[1])
  end)

  it('does not edit a catalog for an accessor that points at another artifact', function()
    local script = fixture.text('gradle/accessors/tools-guava.build.gradle.kts')
    local root = project_dir {
      ['settings.gradle.kts'] = KTS_SETTINGS,
      ['build.gradle.kts'] = script,
      ['gradle/tools.versions.toml'] = TOOLS_TOML,
    }
    local fixes = require('java-tools.tools.maven.conflicts.fixes')
    local fix = fixes.pin_edit(root .. '/build.gradle.kts', 'com.squareup.okhttp3', 'okhttp', '4.12.0')

    assert.is_nil(fix.file)
  end)
end)
