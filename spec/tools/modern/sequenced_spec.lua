-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local fixture = require('spec.support.fixture')

local check, compiles = support.check, support.compiles

describe('sequenced collections', function()
  local text = fixture.text('modern/sequenced/ListEnds.java')

  it('is not offered below Java 21', function()
    assert.same({}, check('sequenced', text, 17))
    assert.same({}, check('sequenced', text, 20, { preview = true }))
  end)

  it('is not offered for a set, a collection, a map or a receiver that is not a plain name', function()
    assert.same({}, check('sequenced', fixture.text('modern/sequenced/NotLists.java'), 21))
  end)

  it('leaves remove(0) alone on a list of Integer, where it reads like removing the value', function()
    local problems = check('sequenced', fixture.text('modern/sequenced/IntegerList.java'), 21)

    assert.equal(1, #problems)
    assert.is_truthy(problems[1].fix.edits[1].text:find('getFirst', 1, true))
  end)

  it('says what changes on an empty list, and stays out of the bulk fix', function()
    local problem = check('sequenced', text, 21)[1]

    assert.is_truthy(problem.message:find('NoSuchElementException', 1, true))
    assert.is_truthy(problem.message:find('IndexOutOfBoundsException', 1, true))
    assert.is_false(problem.fix.bulk)
  end)

  it('names the first and last element and compiles on Java 21', function()
    local problems = check('sequenced', text, 21)

    assert.equal(4, #problems)
    assert.same({ 'modern.sequenced' }, vim.fn.uniq(support.codes(problems)))

    local edits = vim
      .iter(problems)
      :map(function(p)
        return p.fix.edits[1]
      end)
      :totable()
    local result = support.apply(text, edits)

    assert.is_truthy(result:find('return names.getFirst();', 1, true))
    assert.is_truthy(result:find('return names.getLast();', 1, true))
    assert.is_truthy(result:find('return names.removeLast();', 1, true))
    assert.is_truthy(result:find('return names.removeFirst();', 1, true))
    compiles(result, 21)
  end)
end)
