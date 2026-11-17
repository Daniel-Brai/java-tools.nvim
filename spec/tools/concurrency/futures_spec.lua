local fixture = require('spec.support.fixture')
local support = require('spec.support.concurrency')

local BOOT = support.BOOT
local by_code = support.by_code
local check = support.check
local fixed = support.fixed
local project = support.project

describe('CompletableFuture', function()
  it('reports a dropped stage and adds exceptionally', function()
    local text = fixture.text('concurrency/futures/DroppedStage.java')
    local result = fixed(text, project(21), 'future-ignored')

    local added = 'thenAccept(value -> System.out.println(value))'
      .. '.exceptionally(ex -> { ex.printStackTrace(); return null; });'
    assert.is_truthy(result:find(added, 1, true))
  end)

  it('picks a name for the failure that the file does not use', function()
    local text = fixture.text('concurrency/futures/DroppedStageNameTaken.java')
    assert.is_truthy(fixed(text, project(21), 'future-ignored'):find('exceptionally(error ->', 1, true))
  end)

  it('leaves handled, assigned and returned stages', function()
    local text = fixture.text('concurrency/futures/StagesHandled.java')
    assert.same({}, check(text, project(21), { 'futures' }))
  end)

  it('reports join() on another future inside a callback, not on a future the chain waits for', function()
    local blocking = fixture.text('concurrency/futures/BlockingCallback.java')
    local waited = fixture.text('concurrency/futures/AwaitedCallback.java')

    assert.is_not_nil(by_code(check(blocking, project(21), { 'futures' }), 'future-blocking-callback'))
    assert.is_nil(by_code(check(waited, project(21), { 'futures' }), 'future-blocking-callback'))
  end)

  it('reports supplyAsync without an executor in Spring and runs it on the executor field', function()
    local text = fixture.text('concurrency/futures/SupplyAsyncInSpring.java')

    assert.is_truthy(
      fixed(text, project(21, BOOT), 'future-common-pool'):find('supplyAsync(() -> 1, executor);', 1, true)
    )
    assert.is_nil(by_code(check(text, project(21), { 'futures' }), 'future-common-pool'))
  end)
end)

describe('Spring @Async', function()
  local app = fixture.text('concurrency/async/SpringBootApplication.java')

  it('reports a private method and makes it public', function()
    local text = fixture.text('concurrency/async/AsyncPrivate.java')
    local result = fixed(text, project(21, BOOT), 'async-private')
    assert.is_truthy(result:find('public void send()', 1, true))
  end)

  it('reports a final method and removes final', function()
    local text = fixture.text('concurrency/async/AsyncFinal.java')
    local result = fixed(text, project(21, BOOT), 'async-final')
    assert.is_truthy(result:find('\n    void send()', 1, true))
  end)

  it('reports a call from its own class, not a call through another bean', function()
    local own = fixture.text('concurrency/async/AsyncSelfCall.java')
    local other = fixture.text('concurrency/async/AsyncOtherBean.java')

    assert.equal(2, #vim.tbl_filter(function(p)
      return p.code == 'async-self-invocation'
    end, check(own, project(21, BOOT), { 'spring' })))
    assert.is_nil(by_code(check(other, project(21, BOOT), { 'spring' }), 'async-self-invocation'))
  end)

  it('reports return types Spring rejects', function()
    local text = fixture.text('concurrency/async/AsyncReturnTypes.java')
    local found = vim.tbl_filter(function(p)
      return p.code == 'async-return-type'
    end, check(text, project(21, BOOT), { 'spring' }))

    assert.equal(1, #found)
    assert.equal(1, found[1].severity)
  end)

  it('offers virtual threads on Boot 3.2 with Java 21, and not on Java 17', function()
    local on21 = by_code(check(app, project(21, BOOT), { 'spring' }), 'spring-virtual-threads')

    assert.equal(4, on21.severity)
    assert.is_nil(by_code(check(app, project(17, BOOT), { 'spring' }), 'spring-virtual-threads'))
  end)

  it('stops offering it once the property is set, and writes it into application.properties', function()
    local root = project(21, BOOT)
    vim.fn.writefile({ 'server.port=8080' }, root .. '/src/main/resources/application.properties')

    local p = by_code(check(app, root, { 'spring' }), 'spring-virtual-threads')
    assert.equal('spring.threads.virtual.enabled=true\n', p.fix.edits[1].text)

    vim.fn.writefile({ 'spring.threads.virtual.enabled=true' }, root .. '/src/main/resources/application.properties')
    require('java-tools.core.watch').invalidate()
    assert.is_nil(by_code(check(app, root, { 'spring' }), 'spring-virtual-threads'))
  end)
end)

describe('blocking calls in Reactor chains', function()
  it('chains with flatMap instead of block() in map', function()
    local text = fixture.text('concurrency/reactor/ReactorBlockInMap.java')
    local result = fixed(text, project(21), 'reactor-blocking')

    assert.is_truthy(result:find('ids.flatMap(id -> load(id));', 1, true))
  end)

  it('moves a blocking fromCallable to boundedElastic', function()
    local text = fixture.text('concurrency/reactor/ReactorBlockingFromCallable.java')
    local result = fixed(text, project(21), 'reactor-blocking')

    assert.is_truthy(result:find('}).subscribeOn(Schedulers.boundedElastic());', 1, true))
  end)

  it('wraps a blocking template call in fromCallable', function()
    local text = fixture.text('concurrency/reactor/ReactorBlockingTemplate.java')
    local result = fixed(text, project(21), 'reactor-blocking')

    local wrapped = 'ids.concatMap(id -> Mono.fromCallable(() -> jdbc.queryForObject(id))'
      .. '.subscribeOn(Schedulers.boundedElastic()));'
    assert.is_truthy(result:find(wrapped, 1, true))
  end)

  it('leaves work that is already moved off the event loop', function()
    local text = fixture.text('concurrency/reactor/ReactorOffEventLoop.java')
    assert.same({}, check(text, project(21), { 'reactor' }))
  end)
end)
