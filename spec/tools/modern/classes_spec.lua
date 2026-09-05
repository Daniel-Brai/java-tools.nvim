-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local fixture = require('spec.support.fixture')

local check, fixed, compiles = support.check, support.fixed, support.compiles

local MONEY = fixture.text('modern/classes/Money.java')

---The data class with `replacement` for `plain` in it, to make one thing wrong at a time.
---@param plain string
---@param replacement string
---@return string
local function money_with(plain, replacement)
  local at = assert(MONEY:find(plain, 1, true), plain)

  return MONEY:sub(1, at - 1) .. replacement .. MONEY:sub(at + #plain)
end

---The data class with a member added before `doubled`.
---@param member string
---@return string
local function money_plus(member)
  return money_with('    long doubled() {', '    ' .. member .. '\n\n    long doubled() {')
end

describe('records', function()
  it('is not offered below Java 16, or for a class anything can extend', function()
    assert.same({}, check('records', MONEY, 15))
    assert.same({}, check('records', money_with('final class', 'class'), 17))
  end)

  it('is not offered for a class with mutable state', function()
    assert.same({}, check('records', money_with('private final long amount', 'private long amount'), 17))
    local add = money_plus(fixture.text('modern/classes/snippets/AddAmount.txt'))
    local set = money_plus(fixture.text('modern/classes/snippets/SetAmount.txt'))

    assert.same({}, check('records', add, 17))
    assert.same({}, check('records', set, 17))
  end)

  it('is not offered for a class that extends something, or has other state or code a record cannot hold', function()
    assert.same({}, check('records', money_with('final class Money', 'final class Money extends Object'), 17))
    assert.same({}, check('records', money_plus('int cache = 1;'), 17))
    assert.same({}, check('records', money_plus('{ System.out.println(); }'), 17))
    assert.same({}, check('records', money_plus('class Inner {}'), 17))
  end)

  it('is not offered for a constructor that does more than assign, or an equals that skips a field', function()
    local check_amount = fixture.text('modern/classes/snippets/ValidateAmount.txt')
    local validated = money_with('this.currency = currency;', check_amount)
    local both = 'return amount == money.amount && currency.equals(money.currency);'
    local partial = money_with(both, 'return amount == money.amount;')

    assert.same({}, check('records', validated, 17))
    assert.same({}, check('records', partial, 17))
  end)

  it('is not offered for JPA entities and embeddables, which cannot be records', function()
    for _, annotation in ipairs { '@Entity', '@Embeddable', '@jakarta.persistence.Entity' } do
      assert.same({}, check('records', money_with('final class', annotation .. '\nfinal class'), 17))
    end
  end)

  it('is not offered for Spring beans or fields that are injected', function()
    local field = fixture.text('modern/classes/snippets/InjectedAmount.txt')
    local injected = money_with('private final long amount;', field)

    assert.same({}, check('records', money_with('final class', '@Component\nfinal class'), 17))
    assert.same({}, check('records', injected, 17))
  end)

  it('is not offered for a constructor less visible than the class, or a nested inner class', function()
    local private_ctor = money_with('    Money(long', '    private Money(long')
    private_ctor = private_ctor:gsub('final class', 'public final class')
    local nested = fixture.text('modern/classes/NestedMoney.java')

    assert.same({}, check('records', private_ctor, 17))
    assert.same({}, check('records', nested, 17))
  end)

  it('turns a hand-written class into a record that compiles on 17', function()
    local text = fixed('records', MONEY, 17)

    assert.is_truthy(text:find('record Money(long amount, String currency) {', 1, true))
    assert.is_truthy(text:find('long doubled() {', 1, true))
    assert.is_nil(text:find('private final', 1, true))
    assert.is_nil(text:find('hashCode', 1, true))
    assert.is_nil(text:find('equals', 1, true))
    compiles(text, 17)
  end)

  it('is not part of the whole-file fix', function()
    assert.is_false(check('records', MONEY, 17)[1].fix.bulk)
  end)

  it('turns Lombok @Value into a record and drops its import', function()
    local text = fixture.text('modern/classes/LombokPerson.java')

    local result = fixed('records', text, 17)

    assert.is_truthy(result:find('record Person(String name, int age) {', 1, true))
    assert.is_nil(result:find('lombok', 1, true))
    assert.is_nil(result:find('@Value', 1, true))
    compiles(result, 17)
  end)

  it('is not offered for @Value when the file calls its getters', function()
    local text = fixture.text('modern/classes/LombokPersonGetters.java')

    assert.same({}, check('records', text, 17))
  end)
end)

describe('text blocks', function()
  local sql = fixture.text('modern/classes/SqlConcat.java')

  it('is not offered below Java 15, or for two lines', function()
    local two = fixture.text('modern/classes/SqlConcatTwoLines.java')

    assert.same({}, check('textblock', sql, 14))
    assert.same({}, check('textblock', two, 17))
  end)

  it('is not offered when a line is missing its \\n, or a variable is mixed in', function()
    local missing = fixture.text('modern/classes/SqlConcatMissingNewline.java')
    local mixed = fixture.text('modern/classes/SqlConcatVariable.java')

    assert.same({}, check('textblock', missing, 17))
    assert.same({}, check('textblock', mixed, 17))
  end)

  it('is not offered when the chain goes on with another operand, or has a comment', function()
    local longer = fixture.text('modern/classes/SqlConcatLonger.java')
    local commented = fixture.text('modern/classes/SqlConcatCommented.java')
    local call = fixture.text('modern/classes/SqlConcatCall.java')

    assert.same({}, check('textblock', longer, 17))
    assert.same({}, check('textblock', commented, 17))
    assert.same({}, check('textblock', call, 17))
  end)

  it('keeps the value of the string exactly', function()
    local result = fixed('textblock', sql, 17)

    assert.is_truthy(result:find('"""\n', 1, true))
    assert.equal(support.run(sql, 17), support.run(result, 17))
  end)

  it('keeps trailing spaces, tabs, escapes and a last line without a newline', function()
    local text = fixture.text('modern/classes/TextBlockEscapes.java')

    local result = fixed('textblock', text, 17)

    assert.equal(support.run(text, 17), support.run(result, 17))
  end)

  it('keeps three quotes in a row escaped', function()
    local text = fixture.text('modern/classes/TextBlockQuotes.java')

    local result = fixed('textblock', text, 17)

    assert.equal(support.run(text, 17), support.run(result, 17))
  end)
end)

describe('var', function()
  local body = fixture.text('modern/classes/VarCandidates.java')

  it('is off unless the config turns it on', function()
    assert.same({}, check('var', body, 17))
    assert.equal(7, #check('var', body, 17, { var = true }))
  end)

  it('is not offered below Java 10', function()
    assert.same({}, check('var', body, 9, { var = true }))
  end)

  it('is not offered when the right side does not say the type', function()
    local text = fixture.text('modern/classes/VarUnclear.java')

    assert.same({}, check('var', text, 17, { var = true }))
  end)

  it('turns the obvious ones into var and compiles', function()
    local problems = check('var', body, 17, { var = true })
    local edits = {}

    for _, p in ipairs(problems) do
      vim.list_extend(edits, p.fix.edits)
    end

    local text = support.apply(body, edits)

    assert.is_truthy(text:find('var customer = new Customer();', 1, true))
    assert.is_truthy(text:find('var cast = (Customer) source;', 1, true))
    assert.is_truthy(text:find('for (var i = 0;', 1, true))
    assert.is_truthy(text:find('var total = 1L;', 1, true))
    compiles(text, 17)
  end)
end)
