local fixture = require('spec.support.fixture')
local support = require('spec.support.concurrency')

local by_code = support.by_code
local check = support.check
local fixed = support.fixed
local project = support.project

local RULES = { 'virtual', 'executors' }

describe('virtual threads and executors', function()
  it('replaces a pool of virtual threads with a thread per task', function()
    local text = fixture.text('concurrency/virtual/VirtualFixedPool.java')
    local result = fixed(text, project(21), 'virtual-pool')

    assert.is_truthy(result:find('ExecutorService pool = Executors.newVirtualThreadPerTaskExecutor();', 1, true))
  end)

  it('keeps a customised factory', function()
    local text = fixture.text('concurrency/virtual/VirtualNamedFactoryPool.java')
    local result = fixed(text, project(21), 'virtual-pool')

    assert.is_truthy(
      result:find('Executors.newThreadPerTaskExecutor(Thread.ofVirtual().name("worker-", 0).factory())', 1, true)
    )
  end)

  it('does not call virtual threads final before 21', function()
    local text = fixture.text('concurrency/virtual/VirtualCachedPool.java')
    assert.is_nil(by_code(check(text, project(20), RULES), 'virtual-pool'))
  end)

  it('wraps an executor that is never closed in try-with-resources', function()
    local text = fixture.text('concurrency/virtual/UnclosedExecutor.java')
    local result = fixed(text, project(21), 'executor-unclosed')

    local wrapped = fixture.text('concurrency/virtual/UnclosedExecutor.expected')
    assert.is_truthy(result:find(wrapped, 1, true))
  end)

  it('leaves executors that are shut down, closed, returned or stored', function()
    local text = fixture.text('concurrency/virtual/ExecutorsLeftAlone.java')

    assert.is_nil(by_code(check(text, project(21), RULES), 'executor-unclosed'))
  end)

  it('reports pinning on Java 21 to 23 only, and only with virtual threads in use', function()
    local text = fixture.text('concurrency/virtual/VirtualPinning.java')
    local without = text:gsub('Thread.ofVirtual%(%).start%(%(%) %-> {}%);', '')

    assert.is_not_nil(by_code(check(text, project(22), RULES), 'virtual-pinning'))
    assert.is_nil(by_code(check(text, project(24), RULES), 'virtual-pinning'))
    assert.is_nil(by_code(check(without, project(22), RULES), 'virtual-pinning'))
  end)

  it('reports a blocking static initializer on every release, once virtual threads are in use', function()
    local text = fixture.text('concurrency/virtual/VirtualStaticInitializer.java')
    local without = text:gsub('Thread.ofVirtual%(%).start%(%(%) %-> {}%);', '')

    assert.is_not_nil(by_code(check(text, project(25), { 'virtual' }), 'virtual-initializer-pinning'))
    assert.is_nil(by_code(check(without, project(25), { 'virtual' }), 'virtual-initializer-pinning'))
  end)

  it('warns about a ThreadLocal cache per virtual thread', function()
    local text = fixture.text('concurrency/virtual/ThreadLocalCache.java')
    local without = text:gsub('Thread.startVirtualThread%(%(%) %-> {}%);', '')

    assert.is_not_nil(by_code(check(text, project(21), { 'virtual' }), 'threadlocal-cache'))
    assert.is_nil(by_code(check(without, project(21), { 'virtual' }), 'threadlocal-cache'))
  end)

  it('reports a Semaphore that is acquired and never released', function()
    local leak = fixture.text('concurrency/virtual/SemaphoreNeverReleased.java')
    local released = fixture.text('concurrency/virtual/SemaphoreReleased.java')

    assert.is_not_nil(by_code(check(leak, project(21), { 'virtual' }), 'semaphore-no-release'))
    assert.is_nil(by_code(check(released, project(21), { 'virtual' }), 'semaphore-no-release'))
  end)

  it('suggests a ScopedValue for a ThreadLocal that is set and removed', function()
    local text = fixture.text('concurrency/virtual/ThreadLocalSetAndRemoved.java')
    local never_removed = fixture.text('concurrency/virtual/ThreadLocalNeverRemoved.java')
    local on25 = by_code(check(text, project(25), RULES), 'threadlocal-scoped-value')
    local on21 = by_code(check(text, project(21), RULES), 'threadlocal-scoped-value')

    assert.is_truthy(on25.message:find('final in Java 25', 1, true))
    assert.is_truthy(on21.message:find('preview', 1, true))
    assert.same({}, check(text, project(17), RULES))
    assert.same({}, check(never_removed, project(25), RULES))
  end)
end)
