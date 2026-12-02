local L = require('spec.support.logging')
local config = require('java-tools.tools.logging.actions.config')
local fixture = require('spec.support.fixture')

local RESOURCES = 'src/main/resources/'

---Runs an action and gives what it told the user.
---@param fn string
---@param ... any
---@return string
local function run(fn, ...)
  local args = { ... }

  return L.notices(function()
    config[fn](unpack(args))
  end)
end

describe('making logging asynchronous in a project', function()
  it('says so when there is no logging library', function()
    local root = L.in_project('plain-nothing')

    assert.truthy(run('async', {}):find('No Logback or Log4j2', 1, true))
    assert.is_nil(L.read(root, RESOURCES .. 'logback.xml'))
  end)

  it('says so when there is no config file, and writes none', function()
    local root = L.in_project('boot3')
    local told = run('async', {})

    assert.truthy(told:find('No logback config', 1, true))
    assert.is_nil(L.read(root, RESOURCES .. 'logback-spring.xml'))
  end)

  it('says so when there is nothing to make synchronous', function()
    L.in_project('boot3')

    assert.truthy(run('sync', {}):find('No logback config', 1, true))
  end)

  it('wraps the appenders of the config, once, and unwraps them again', function()
    local text = fixture.raw('logging/async-shared/logback.xml')
    local root = L.in_project('boot3', { [RESOURCES .. 'logback-spring.xml'] = text })
    local file = RESOURCES .. 'logback-spring.xml'

    assert.truthy(run('async', {}):find('2 are asynchronous', 1, true))
    assert.equal(fixture.raw('logging/async-shared/logback.xml.expected'), L.read(root, file))

    assert.truthy(run('async', {}):find('asynchronous already', 1, true))
    assert.equal(fixture.raw('logging/async-shared/logback.xml.expected'), L.read(root, file))

    assert.truthy(run('sync', {}):find('synchronous again', 1, true))
    assert.equal(text, L.read(root, file))
    assert.truthy(run('sync', {}):find('synchronous already', 1, true))
  end)

  it('wraps only production when asked', function()
    local text = fixture.raw('logging/async-profiles/logback.xml')
    local root = L.in_project('boot3', { [RESOURCES .. 'logback-spring.xml'] = text })

    run('async', { 'logback', 'prod' })

    local out = L.read(root, RESOURCES .. 'logback-spring.xml')

    assert.equal(fixture.raw('logging/async-profiles/logback.xml.prod.expected'), out)
  end)
end)

describe('making Log4j2 asynchronous in a project', function()
  local XML = RESOURCES .. 'log4j2-spring.xml'
  local PROPERTIES = RESOURCES .. 'log4j2.component.properties'

  it('renames the loggers and adds the Disruptor to the build', function()
    local text = fixture.raw('logging/log4j2-loggers/log4j2-spring.xml')
    local root = L.in_project('log4j2', { [XML] = text })

    assert.truthy(run('async', {}):find('3 are asynchronous', 1, true))
    assert.equal(fixture.raw('logging/log4j2-loggers/log4j2-spring.xml.expected'), L.read(root, XML))
    assert.truthy(L.read(root, 'pom.xml'):find('<artifactId>disruptor</artifactId>', 1, true))
  end)

  it('takes the Disruptor out again with the async loggers, and gives the pom back', function()
    local text = fixture.raw('logging/log4j2-loggers/log4j2-spring.xml')
    local root = L.in_project('log4j2', { [XML] = text })
    local pom = L.read(root, 'pom.xml')

    run('async', {})
    run('sync', {})

    assert.equal(text, L.read(root, XML))
    assert.equal(pom, L.read(root, 'pom.xml'))
  end)

  it('keeps the Disruptor a build has, and does not add it twice', function()
    local text = fixture.raw('logging/log4j2-loggers/log4j2-spring.xml')
    local root = L.in_project('disruptor', { [XML] = text })

    run('async', {})

    assert.equal(1, select(2, L.read(root, 'pom.xml'):gsub('<artifactId>disruptor</artifactId>', '')))
  end)

  it('sets the context selector for every logger, and removes it for the sync config', function()
    local root = L.in_project('log4j2')

    assert.truthy(run('async', { 'log4j2', 'all' }):find('asynchronous now', 1, true))
    assert.equal(
      'log4j2.contextSelector=org.apache.logging.log4j.core.async.AsyncLoggerContextSelector\n',
      L.read(root, PROPERTIES)
    )
    assert.truthy(L.read(root, 'pom.xml'):find('disruptor', 1, true))

    assert.truthy(run('async', { 'log4j2', 'all' }):find('asynchronous already', 1, true))

    run('sync', {})

    assert.is_nil(L.read(root, PROPERTIES))
  end)

  it('keeps the other settings of the properties file when it removes the selector', function()
    local root = L.in_project('log4j2', { [PROPERTIES] = 'log4j2.asyncLoggerRingBufferSize=4096\n' })

    run('async', { 'log4j2', 'all' })
    assert.truthy(L.read(root, PROPERTIES):find('asyncLoggerRingBufferSize=4096', 1, true))

    run('sync', {})
    assert.equal('log4j2.asyncLoggerRingBufferSize=4096\n', L.read(root, PROPERTIES))
  end)

  it('names the selector the old way for a Log4j2 before 2.10', function()
    local root = L.in_project('plain-log4j-only', nil, function(pom)
      return (pom:gsub('2%.17%.2', '2.8.2'))
    end)

    run('async', { 'log4j2', 'all' })

    assert.truthy(L.read(root, PROPERTIES):find('^Log4jContextSelector=org.apache'))
  end)

  it('will not mix the context selector with async loggers', function()
    local text = fixture.raw('logging/log4j2-already-async/log4j2.xml')
    local root = L.in_project('log4j2', { [RESOURCES .. 'log4j2.xml'] = text })

    assert.truthy(run('async', { 'log4j2', 'all' }):find('do not go together', 1, true))
    assert.is_nil(L.read(root, PROPERTIES))
  end)
end)

