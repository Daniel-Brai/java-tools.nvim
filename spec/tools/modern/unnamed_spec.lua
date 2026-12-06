-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local fixture = require('spec.support.fixture')

local check, compiles = support.check, support.compiles

describe('unnamed variables', function()
  local text = fixture.text('modern/unnamed/Unused.java')

  it('is not offered below Java 21, or on Java 21 unless the build enables preview', function()
    assert.same({}, check('unnamed', text, 17))
    assert.same({}, check('unnamed', text, 20, { preview = true }))
    assert.same({}, check('unnamed', text, 21))
  end)

  it('leaves used names, method parameters, switch cases and existing underscores alone', function()
    assert.same({}, check('unnamed', fixture.text('modern/unnamed/Used.java'), 22))
  end)

  it('is a preview on Java 21 when the build enables it', function()
    assert.equal(5, #check('unnamed', text, 21, { preview = true }))
  end)

  it('turns every unused catch and lambda parameter into an underscore and compiles on Java 22', function()
    local problems = check('unnamed', text, 22)

    assert.equal(5, #problems)

    local edits = vim
      .iter(problems)
      :map(function(p)
        return p.fix.edits[1]
      end)
      :totable()
    local result = support.apply(text, edits)

    assert.is_truthy(result:find('catch (NumberFormatException _) {', 1, true))
    assert.is_truthy(result:find('catch (IllegalStateException | IllegalArgumentException _) {', 1, true))
    assert.is_truthy(result:find('names.forEach(_ -> out.merge', 1, true))
    assert.is_truthy(result:find('out.forEach((_, value) -> System.out.println(value));', 1, true))
    assert.is_truthy(result:find('(String key, Integer _) -> key;', 1, true))
    compiles(result, 22)
  end)
end)
