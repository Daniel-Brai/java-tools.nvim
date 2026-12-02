local L = require('spec.support.logging')
local facts = require('java-tools.tools.logging.facts')
local fixture = require('spec.support.fixture')
local log4j2 = require('java-tools.tools.logging.config.log4j2')
local logback = require('java-tools.tools.logging.config.logback')
local logback_async = require('java-tools.tools.logging.config.logback_async')

---Facts of a project made from a pom fixture.
---@param pom string
---@param change? fun(pom: string): string
---@return java-tools.logging.Facts
local function facts_of(pom, change)
  return facts.of(L.project(pom, nil, change))
end

---Another Spring Boot version in the Boot 3 pom.
---@param version string
---@return fun(pom: string): string
local function boot(version)
  return function(pom)
    return (pom:gsub('<version>3%.3%.5</version>', '<version>' .. version .. '</version>'))
  end
end

describe('what a project logs with', function()
  it('finds nothing in a project without a logging library', function()
    local f = facts_of('plain-nothing')

    assert.is_false(f.has_slf4j)
    assert.is_nil(f.slf4j)
    assert.is_nil(f.backend)
    assert.is_false(f.fluent)
    assert.is_false(f.structured)
  end)

  it('sees Log4j2 without SLF4J as no facade', function()
    local f = facts_of('plain-log4j-only')

    assert.is_false(f.has_slf4j)
    assert.equal('log4j2', f.backend)
    assert.equal('2.17.2', f.log4j2)
    assert.is_nil(f.boot)
  end)

  it('takes the versions a plain project names', function()
    local old, new = facts_of('plain-slf4j-17'), facts_of('plain-slf4j-2')

    assert.same({ '1.7', '1.2', false }, { old.slf4j, old.logback, old.fluent })
    assert.same({ '2.0', '1.5', true }, { new.slf4j, new.logback, new.fluent })
    assert.equal('logback', old.backend)
  end)

  it('knows what Spring Boot 2 ships', function()
    local f = facts_of('boot2')

    assert.same({ 2, '1.7', '1.2', false, false, 8 }, { f.boot, f.slf4j, f.logback, f.fluent, f.structured, f.java })
    assert.is_false(f.jakarta)
    assert.equal('servlet', f.web)
  end)

  it('knows the Logback and SLF4J of each Spring Boot 3 minor', function()
    local f30, f32, f33 = facts_of('boot3', boot('3.0.13')), facts_of('boot3', boot('3.2.5')), facts_of('boot3')

    assert.same({ '2.0', '1.4', true }, { f30.slf4j, f30.logback, f30.fluent })
    assert.equal('1.4', f32.logback)
    assert.equal('1.5', f33.logback)
    assert.is_true(f33.jakarta)
  end)

  it('has structured logging from Spring Boot 3.4', function()
    assert.is_false(facts_of('boot3', boot('3.3.9')).structured)
    assert.is_true(facts_of('boot34').structured)
    assert.is_true(facts_of('boot4').structured)
    assert.is_true(facts_of('boot3', boot('3.5.0')).structured)
  end)

  it('tells the servlet stack from WebFlux, and Boot 4 webmvc', function()
    assert.equal('reactive', facts_of('webflux').web)
    assert.equal('servlet', facts_of('boot4').web)
    assert.is_nil(facts_of('boot-no-web').web)
  end)

  it('finds Log4j2, the Disruptor, Lombok and a tracer', function()
    local l = facts_of('disruptor')

    assert.same({ 'log4j2', true }, { l.backend, l.disruptor })
    assert.is_false(facts_of('log4j2').disruptor)
    assert.is_true(facts_of('lombok').lombok)
    assert.is_true(facts_of('tracing').tracing)
    assert.is_false(facts_of('boot3').tracing)
  end)

  it('names the Log4j2 settings as 2.10 and later do, unless the build has an older one', function()
    local old = facts_of('plain-log4j-only', function(pom)
      return (pom:gsub('2%.17%.2', '2.8.2'))
    end)

    assert.is_true(facts.modern_log4j2(facts_of('plain-log4j-only')))
    assert.is_true(facts.modern_log4j2(facts_of('log4j2')))
    assert.is_false(facts.modern_log4j2(old))
  end)
end)

