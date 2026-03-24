-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local impl = require('java-tools.tools.refactor.impl')

describe('refactor: change signature buffer', function()
  local sig = {
    methodIdentifier = 'm',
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
    local out = impl.parse_signature({
      'Access: protected',
      'Name: computeArea',
      'Return: long',
      'Parameters:',
      '- 1: String unit',
      '- 0: int scale',
      '- boolean exact false',
      'Exceptions:',
      '- IOException',
      '- java.sql.SQLException',
      '',
      '# comment',
    }, sig)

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
    local out = impl.parse_signature({ 'Parameters:', '- 0: Map<String, List<Integer>> data' }, {
      methodName = 'f',
      returnType = 'void',
      modifier = 'public',
      parameters = { {} },
    })
    assert.equal('Map<String, List<Integer>>', out.parameters[1].type)
    assert.equal('data', out.parameters[1].name)
  end)
end)
