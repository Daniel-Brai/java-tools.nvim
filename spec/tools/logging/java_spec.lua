local L = require('spec.support.logging')
local fixture = require('spec.support.fixture')
local java = require('java-tools.tools.logging.actions.java')

local LOGGING = 'src/main/java/com/shop/logging/'

---Runs an action and gives what it told the user.
---@param fn string
---@return string
local function run(fn)
  return L.notices(function()
    java[fn]()
  end)
end

describe('the request id filter', function()
  it('is for Spring projects', function()
    local root = L.in_project('plain-slf4j-2')

    assert.truthy(run('filter'):find('for Spring projects', 1, true))
    assert.is_nil(L.read(root, LOGGING .. 'RequestIdFilter.java'))
  end)

  it('needs a web stack to filter', function()
    local root = L.in_project('boot-no-web')

    assert.truthy(run('filter'):find('No Spring MVC or WebFlux', 1, true))
    assert.is_nil(L.read(root, LOGGING .. 'RequestIdFilter.java'))
  end)

  it('is an OncePerRequestFilter on jakarta.servlet with Spring Boot 3', function()
    local root = L.in_project('boot3')

    assert.truthy(run('filter'):find('Created RequestIdFilter', 1, true))
    assert.equal(
      fixture.raw('logging/generated-filter-boot3/RequestIdFilter.java.expected'),
      L.read(root, LOGGING .. 'RequestIdFilter.java')
    )
  end)

  it('is the same on javax.servlet with Spring Boot 2', function()
    local root = L.in_project('boot2')

    run('filter')

    assert.equal(
      fixture.raw('logging/generated-filter-boot2/RequestIdFilter.java.expected'),
      L.read(root, LOGGING .. 'RequestIdFilter.java')
    )
  end)

  it('is a WebFilter on WebFlux', function()
    local root = L.in_project('webflux')

    run('filter')

    assert.equal(
      fixture.raw('logging/generated-filter-webflux/RequestIdWebFilter.java.expected'),
      L.read(root, LOGGING .. 'RequestIdWebFilter.java')
    )
    assert.is_nil(L.read(root, LOGGING .. 'RequestIdFilter.java'))
  end)

  it('leaves a filter that exists as it is', function()
    local root = L.in_project('boot3', { [LOGGING .. 'RequestIdFilter.java'] = 'class RequestIdFilter {}' })

    assert.truthy(run('filter'):find('RequestIdFilter exists', 1, true))
    assert.equal('class RequestIdFilter {}\n', L.read(root, LOGGING .. 'RequestIdFilter.java'))
  end)

  it('points at the trace ids a tracer puts in the MDC, and does not copy them', function()
    local root = L.in_project('tracing')
    local told = run('filter')

    assert.truthy(told:find('Micrometer Tracing puts traceId and spanId in the MDC', 1, true))
    assert.is_nil(L.read(root, LOGGING .. 'RequestIdFilter.java'):find('traceId', 1, true))
  end)
end)

describe('the MDC wrapper', function()
  it('needs SLF4J', function()
    local root = L.in_project('plain-nothing')

    assert.truthy(run('wrapper'):find('No SLF4J', 1, true))
    assert.is_nil(L.read(root, LOGGING .. 'MdcWrapper.java'))
  end)

  it('is written once, for a project that is not Spring too', function()
    local root = L.in_project('plain-slf4j-2')

    assert.truthy(run('wrapper'):find('Created MdcWrapper', 1, true))
    local expected = fixture.raw('logging/generated-threads/MdcWrapper.java.expected')

    assert.equal(expected, L.read(root, LOGGING .. 'MdcWrapper.java'))
    assert.truthy(run('wrapper'):find('MdcWrapper exists', 1, true))
  end)
end)

describe('the task decorator', function()
  it('is for Spring projects', function()
    local root = L.in_project('plain-slf4j-2')

    assert.truthy(run('decorator'):find('for Spring projects', 1, true))
    assert.is_nil(L.read(root, LOGGING .. 'MdcTaskDecorator.java'))
  end)

  it('comes with the wrapper it uses and an executor that registers it', function()
    local root = L.in_project('boot3')

    run('decorator')

    for _, name in ipairs { 'MdcWrapper', 'MdcTaskDecorator', 'AsyncConfig' } do
      assert.equal(
        fixture.raw('logging/generated-threads/' .. name .. '.java.expected'),
        L.read(root, LOGGING .. name .. '.java')
      )
    end
  end)

  it('does not add a second executor when the project has one, and says where to register it', function()
    local executor = fixture.text('logging/executor/Executors.java')
    local root = L.in_project('boot3', { ['src/main/java/com/shop/Executors.java'] = executor })
    local told = run('decorator')

    assert.truthy(told:find('Executors.java has a ThreadPoolTaskExecutor', 1, true))
    assert.truthy(L.read(root, LOGGING .. 'MdcTaskDecorator.java'))
    assert.is_nil(L.read(root, LOGGING .. 'AsyncConfig.java'))
  end)
end)

