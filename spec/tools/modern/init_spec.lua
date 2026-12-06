-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local facts = require('java-tools.tools.modern.facts')
local fixture = require('spec.support.fixture')

local check, fixed, compiles = support.check, support.fixed, support.compiles

local CAST = fixture.text('modern/casts/Cast.java')

describe('what each Java release allows', function()
  it('needs the final release, or a preview with the build enabling it', function()
    assert.is_false(facts.supported('records', 15, false))
    assert.is_true(facts.supported('records', 16, false))
    assert.is_false(facts.supported('records', 15, false))
    assert.is_true(facts.supported('records', 15, true))
    assert.is_false(facts.supported('records', 13, true))
    assert.is_false(facts.supported('switch_patterns', 20, false))
    assert.is_true(facts.supported('switch_patterns', 20, true))
    assert.is_false(facts.supported('var', nil, true))
  end)

  it('copes with a feature that is only a preview', function()
    facts.FEATURES.only_preview = { preview = 21 }

    assert.is_false(facts.supported('only_preview', 21, false))
    assert.is_false(facts.supported('only_preview', 20, true))
    assert.is_true(facts.supported('only_preview', 21, true))
    assert.is_true(facts.supported('only_preview', 25, true))

    facts.FEATURES.only_preview = nil
  end)

  it('offers nothing when the project has no Java version', function()
    assert.same({}, check('instanceof', CAST, nil))
  end)

  it('offers nothing below the release that made a rule possible', function()
    assert.same({}, check('instanceof', CAST, 15))
    assert.equal(1, #check('instanceof', CAST, 16))
  end)

  it('offers a preview feature only when the build enables preview', function()
    assert.same({}, check('instanceof', CAST, 15))
    assert.equal(1, #check('instanceof', CAST, 15, { preview = true }))
    assert.same({}, check('instanceof', CAST, 13, { preview = true }))
  end)
end)

describe('pattern matching for instanceof', function()
  it('leaves a cast alone when the type has type arguments', function()
    local text = fixture.text('modern/casts/RawList.java')

    assert.same({}, check('instanceof', text, 17))
  end)

  it('leaves it alone when code runs between the test and the cast', function()
    local text = fixture.text('modern/casts/CastAfterStatement.java')

    assert.same({}, check('instanceof', text, 17))
  end)

  it('leaves it alone when the cast is of another type or another variable', function()
    local other_type = fixture.text('modern/casts/CastToOtherType.java')
    local other_var = fixture.text('modern/casts/CastOfOtherVariable.java')

    assert.same({}, check('instanceof', other_type, 17))
    assert.same({}, check('instanceof', other_var, 17))
  end)

  it('leaves it alone when the early return can fall through, or has an else', function()
    local falls = fixture.text('modern/casts/EarlyReturnFalls.java')

    assert.same({}, check('instanceof', falls, 17))
  end)

  it('turns the cast in an if into a pattern variable that compiles', function()
    local text = fixed('instanceof', CAST, 17)

    assert.is_truthy(text:find('if (value instanceof Customer customer) {', 1, true))
    assert.is_nil(text:find('(Customer) value', 1, true))
    compiles(text, 17)
  end)

  it('keeps final on the pattern variable', function()
    local text = fixed('instanceof', (CAST:gsub('Customer customer = ', 'final Customer customer = ')), 17)

    assert.is_truthy(text:find('value instanceof final Customer customer', 1, true))
    compiles(text, 17)
  end)

  it('handles the early return and keeps the variable in scope after it', function()
    local text = fixture.text('modern/casts/EarlyReturn.java')

    local problems = check('instanceof', text, 17)

    assert.equal(2, #problems)

    local first = support.apply(text, problems[1].fix.edits)

    assert.equal(fixture.text('modern/casts/EarlyReturn.expected'), first)
    compiles(first, 17)
    compiles(support.apply(first, check('instanceof', first, 17)[1].fix.edits), 17)
  end)

  it('rewrites the casts of an equals method', function()
    local text = fixture.text('modern/casts/Equals.java')

    local result = fixed('instanceof', text, 17)

    assert.is_truthy(result:find('return object instanceof Quantity other && other.amount == amount;', 1, true))
    compiles(result, 17)
  end)

  it('leaves a chain alone when it branches, or uses the cast outside the test', function()
    local either = fixture.text('modern/casts/EqualsBranching.java')

    assert.same({}, check('instanceof', either, 17))
  end)
end)

describe('switch expressions', function()
  local assign = fixture.text('modern/casts/SwitchAssign.java')

  it('is not offered without a default, or when a case does something else', function()
    local no_default = fixture.text('modern/casts/SwitchAssignNoDefault.java')
    local other = assign:gsub('label = "monday";', 'System.out.println(day);')
    local fall = fixture.text('modern/casts/SwitchAssignFallThrough.java')

    assert.same({}, check('switch', no_default, 17))
    assert.same({}, check('switch', other, 17))
    assert.same({}, check('switch', fall, 17))
  end)

  it('is not offered when the cases mix assignments and returns, or assign different variables', function()
    local mixed = fixture.text('modern/casts/SwitchAssignMixed.java')
    local names = assign:gsub('label = "monday";', 'name = "monday";')

    assert.same({}, check('switch', mixed, 17))
    assert.same({}, check('switch', names, 17))
  end)

  it('is not offered when a comment would be lost, or below Java 14', function()
    local commented = assign:gsub('case 2:', 'case 2: // a Monday')

    assert.same({}, check('switch', commented, 17))
    assert.same({}, check('switch', assign, 13))
    assert.equal(1, #check('switch', assign, 14))
  end)

  it('turns assignments into one expression that compiles', function()
    local text = fixed('switch', assign, 17)

    assert.is_truthy(text:find('label = switch (day) {', 1, true))
    assert.is_truthy(text:find('case 1, 7 -> "weekend";', 1, true))
    assert.is_truthy(text:find('default -> "other";', 1, true))
    assert.is_nil(text:find('break', 1, true))
    compiles(text, 17)
  end)

  it('turns returns, and a throwing default, into a returned expression', function()
    local text = fixture.text('modern/casts/SwitchReturn.java')

    local result = fixed('switch', text, 17)

    assert.is_truthy(result:find('return switch (kind) {', 1, true))
    assert.is_truthy(result:find('default -> throw new IllegalArgumentException(kind);', 1, true))
    compiles(result, 17)
  end)
end)
