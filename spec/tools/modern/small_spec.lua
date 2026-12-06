-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local fixture = require('spec.support.fixture')

local check, compiles = support.check, support.compiles

---Applies the fixes of every problem, which must not overlap.
---@param text string
---@param problems table[]
---@return string
local function apply_all(text, problems)
  local edits = {}

  for _, p in ipairs(problems) do
    vim.list_extend(edits, p.fix.edits)
  end

  return support.apply(text, edits)
end

describe('String.isBlank', function()
  local text = fixture.text('modern/small/BlankChecks.java')

  it('is not offered below Java 11', function()
    assert.same({}, check('small', text, 10))
  end)

  it('is not offered when the receiver is not known to be a String', function()
    local other = fixture.text('modern/small/NotAString.java')

    assert.same({}, check('small', other, 17))
  end)

  it('replaces all three forms and compiles', function()
    local problems = check('small', text, 17)

    assert.equal(3, #problems)

    local result = apply_all(text, problems)

    assert.is_truthy(result:find('return text.isBlank();', 1, true))
    assert.is_truthy(result:find('return !text.isBlank();', 1, true))
    compiles(result, 17)
  end)
end)

describe('Optional.isEmpty', function()
  local text = fixture.text('modern/small/OptionalNegated.java')

  it('is not offered below Java 11, or for another type with isPresent', function()
    local other = fixture.text('modern/small/OptionalNegatedOtherType.java')

    assert.same({}, check('small', text, 10))
    assert.same({}, check('small', other, 17))
  end)

  it('replaces the negated test and compiles', function()
    local result = apply_all(text, check('small', text, 17))

    assert.is_truthy(result:find('return nickname.isEmpty();', 1, true))
    compiles(result, 17)
  end)
end)

describe('Stream.toList', function()
  local text = fixture.text('modern/small/StreamToList.java')

  local mutated = fixture.text('modern/small/StreamToListMutated.java')

  it('is not offered when the list may be changed, passed on or returned', function()
    assert.same({}, check('small', mutated, 17))
  end)

  it('is not offered below Java 16, or in a file that uses Reactor', function()
    assert.same({}, check('small', text, 15))
    assert.same({}, check('small', fixture.text('modern/small/StreamToListWithReactor.java'), 17))
  end)

  it('replaces a list that is only read and compiles', function()
    local problems = check('small', text, 17)

    assert.equal(2, #problems)

    local result = apply_all(text, problems)

    assert.is_truthy(result:find('.map(String::trim).toList().size();', 1, true))
    assert.is_nil(result:find('Collectors.toList()', 1, true))
    compiles(result, 17)
  end)
end)

describe('Locale.of', function()
  local text = fixture.text('modern/small/LocaleConstructors.java')

  it('is not offered below Java 19, or for another Locale class', function()
    assert.same({}, check('small', text, 17))
    assert.same({}, check('small', fixture.text('modern/small/LocaleOther.java'), 21))
  end)

  it('replaces the constructors of one, two and three arguments and compiles', function()
    local problems = check('small', text, 19)

    assert.equal(3, #problems)

    local result = apply_all(text, problems)

    assert.is_truthy(result:find('return Locale.of("en");', 1, true))
    assert.is_truthy(result:find('return Locale.of("en", "US");', 1, true))
    assert.is_truthy(result:find('return Locale.of("en", "US", "POSIX");', 1, true))
    compiles(result, 19)
  end)
end)

describe('collection factories', function()
  local text = fixture.text('modern/small/Factories.java')

  it('is not offered below Java 9', function()
    assert.same({}, check('literals', text, 8))
  end)

  it('is not offered when an element could be null or is not a literal', function()
    local other = text:gsub('"red", "green"', 'color, "green"'):gsub('singletonList%("large"%)', 'singletonList(null)')

    assert.equal(1, #check('literals', other, 17))
  end)

  it('replaces the wrappers, and imports List and Map only when missing', function()
    local problems = check('literals', text, 17)

    assert.equal(3, #problems)

    local result = apply_all(text, problems)

    assert.is_truthy(result:find('List.of("red", "green");', 1, true))
    assert.is_truthy(result:find('Map.of("max", 1);', 1, true))
    assert.is_nil(problems[1].fix.edits[2])
    compiles(result, 17)

    local bare = fixture.text('modern/small/FactoriesBare.java')
    local fix = check('literals', bare, 17)[1].fix

    assert.is_truthy(fix.edits[2].raw)
    assert.is_truthy(fix.edits[2].raw.newText:find('import java.util.List;', 1, true))
  end)
end)
