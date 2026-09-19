local analysis = require('java-tools.tools.maven.conflicts.analysis')
local audit = require('java-tools.tools.maven.audit')
local bom = require('java-tools.tools.maven.audit.bom')
local cache = require('java-tools.tools.maven.central.cache')
local conflicts = require('java-tools.tools.maven.conflicts')
local fixture = require('spec.support.fixture')
local report = require('java-tools.tools.maven.audit.report')
local support = require('spec.support.deps')

local POM = fixture.text('deps/jackson-pom.xml')
local PROPERTY_POM = fixture.text('deps/property-pom.xml')
local MANAGED_POM = fixture.text('deps/managed-pom.xml')
local TRANSITIVE_POM = fixture.text('deps/transitive-pom.xml')
local CATALOG = fixture.text('deps/catalog/gradle/libs.versions.toml')
local KTS = fixture.text('deps/catalog/build.gradle.kts')
local BOOT_BOM = fixture.text('deps/boot-bom.pom.xml')
local JACKSON_BOM = fixture.text('deps/jackson-bom.pom.xml')

local ctx_for = support.ctx_for
local messages = support.messages
local project = support.project
local project_dir = support.project_dir
local recorded = support.recorded
local requests = support.requests
local serve = support.serve
local settle = support.settle
local whole_file = support.whole_file

