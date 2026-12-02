-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local L = require('spec.support.logging')
local fixture = require('spec.support.fixture')
local log4j2 = require('java-tools.tools.logging.config.log4j2')
local logback = require('java-tools.tools.logging.config.logback')
local logback_async = require('java-tools.tools.logging.config.logback_async')

local PLAIN = { app = 'shop', pkg = 'com.shop', spring = false, keys = { 'requestId' } }

---Runs a Java program with a timeout and a small heap.
---@param cp string
---@param main string
---@param flags string[]
---@return string stdout, string stderr
local function java(cp, main, flags)
  local cmd = { 'java', '-Xmx64m', '-XX:TieredStopAtLevel=1' }

  vim.list_extend(cmd, flags)
  vim.list_extend(cmd, { '-cp', cp, main })

  local done = vim.system(cmd, { text = true, timeout = 60000 }):wait()

  return done.stdout or '', done.stderr or ''
end

---Compiles a program of the fixtures.
---@param name string
---@param jars string[]
---@return string|nil class path with the program, nil when a jar is missing
local function program(name, jars)
  local cp = L.classpath(jars)

  if not cp then
    return nil
  end

  local sources = { ['com/shop/' .. name .. '.java'] = fixture.text('logging/run/' .. name .. '.java') }
  local ok, errors, dir = L.javac(sources, cp, 17)

  assert.is_true(ok, errors)

  return cp .. ':' .. dir
end

---A folder with a config file in it.
---@param name string
---@param text string
---@return string dir, string path
local function folder(name, text)
  local dir = vim.fn.tempname()

  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile(vim.split(text, '\n'), dir .. '/' .. name)

  return dir, dir .. '/' .. name
end

describe('a generated Logback config, run for real', function()
  local versions = {
    {
      'Logback 1.5 and SLF4J 2',
      { 'org.slf4j:slf4j-api:2.0.17', 'ch.qos.logback:logback-classic:1.5.18', 'ch.qos.logback:logback-core:1.5.18' },
    },
    {
      'Logback 1.2 and SLF4J 1.7',
      { 'org.slf4j:slf4j-api:1.7.36', 'ch.qos.logback:logback-classic:1.2.12', 'ch.qos.logback:logback-core:1.2.12' },
    },
  }

  for _, version in ipairs(versions) do
    describe('with ' .. version[1], function()
      local cp = program('Demo', version[2])

      ---@param text string
      ---@return string out, string file
      local function run(text)
        local dir, path = folder('logback.xml', text)
        local out = java(cp, 'com.shop.Demo', { '-DLOG_PATH=' .. dir, '-Dlogback.configurationFile=' .. path })

        return out, table.concat(vim.fn.readfile(dir .. '/shop.log'), '\n')
      end

      it('logs the MDC value, through plain appenders', function()
        if not cp then
          return pending('jars are not in ~/.m2')
        end

        local out, file = run(logback.new(PLAIN))

        assert.truthy(out:find('[req-42]', 1, true))
        assert.truthy(file:find('WARN  [main] [req-42] com.shop.Demo - careful', 1, true))
        assert.truthy(out:find('appender CONSOLE ConsoleAppender', 1, true))
        assert.truthy(out:find('appender FILE RollingFileAppender', 1, true))
      end)

      it('logs the MDC value, through the AsyncAppenders it was converted to', function()
        if not cp then
          return pending('jars are not in ~/.m2')
        end

        local out, file = run((logback_async.make_async(logback.new(PLAIN))))

        assert.truthy(out:find('[req-42]', 1, true))
        assert.truthy(file:find('WARN  [main] [req-42] com.shop.Demo - careful', 1, true))
        assert.truthy(out:find('appender ASYNC_CONSOLE AsyncAppender', 1, true))
        assert.truthy(out:find('appender ASYNC_FILE AsyncAppender', 1, true))
        assert.is_nil(out:find('appender CONSOLE ', 1, true))
      end)

      it('is the same as before after it is made synchronous again', function()
        if not cp then
          return pending('jars are not in ~/.m2')
        end

        local out = run((logback_async.make_sync(logback_async.make_async(logback.new(PLAIN)))))

        assert.truthy(out:find('appender CONSOLE ConsoleAppender', 1, true))
      end)
    end)
  end
end)

describe('a generated Log4j2 config, run for real', function()
  local jars = {
    'org.apache.logging.log4j:log4j-api:2.26.1',
    'org.apache.logging.log4j:log4j-core:2.26.1',
  }
  local cp = program('Demo4j', jars)

  ---@param text string
  ---@param flags? string[]
  ---@return string out, string err
  local function run(text, flags)
    local dir, path = folder('log4j2.xml', text)

    local all = { '-DLOG_PATH=' .. dir, '-Dlog4j2.configurationFile=' .. path }

    return java(cp, 'com.shop.Demo4j', vim.list_extend(all, flags or {}))
  end

  local disruptor = vim.fn.glob(vim.fn.expand('~/.m2/repository/com/lmax/disruptor/*/disruptor-*.jar'), false, true)[1]

  it('logs the MDC value with plain loggers', function()
    if not cp then
      return pending('log4j is not in ~/.m2')
    end

    local out = run(log4j2.new(PLAIN))

    assert.truthy(out:find('[req-42]', 1, true))
    assert.truthy(out:find('root org.apache.logging.log4j.core.config.LoggerConfig\n', 1, true))
  end)

  it('reads AsyncRoot and AsyncLogger as async loggers, which run on the Disruptor', function()
    if not cp then
      return pending('log4j is not in ~/.m2')
    end

    local async = log4j2.make_async(log4j2.new(PLAIN))

    if disruptor then
      cp = cp .. ':' .. disruptor
      local out = run(async)

      assert.truthy(out:find('[req-42]', 1, true))
      assert.truthy(out:find('root org.apache.logging.log4j.core.async.AsyncLoggerConfig', 1, true))
    else
      -- No Disruptor in ~/.m2: Log4j2 builds an AsyncLoggerConfig for the element and cannot start it.
      local _, err = run(async)

      assert.truthy(err:find('AsyncLoggerConfig for element AsyncLogger', 1, true))
      assert.truthy(err:find('com/lmax/disruptor', 1, true))
    end
  end)

  it('starts the all-async context when the selector is set, which needs the Disruptor too', function()
    if not cp then
      return pending('log4j is not in ~/.m2')
    end

    local flags = { '-Dlog4j2.contextSelector=' .. log4j2.SELECTOR }

    if disruptor then
      cp = cp .. ':' .. disruptor
      local out = run(log4j2.new(PLAIN), flags)

      assert.truthy(out:find('context AsyncLoggerContext', 1, true))
      assert.truthy(out:find('[req-42]', 1, true))
    else
      local _, err = run(log4j2.new(PLAIN), flags)

      assert.truthy(err:find('com/lmax/disruptor', 1, true))
    end
  end)
end)
