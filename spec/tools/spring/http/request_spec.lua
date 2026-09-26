local request = require('java-tools.tools.spring.http.request')
local support = require('spec.support.stub')
local stub = support.stub

describe('http requests for controller methods', function()
  local project = require('java-tools.core.project')
  local index = require('java-tools.java.index')

  local mapping = {
    verb = 'POST',
    path = '/orders/{id:\\d+}',
    type = { name = 'OrderController' },
    method = {
      name = 'update',
      row = 3,
      params = {
        { name = 'body', type = 'OrderDto', annotations = { { name = 'RequestBody' } } },
      },
    },
  }

  local restore = {}

  local function setup(uses)
    local types = {
      OrderDto = {
        {
          type = {
            fields = {
              { name = 'total', type = 'BigDecimal', modifiers = {} },
              { name = 'paid', type = 'boolean', modifiers = {} },
              { name = 'lines', type = 'List<String>', modifiers = {} },
              { name = 'note', type = 'String', modifiers = {} },
              { name = 'VERSION', type = 'int', modifiers = { static = true } },
            },
          },
        },
      },
    }

    restore[#restore + 1] = stub(project, {
      get = function()
        return { uses = uses }
      end,
    })
    restore[#restore + 1] = stub(index, {
      model = function()
        return { types = types, mappings = { mapping } }
      end,
    })
    restore[#restore + 1] = stub(require('java-tools.tools.flyway.schema'), {
      app_property = function()
        return nil
      end,
    })
  end

  after_each(function()
    for _, fn in ipairs(restore) do
      fn()
    end

    restore = {}
  end)

  it('turns path variables into {{variables}} and builds a body from the fields', function()
    setup {}
    local req = request.of('/p', mapping)

    assert.equal('OrderController_update', req.name)
    assert.equal('POST', req.verb)
    assert.equal('{{host}}/orders/{{id}}', req.url)
    assert.same({ { 'Content-Type', 'application/json' } }, req.headers)
    assert.same({ '{', '  "total": 0,', '  "paid": false,', '  "lines": [],', '  "note": ""', '}' }, req.body)
  end)

  it('sends a bearer token and asks for it in the environment when the project is secured', function()
    setup { security = true }
    local req = request.of('/p', mapping)

    assert.same({ 'Authorization', 'Bearer {{token}}' }, req.headers[1])
    assert.equal('', request.vars('/p').token)
  end)

  it('has no token variable in a project without Spring Security', function()
    setup {}
    assert.is_nil(request.vars('/p').token)
  end)

  it('finds the mapping of the method on a row', function()
    setup {}
    assert.equal(mapping, request.mapping_at('/p', mapping.path_file, 3))
    assert.is_nil(request.mapping_at('/p', mapping.path_file, 4))
  end)
end)
