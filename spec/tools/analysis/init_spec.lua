-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local commands = require('java-tools.tools.analysis.commands')
local detect = require('java-tools.tools.analysis.detect')
local errorprone = require('java-tools.tools.analysis.errorprone')
local project = require('java-tools.core.project')
local reports = require('java-tools.tools.analysis.reports')
local rules = require('java-tools.tools.analysis.rules')
local support = require('spec.support.analysis')
local util = require('java-tools.core.util')

local ACCOUNT = support.ACCOUNT
local fixture = support.fixture
local make_project = support.make_project

local by_code = support.by_code

local severity = vim.diagnostic.severity

describe('analysis: reports that are not reports', function()
  it('give no findings for empty or garbage text', function()
    for _, parse in ipairs { reports.spotbugs, reports.pmd, reports.checkstyle, errorprone.parse } do
      assert.same({}, parse(''))
      assert.same({}, parse(fixture('build-failure.log')))
    end
  end)

  it('give what was read from a truncated report', function()
    local text = fixture('pmd-maven.xml')
    local cut = text:sub(1, text:find('</violation>', 1, true) + 11)

    assert.equal(1, #reports.pmd(cut))
  end)

  it('skip Checkstyle findings it says to ignore', function()
    local text = fixture('checkstyle-ignored.xml')
    local found = reports.checkstyle(text)

    assert.equal(1, #found)
    assert.equal(severity.WARN, found[1].severity)
    assert.equal(3, found[1].row)
  end)

  it('skip a SpotBugs bug that names no source line', function()
    local text = fixture('spotbugs-no-line.xml')

    assert.same({}, reports.spotbugs(text))
  end)

  it('leave out lower case javac lint warnings and text around the findings', function()
    local out = fixture('javac-lint.log')

    assert.same({}, errorprone.parse(out))
  end)
end)

describe('analysis: severities and links', function()
  it('map each tool priority to a severity', function()
    assert.equal(severity.ERROR, rules.spotbugs(1))
    assert.equal(severity.WARN, rules.spotbugs('2'))
    assert.equal(severity.INFO, rules.spotbugs(3))
    assert.equal(severity.ERROR, rules.pmd(1))
    assert.equal(severity.WARN, rules.pmd(3))
    assert.equal(severity.INFO, rules.pmd(5))
    assert.equal(severity.ERROR, rules.errorprone('ERROR'))
    assert.equal(severity.INFO, rules.errorprone('SUGGESTION'))
    assert.is_nil(rules.checkstyle('ignore'))
  end)

  it('link Checkstyle checks to their page by package', function()
    local rule, url = rules.checkstyle_rule('com.puppycrawl.tools.checkstyle.checks.coding.MagicNumberCheck')
    assert.equal('MagicNumber', rule)
    assert.equal('https://checkstyle.org/checks/coding/magicnumber.html', url)

    local _, misc = rules.checkstyle_rule('com.puppycrawl.tools.checkstyle.checks.FinalParametersCheck')
    assert.equal('https://checkstyle.org/checks/misc/finalparameters.html', misc)

    rule, url = rules.checkstyle_rule('custom.Thing')
    assert.equal('Thing', rule)
    assert.is_nil(url)
  end)

  it('link SpotBugs patterns to the heading of its manual', function()
    local url = rules.spotbugs_url {
      type = 'ES_COMPARING_PARAMETER_STRING_WITH_EQ',
      abbrev = 'ES',
      short = 'Comparison of String parameter using == or !=',
    }

    assert.equal(
      'https://spotbugs.readthedocs.io/en/stable/bugDescriptions.html'
        .. '#es-comparison-of-string-parameter-using-or-es-comparing-parameter-string-with-eq',
      url
    )
  end)
end)

describe('analysis: SpotBugs report', function()
  local found = by_code(reports.spotbugs(fixture('spotbugs-maven.xml')))

  it('puts bugs on the line of the code', function()
    assert.equal(13, found.EI_EXPOSE_REP.row)
    assert.equal(9, found.EI_EXPOSE_REP2.row)
    assert.equal(17, found.ES_COMPARING_PARAMETER_STRING_WITH_EQ.row)
    assert.equal('/work/maven/src/main/java/demo/Account.java', found.EI_EXPOSE_REP.path)
  end)

  it('maps priority to severity and names the tool and the manual', function()
    local bug = found.ES_COMPARING_PARAMETER_STRING_WITH_EQ

    assert.equal(severity.ERROR, bug.severity)
    assert.equal(severity.WARN, found.EI_EXPOSE_REP.severity)
    assert.equal('spotbugs', bug.tool)
    assert.truthy(bug.message:find('sameOwner', 1, true))
    assert.truthy(bug.url:find('#es%-comparison%-of%-string%-parameter'))
  end)

  it('finds the declaration of a field the report gives no line for', function()
    local dir = vim.fn.resolve(vim.fn.tempname())
    util.write_file(vim.fs.joinpath(dir, 'demo', 'Account.java'), ACCOUNT)
    local text = fixture('spotbugs-maven.xml'):gsub('/work/maven/src/main/java', dir)

    assert.equal(6, by_code(reports.spotbugs(text)).UUF_UNUSED_FIELD.row)
    assert.equal(8, found.UUF_UNUSED_FIELD.row)
  end)
end)

describe('analysis: PMD report', function()
  it('reads positions, rule, priority and link', function()
    local found = by_code(reports.pmd(fixture('pmd-maven.xml')))
    local field = found.UnusedPrivateField

    assert.equal(6, field.row)
    assert.equal(16, field.col)
    assert.equal(severity.WARN, field.severity)
    assert.equal('pmd', field.tool)
    assert.equal("Avoid unused private fields such as 'unusedField'.", field.message)
    assert.truthy(field.url:find('pmd_rules_java_bestpractices.html#unusedprivatefield', 1, true))
    assert.equal(23, found.EmptyCatchBlock.row)
    assert.equal(24, found.EmptyCatchBlock.end_row)
  end)

  it('reads a Gradle report the same way', function()
    local found = by_code(reports.pmd(fixture('pmd-gradle.xml')))

    assert.equal(7, #reports.pmd(fixture('pmd-gradle.xml')))
    assert.equal(17, found.CompareObjectsWithEquals.row)
    assert.equal(severity.INFO, found.UseVarargs.severity)
  end)
end)

describe('analysis: Checkstyle report', function()
  it('reads line, column, rule and link', function()
    local found = reports.checkstyle(fixture('checkstyle-maven.xml'))
    local magic = by_code(found).MagicNumber

    assert.equal(5, #found)
    assert.equal(28, magic.row)
    assert.equal(26, magic.col)
    assert.equal(severity.ERROR, magic.severity)
    assert.equal('checkstyle', magic.tool)
    assert.equal('https://checkstyle.org/checks/coding/magicnumber.html', magic.url)
    assert.equal(8, found[1].row)
  end)
end)

describe('analysis: Error Prone output', function()
  it('reads Maven lines with line and column', function()
    local found = by_code(errorprone.parse(fixture('errorprone-maven.log')))

    assert.equal(2, vim.tbl_count(found))
    assert.equal(17, found.ReferenceEquality.row)
    assert.equal(16, found.ReferenceEquality.col)
    assert.equal(severity.WARN, found.ReferenceEquality.severity)
    assert.equal('errorprone', found.ReferenceEquality.tool)
    assert.equal('/work/maven/src/main/java/demo/Account.java', found.EmptyCatch.path)
    assert.equal(23, found.EmptyCatch.row)
  end)

  it('keeps the link of the check and the suggested fix', function()
    local found = by_code(errorprone.parse(fixture('errorprone-maven.log')))

    assert.equal('https://errorprone.info/bugpattern/ReferenceEquality', found.ReferenceEquality.url)
    assert.truthy(found.ReferenceEquality.message:find("Did you mean 'return Objects.equals(a, b);'", 1, true))
    assert.truthy(found.EmptyCatch.url:find('google.github.io', 1, true))
  end)

  it('reads javac lines and takes the column from the caret', function()
    local found = by_code(errorprone.parse(fixture('errorprone-gradle.log')))

    assert.equal(2, vim.tbl_count(found))
    assert.equal(17, found.ReferenceEquality.row)
    assert.equal(17, found.ReferenceEquality.col)
    assert.equal(10, found.EmptyCatch.col)
  end)

  it('turns an ERROR level finding into an error', function()
    local out = fixture('errorprone-dead-exception.log')

    assert.equal(severity.ERROR, errorprone.parse(out)[1].severity)
  end)
end)

describe('analysis: what the build configures', function()
  local function tools_of(files)
    return detect.tools(project.get(make_project(files)))
  end

  it('finds nothing in a build without analysis tools', function()
    assert.same({}, tools_of { ['pom.xml'] = '<project><artifactId>a</artifactId></project>' })
    assert.same({}, tools_of { ['build.gradle'] = fixture('plain-plugins.gradle') })
    assert.same({}, tools_of { ['pom.xml'] = '<project><broken' })
  end)

  it('finds the Maven plugins of the build, plugin management and profiles', function()
    local found = tools_of {
      ['pom.xml'] = fixture('pom-plugins-everywhere.xml'),
    }

    assert.same({ spotbugs = true, pmd = true, checkstyle = true }, found)
  end)

  it('finds Error Prone in compiler arguments and in annotation processor paths', function()
    local args = tools_of { ['pom.xml'] = fixture('pom-errorprone-args.xml') }
    local paths = tools_of { ['pom.xml'] = fixture('pom-errorprone-paths.xml') }
    local plain = tools_of { ['pom.xml'] = fixture('pom-compiler-plain.xml') }

    assert.is_true(args.errorprone)
    assert.is_true(paths.errorprone)
    assert.is_nil(plain.errorprone)
  end)

  it('finds Gradle plugins applied by id, by apply plugin and by catalog alias', function()
    local found = tools_of {
      ['build.gradle'] = fixture('plugins.gradle'),
    }

    assert.same({ errorprone = true, spotbugs = true, checkstyle = true, pmd = true }, found)
  end)

  it('finds the Gradle plugins a Kotlin script applies by accessor', function()
    local found = tools_of { ['build.gradle.kts'] = fixture('pmd-checkstyle-accessors.gradle.kts') }

    assert.same({ pmd = true, checkstyle = true }, found)
  end)

  it('names the module folder of a file', function()
    local root = make_project {
      ['pom.xml'] = '<project></project>',
      ['core/pom.xml'] = '<project></project>',
      ['core/src/main/java/Account.java'] = 'class Account {}',
    }
    local p = project.get(root)

    assert.equal(vim.fs.joinpath(root, 'core'), detect.module_of(p, root .. '/core/src/main/java/Account.java'))
    assert.equal(root, detect.module_of(p, root .. '/src/main/java/Invoice.java'))
  end)
end)

describe('analysis: build commands', function()
  it('builds Maven commands per tool, narrowed to a module', function()
    local root = make_project {
      ['pom.xml'] = '<project></project>',
      ['core/pom.xml'] = '<project></project>',
    }
    local modules = detect.modules(project.get(root))

    local pmd = commands.plan(root, 'pmd', modules, vim.fs.joinpath(root, 'core'))
    assert.same({ 'mvn', '-B', '--fail-at-end', '-pl', 'core', 'pmd:pmd' }, pmd.cmd)
    assert.same({ { path = root .. '/core/target/pmd.xml', dir = root .. '/core' } }, pmd.reports)

    local ep = commands.plan(root, 'errorprone', modules)
    assert.same({ 'mvn', '-B', '--fail-at-end', 'clean', 'compile' }, ep.cmd)
    assert.same({}, ep.reports)

    local sb = commands.plan(root, 'spotbugs', modules)
    assert.same({ 'compile', 'spotbugs:spotbugs' }, vim.list_slice(sb.cmd, 4))
    assert.equal(2, #sb.reports)
  end)

  it('builds Gradle commands with the project path of the module', function()
    local root = make_project {
      ['build.gradle'] = '',
      ['settings.gradle'] = fixture('settings-core.gradle'),
      ['core/build.gradle'] = '',
    }
    local modules = detect.modules(project.get(root))
    local core = vim.fs.joinpath(root, 'core')

    assert.same(
      { 'gradle', '--console=plain', '--continue', ':core:pmdMain' },
      commands.plan(root, 'pmd', modules, core).cmd
    )
    assert.same({ ':checkstyleMain' }, vim.list_slice(commands.plan(root, 'checkstyle', modules, root).cmd, 4))
    assert.same({ 'pmdMain' }, vim.list_slice(commands.plan(root, 'pmd', modules).cmd, 4))
    assert.same(
      { ':core:cleanCompileJava', ':core:compileJava' },
      vim.list_slice(commands.plan(root, 'errorprone', modules, core).cmd, 4)
    )
  end)

  it('turns on the SpotBugs XML report for Gradle through an init script', function()
    local root = make_project { ['build.gradle'] = '' }
    local cmd = commands.plan(root, 'spotbugs', detect.modules(project.get(root))).cmd
    local at = vim.fn.index(cmd, '-I')

    assert.is_true(at >= 0)
    assert.truthy(util.read_file(cmd[at + 2]):find("maybeCreate('xml')", 1, true))
  end)

  it('gives no plan without a build', function()
    local root = make_project { ['README.md'] = 'x' }

    assert.is_nil(commands.plan(root, 'pmd', {}))
  end)

  it('deletes old reports', function()
    local root = make_project { ['target/pmd.xml'] = '<pmd/>' }
    commands.clear_reports { reports = { { path = root .. '/target/pmd.xml', dir = root } } }

    assert.is_false(util.exists(root .. '/target/pmd.xml'))
  end)
end)

describe('analysis: the page of a finding', function()
  local analysis = require('java-tools.tools.analysis')
  local open, warn

  before_each(function()
    open, warn = vim.ui.open, util.warn
  end)

  after_each(function()
    vim.ui.open, util.warn = open, warn
  end)

  it('opens a web link and nothing else, since the report it came from is the build of a project', function()
    local opened = {}

    vim.ui.open = function(url)
      table.insert(opened, url)
    end
    util.warn = function() end

    assert.is_true(analysis.open_link('https://pmd.github.io/pmd/pmd_rules_java_design.html#godclass'))
    assert.is_false(analysis.open_link('file:///home/user/.bashrc'))
    assert.is_false(analysis.open_link('ms-msdt:/id PCWDiagnostic'))
    assert.is_false(analysis.open_link('-javaagent:x.jar'))
    assert.is_false(analysis.open_link('https://example.com/a b'))
    assert.is_false(analysis.open_link(nil))
    assert.same({ 'https://pmd.github.io/pmd/pmd_rules_java_design.html#godclass' }, opened)
  end)
end)
