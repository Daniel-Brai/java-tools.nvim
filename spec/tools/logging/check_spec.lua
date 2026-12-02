local L = require('spec.support.logging')
local check = require('java-tools.tools.logging.check')
local fixture = require('spec.support.fixture')

local SEVERITY = vim.diagnostic.severity

---Codes of the diagnostics of a source, in order.
---@param pom string
---@param text string
---@return string[]
local function codes(pom, text)
  local _, ctx = L.open(L.project(pom), text)

  return vim.tbl_map(function(d)
    return d.code
  end, check.diagnostics(ctx))
end

---The diagnostics of a fixture.
---@param pom string
---@param path string
---@return lsp.Diagnostic[]
local function diagnostics(pom, path)
  local _, ctx = L.open(L.project(pom), fixture.text(path))

  return check.diagnostics(ctx)
end

describe('the logging checks', function()
  it('say nothing in a project without a logging library', function()
    local _, ctx = L.open(L.project('plain-nothing'), fixture.text('logging/check-concat/Orders.java'))

    assert.same({}, check.diagnostics(ctx))
    assert.is_nil(check.fix_all(ctx))
  end)

  it('say nothing in a project that has only Log4j2 and no facade', function()
    assert.same({}, codes('plain-log4j-only', fixture.text('logging/check-facade/Legacy.java')))
    assert.same({}, codes('plain-log4j-only', fixture.text('logging/check-print/Reporter.java')))
  end)

  it('stay out of a file that is not Java', function()
    local _, ctx = L.open(L.project('boot3'), fixture.text('logging/check-concat/Orders.java'))

    ctx.filetype = 'xml'

    assert.is_nil(check.diagnostics(ctx))
    assert.is_nil(check.code_actions(ctx, L.WHOLE))
  end)

  it('say nothing about a file that has no logging in it', function()
    local calm = 'package com.shop;\n\npublic class Calm {\n\n    int one() {\n        return 1;\n    }\n}'

    assert.same({}, codes('boot3', calm))
  end)

  it('have a source and a code on every diagnostic', function()
    for _, d in ipairs(diagnostics('boot3', 'logging/check-exception/Worker.java')) do
      assert.equal('logging', d.source)
      assert.truthy(d.code:match('^logging%.'))
    end
  end)
end)

describe('a message built with + or String.format', function()
  it('is found, and rewritten with placeholders', function()
    local text = fixture.text('logging/check-concat/Orders.java')

    assert.same({
      'logging.concat',
      'logging.concat',
      'logging.concat',
      'logging.concat',
      'logging.concat',
      'logging.concat',
    }, codes('boot3', text))
    assert.equal(fixture.text('logging/check-concat/Orders.java.expected'), L.fixed('boot3', text))
  end)

  it('is information, not a warning', function()
    for _, d in ipairs(diagnostics('boot3', 'logging/check-concat/Orders.java')) do
      assert.equal(SEVERITY.INFO, d.severity)
    end
  end)

  it('leaves a message of literals, and a format with more in it than %s and %d, without a fix', function()
    local _, ctx = L.open(L.project('boot3'), fixture.text('logging/check-concat/Orders.java'))
    local titles = vim.tbl_map(function(a)
      return a.title
    end, check.code_actions(ctx, L.WHOLE))

    assert.equal(5, #vim.tbl_filter(function(t)
      return t == 'Use {} placeholders'
    end, titles))
  end)
end)

