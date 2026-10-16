local fixture = require('spec.support.fixture')
local support = require('spec.support.concurrency')

local by_code = support.by_code
local check = support.check
local fixed = support.fixed
local project = support.project

describe('the removed structured concurrency API', function()
  local old = fixture.text('concurrency/structured/ShutdownOnFailure.java')

  it('reports ShutdownOnFailure on Java 25 and fixes it to open()', function()
    local root = project(25)
    local result = fixed(old, root, 'structured-removed-api')

    assert.is_truthy(result:find('try (var scope = StructuredTaskScope.open()) {', 1, true))
    assert.is_truthy(result:find('            scope.join();', 1, true))
    assert.is_nil(result:find('throwIfFailed', 1, true))
  end)

  it('turns ShutdownOnSuccess into a joiner with its type', function()
    local text = fixture.text('concurrency/structured/ShutdownOnSuccess.java')
    local result = fixed(text, project(25), 'structured-removed-api')

    assert.is_truthy(
      result:find('StructuredTaskScope.open(StructuredTaskScope.Joiner.<String>anySuccessfulResultOrThrow())', 1, true)
    )
    assert.is_truthy(
      fixed(text, project(26), 'structured-removed-api'):find('Joiner.<String>anySuccessfulOrThrow()', 1, true)
    )
    assert.is_truthy(result:find('return scope.join();', 1, true))
  end)

  it('offers no fix when ExecutionException is caught, since join() no longer throws it', function()
    local text = fixture.text('concurrency/structured/ShutdownOnFailureCatchesExecution.java')
    local p = by_code(check(text, project(25), { 'migrate' }), 'structured-removed-api')

    assert.is_not_nil(p)
    assert.is_nil(p.fix)
  end)

  it('offers no fix when the scope is passed on', function()
    local passed = fixture.text('concurrency/structured/ShutdownOnFailurePassedOn.java')

    assert.is_nil(by_code(check(passed, project(25), { 'migrate' }), 'structured-removed-api').fix)
  end)

  it('migrates on Java 27 when throwIfFailed() already threw the checked exception', function()
    assert.is_truthy(fixed(old, project(27), 'structured-removed-api'):find('StructuredTaskScope.open()', 1, true))

    local plain = fixture.text('concurrency/structured/ShutdownOnFailurePlainJoin.java')
    assert.is_nil(by_code(check(plain, project(27), { 'migrate' }), 'structured-removed-api').fix)
  end)

  it('says nothing on Java 24, where the API exists', function()
    assert.same({}, check(old, project(24), { 'migrate' }))
  end)

  it('reports open() and Joiner before Java 25', function()
    local text = fixture.text('concurrency/structured/OpenOnOldJava.java')
    assert.is_not_nil(by_code(check(text, project(24), { 'structured' }), 'structured-api-too-new'))
  end)

  it('reports FailedException on Java 27 and catches ExecutionException instead', function()
    local text = fixture.text('concurrency/structured/FailedException.java')
    local result = fixed(text, project(27), 'structured-failed-exception')

    assert.is_truthy(result:find('catch (ExecutionException e)', 1, true))
    assert.same({}, check(text, project(26), { 'migrate' }))
  end)
end)

describe('scope misuse', function()
  local on = support.PREVIEW_FLAGS

  it('reports a subtask read before join()', function()
    local text = fixture.text('concurrency/structured/ReadBeforeJoin.java')
    assert.is_not_nil(by_code(check(text, project(25, on)), 'structured-read-before-join'))
  end)

  it('reports a scope that never joins', function()
    local text = fixture.text('concurrency/structured/NeverJoins.java')
    assert.is_not_nil(by_code(check(text, project(25, on)), 'structured-no-join'))
  end)

  it('reports a scope outside try-with-resources', function()
    local text = fixture.text('concurrency/structured/ScopeOutsideTry.java')
    assert.is_not_nil(by_code(check(text, project(25, on)), 'structured-unclosed'))
  end)

  it('reports fork() on the scope from inside one of its subtasks', function()
    local text = fixture.text('concurrency/structured/ForkInSubtask.java')
    assert.is_not_nil(by_code(check(text, project(25, on)), 'structured-fork-in-subtask'))
  end)

  it('accepts joining first, and a scope that is closed in a finally', function()
    local good = fixture.text('concurrency/structured/JoinedFirst.java')
    local closed = fixture.text('concurrency/structured/ClosedInFinally.java')

    assert.same({}, check(good, project(25, on)))
    assert.same({}, check(closed, project(25, on)))
  end)
end)
