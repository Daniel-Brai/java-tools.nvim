local support = require('spec.support.aop')

local case, has = support.case, support.has
local fixture = require('spec.support.fixture')
local problems, project = support.problems, support.project

describe('aop diagnostics', function()
  ---Problems of the aspect in a fixture case.
  local function run(name)
    local root, at = project(case(name))

    return problems(at('LoggingAspect.java')), root, at
  end

  local function with_code(found, code)
    return vim.tbl_filter(function(p)
      return p.code == code
    end, found)
  end

  it('reports a syntax error where it is', function()
    local _, at = project(case('diagnostics-syntax'))
    local err = with_code(problems(at('LoggingAspect.java')), 'aop.syntax')[1]

    assert.truthy(err)
    assert.equal(vim.diagnostic.severity.ERROR, err.severity)
    assert.truthy(err.message:find('never closed', 1, true))
  end)

  it('flags a named pointcut that does not exist', function()
    local _, at = project(case('diagnostics-missing-pointcut'))
    local found = problems(at('LoggingAspect.java'))

    assert.is_true(has(found, 'No @Pointcut method missing() in LoggingAspect'))
  end)

  it('warns when a pointcut matches nothing, but only when it could see every part', function()
    local nothing = with_code(run('diagnostics-matches-nothing'), 'aop.matches-nothing')

    assert.equal(1, #nothing)
    assert.truthy(nothing[1].message:find('matches no method', 1, true))
  end)

  it('warns about advice proxies cannot intercept', function()
    local found = run('diagnostics-proxy-limits')

    assert.is_true(has(found, 'Sealed is final'))
    assert.is_true(has(found, 'hidden() is private, util() is static'))
  end)

  it('catches a call that skips the proxy', function()
    local _, at = project(case('diagnostics-self-invocation'))
    local calls = with_code(problems(at('Checkout.java')), 'aop.self-invocation')

    assert.equal(2, #calls)
    assert.truthy(calls[1].message:find("skips the proxy, so the advice doesn't run", 1, true))
    assert.truthy(calls[1].message:find('LoggingAspect.logBeforePay', 1, true))
  end)

  it('flags an aspect that is not a bean, and offers @Component', function()
    local _, at = project(case('plain-aspect'))
    local p = with_code(problems(at('Plain.java')), 'aop.aspect-not-bean')[1]

    assert.truthy(p)
    assert.equal('Add @Component to Plain', p.fix.title)
    assert.equal('@Component\n', p.fix.edits[1].text)
  end)

  it('checks how @Around uses proceed()', function()
    local codes = {}

    for _, p in ipairs(run('diagnostics-around')) do
      codes[p.code] = (codes[p.code] or 0) + 1
    end

    assert.equal(1, codes['aop.around-no-proceed'])
    assert.equal(1, codes['aop.around-return'])
  end)

  it('wants a parameter for returning and throwing, and adds it', function()
    local found, _, at = run('diagnostics-binding')
    local bound = with_code(found, 'aop.binding-param')

    assert.equal(2, #bound)
    assert.equal(', Object result', bound[1].fix.edits[1].text)
    assert.equal('Throwable ex', bound[2].fix.edits[1].text)

    local text = table.concat(vim.fn.readfile(at('LoggingAspect.java')), '\n')
    local edit = bound[1].fix.edits[1]
    local fixed = text:sub(1, edit.s - 1) .. edit.text .. text:sub(edit.e)
    assert.equal(fixture.text('spring/aop/cases/diagnostics-binding/LoggingAspect.java.expected'), fixed)
  end)

  it('follows javax or jakarta from the project', function()
    local javax = case('diagnostics-javax')
    local _, current = project(javax)
    assert.is_true(has(problems(current('LoggingAspect.java')), 'jakarta.transaction.Transactional'))

    local _, at = project(javax, '2.7.0')
    assert.is_false(has(problems(at('LoggingAspect.java')), 'jakarta.transaction'))
  end)
end)
