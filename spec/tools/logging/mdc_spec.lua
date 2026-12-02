local L = require('spec.support.logging')
local complete = require('java-tools.tools.logging.complete')
local fixture = require('spec.support.fixture')
local logging = require('java-tools.tools.logging')
local mdc = require('java-tools.tools.logging.mdc')

local RESOURCE = 'logging/mdc-keys/src/main/resources/logback-spring.xml'

---A completion context at the end of `text`.
---@param text string
---@param root string
---@param path string
---@param filetype string
---@return table
local function ctx(text, root, path, filetype)
  local lines = vim.split(text, '\n')

  return {
    path = path,
    lines = lines,
    text = text,
    row = #lines - 1,
    col = #lines[#lines],
    line = lines[#lines],
    before = lines[#lines],
    root = root,
    filetype = filetype,
  }
end

---@param items lsp.CompletionItem[]|nil
---@return string[]
local function labels(items)
  return vim.tbl_map(function(i)
    return i.label
  end, items or {})
end

describe('the MDC keys of a project', function()
  it('are none in a project that has no MDC', function()
    local root = L.project('plain-slf4j-2')

    assert.same({}, mdc.keys(root))
    assert.same({ 'requestId' }, mdc.pattern_keys(root))
  end)

  it('are found in Java calls and in logging configs', function()
    local root = L.project('plain-slf4j-2', {
      ['src/main/java/com/shop/Audit.java'] = fixture.text('logging/mdc-keys/src/main/java/com/shop/Audit.java'),
      ['src/main/resources/logback-spring.xml'] = fixture.text(RESOURCE),
    })

    assert.same({ 'orderNo', 'requestId', 'tenant', 'traceId', 'userId' }, mdc.keys(root))
  end)

  it('go in a new pattern after the request id, without the ids a tracer writes', function()
    local root = L.project('plain-slf4j-2', {
      ['src/main/java/com/shop/Audit.java'] = fixture.text('logging/mdc-keys/src/main/java/com/shop/Audit.java'),
      ['src/main/resources/logback-spring.xml'] = fixture.text(RESOURCE),
    })

    assert.same({ 'requestId', 'orderNo', 'tenant', 'userId' }, mdc.pattern_keys(root))
  end)
end)

describe('completion of MDC keys', function()
  local root = L.project('plain-slf4j-2', {
    ['src/main/java/com/shop/Audit.java'] = fixture.text('logging/mdc-keys/src/main/java/com/shop/Audit.java'),
  })
  local xml = root .. '/src/main/resources/logback.xml'

  it('offers them inside %X{ of a pattern element', function()
    local before = '<configuration><appender name="A"><encoder><pattern>%d %X{us'
    local items = complete.completion(ctx(before, root, xml, 'xml'))

    assert.same({ 'tenant', 'userId' }, labels(items))
  end)

  it('offers them inside %X{ of a value attribute', function()
    local items = complete.completion(ctx('<property name="PATTERN" value="%d [%X{', root, xml, 'xml'))

    assert.same({ 'tenant', 'userId' }, labels(items))
  end)

  it('offers traceId and spanId when a tracer is on', function()
    local traced = L.project('tracing')
    local items = complete.completion(ctx('<pattern>%X{', traced, traced .. '/src/main/resources/logback.xml', 'xml'))

    assert.same({ 'traceId', 'spanId' }, labels(items))
  end)

  it('offers them inside MDC.get(" in Java, and nowhere else in Java', function()
    local java = root .. '/src/main/java/com/shop/Audit.java'

    local function offered(before)
      return labels(logging.server.completion(ctx(before, root, java, 'java')))
    end

    assert.same({ 'tenant', 'userId' }, offered('        String id = MDC.get("'))
    assert.same({ 'tenant', 'userId' }, offered('    MDC.put("us'))
    assert.is_nil(logging.server.completion(ctx('        String id = map.get("', root, java, 'java')))
  end)
end)
