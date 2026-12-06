-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local fixture = require('spec.support.fixture')

local check, compiles = support.check, support.compiles

describe('Math.clamp', function()
  local text = fixture.text('modern/clamp/Clamped.java')

  it('is not offered below Java 21', function()
    assert.same({}, check('clamp', text, 17))
  end)

  it('is not offered for bounds in the wrong order, mixed types, variables or calls', function()
    assert.same({}, check('clamp', fixture.text('modern/clamp/NotClamped.java'), 21))
  end)

  it('warns that it throws when the low bound is above the high one', function()
    local problem = check('clamp', text, 21)[1]

    assert.is_truthy(problem.message:find('throws', 1, true))
  end)

  it('keeps the fix out of the bulk fix unless both bounds are numbers it can compare', function()
    local problems = check('clamp', text, 21)

    assert.is_true(problems[1].fix.bulk)
    assert.is_true(problems[2].fix.bulk)
  end)

  it('rewrites both orders, the bounds either way round, and compiles on Java 21', function()
    local problems = check('clamp', text, 21)

    assert.equal(6, #problems)

    local edits = vim
      .iter(problems)
      :map(function(p)
        return p.fix.edits[1]
      end)
      :totable()
    local result = support.apply(text, edits)

    assert.is_truthy(result:find('Math.clamp(value, 0, 100);', 1, true))
    assert.is_truthy(result:find('Math.clamp(value, MIN_PERCENT, MAX_PERCENT);', 1, true))
    assert.is_truthy(result:find('Math.clamp(elapsed, 0L, 500L);', 1, true))
    assert.is_truthy(result:find('Math.clamp(share, 0.0, 1.0);', 1, true))
    assert.is_truthy(result:find('Math.clamp(offset + base, -100, 100);', 1, true))
    assert.is_nil(result:find('Math.max', 1, true))
    compiles(result, 21)
  end)
end)