---A buffer with a class in a project, current, with the cursor on its first line.
---@param pom string
---@param text string
---@return integer buf
local function class_buffer(pom, text)
  local buf = L.open(L.project(pom), text)

  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })

  return buf
end

---@param buf integer
---@return string
local function text_of(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
end

describe('a logger for the class', function()
  local PLAIN = fixture.text('logging/logger-action/Plain.java')

  it('needs SLF4J in the project', function()
    local buf = class_buffer('plain-nothing', PLAIN)

    assert.truthy(run('logger'):find('No SLF4J', 1, true))
    assert.equal(PLAIN, text_of(buf))
  end)

  it('has no class to put it in for an interface', function()
    local text = 'package com.shop;\n\npublic interface Shape {\n}'
    local buf = class_buffer('boot3', text)

    assert.truthy(run('logger'):find('No class here', 1, true))
    assert.equal(text, text_of(buf))
  end)

  it('adds the field and its imports', function()
    local buf = class_buffer('boot3', PLAIN)

    assert.truthy(run('logger'):find('Added the logger log', 1, true))
    assert.equal(fixture.text('logging/logger-action/Plain.java.expected'), text_of(buf))
  end)

  it('adds nothing to a class that has one, and says which', function()
    local buf = class_buffer('boot3', fixture.text('logging/logger-action/Plain.java.expected'))

    assert.truthy(run('logger'):find('has a logger already: log', 1, true))
    assert.equal(fixture.text('logging/logger-action/Plain.java.expected'), text_of(buf))
  end)

  it('puts @Slf4j on a class of a project that uses Lombok', function()
    local buf = class_buffer('lombok', fixture.text('logging/logger-action/Lombok.java'))

    run('logger')

    assert.equal(fixture.text('logging/logger-action/Lombok.java.expected'), text_of(buf))
  end)

  it('is not confused by a name that is taken', function()
    local buf = class_buffer('boot3', fixture.text('logging/logger-action/Taken.java'))

    run('logger')

    assert.equal(fixture.text('logging/logger-action/Taken.java.expected'), text_of(buf))
  end)
end)

describe('fixing the logging of a file', function()
  it('says so when there is nothing to fix', function()
    class_buffer('plain-nothing', fixture.text('logging/check-quiet/Plain.java'))

    assert.truthy(run('fix'):find('Nothing to fix', 1, true))
  end)

  it('fixes every problem that is safe to fix together', function()
    local buf = class_buffer('boot3', fixture.text('logging/check-exception/Worker.java'))

    assert.truthy(run('fix'):find('Fixed 5 places', 1, true))
    assert.equal(fixture.text('logging/check-exception/Worker.java.expected'), text_of(buf))
  end)
end)

describe('what the generated code does', function()
  local jars = L.classpath {
    'org.slf4j:slf4j-api:2.0.17',
    'ch.qos.logback:logback-classic:1.5.18',
    'ch.qos.logback:logback-core:1.5.18',
  }

  it('hands the MDC of the caller to a task, and leaves the worker thread as it was', function()
    if not jars then
      return pending('slf4j and logback are not in ~/.m2')
    end

    local sources = {
      ['com/shop/logging/MdcWrapper.java'] = fixture.text('logging/generated-threads/MdcWrapper.java.expected'),
      ['com/shop/logging/WrapperDemo.java'] = fixture.text('logging/run/WrapperDemo.java'),
    }
    local ok, errors, dir = L.javac(sources, jars, 17)

    assert.is_true(ok, errors)

    local run_java = vim
      .system({
        'java',
        '-Xmx64m',
        '-XX:TieredStopAtLevel=1',
        '-cp',
        jars .. ':' .. dir,
        'com.shop.logging.WrapperDemo',
      }, { text = true })
      :wait()

    assert.equal('inside=req-7 after=worker-own future=req-8\n', run_java.stdout)
  end)
end)