describe('a new Logback config', function()
  local spring = { app = 'shop', pkg = 'com.shop', spring = true, keys = { 'requestId' } }
  local plain = { app = 'shop', pkg = 'com.shop', spring = false, keys = { 'requestId' } }

  it('has profiles and Spring properties in Spring Boot', function()
    assert.equal(fixture.raw('logging/config-logback-spring/logback-spring.xml.expected'), logback.new(spring))
  end)

  it('has neither outside Spring', function()
    local text = logback.new(plain)

    assert.equal(fixture.raw('logging/config-logback-plain/logback.xml.expected'), text)
    assert.is_nil(text:find('springProfile', 1, true))
    assert.is_nil(text:find('%clr', 1, true))
  end)

  it('puts the MDC keys and the trace ids in the pattern', function()
    local text = logback.new(vim.tbl_extend('force', spring, {
      keys = { 'requestId', 'userId' },
      correlation = '${LOG_CORRELATION_PATTERN:-}',
    }))

    assert.equal(fixture.raw('logging/config-logback-keys/logback-spring.xml.expected'), text)
  end)

  it('has a JSON appender that production logs to', function()
    local text = logback.new(vim.tbl_extend('force', spring, { json = true }))

    assert.equal(fixture.raw('logging/config-logback-json/logback-spring.xml.expected'), text)
  end)

  it('is the synchronous config, which the async conversion wraps', function()
    local sync = logback.new(spring)

    assert.is_nil(sync:find('AsyncAppender', 1, true))
    assert.equal(
      fixture.raw('logging/config-logback-spring/logback-spring.xml.async.expected'),
      (logback_async.make_async(sync))
    )
    assert.equal(
      fixture.raw('logging/config-logback-spring/logback-spring.xml.prod.expected'),
      (logback_async.make_async(sync, { profile = 'prod' }))
    )
    assert.equal(sync, (logback_async.make_sync(logback_async.make_async(sync))))
    assert.equal(
      fixture.raw('logging/config-logback-plain/logback.xml.async.expected'),
      (logback_async.make_async(logback.new(plain)))
    )
  end)

  it('adds a JSON appender to a config, once', function()
    local text = fixture.raw('logging/async-profiles/logback.xml')
    local out, changed = logback.add_json(text)

    assert.is_true(changed)
    assert.equal(fixture.raw('logging/async-profiles/logback.xml.json.expected'), out)
    assert.same({ out, false }, { logback.add_json(out) })
  end)
end)

describe('a new Log4j2 config', function()
  local spring = { app = 'shop', pkg = 'com.shop', spring = true, keys = { 'requestId' } }

  it('has profiles in Spring Boot and the MDC key in its pattern', function()
    assert.equal(fixture.raw('logging/config-log4j2-spring/log4j2-spring.xml.expected'), log4j2.new(spring))
  end)

  it('has no profiles outside Spring', function()
    local text = log4j2.new { app = 'shop', pkg = 'com.shop', spring = false, keys = { 'requestId' } }

    assert.equal(fixture.raw('logging/config-log4j2-plain/log4j2.xml.expected'), text)
    assert.is_nil(text:find('SpringProfile', 1, true))
  end)

  it('is the synchronous config, which the async conversion renames', function()
    local sync = log4j2.new(spring)

    assert.is_false(log4j2.is_async(sync))
    local async = fixture.raw('logging/config-log4j2-spring/log4j2-spring.xml.async.expected')

    assert.equal(async, (log4j2.make_async(sync)))
    assert.equal(sync, (log4j2.make_sync(log4j2.make_async(sync))))
  end)
end)
