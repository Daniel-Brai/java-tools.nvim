local advisory = require('java-tools.tools.maven.audit.advisory')
local audit = require('java-tools.tools.maven.audit')
local cvss = require('java-tools.tools.maven.audit.cvss')
local fixture = require('spec.support.fixture')
local osv = require('java-tools.tools.maven.audit.osv')
local support = require('spec.support.deps')

local JACKSON = { g = 'com.fasterxml.jackson.core', a = 'jackson-databind', v = '2.9.8' }

local POM = fixture.text('deps/jackson-pom.xml')
local PROPERTY_POM = fixture.text('deps/property-pom.xml')
local UNFIXED = vim.json.decode(fixture.text('deps/unfixed-advisory.json'))

local ctx_for = support.ctx_for
local messages = support.messages
local project = support.project
local project_dir = support.project_dir
local requests = support.requests
local serve = support.serve
local settle = support.settle
local whole_file = support.whole_file

describe('dependency audit', function()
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

  describe('when things go wrong', function()
    it('reports nothing while OSV is down, and asks once, not on every keystroke', function()
      serve { down = true }
      local root = project_dir { ['pom.xml'] = POM }
      local ctx = ctx_for(root, 'pom.xml', POM)

      assert.are.same({}, audit.diagnostics(ctx, project(root)))
      settle()
      assert.are.same({}, audit.diagnostics(ctx, project(root)))
      assert.are.same({}, audit.diagnostics(ctx, project(root)))
      assert.are.equal(1, #requests)
    end)

    it('tells a command why OSV could not be asked', function()
      serve { down = true }
      local err

      osv.resolve({ JACKSON }, function(_, e)
        err = e
      end)
      settle()

      assert.are.equal('curl: (6) Could not resolve host', err)
    end)

    it('asks again after the backoff of a failure when the user runs the command', function()
      serve { down = true }
      osv.resolve({ JACKSON }, function() end)
      settle()
      serve()

      local found
      osv.resolve({ JACKSON }, function(results)
        found = results
      end)
      settle()

      assert.are.equal(60, #found['com.fasterxml.jackson.core:jackson-databind:2.9.8'].vulns)
    end)

    it('does not break on advisories it cannot read', function()
      serve { extra = { queries = { ['org.example:old@1.0'] = { 'GHSA-missing' } } } }
      local found

      osv.resolve({ { g = 'org.example', a = 'old', v = '1.0' } }, function(results)
        found = results
      end)
      settle()

      local vuln = found['org.example:old:1.0'].vulns[1]
      assert.are.equal('GHSA-missing', vuln.id)
      assert.are.equal('unknown', vuln.level)
    end)

    it('says nothing of a fix when the advisory has none', function()
      serve { extra = UNFIXED }
      local pom = POM:gsub('com.fasterxml.jackson.core', 'org.example')
      pom = pom:gsub('jackson%-databind', 'old'):gsub('2%.9%.8', '1.0')
      local root = project_dir { ['pom.xml'] = pom }
      local ctx = ctx_for(root, 'pom.xml', pom)

      audit.diagnostics(ctx, project(root))
      settle()
      local found = audit.diagnostics(ctx, project(root))

      assert.are.same({ 'CVE-2099-0001 (GHSA-test-0001): Unfixed flaw' }, messages(found))
      assert.are.equal(vim.lsp.protocol.DiagnosticSeverity.Information, found[1].severity)
      assert.are.same({}, audit.code_actions(ctx, project(root), whole_file()))
    end)

    it('reports nothing for a version that is already fixed', function()
      serve()
      local pom = PROPERTY_POM:gsub('1%.30', '2.0')
      local root = project_dir { ['pom.xml'] = pom }
      local ctx = ctx_for(root, 'pom.xml', pom)

      audit.diagnostics(ctx, project(root))
      settle()

      assert.are.same({}, audit.diagnostics(ctx, project(root)))
    end)

    it('does nothing when the audit is switched off', function()
      serve()
      maven.audit = false
      local root = project_dir { ['pom.xml'] = POM }

      assert.are.same({}, audit.diagnostics(ctx_for(root, 'pom.xml', POM), project(root)))
      assert.are.equal(0, #requests)
    end)
  end)

  describe('what it sends', function()
    it('sends coordinates and advisory ids to OSV and nothing else', function()
      serve()
      local root = project_dir { ['pom.xml'] = POM }
      local ctx = ctx_for(root, 'pom.xml', POM)

      audit.diagnostics(ctx, project(root))
      settle()

      assert.is_true(#requests > 2)

      for _, r in ipairs(requests) do
        assert.is_truthy(r.url:find('^https://api%.osv%.dev/v1/'))
        assert.is_nil((r.data or ''):find(root, 1, true))

        for _, q in ipairs(r.data and vim.json.decode(r.data).queries or {}) do
          assert.are.same({ 'package', 'version' }, vim.fn.sort(vim.tbl_keys(q)))
          assert.are.same({ 'ecosystem', 'name' }, vim.fn.sort(vim.tbl_keys(q.package)))
        end
      end
    end)
  end)

  describe('severity', function()
    it('scores a CVSS v3 vector', function()
      assert.are.equal(7.5, cvss.score('CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:N/I:N/A:H'))
      assert.are.equal(9.8, cvss.score('CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H'))
      assert.are.equal(10, cvss.score('CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:C/C:H/I:H/A:H'))
      assert.are.equal(0, cvss.score('CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:N/I:N/A:N'))
      assert.is_nil(cvss.score('CVSS:4.0/AV:N/AC:L/AT:N/PR:N/UI:N/VC:H/VI:H/VA:H/SC:N/SI:N/SA:N'))
    end)

    it('names the level of a score', function()
      assert.are.same(
        { 'critical', 'high', 'medium', 'low', 'none' },
        vim.tbl_map(cvss.level, { 9.8, 7.0, 4.0, 0.1, 0 })
      )
    end)

    it('falls back to the label of the database when there is no v3 vector', function()
      local rec = advisory.summarize { id = 'GHSA-x', database_specific = { severity = 'CRITICAL' } }

      assert.are.equal('critical', rec.level)
      assert.is_nil(rec.score)
    end)

    it('makes critical and high a warning and the rest information', function()
      serve()
      local root = project_dir { ['pom.xml'] = PROPERTY_POM }
      local ctx = ctx_for(root, 'pom.xml', PROPERTY_POM)

      audit.diagnostics(ctx, project(root))
      settle()

      local by_id = {}

      for _, d in ipairs(audit.diagnostics(ctx, project(root))) do
        by_id[d.code] = d.severity
      end

      -- 7.5 for GHSA-3mc7-4q67-w48m, 5.3 for GHSA-98wm-3w3q-mw94.
      assert.are.equal(vim.lsp.protocol.DiagnosticSeverity.Warning, by_id['GHSA-3mc7-4q67-w48m'])
      assert.are.equal(vim.lsp.protocol.DiagnosticSeverity.Information, by_id['GHSA-98wm-3w3q-mw94'])
    end)
  end)
end)