describe('dependency audit sources', function()
  local maven

  before_each(function()
    support.fresh_cache()
    maven = require('java-tools.config.internal').tool('maven')
    maven.audit = nil
  end)

  after_each(function()
    support.restore()
    maven.audit = nil
    maven.licenses = nil
  end)

  describe('a version written in the pom', function()
    local root, ctx

    before_each(function()
      serve()
      root = project_dir { ['pom.xml'] = POM }
      ctx = ctx_for(root, 'pom.xml', POM)
      audit.diagnostics(ctx, project(root))
      settle()
    end)

    it('gets a diagnostic per advisory on the version, with the advisory as its code', function()
      local found = audit.diagnostics(ctx, project(root))

      assert.are.equal(60, #found)
      assert.are.equal(9, found[1].range.start.line)
      assert.is_truthy(found[1].message:match('^CVE%-%d+%-%d+ %(GHSA%-[%w-]+%): .+, fixed in [%d.]+$'))
      assert.are.equal('https://osv.dev/vulnerability/' .. found[1].code, found[1].codeDescription.href)
      assert.are.equal('java-tools', found[1].source)
    end)

    it('is bumped to the first fixed release that has no known vulnerability, not to the latest', function()
      local actions = audit.code_actions(ctx, project(root), whole_file())

      -- Every release that fixes one advisory of 2.9.8 is hit by a later one, up to 2.18.11.
      assert.are.equal(1, #actions)
      assert.are.equal('Upgrade jackson-databind to 2.18.11, which has no known vulnerability', actions[1].title)

      local change = actions[1].edit.changes[vim.uri_from_bufnr(0)][1]
      assert.are.equal('2.18.11', change.newText)
      assert.are.same({ line = 9, character = 15 }, change.range.start)
    end)

    it('has its fix ready when the cursor is on the version only', function()
      local on_version = { start = { line = 9, character = 16 }, ['end'] = { line = 9, character = 16 } }

      assert.are.equal(1, #audit.code_actions(ctx, project(root), on_version))

      local on_group = { start = { line = 0, character = 0 }, ['end'] = { line = 1, character = 0 } }
      assert.are.equal(0, #audit.code_actions(ctx, project(root), on_group))
    end)

    it('is served from the cache the next time', function()
      local before = #requests

      audit.diagnostics(ctx, project(root))
      cache.reset()
      audit.diagnostics(ctx, project(root))
      settle()

      assert.are.equal(before, #requests)
    end)
  end)

  describe('a version that lives elsewhere', function()
    it('in a property: the hint sits on the usage and the bump edits the property', function()
      serve()
      local root = project_dir { ['pom.xml'] = PROPERTY_POM }
      local ctx = ctx_for(root, 'pom.xml', PROPERTY_POM)

      audit.diagnostics(ctx, project(root))
      settle()

      local found = audit.diagnostics(ctx, project(root))
      local actions = audit.code_actions(ctx, project(root), whole_file())

      assert.are.equal(7, #found)
      assert.are.equal(12, found[1].range.start.line)

      local summary = recorded.vulns['GHSA-mjmj-j48q-9wg2'].summary
      local expected = ('CVE-2022-1471 (GHSA-mjmj-j48q-9wg2): %s, fixed in 2.0'):format(summary)
      assert.is_truthy(vim.list_contains(messages(found), expected))
      assert.are.equal(1, #actions)

      local change = actions[1].edit.changes[vim.uri_from_fname(root .. '/pom.xml')][1]
      assert.are.equal('2.0', change.newText)
      assert.are.equal(6, change.range.start.line)
    end)

    it('in a catalog: checked in the catalog and in the script that uses the accessor', function()
      serve()
      local root = project_dir { ['gradle/libs.versions.toml'] = CATALOG, ['build.gradle.kts'] = KTS }
      local p = project(root, { build = 'gradle', build_files = { root .. '/build.gradle.kts' } })
      local in_catalog = ctx_for(root, 'gradle/libs.versions.toml', CATALOG)
      local in_script = ctx_for(root, 'build.gradle.kts', KTS)

      audit.diagnostics(in_catalog, p)
      audit.diagnostics(in_script, p)
      settle()

      local catalog_uri = vim.uri_from_fname(root .. '/gradle/libs.versions.toml')

      -- In the catalog the version is edited in place, from the script in the catalog file.
      for ctx, uri in pairs { [in_catalog] = vim.uri_from_bufnr(0), [in_script] = catalog_uri } do
        local actions = audit.code_actions(ctx, p, whole_file())
        local change = actions[1].edit.changes[uri][1]

        assert.are.equal(7, #audit.diagnostics(ctx, p))
        assert.are.equal('2.0', change.newText)
        assert.are.equal(1, change.range.start.line)
      end

      assert.are.equal(1, audit.diagnostics(in_script, p)[1].range.start.line)
    end)
  end)

  describe('a version a BOM picks', function()
    local boot = 'https://repo1.maven.org/maven2/org/springframework/boot/spring-boot-dependencies/9.9.9/'
    local jackson = 'https://repo1.maven.org/maven2/com/fasterxml/jackson/jackson-bom/2.9.8/'
    local files = {
      [boot .. 'spring-boot-dependencies-9.9.9.pom'] = BOOT_BOM,
      [jackson .. 'jackson-bom-2.9.8.pom'] = JACKSON_BOM,
    }

    it('reads what the Boot BOM manages, with the BOMs it imports', function()
      serve { files = files }
      local managed

      bom.managed({ bom.spring_boot('9.9.9') }, function(m)
        managed = m
      end)
      settle()

      assert.are.same(
        { ['org.yaml:snakeyaml'] = '1.30', ['com.fasterxml.jackson.core:jackson-databind'] = '2.9.8' },
        managed
      )
    end)

    it('checks a dependency without a version and offers to pin it', function()
      serve { files = files }
      local root = project_dir { ['pom.xml'] = MANAGED_POM }
      local ctx = ctx_for(root, 'pom.xml', MANAGED_POM)
      local p = project(root, { spring_boot = '9.9.9' })

      audit.diagnostics(ctx, p)
      settle()
      audit.diagnostics(ctx, p)
      settle()

      local found = audit.diagnostics(ctx, p)
      local actions = audit.code_actions(ctx, p, whole_file())

      assert.are.equal(7, #found)
      assert.are.equal(8, found[1].range.start.line)
      assert.are.equal('Pin snakeyaml to 2.0, which has no known vulnerability', actions[1].title)
      assert.are.same({ root .. '/pom.xml', 'org.yaml', 'snakeyaml', '2.0' }, actions[1].command.arguments)

      local edit = conflicts.pin_edit(root .. '/pom.xml', 'org.yaml', 'snakeyaml', '2.0')
      assert.is_truthy(table.concat(edit.lines, '\n'):find('<version>2.0</version>', 1, true))
      assert.is_truthy(table.concat(edit.lines, '\n'):find('<dependencyManagement>', 1, true))
    end)

    it('checks a Gradle dependency without a version the same way', function()
      serve { files = files }
      local script = fixture.raw('deps/managed-build.gradle.kts')
      local root = project_dir { ['build.gradle.kts'] = script }
      local p = project(root, { build = 'gradle', spring_boot = '9.9.9' })
      local ctx = ctx_for(root, 'build.gradle.kts', script)

      audit.diagnostics(ctx, p)
      settle()
      audit.diagnostics(ctx, p)
      settle()

      local found = audit.diagnostics(ctx, p)

      assert.are.equal(7, #found)
      assert.are.equal(1, found[1].range.start.line)
      assert.is_truthy(audit.code_actions(ctx, p, whole_file())[1].command)
    end)
  end)

  describe('a transitive artifact', function()
    local real_resolved

    before_each(function()
      real_resolved = analysis.resolved
      analysis.resolved = function()
        return {
          { g = 'org.example', a = 'lib', v = '3.0', direct = 'org.example:lib', module = 'demo' },
          { g = 'org.yaml', a = 'snakeyaml', v = '1.30', direct = 'org.example:lib', module = 'demo' },
          { g = 'org.yaml', a = 'snakeyaml', v = '1.30', direct = 'org.other:lib', module = 'other' },
        }
      end
    end)

    after_each(function()
      analysis.resolved = real_resolved
    end)

    it('is reported on the dependency that pulls it in, with a pin as the fix', function()
      serve()
      local root = project_dir { ['pom.xml'] = TRANSITIVE_POM }
      local ctx = ctx_for(root, 'pom.xml', TRANSITIVE_POM)

      audit.diagnostics(ctx, project(root))
      settle()

      local found = audit.diagnostics(ctx, project(root))
      local actions = audit.code_actions(ctx, project(root), whole_file())

      assert.are.equal(7, #found)
      assert.are.equal(6, found[1].range.start.line)
      assert.is_truthy(found[1].message:find('^org.yaml:snakeyaml:1.30, CVE'))
      assert.are.same({ root .. '/pom.xml', 'org.yaml', 'snakeyaml', '2.0' }, actions[1].command.arguments)
      assert.are.equal('java-tools.deps.pin', actions[1].command.command)
    end)
  end)

  describe('the whole project', function()
    it('collects the findings of every build file, most severe first', function()
      serve()
      local root = project_dir { ['pom.xml'] = PROPERTY_POM }
      local real_ready = analysis.ready
      analysis.ready = function(_, cb)
        cb(nil)
      end

      local found, checked
      report.collect(project(root), function(f, _, n)
        found, checked = f, n
      end)
      settle()
      analysis.ready = real_ready

      assert.are.equal(7, #found)
      assert.are.equal(1, checked)
      assert.are.equal(root .. '/pom.xml', found[1].path)
      assert.are.equal('2.0', found[1].safe)

      for i = 2, #found do
        assert.is_true((found[i - 1].vuln.score or 0) >= (found[i].vuln.score or 0))
      end
    end)
  end)
end)
