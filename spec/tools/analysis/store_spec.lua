-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local project = require('java-tools.core.project')
local store = require('java-tools.tools.analysis.store')
local support = require('spec.support.analysis')
local util = require('java-tools.core.util')

local ACCOUNT = support.ACCOUNT
local fixture = support.fixture
local make_project = support.make_project

local severity = vim.diagnostic.severity

describe('analysis: findings kept in the diagnostics namespace', function()
  local root = '/work/proj'
  local dir = vim.fn.resolve(vim.fn.tempname())
  local path = vim.fs.joinpath(dir, 'Counter.java')
  local buf

  before_each(function()
    util.write_file(path, fixture('Counter.java'))
    buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    store.clear()
  end)

  after_each(function()
    store.clear()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  ---@param tool string
  ---@param row integer
  ---@return java-tools.analysis.Finding
  local function finding(tool, row)
    return { tool = tool, path = path, row = row, col = 4, severity = severity.WARN, code = 'R', message = 'm' }
  end

  it('shows findings with source and code, apart from other namespaces', function()
    store.replace(root, 'pmd', { finding('pmd', 1) })

    local shown = vim.diagnostic.get(buf, { namespace = store.ns })

    assert.equal(1, #shown)
    assert.equal('pmd', shown[1].source)
    assert.equal('R', shown[1].code)
    assert.equal(1, shown[1].lnum)
    assert.same({}, vim.diagnostic.get(buf, { namespace = vim.api.nvim_create_namespace('other') }))
  end)

  it('clamps positions that no longer fit the file', function()
    store.replace(root, 'pmd', { finding('pmd', 99) })

    assert.equal(2, vim.diagnostic.get(buf, { namespace = store.ns })[1].lnum)
  end)

  it('replaces only what the tool found before, in the scope that ran', function()
    store.replace(root, 'pmd', { finding('pmd', 0) })
    store.replace(root, 'spotbugs', { finding('spotbugs', 1) })
    store.replace(root, 'pmd', { finding('pmd', 2) })

    assert.equal(2, #vim.diagnostic.get(buf, { namespace = store.ns }))

    store.replace(root, 'pmd', {}, '/elsewhere')
    assert.equal(2, #store.of(path))

    store.replace(root, 'pmd', {}, dir)
    assert.equal(1, #store.of(path))
  end)

  it('keeps findings of a file that is closed and shows them when it opens', function()
    store.replace(root, 'pmd', { finding('pmd', 1) })
    vim.api.nvim_buf_delete(buf, { force = true })
    buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    store.show(buf)

    assert.equal(1, #vim.diagnostic.get(buf, { namespace = store.ns }))
  end)

  it('finds the findings that cover a row', function()
    local f = finding('pmd', 0)
    f.end_row = 1
    store.replace(root, 'pmd', { f })

    assert.equal(1, #store.at(path, 1))
    assert.equal(0, #store.at(path, 2))
  end)

  it('clears the findings', function()
    store.replace(root, 'pmd', { finding('pmd', 1) })
    store.clear()

    assert.same({}, vim.diagnostic.get(buf, { namespace = store.ns }))
    assert.same({}, store.all(root))
  end)

  it('lists the findings in the quickfix list by file and line', function()
    store.replace(root, 'pmd', { finding('pmd', 1), finding('spotbugs', 0) })

    assert.equal(2, store.quickfix(root))

    local items = vim.fn.getqflist()

    assert.equal(1, items[1].lnum)
    assert.equal('W', items[1].type)
    assert.truthy(items[1].text:find('[spotbugs R] m', 1, true))
    vim.cmd('cclose')
  end)
end)

describe('analysis: suppressing a finding', function()
  local suppress = require('java-tools.tools.analysis.suppress')
  local scanner = require('java-tools.java.scanner')
  local lines = util.lines(ACCOUNT)
  local starts = scanner.line_starts(ACCOUNT)
  local scan = scanner.scan(ACCOUNT)

  ---@param edits lsp.TextEdit[]
  ---@param source? string[]
  ---@return string
  local function applied(edits, source)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, source or lines)
    vim.lsp.util.apply_text_edits(edits, buf, 'utf-16')

    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
    vim.api.nvim_buf_delete(buf, { force = true })

    return text
  end

  it('picks the smallest declaration around a row', function()
    assert.equal(6, suppress.declaration_at(scan, starts, 6).first)
    assert.equal(8, suppress.declaration_at(scan, starts, 9).first)
    assert.equal(12, suppress.declaration_at(scan, starts, 15).first)
    assert.equal(4, suppress.declaration_at(scan, starts, 7).first)
  end)

  it('puts a new annotation above the declaration with its indent', function()
    local decl = suppress.declaration_at(scan, starts, 9)
    local edits = suppress.edits(lines, decl, 9, { kind = 'annotation', name = 'SuppressWarnings', value = 'PMD.X' })

    assert.equal(fixture('Account.annotated.expected'), applied(edits))
  end)

  it('adds a name to an annotation that is there, and not twice', function()
    local decl = suppress.declaration_at(scan, starts, 15)
    local option = { kind = 'annotation', name = 'SuppressWarnings', value = 'EmptyCatch' }
    local text = applied(suppress.edits(lines, decl, 15, option))

    assert.truthy(text:find('@SuppressWarnings({"rawtypes", "EmptyCatch"})', 1, true))

    local twice = applied(suppress.edits(util.lines(text), suppress.declaration_at(scan, starts, 15), 15, option))
    assert.equal(1, select(2, twice:gsub('EmptyCatch', '')))
  end)

  it('gives no edit for an annotation written another way', function()
    local source = util.lines(fixture('SuppressWarningsConstant.java'))
    local text = table.concat(source, '\n')
    local decl = suppress.declaration_at(scanner.scan(text), scanner.line_starts(text), 1)

    assert.is_nil(suppress.edits(source, decl, 1, { kind = 'annotation', name = 'SuppressWarnings', value = 'X' }))
  end)

  it('imports the SpotBugs annotation', function()
    local decl = suppress.declaration_at(scan, starts, 9)
    local option = {
      kind = 'annotation',
      name = 'SuppressFBWarnings',
      value = 'ES_X',
      import = 'edu.umd.cs.findbugs.annotations.SuppressFBWarnings',
    }
    local text = applied(suppress.edits(lines, decl, 9, option))

    assert.truthy(text:find('import edu.umd.cs.findbugs.annotations.SuppressFBWarnings;', 1, true))
    assert.truthy(text:find('@SuppressFBWarnings("ES_X")', 1, true))
  end)

  it('wraps the line in Checkstyle comments', function()
    local text = applied(suppress.edits(lines, nil, 9, { kind = 'comment' }))

    assert.equal(fixture('Account.checkstyle-off.expected'), text)
  end)

  describe('offered per tool', function()
    ---@param extra string
    ---@return string
    local function root_with(extra)
      return make_project {
        ['pom.xml'] = '<project><dependencies>' .. extra .. '</dependencies></project>',
        ['checkstyle.xml'] = '<module name="SuppressWarningsFilter"/><module name="SuppressWarningsHolder"/>',
      }
    end

    it('names Error Prone and PMD rules for @SuppressWarnings', function()
      local root = root_with('')

      assert.equal('X', suppress.option(root, { tool = 'errorprone', code = 'X' }).value)
      assert.equal('PMD.X', suppress.option(root, { tool = 'pmd', code = 'X' }).value)
    end)

    it('offers SpotBugs only when its annotations are on the classpath', function()
      local without = root_with('')
      local with = root_with('<dependency><artifactId>spotbugs-annotations</artifactId></dependency>')

      assert.is_nil(suppress.option(without, { tool = 'spotbugs', code = 'X' }))
      assert.equal('SuppressFBWarnings', suppress.option(with, { tool = 'spotbugs', code = 'X' }).name)
    end)

    it('follows the Checkstyle configuration', function()
      local annotation = make_project {
        ['pom.xml'] = '<project></project>',
        ['checkstyle.xml'] = '<module name="SuppressWarningsFilter"/><module name="SuppressWarningsHolder"/>',
      }
      local comment = make_project {
        ['pom.xml'] = '<project></project>',
        ['config/checkstyle/checkstyle.xml'] = '<module name="SuppressionCommentFilter"/>',
      }
      local neither = make_project { ['pom.xml'] = '<project></project>', ['checkstyle.xml'] = '<module/>' }
      local finding = { tool = 'checkstyle', code = 'MagicNumber' }

      assert.equal('checkstyle:magicnumber', suppress.option(annotation, finding).value)
      assert.equal('comment', suppress.option(comment, finding).kind)
      assert.is_nil(suppress.option(neither, finding))
    end)

    it('knows the filters of Google and Sun checks', function()
      local function with_config(name)
        return make_project {
          ['pom.xml'] = '<project><configLocation>' .. name .. '</configLocation></project>',
        }
      end

      local finding = { tool = 'checkstyle', code = 'X' }

      assert.equal('annotation', suppress.option(with_config('google_checks.xml'), finding).kind)
      assert.is_nil(suppress.option(with_config('sun_checks.xml'), finding))
    end)
  end)

  describe('code actions', function()
    local root = vim.fn.resolve(vim.fn.tempname())
    local path = vim.fs.joinpath(root, 'src', 'Account.java')
    local buf

    before_each(function()
      util.write_file(vim.fs.joinpath(root, 'pom.xml'), '<project></project>')
      util.write_file(path, ACCOUNT)
      project.clear()
      buf = vim.fn.bufadd(path)
      vim.fn.bufload(buf)
      store.clear()
    end)

    after_each(function()
      store.clear()
      vim.api.nvim_buf_delete(buf, { force = true })
    end)

    ---@param row integer
    ---@return lsp.Range
    local function at(row)
      return { start = { line = row, character = 0 }, ['end'] = { line = row, character = 0 } }
    end

    it('offer to suppress and to open the docs on a finding, and nothing elsewhere', function()
      store.replace(root, 'pmd', {
        {
          tool = 'pmd',
          path = path,
          row = 9,
          col = 8,
          severity = severity.WARN,
          code = 'CompareObjectsWithEquals',
          message = 'Use equals()',
          url = 'https://docs.pmd-code.org/x',
        },
      })

      local ctx = require('java-tools.core.server.context').of(vim.uri_from_bufnr(buf), { line = 9, character = 0 })
      local on = suppress.code_actions(ctx, at(9))
      local off = suppress.code_actions(ctx, at(2))

      assert.equal('Suppress pmd CompareObjectsWithEquals', on[1].title)
      assert.is_not_nil(on[1].edit.changes[vim.uri_from_bufnr(buf)])
      assert.equal(suppress.DOCS_COMMAND, on[2].command.command)
      assert.same({ 'https://docs.pmd-code.org/x' }, on[2].command.arguments)
      assert.same({}, off)
    end)
  end)
end)
