local central = require('java-tools.tools.maven.central')
local hints = require('java-tools.tools.gradle.hints')
local fixture = require('spec.support.fixture')
local support = require('spec.support.gradle')

local CATALOG = fixture.text('gradle/catalog/libs.versions.toml')
local TOOLS_TOML = fixture.text('gradle/catalog/tools.versions.toml')
local KTS = fixture.text('gradle/scripts/flyway-and-guava.build.gradle.kts')
local GROOVY = fixture.text('gradle/scripts/ext-variable.build.gradle')
local LATEST = fixture.text('gradle/catalog/latest-version.versions.toml')
local KTS_SETTINGS = fixture.text('gradle/settings/kotlin.settings.gradle.kts')

local ctx_for = support.ctx_for
local project_dir = support.project_dir
local text_at = support.text_at

describe('version hint placement', function()
  it('puts a catalog hint on the [versions] entry of a ref, once however many libraries use it', function()
    local ctx = ctx_for(project_dir {}, 'gradle/libs.versions.toml', CATALOG)
    local texts = vim.tbl_map(function(site)
      return site.g .. ' ' .. text_at(ctx.lines, site.range)
    end, hints.sites(ctx))

    assert.are.same({
      'org.springframework.boot 3.2.0',
      'com.google.guava 30.0-jre',
      'org.jsoup 1.17.1',
      'org.flywaydb.flyway 10.0.0',
    }, texts)
    assert.are.equal(1, hints.sites(ctx)[1].range.start.line)
  end)

  it('puts script hints on inline versions and on the reference of a variable', function()
    local root = project_dir { ['build.gradle.kts'] = KTS }
    local ctx = ctx_for(root, 'build.gradle.kts', KTS)
    local sites = hints.sites(ctx)
    local shown = vim.tbl_map(function(site)
      return text_at(ctx.lines, site.range)
    end, sites)

    assert.are.same({ '1.17.1', '$guavaVersion', '3.2.0', '$flywayVersion' }, shown)
    assert.are.equal('30.0-jre', sites[2].current)
    assert.are.equal('30.0-jre', text_at(ctx.lines, sites[2].target.range))
    assert.are.equal(5, sites[2].target.range.start.line)
    assert.is_nil(sites[1].target)
    assert.are.equal(4, sites[4].target.range.start.line)
  end)

  it('places Groovy hints on ext variables, plugin versions and map notation', function()
    local root = project_dir { ['build.gradle'] = GROOVY }
    local ctx = ctx_for(root, 'build.gradle', GROOVY)
    local shown = vim.tbl_map(function(site)
      return text_at(ctx.lines, site.range)
    end, hints.sites(ctx))

    assert.are.same({ '$slf4j', '1.17.1', '3.2.0' }, shown)
  end)
end)

