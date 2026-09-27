local fixture = require('spec.support.fixture')
local idx = require('java-tools.java.index')
local support = require('spec.support.aop')

local case, matched = support.case, support.matched
local problems, project = support.problems, support.project

describe('pointcut matching', function()
  it('applies execution, within, args and bean to the methods of beans', function()
    local root = project(case('matches-execution'))

    assert.same(
      { 'OrderService.audit', 'OrderService.cancel', 'OrderService.place' },
      matched(root, 'LoggingAspect', 'byBean')
    )
    assert.same({ 'OrderService.place' }, matched(root, 'LoggingAspect', 'byParams'))
    assert.same({ 'OrderService.cancel' }, matched(root, 'LoggingAspect', 'byArgs'))
    assert.same({ 'FlatPricing.price' }, matched(root, 'LoggingAspect', 'bySubtype'))
    assert.same({}, matched(root, 'LoggingAspect', 'notABean'))
  end)

  it('reads annotated type patterns in within, the way JHipster writes its logging aspect', function()
    local root, at = project(case('matches-stereotypes'))

    assert.same({}, problems(at('LoggingAspect.java')))

    -- Without imports in the sample, @Service can only be a possible match.
    local hits = matched(root, 'LoggingAspect', 'onCancel')
    assert.equal(1, #hits)
    assert.truthy(hits[1]:match('^OrderService%.cancel'))
  end)

  it('follows named pointcuts and annotation bindings', function()
    local root = project(case('matches-named'))

    assert.same({ 'OrderService.ship' }, matched(root, 'LoggingAspect', 'bound'))
    assert.same({ 'OrderService.cancel' }, matched(root, 'LoggingAspect', 'unbound'))
  end)

  it('reaches beans from @Bean methods and @Import, not only components', function()
    local root = project(case('matches-beans'))

    local names = matched(root, 'LoggingAspect', 'viaBean')
    assert.is_true(vim.list_contains(names, 'Mailer.send'))
    assert.is_true(vim.list_contains(names, 'Lonely.wake'))
    assert.is_false(vim.list_contains(names, 'Stray.wake'))
  end)

  it('sees a method added to a bean after the pointcut was first matched', function()
    local root, at = project(case('matches-new-method'))
    assert.same({}, matched(root, 'LoggingAspect', 'viaNew'))

    local path = at('OrderService.java')
    local text = fixture.text('spring/aop/cases/matches-new-method/OrderService.java.updated')
    vim.fn.writefile(vim.split(text, '\n'), path)
    idx.update(path)

    assert.same({ 'OrderService.refund' }, matched(root, 'LoggingAspect', 'viaNew'))
  end)

  it('keeps types it cannot see as unknown, not as a miss', function()
    local root = project(case('matches-unknown'))

    assert.same({ 'Report.run?' }, matched(root, 'LoggingAspect', 'viaLibrary'))
    assert.same({}, matched(root, 'LoggingAspect', 'viaProject'))

    local _, result = matched(root, 'LoggingAspect', 'elsewhere')
    assert.is_true(result.foreign)
  end)
end)
