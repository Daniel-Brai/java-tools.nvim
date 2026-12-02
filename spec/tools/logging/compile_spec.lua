-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local L = require('spec.support.logging')
local fixture = require('spec.support.fixture')

local LOGGING = 'com/shop/logging/'

---Compiles sources against jars, or leaves the spec pending when a jar is not in ~/.m2.
---@param sources table<string, string>
---@param jars string[]
---@param release integer
---@param extra? string[]
local function compiles(sources, jars, release, extra)
  local cp = L.classpath(jars)

  if not cp then
    return pending('a jar of ' .. table.concat(jars, ' ') .. ' is not in ~/.m2')
  end

  local ok, errors = L.javac(sources, cp, release, extra)

  assert.is_true(ok, errors)
end

---The generated MDC classes of a Spring Boot project, as sources.
---@param filter string Fixture folder of the filter.
---@param name string Name of the filter class.
---@return table<string, string>
local function mdc_sources(filter, name)
  local sources = {
    [LOGGING .. name .. '.java'] = fixture.text(('logging/%s/%s.java.expected'):format(filter, name)),
  }

  for _, class in ipairs { 'MdcWrapper', 'MdcTaskDecorator', 'AsyncConfig' } do
    sources[LOGGING .. class .. '.java'] = fixture.text('logging/generated-threads/' .. class .. '.java.expected')
  end

  return sources
end

describe('the generated Java compiles', function()
  it('with Spring Boot 3, jakarta and Java 17', function()
    compiles(mdc_sources('generated-filter-boot3', 'RequestIdFilter'), L.BOOT3, 17)
  end)

  it('with Spring Boot 2, javax and Java 8', function()
    compiles(mdc_sources('generated-filter-boot2', 'RequestIdFilter'), L.BOOT2, 8)
  end)

  it('with WebFlux, on Reactor', function()
    compiles(mdc_sources('generated-filter-webflux', 'RequestIdWebFilter'), L.BOOT3, 17)
  end)

  it('as the wrapper alone, in a project that is not Spring', function()
    local wrapper = fixture.text('logging/generated-threads/MdcWrapper.java.expected')
    local sources = { [LOGGING .. 'MdcWrapper.java'] = wrapper }

    compiles(sources, { 'org.slf4j:slf4j-api:1.7.36' }, 8)
    compiles(sources, { 'org.slf4j:slf4j-api:2.0.17' }, 17)
  end)
end)

---Every class the checks and the logger action fixed, by file name, in the source of its fixture.
---@return table<string, string>
local function fixed_sources()
  local out = {}

  for _, case in ipairs {
    { 'check-concat', 'Orders' },
    { 'check-placeholders', 'Greeter' },
    { 'check-exception', 'Worker' },
    { 'check-logger', 'Declarations' },
    { 'check-print', 'Reporter' },
    { 'logger-action', 'Plain' },
  } do
    out['com/shop/' .. case[2] .. '.java'] = fixture.text(('logging/%s/%s.java.expected'):format(case[1], case[2]))
  end

  return out
end

describe('a class the checks fixed compiles', function()
  it('with Spring Boot 3, SLF4J 2 and Java 17, the fluent API included', function()
    local sources = fixed_sources()

    sources['com/shop/Reports.java'] = fixture.text('logging/check-expensive/Reports.java.expected')
    compiles(sources, L.BOOT3, 17)
  end)

  it('with Spring Boot 2, SLF4J 1.7 and Java 8, the isDebugEnabled guard included', function()
    local sources = fixed_sources()

    sources['com/shop/Reports.java'] = fixture.text('logging/check-expensive/Reports.java.guard.expected')
    compiles(sources, L.BOOT2, 8)
  end)

  it('with @Slf4j and Lombok', function()
    local lombok = L.jar('org.projectlombok', 'lombok', '1.18.46')
    local sources = { ['com/shop/Reporter.java'] = fixture.text('logging/check-print-lombok/Reporter.java.expected') }

    if not lombok then
      return pending('lombok is not in ~/.m2')
    end

    local jars = { 'org.slf4j:slf4j-api:2.0.17', 'org.projectlombok:lombok:1.18.46' }

    compiles(sources, jars, 17, { '-processorpath', lombok })
  end)
end)
