local fixture = require('spec.support.fixture')
local async = require('java-tools.tools.logging.config.logback_async')
local log4j2 = require('java-tools.tools.logging.config.log4j2')

---A Logback fixture and what it should become.
---@param case string
---@return string
local function config(case)
  return fixture.raw('logging/' .. case .. '/logback.xml')
end

---@param case string
---@param kind? string
---@return string
local function expected(case, kind)
  return fixture.raw(('logging/%s/logback.xml.%sexpected'):format(case, kind and (kind .. '.') or ''))
end

describe('making Logback asynchronous', function()
  it('leaves a config alone when no logger uses an appender', function()
    local text = config('async-no-appender-used')
    local out, count = async.make_async(text)

    assert.equal(text, out)
    assert.equal(0, count)
  end)

  it('leaves an appender that is asynchronous already', function()
    local text = config('async-own-async')
    local out, count = async.make_async(text)

    assert.equal(text, out)
    assert.equal(0, count)
    assert.is_true(async.is_async(text))
  end)

  it('changes nothing the second time', function()
    local once = async.make_async(config('async-shared'))
    local twice, count = async.make_async(once)

    assert.equal(once, twice)
    assert.equal(0, count)
    assert.is_true(async.is_async(once))
    assert.is_false(async.is_async(config('async-shared')))
  end)

  it('wraps an appender once, for every logger that uses it', function()
    local out, count = async.make_async(config('async-shared'))

    assert.equal(expected('async-shared'), out)
    assert.equal(2, count)
    assert.equal(1, select(2, out:gsub('name="ASYNC_FILE"', '')))
    assert.equal(3, select(2, out:gsub('ref="ASYNC_FILE"', '')))
  end)

  it('keeps the comments, the blank lines and the order of the file', function()
    local out = async.make_async(config('async-shared'))

    assert.truthy(out:find('<!-- Console for people -->', 1, true))
    assert.truthy(out:find('<appender name="CONSOLE"', 1, true))
    assert.is_true(out:find('name="CONSOLE"', 1, true) < out:find('name="ASYNC_CONSOLE"', 1, true))
  end)

  it('gives the wrapper a bounded queue that keeps WARN and ERROR the longest', function()
    local out = async.make_async(config('async-shared'))

    assert.truthy(out:find('<queueSize>8192</queueSize>', 1, true))
    assert.truthy(out:find('<discardingThreshold>1024</discardingThreshold>', 1, true))
    assert.truthy(out:find('<neverBlock>true</neverBlock>', 1, true))
    assert.truthy(out:find('<includeCallerData>false</includeCallerData>', 1, true))
  end)

  it('indents with the tabs of the file', function()
    assert.equal(expected('async-tabs'), (async.make_async(config('async-tabs'))))
  end)

  it('wraps appenders that sit on one line', function()
    assert.equal(expected('async-several-in-one'), (async.make_async(config('async-several-in-one'))))
  end)

  it('wraps every appender of every profile', function()
    assert.equal(expected('async-profiles'), (async.make_async(config('async-profiles'))))
  end)

  it('wraps only what one profile uses, and leaves development synchronous', function()
    local out, count = async.make_async(config('async-profiles'), { profile = 'prod' })

    assert.equal(expected('async-profiles', 'prod'), out)
    assert.equal(2, count)
    assert.equal(1, select(2, out:gsub('ref="CONSOLE"', '')) - 1)
  end)
end)

describe('making Logback synchronous', function()
  it('leaves a config alone that has nothing to unwrap', function()
    for _, case in ipairs { 'async-shared', 'async-no-appender-used', 'async-tabs' } do
      local out, count = async.make_sync(config(case))

      assert.equal(config(case), out)
      assert.equal(0, count)
    end
  end)

  it('gives back the file it was made from', function()
    for _, case in ipairs { 'async-shared', 'async-tabs', 'async-several-in-one', 'async-profiles' } do
      local out, count = async.make_sync(async.make_async(config(case)))

      assert.equal(config(case), out)
      assert.is_true(count > 0)
    end
  end)

  it('gives back the file after a wrap of one profile', function()
    local text = config('async-profiles')

    assert.equal(text, (async.make_sync(async.make_async(text, { profile = 'prod' }))))
  end)

  it('changes nothing the second time', function()
    local once = async.make_sync(expected('async-shared'))
    local twice, count = async.make_sync(once)

    assert.equal(config('async-shared'), once)
    assert.equal(once, twice)
    assert.equal(0, count)
  end)

  it('unwraps an appender written by hand, and with it the settings it had', function()
    local out, count = async.make_sync(config('async-own-async'))

    assert.equal(1, count)
    assert.is_nil(out:find('QUEUE', 1, true))
    assert.is_nil(out:find('queueSize', 1, true))
    assert.truthy(out:find('<appender-ref ref="FILE"/>', 1, true))
  end)
end)

describe('making Log4j2 asynchronous', function()
  local text = fixture.raw('logging/log4j2-loggers/log4j2-spring.xml')

  it('leaves a config that has async loggers', function()
    local done = fixture.raw('logging/log4j2-already-async/log4j2.xml')
    local out, count = log4j2.make_async(done)

    assert.equal(done, out)
    assert.equal(0, count)
    assert.is_true(log4j2.is_async(done))
  end)

  it('renames Root and every Logger, inside profiles too', function()
    local out, count = log4j2.make_async(text)

    assert.equal(fixture.raw('logging/log4j2-loggers/log4j2-spring.xml.expected'), out)
    assert.equal(3, count)
    assert.is_true(log4j2.is_async(out))
    assert.is_false(log4j2.is_async(text))
  end)

  it('changes nothing the second time', function()
    local once = log4j2.make_async(text)
    local twice, count = log4j2.make_async(once)

    assert.equal(once, twice)
    assert.equal(0, count)
  end)

  it('does not touch the Loggers element or the appenders', function()
    local out = log4j2.make_async(text)

    assert.truthy(out:find('<Loggers>', 1, true))
    assert.truthy(out:find('<AppenderRef ref="CONSOLE"/>', 1, true))
    assert.is_nil(out:find('AsyncLoggers', 1, true))
  end)

  it('keeps the comment and the profiles', function()
    local out = log4j2.make_async(text)

    assert.truthy(out:find('<!-- Audit stays out of the console -->', 1, true))
    assert.truthy(out:find('<SpringProfile name="dev">', 1, true))
  end)
end)

describe('making Log4j2 synchronous', function()
  local text = fixture.raw('logging/log4j2-loggers/log4j2-spring.xml')

  it('leaves a config that has no async loggers', function()
    local out, count = log4j2.make_sync(text)

    assert.equal(text, out)
    assert.equal(0, count)
  end)

  it('gives back the file it was made from', function()
    local out, count = log4j2.make_sync(log4j2.make_async(text))

    assert.equal(text, out)
    assert.equal(3, count)
  end)

  it('turns hand-written async loggers into plain ones', function()
    local out = log4j2.make_sync(fixture.raw('logging/log4j2-already-async/log4j2.xml'))

    assert.truthy(out:find('<Logger name="com.acme" level="debug"/>', 1, true))
    assert.truthy(out:find('<Root level="info">', 1, true))
    assert.truthy(out:find('</Root>', 1, true))
  end)
end)

describe('the Log4j2 context selector', function()
  it('is named log4j2.contextSelector from Log4j 2.10 and Log4jContextSelector before', function()
    assert.equal('log4j2.contextSelector', log4j2.selector_key(true))
    assert.equal('Log4jContextSelector', log4j2.selector_key(false))
  end)
end)
