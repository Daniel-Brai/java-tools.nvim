local fixture = require('spec.support.fixture')
local complete = require('java-tools.tools.logging.complete')
local levels = require('java-tools.tools.logging.levels')

describe('logging config detection', function()
  it('knows logging files by name', function()
    assert.equal('logback', complete.kind('/p/src/main/resources/logback-spring.xml'))
    assert.equal('logback', complete.kind('/p/logback.xml'))
    assert.equal('log4j2', complete.kind('/p/log4j2-spring.xml'))
    assert.is_nil(complete.kind('/p/pom.xml'))
  end)
end)

describe('logback cursor context', function()
  it('tracks open elements', function()
    local stack = complete.open_elements('<configuration><appender name="A"><encoder><!-- <x> --></encoder><file/>')
    assert.same({ 'configuration', 'appender' }, stack)
  end)

  it('offers children of the open element after <', function()
    local c = complete.context(fixture.text('logging/logback/appender-open-encoder.xml'))
    assert.equal('element', c.kind)
    assert.equal('appender', c.parent)
    assert.equal('enc', c.prefix)
  end)

  it('knows class attributes of an element', function()
    local c = complete.context(fixture.text('logging/logback/appender-class-attribute.xml'))
    assert.equal('attr', c.kind)
    assert.equal('appender', c.element)
    assert.equal('class', c.attr)
    assert.equal('ch.qos', c.prefix)
  end)

  it('knows pattern conversion words', function()
    local c = complete.context('<encoder><pattern>%d{HH:mm} %-5le')
    assert.equal('conversion', c.kind)
    assert.equal('le', c.prefix)
  end)

  it('knows level text', function()
    assert.equal('level', complete.context('<filter class="x"><level>DE').kind)
    assert.equal('match', complete.context('<filter class="x"><onMatch>AC').kind)
  end)
end)

describe('logback completion and hover', function()
  local function ctx(text, path)
    local lines = vim.split(text, '\n')
    local row = #lines - 1
    return {
      path = path or '/p/src/main/resources/logback-spring.xml',
      lines = lines,
      text = text,
      row = row,
      col = #lines[#lines],
      line = lines[#lines],
      before = lines[#lines],
      root = '/nowhere',
    }
  end

  local function labels(items)
    return vim.tbl_map(function(i)
      return i.label
    end, items or {})
  end

  it('completes appender classes', function()
    local items = complete.completion(ctx(fixture.text('logging/logback/appender-class-empty.xml')))
    assert.truthy(vim.list_contains(labels(items), 'ch.qos.logback.core.rolling.RollingFileAppender'))
  end)

  it('completes conversion words with docs', function()
    local items = complete.completion(ctx('<encoder><pattern>%'))
    assert.truthy(vim.list_contains(labels(items), 'logger'))
    assert.truthy(vim.list_contains(labels(items), 'clr'))
  end)

  it('completes appender refs from the file', function()
    local items = complete.completion(ctx(fixture.text('logging/logback/appender-ref-empty.xml')))
    assert.same({ 'CONSOLE' }, labels(items))
  end)

  it('does nothing outside logging files', function()
    assert.is_nil(complete.completion(ctx('<project><', '/p/pom.xml')))
  end)

  it('explains conversion words and classes on hover', function()
    local c = ctx('<pattern>%-5level %logger{36}</pattern>')
    c.col = 13
    assert.truthy(complete.hover(c):find('Level', 1, true))
    c = ctx('<appender class="ch.qos.logback.core.ConsoleAppender">')
    c.col = 30
    assert.truthy(complete.hover(c):find('System.out', 1, true))
  end)
end)

describe('logging.level in config files', function()
  it('sets and replaces properties', function()
    local expected = fixture.raw('logging/levels/other-with-level.properties.expected')
    local other = fixture.raw('logging/levels/other.properties')

    assert.equal(expected, levels.set_property(other, 'logging.level.com.acme', 'DEBUG'))
    assert.equal(
      'logging.level.com.acme=WARN',
      levels.set_property('logging.level.com.acme = INFO', 'logging.level.com.acme', 'WARN')
    )
  end)

  it('adds a logging block to YAML', function()
    local expected = fixture.raw('logging/levels/spring-only-with-logging.yml.expected')

    assert.equal(expected, levels.set_yaml(fixture.text('logging/levels/spring-only.yml'), 'com.acme', 'DEBUG'))
  end)

  it('adds to and replaces in an existing level block', function()
    local yaml = fixture.text('logging/levels/root-level.yml')
    local added = fixture.text('logging/levels/root-level-added.yml.expected')
    local replaced = fixture.text('logging/levels/root-level-replaced.yml.expected')

    assert.equal(added, levels.set_yaml(yaml, 'com.acme', 'DEBUG'))
    assert.equal(replaced, levels.set_yaml(yaml, 'root', 'WARN'))
  end)
end)
