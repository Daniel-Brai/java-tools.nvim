-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local fixture = require('spec.support.fixture')
local impl = require('java-tools.tools.refactor.impl')

describe('refactor: change signature buffer', function()
  local sig = {
    methodIdentifier = 'area-handle',
    modifier = 'public',
    methodName = 'area',
    returnType = 'int',
    parameters = {
      { originalIndex = 0, type = 'int', name = 'scale' },
      { originalIndex = 1, type = 'String', name = 'unit' },
    },
    exceptions = { { type = 'IOException', typeHandleIdentifier = 'h1' } },
  }

  it('reads renames, reordering, new parameters and exceptions back', function()
    local out = impl.parse_signature(fixture.lines('refactor/signature.buffer'), sig)

    assert.equal('protected', out.access)
    assert.equal('computeArea', out.name)
    assert.equal('long', out.return_type)
    assert.same({
      { originalIndex = 1, type = 'String', name = 'unit' },
      { originalIndex = 0, type = 'int', name = 'scale' },
      { originalIndex = 2, type = 'boolean', name = 'exact', defaultValue = 'false' },
    }, out.parameters)
    assert.same({
      { type = 'IOException', typeHandleIdentifier = 'h1' },
      { type = 'java.sql.SQLException' },
    }, out.exceptions)
  end)

  it('keeps generic parameter types whole', function()
    local out = impl.parse_signature(fixture.lines('refactor/generic-parameter.buffer'), {
      methodName = 'update',
      returnType = 'void',
      modifier = 'public',
      parameters = { {} },
    })
    assert.equal('Map<String, List<Integer>>', out.parameters[1].type)
    assert.equal('data', out.parameters[1].name)
  end)
end)

describe('safe delete', function()
  local safe = require('java-tools.tools.refactor.safe_delete')

  local function range(l1, c1, l2, c2)
    return { start = { line = l1, character = c1 }, ['end'] = { line = l2, character = c2 } }
  end

  it('finds no symbol away from any declaration name', function()
    local symbols = {
      { name = 'Order', kind = 5, range = range(0, 0, 9, 1), selectionRange = range(0, 13, 0, 18), children = {} },
    }
    assert.is_nil(safe.symbol_at(symbols, { line = 5, character = 2 }))
  end)

  it('finds the innermost symbol and whether it is top-level', function()
    local m = { name = 'total', kind = 6, range = range(2, 2, 4, 3), selectionRange = range(2, 9, 2, 14) }
    local symbols = {
      { name = 'Order', kind = 5, range = range(0, 0, 9, 1), selectionRange = range(0, 13, 0, 18), children = { m } },
    }

    local s, top = safe.symbol_at(symbols, { line = 2, character = 10 })
    assert.equal('total', s.name)
    assert.is_false(top)

    s, top = safe.symbol_at(symbols, { line = 0, character = 13 })
    assert.equal('Order', s.name)
    assert.is_true(top)
  end)

  it('does not count a member using itself, like recursion', function()
    local uri = 'file:///Order.java'
    local refs = {
      { uri = uri, range = range(3, 10, 3, 15) },
      { uri = uri, range = range(7, 4, 7, 9) },
      { uri = 'file:///Invoice.java', range = range(1, 0, 1, 5) },
    }

    assert.equal(2, #safe.outside(refs, uri, range(2, 2, 4, 3)))
  end)

  it('takes javadoc, annotations and one blank line with the member', function()
    local lines = fixture.lines('refactor/MemberWithDocs.java')

    local first, last = safe.lines_of(lines, range(5, 4, 6, 5))
    assert.same({ 3, 7 }, { first, last })
  end)
end)