describe('creating a config', function()
  it('does not overwrite one that exists', function()
    local root = L.in_project('boot3', { [RESOURCES .. 'logback-spring.xml'] = '<configuration/>' })

    assert.truthy(run('create', 'logback', { 'async' }):find('already exists', 1, true))
    assert.equal('<configuration/>\n', L.read(root, RESOURCES .. 'logback-spring.xml'))
  end)

  it('writes logback-spring.xml for Spring Boot, synchronous when asked', function()
    local root = L.in_project('boot3')

    run('create', 'logback', { 'sync' })

    local text = L.read(root, RESOURCES .. 'logback-spring.xml')

    assert.truthy(text:find('springProfile', 1, true))
    assert.truthy(text:find('[%X{requestId:-}]', 1, true))
    assert.truthy(text:find('<logger name="com.shop" level="DEBUG"/>', 1, true))
    assert.is_nil(text:find('AsyncAppender', 1, true))
  end)

  it('writes it asynchronous, or asynchronous in prod only', function()
    local all = L.in_project('boot3')

    run('create', 'logback', { 'async' })

    local prod = L.in_project('boot3')

    run('create', 'logback', { 'prod' })

    local everywhere = L.read(all, RESOURCES .. 'logback-spring.xml')
    local only = L.read(prod, RESOURCES .. 'logback-spring.xml')

    assert.equal(2, select(2, everywhere:gsub('class="ch.qos.logback.classic.AsyncAppender"', '')))
    assert.equal(4, select(2, everywhere:gsub('ref="ASYNC_', '')))
    assert.equal(2, select(2, only:gsub('ref="ASYNC_', '')))
  end)

  it('writes logback.xml outside Spring, with the MDC keys of the project', function()
    local java = 'package com.shop;\n\nclass A {\n    void f() {\n        MDC.put("userId", "1");\n    }\n}'
    local root = L.in_project('plain-slf4j-2', { ['src/main/java/com/shop/A.java'] = java })

    run('create', 'logback', { 'sync' })

    local text = L.read(root, RESOURCES .. 'logback.xml')

    assert.is_nil(text:find('springProfile', 1, true))
    assert.truthy(text:find('[%X{requestId:-}] [%X{userId:-}]', 1, true))
  end)

  it('puts the trace ids of Spring Boot 3.2 in the pattern from its own property', function()
    local root = L.in_project('tracing')

    run('create', 'logback', { 'sync' })

    assert.truthy(L.read(root, RESOURCES .. 'logback-spring.xml'):find('${LOG_CORRELATION_PATTERN:-}', 1, true))
  end)

  it('writes log4j2-spring.xml with async loggers and the Disruptor, or plain', function()
    local root = L.in_project('log4j2')

    run('create', 'log4j2', { 'async' })

    assert.truthy(L.read(root, RESOURCES .. 'log4j2-spring.xml'):find('<AsyncRoot', 1, true))
    assert.truthy(L.read(root, 'pom.xml'):find('<artifactId>disruptor</artifactId>', 1, true))

    local sync = L.in_project('log4j2')

    run('create', 'log4j2', { 'sync' })

    assert.is_nil(L.read(sync, RESOURCES .. 'log4j2-spring.xml'):find('Async', 1, true))
    assert.is_nil(L.read(sync, 'pom.xml'):find('disruptor', 1, true))
  end)

  it('writes the all-async setting beside a Log4j2 config', function()
    local root = L.in_project('log4j2')

    run('create', 'log4j2', { 'all' })

    assert.is_nil(L.read(root, RESOURCES .. 'log4j2-spring.xml'):find('Async', 1, true))
    assert.truthy(L.read(root, RESOURCES .. 'log4j2.component.properties'):find('AsyncLoggerContextSelector', 1, true))
  end)
end)