describe('placeholders and arguments', function()
  it('are counted, the last exception left out', function()
    local found = diagnostics('boot3', 'logging/check-placeholders/Greeter.java')
    local placeholders = vim.tbl_filter(function(d)
      return d.code == 'logging.placeholders'
    end, found)

    assert.equal(3, #placeholders)

    for _, d in ipairs(placeholders) do
      assert.equal(SEVERITY.WARN, d.severity)
    end

    assert.truthy(placeholders[1].message:find('2 placeholders and the call 1 argument', 1, true))
    assert.truthy(placeholders[2].message:find('0 placeholders and the call 1 argument', 1, true))
  end)

  it('are no problem when they match, with an escaped one or a lone exception', function()
    local lines = vim.tbl_map(function(d)
      return d.range.start.line + 1
    end, diagnostics('boot3', 'logging/check-placeholders/Greeter.java'))

    assert.is_false(vim.list_contains(lines, 13))
    assert.is_false(vim.list_contains(lines, 14))
    assert.is_false(vim.list_contains(lines, 15))
    assert.is_false(vim.list_contains(lines, 19))
    assert.is_false(vim.list_contains(lines, 24))
  end)

  it('have no fix of their own, since which side is wrong is the author to say', function()
    local _, ctx = L.open(L.project('boot3'), fixture.text('logging/check-placeholders/Greeter.java'))
    local range = { start = { line = 15, character = 0 }, ['end'] = { line = 15, character = 80 } }

    assert.same(
      {},
      vim.tbl_filter(function(a)
        return a.kind == 'quickfix'
      end, check.code_actions(ctx, range))
    )
  end)

  it('are left alone when the arguments are an array', function()
    local text = 'package com.shop;\n\nimport org.slf4j.Logger;\n\nclass A {\n    void f(Logger log) {\n'
      .. '        log.info("{} {}", new Object[] { 1, 2 });\n    }\n}'

    assert.same({}, codes('boot3', text))
  end)
end)

describe('an exception logged as text', function()
  it('is passed as the last argument, which keeps the stack trace', function()
    local text = fixture.text('logging/check-exception/Worker.java')
    local found = codes('boot3', text)

    assert.same(
      { 'logging.exception', 'logging.exception', 'logging.exception', 'logging.exception', 'logging.exception' },
      found
    )
    assert.equal(fixture.text('logging/check-exception/Worker.java.expected'), L.fixed('boot3', text))
  end)

  it('is a warning', function()
    for _, d in ipairs(diagnostics('boot3', 'logging/check-exception/Worker.java')) do
      assert.equal(SEVERITY.WARN, d.severity)
    end
  end)
end)

describe('arguments that cost something at debug and trace', function()
  local text = fixture.text('logging/check-expensive/Reports.java')

  it('are found, but not the cheap ones or a call in a guard', function()
    assert.same({ 'logging.expensive', 'logging.expensive', 'logging.expensive' }, codes('boot3', text))
  end)

  it('are a hint', function()
    for _, d in ipairs(diagnostics('boot3', 'logging/check-expensive/Reports.java')) do
      assert.equal(SEVERITY.HINT, d.severity)
    end
  end)

  it('get the fluent API with SLF4J 2', function()
    assert.equal(fixture.text('logging/check-expensive/Reports.java.expected'), L.quick_fixed('boot3', text))
  end)

  it('get an isDebugEnabled guard before SLF4J 2', function()
    assert.equal(fixture.text('logging/check-expensive/Reports.java.guard.expected'), L.quick_fixed('boot2', text))
  end)

  it('are not part of fixing the whole file, since they change what the code looks like', function()
    assert.is_nil(L.fixed('boot3', text))
  end)
end)

describe('a logger declaration', function()
  local text = fixture.text('logging/check-logger/Declarations.java')

  it('is checked for private static final and for its own class', function()
    assert.same({ 'logging.logger-class', 'logging.logger-field', 'logging.logger-field' }, codes('boot3', text))
  end)

  it('is fixed in both ways, and a logger of getClass() is left as it is', function()
    assert.equal(fixture.text('logging/check-logger/Declarations.java.expected'), L.fixed('boot3', text))
  end)

  it('is a warning for the wrong class and information for the modifiers', function()
    local found = diagnostics('boot3', 'logging/check-logger/Declarations.java')

    assert.equal(SEVERITY.WARN, found[1].severity)
    assert.equal(SEVERITY.INFO, found[2].severity)
  end)
end)

describe('a logging API beside the facade', function()
  it('is a hint on each import', function()
    local found = diagnostics('boot3', 'logging/check-facade/Legacy.java')

    assert.same(
      { 'logging.facade', 'logging.facade', 'logging.facade', 'logging.facade' },
      vim.tbl_map(function(d)
        return d.code
      end, found)
    )

    for _, d in ipairs(found) do
      assert.equal(SEVERITY.HINT, d.severity)
    end

    assert.truthy(found[1].message:find('java.util.logging', 1, true))
    assert.truthy(found[3].message:find('commons-logging', 1, true))
  end)

  it('has no fix, since the call sites need a human', function()
    local _, ctx = L.open(L.project('boot3'), fixture.text('logging/check-facade/Legacy.java'))

    assert.same({}, check.code_actions(ctx, L.WHOLE))
  end)

  it('leaves the Logback context a program configures alone', function()
    for _, d in ipairs(diagnostics('boot3', 'logging/check-facade/Legacy.java')) do
      assert.is_nil(d.message:find('Logback', 1, true))
    end
  end)
end)

describe('System.out and printStackTrace', function()
  it('are not touched in test sources, nor in main()', function()
    local root = L.project('boot3')
    local _, ctx = L.open(root, fixture.text('logging/check-print/Reporter.java'), 'com/shop/Reporter.java')
    local lines = vim.tbl_map(function(d)
      return d.range.start.line + 1
    end, check.diagnostics(ctx))

    assert.is_false(vim.list_contains(lines, 30))

    local path = root .. '/src/test/java/com/shop/ReporterTest.java'

    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(fixture.text('logging/check-print/Reporter.java'), '\n'), path)

    local buf = vim.fn.bufadd(path)

    vim.fn.bufload(buf)
    vim.bo[buf].filetype = 'java'
    assert.same({}, check.diagnostics(require('java-tools.core.server.context').of(vim.uri_from_bufnr(buf))))
  end)

  it('log through the class logger, which the fix adds with its imports', function()
    local text = fixture.text('logging/check-print/Reporter.java')

    assert.same({ 'logging.print', 'logging.print', 'logging.print', 'logging.print' }, codes('boot3', text))
    assert.equal(fixture.text('logging/check-print/Reporter.java.expected'), L.fixed('boot3', text))
  end)

  it('log through @Slf4j in a project that uses Lombok and a class that does', function()
    local text = fixture.text('logging/check-print-lombok/Reporter.java')

    assert.equal(fixture.text('logging/check-print-lombok/Reporter.java.expected'), L.fixed('lombok', text))
  end)

  it('use the logger the class has, and add neither field nor import twice', function()
    local text = fixture.text('logging/check-print/Reporter.java.expected')
    local at = text:find('log.info("Report', 1, true)

    local statement = 'System.out.println("Report " + name + ": " + count);'

    text = text:sub(1, at - 1) .. statement .. text:sub(text:find('\n', at, true))
    local fixed = L.fixed('boot3', text)

    assert.equal(1, select(2, fixed:gsub('LoggerFactory.getLogger', '')))
    assert.equal(1, select(2, fixed:gsub('import org.slf4j.Logger;', '')))
  end)

  it('are information', function()
    for _, d in ipairs(diagnostics('boot3', 'logging/check-print/Reporter.java')) do
      assert.equal(SEVERITY.INFO, d.severity)
    end
  end)

  it('have a fix of their own under the cursor, and one for the whole file', function()
    local _, ctx = L.open(L.project('boot3'), fixture.text('logging/check-print/Reporter.java'))
    local range = { start = { line = 13, character = 10 }, ['end'] = { line = 13, character = 10 } }
    local titles = vim.tbl_map(function(a)
      return a.title
    end, check.code_actions(ctx, range))

    assert.same({ 'Log with log.info()', 'Fix the logging of this file (4 changes)' }, titles)
  end)
end)

describe('the fixes together', function()
  it('take a shared import and a shared field once', function()
    local fixed = L.fixed('boot3', fixture.text('logging/check-print/Reporter.java'))

    assert.equal(1, select(2, fixed:gsub('import org.slf4j.LoggerFactory;', '')))
    assert.equal(1, select(2, fixed:gsub('private static final Logger log', '')))
  end)
end)