describe('version hints and their upgrade actions', function()
  local peek

  before_each(function()
    peek = central.peek_versions
    central.peek_versions = function(g)
      return g == 'org.flywaydb.flyway' and { '11.0.0', '10.0.0' } or { '9.9.9', '1.0.0' }
    end
  end)

  after_each(function()
    central.peek_versions = peek
  end)

  it('hints nothing while the version cache is cold', function()
    central.peek_versions = function() end
    local ctx = ctx_for(project_dir {}, 'gradle/libs.versions.toml', CATALOG)

    assert.are.same({}, hints.diagnostics(ctx))
  end)

  it('hints nothing for a version that is the latest', function()
    central.peek_versions = function()
      return { '2.0.0' }
    end
    local ctx = ctx_for(project_dir {}, 'gradle/libs.versions.toml', LATEST)

    assert.are.same({}, hints.diagnostics(ctx))
  end)

  it('bumps a catalog version where it lives', function()
    local ctx = ctx_for(project_dir {}, 'gradle/libs.versions.toml', CATALOG)
    local row = { start = { line = 1, character = 0 }, ['end'] = { line = 1, character = 5 } }
    local actions = hints.actions(ctx, row)

    assert.are.equal(1, #actions)
    assert.are.equal('Upgrade spring-boot-starter-web to 9.9.9', actions[1].title)

    local change = actions[1].edit.changes[vim.uri_from_bufnr(0)][1]
    assert.are.equal('9.9.9', change.newText)
    assert.are.equal(1, change.range.start.line)
  end)

  it('bumps the definition of a variable instead of the reference', function()
    local root = project_dir { ['build.gradle.kts'] = KTS }
    local ctx = ctx_for(root, 'build.gradle.kts', KTS)
    local on_flyway = { start = { line = 2, character = 0 }, ['end'] = { line = 2, character = 0 } }
    local action = hints.actions(ctx, on_flyway)[1]

    assert.are.equal('Upgrade org.flywaydb.flyway.gradle.plugin to 11.0.0', action.title)

    local change = action.edit.changes[vim.uri_from_fname(root .. '/build.gradle.kts')][1]
    assert.are.equal('11.0.0', change.newText)
    assert.are.equal(4, change.range.start.line)
  end)

  it('asks the plugin portal, not Central, for plugin versions', function()
    local repos = {}
    central.peek_versions = function(_, _, _, repo)
      table.insert(repos, repo or 'central')
    end

    hints.diagnostics(ctx_for(project_dir { ['build.gradle'] = GROOVY }, 'build.gradle', GROOVY))

    assert.are.same({ 'central', 'central', central.PORTAL }, repos)
    assert.are_not.equal(central.versions_key('a', 'b'), central.versions_key('a', 'b', central.PORTAL))
  end)
end)

describe('version hints on catalog accessors in scripts', function()
  local peek, root

  local SCRIPT = fixture.text('gradle/scripts/accessors.build.gradle.kts')

  before_each(function()
    peek = central.peek_versions
    central.peek_versions = function(g)
      return g == 'org.flywaydb.flyway' and { '11.0.0', '10.0.0' } or { '99.9.9', '1.0.0' }
    end
    root = project_dir {
      ['settings.gradle.kts'] = KTS_SETTINGS,
      ['build.gradle.kts'] = SCRIPT,
      ['gradle/libs.versions.toml'] = CATALOG,
      ['gradle/tools.versions.toml'] = TOOLS_TOML,
    }
  end)

  after_each(function()
    central.peek_versions = peek
  end)

  it('hints nothing for an accessor that is unknown, unreadable or has no version', function()
    local stubbed = central.peek_versions
    central.peek_versions = function() end
    local cold = hints.diagnostics(ctx_for(root, 'build.gradle.kts', SCRIPT))
    central.peek_versions = stubbed

    local shown = vim.tbl_map(function(d)
      return d.range.start.line
    end, hints.diagnostics(ctx_for(root, 'build.gradle.kts', SCRIPT)))

    table.sort(shown)

    assert.are.same({}, cold)
    assert.are.same({ 1, 4, 5 }, shown)
  end)

  it('puts the hint on the accessor, for libraries of every catalog and for plugins', function()
    local ctx = ctx_for(root, 'build.gradle.kts', SCRIPT)
    local found = hints.diagnostics(ctx)

    assert.are.same(
      { 'libs.guava', 'tools.okhttp', 'libs.plugins.flyway' },
      vim.tbl_map(function(d)
        return text_at(ctx.lines, d.range)
      end, found)
    )
    assert.are.equal('com.google.guava:guava 99.9.9 is available', found[1].message)
    assert.are.equal('org.flywaydb.flyway 11.0.0 is available', found[3].message)
  end)

  it('upgrades the version ref in the catalog, not the script', function()
    local ctx = ctx_for(root, 'build.gradle.kts', SCRIPT)
    local on_guava = { start = { line = 4, character = 20 }, ['end'] = { line = 4, character = 20 } }
    local actions = hints.actions(ctx, on_guava)

    assert.are.equal(1, #actions)
    assert.are.equal('Upgrade guava to 99.9.9', actions[1].title)

    local uri = vim.uri_from_fname(root .. '/gradle/libs.versions.toml')
    local change = actions[1].edit.changes[uri][1]
    local toml_lines = fixture.lines('gradle/catalog/libs.versions.toml')

    assert.are.equal('99.9.9', change.newText)
    assert.are.equal('30.0-jre', text_at(toml_lines, change.range))
    assert.are.equal(2, change.range.start.line)
  end)

  it('upgrades the version entry of a named catalog in its own file', function()
    local ctx = ctx_for(root, 'build.gradle.kts', SCRIPT)
    local on_okhttp = { start = { line = 5, character = 0 }, ['end'] = { line = 5, character = 40 } }
    local uri = vim.uri_from_fname(root .. '/gradle/tools.versions.toml')
    local change = hints.actions(ctx, on_okhttp)[1].edit.changes[uri][1]
    local toml_lines = fixture.lines('gradle/catalog/tools.versions.toml')

    assert.are.equal('4.11.0', text_at(toml_lines, change.range))
  end)

  it('bumps a plugin alias in the catalog entry', function()
    local ctx = ctx_for(root, 'build.gradle.kts', SCRIPT)
    local on_plugin = { start = { line = 1, character = 0 }, ['end'] = { line = 1, character = 0 } }
    local action = hints.actions(ctx, on_plugin)[1]
    local change = action.edit.changes[vim.uri_from_fname(root .. '/gradle/libs.versions.toml')][1]

    assert.are.equal('11.0.0', change.newText)
    assert.are.equal(18, change.range.start.line)
  end)
end)