describe('structured logging', function()
  local PROPS = RESOURCES .. 'application.properties'

  it('needs Spring Boot, and says why when there is none', function()
    local root = L.in_project('plain-slf4j-2')

    assert.truthy(run('structured', {}):find('Spring Boot feature', 1, true))
    assert.is_nil(L.read(root, PROPS))
  end)

  it('needs Spring Boot 3.4 or later, and names the version it found', function()
    local root = L.in_project('boot3')
    local told = run('structured', { 'ecs', 'console' })

    assert.truthy(told:find('3.4 or later', 1, true))
    assert.truthy(told:find('3.3.5', 1, true))
    assert.is_nil(L.read(root, PROPS))
  end)

  it('sets the format of the console, the file or both', function()
    local root = L.in_project('boot34', { [PROPS] = 'server.port=8081\n' })

    run('structured', { 'logstash', 'console' })
    assert.equal('server.port=8081\nlogging.structured.format.console=logstash\n', L.read(root, PROPS))

    run('structured', { 'ecs', 'both' })
    assert.equal(
      'server.port=8081\nlogging.structured.format.console=ecs\nlogging.structured.format.file=ecs\n',
      L.read(root, PROPS)
    )
  end)

  it('sets a dotted key in YAML', function()
    local root = L.in_project('boot34', { [RESOURCES .. 'application.yml'] = 'server:\n  port: 8081\n' })

    run('structured', { 'gelf', 'file' })

    assert.equal(
      'server:\n  port: 8081\nlogging.structured.format.file: gelf\n',
      L.read(root, RESOURCES .. 'application.yml')
    )
  end)

  it('warns that a config with its own appenders keeps its own format', function()
    L.in_project('boot34', { [RESOURCES .. 'logback-spring.xml'] = '<configuration/>' })

    assert.truthy(run('structured', { 'ecs', 'console' }):find('own appenders', 1, true))
  end)
end)

describe('a JSON encoder', function()
  local central = require('java-tools.tools.maven.central')
  local latest

  before_each(function()
    latest = central.latest
    central.latest = function(_, _, cb)
      cb('8.1')
    end
  end)

  after_each(function()
    central.latest = latest
  end)

  it('is left to structured logging from Spring Boot 3.4', function()
    local root = L.in_project('boot34')

    assert.truthy(run('json', {}):find('structured', 1, true))
    assert.is_nil(L.read(root, 'pom.xml'):find('logstash', 1, true))
  end)

  it('is for Logback, not Log4j2', function()
    local root = L.in_project('log4j2')

    assert.truthy(run('json', {}):find('Logback', 1, true))
    assert.is_nil(L.read(root, 'pom.xml'):find('logstash', 1, true))
  end)

  it('adds the dependency and a config with the JSON appender', function()
    local root = L.in_project('boot3')

    run('json', { 'sync' })

    assert.truthy(L.read(root, 'pom.xml'):find('<version>8.1</version>', 1, true))
    assert.truthy(L.read(root, RESOURCES .. 'logback-spring.xml'):find('LogstashEncoder', 1, true))
  end)

  it('adds the appender to the config that is there', function()
    local text = fixture.raw('logging/async-profiles/logback.xml')
    local root = L.in_project('boot3', { [RESOURCES .. 'logback-spring.xml'] = text })

    run('json', {})

    local out = L.read(root, RESOURCES .. 'logback-spring.xml')

    assert.equal(fixture.raw('logging/async-profiles/logback.xml.json.expected'), out)
  end)
end)

describe('switching Spring Boot to Log4j2', function()
  local ui = require('java-tools.core.ui')
  local confirm

  before_each(function()
    confirm = ui.confirm
    ui.confirm = function()
      return true
    end
  end)

  after_each(function()
    ui.confirm = confirm
  end)

  it('is for Spring Boot', function()
    local root = L.in_project('plain-slf4j-2')

    assert.truthy(run('switch'):find('Spring Boot', 1, true))
    assert.is_nil(L.read(root, 'pom.xml'):find('log4j2', 1, true))
  end)

  it('has nothing to do for a project on Log4j2', function()
    L.in_project('log4j2')

    assert.truthy(run('switch'):find('Log4j2 already', 1, true))
  end)

  it('asks first, and changes nothing on a no', function()
    local root = L.in_project('boot3')

    ui.confirm = function()
      return false
    end
    run('switch')

    assert.is_nil(L.read(root, 'pom.xml'):find('log4j2', 1, true))
  end)

  it('adds the starter and excludes the logging one', function()
    local root = L.in_project('boot3')

    assert.truthy(run('switch'):find('Log4j2 now', 1, true))

    local pom = L.read(root, 'pom.xml')

    assert.truthy(pom:find('<artifactId>spring-boot-starter-log4j2</artifactId>', 1, true))
    assert.truthy(pom:find('<artifactId>spring-boot-starter-logging</artifactId>', 1, true))
  end)
end)
