local endpoints = require('java-tools.tools.spring.cloud.endpoints')
local fixture = require('spec.support.fixture')
local routes = require('java-tools.tools.spring.cloud.gateway.routes')
local workspace = require('java-tools.tools.spring.cloud.workspace')
local yaml = require('java-tools.tools.spring.cloud.yaml')

describe('cloud path matching', function()
  it('does not match a different literal segment', function()
    assert.is_false(endpoints.path_matches('/orders/{id}/items', '/orders/{id}/lines'))
  end)

  it('does not match a shorter or longer path', function()
    assert.is_false(endpoints.path_matches('/orders', '/orders/{id}'))
    assert.is_false(endpoints.path_matches('/orders/1/x', '/orders/{id}'))
  end)

  it('matches path variables of any name and pattern, and ** for the rest', function()
    assert.is_true(endpoints.path_matches('/orders/{orderId}', '/orders/{id:\\d+}'))
    assert.is_true(endpoints.path_matches('/orders/', '/orders'))
    assert.is_true(endpoints.path_matches('/orders/1/items/2', '/orders/**'))
  end)

  it('joins base and sub paths with one slash', function()
    assert.equal('/api/orders', endpoints.join('/api/', 'orders'))
    assert.equal('/', endpoints.join(nil, nil))
  end)
end)

describe('cloud workspace service lookup', function()
  local ws = {
    services = {
      { name = 'orders-service', dir = '/w/orders', port = 8081 },
      { name = 'inventory', dir = '/w/inventory', port = 8082 },
    },
  }

  it('finds nothing for an external host or an empty name', function()
    assert.is_nil(workspace.find(ws, 'https://api.stripe.com/v1'))
    assert.is_nil(workspace.find(ws, ''))
    assert.is_nil(workspace.find(ws, nil))
    assert.is_nil(workspace.find(ws, 'http://localhost:9999'))
  end)

  it('finds a service by lb:// URL, plain URL, folder or name without -service', function()
    assert.equal('orders-service', workspace.find(ws, 'lb://orders-service').name)
    assert.equal('orders-service', workspace.find(ws, 'http://orders:8081/api').name)
    assert.equal('inventory', workspace.find(ws, 'INVENTORY').name)
    assert.equal('inventory', workspace.find(ws, 'http://localhost:8082/stock').name)
  end)
end)

describe('cloud config walking', function()
  it('skips comments and keeps going after a document separator', function()
    local lines = yaml.walk_yaml(fixture.lines('spring/cloud/commented.yml'))

    assert.same(
      { 'a', 'b' },
      vim.tbl_map(function(l)
        return l.key
      end, lines)
    )
  end)

  it('gives list items their index, with values and columns', function()
    local lines = yaml.walk_yaml(fixture.lines('spring/cloud/routes.yml'))

    local by_key = {}

    for _, l in ipairs(lines) do
      by_key[l.key] = l
    end

    assert.equal('orders', by_key['spring.cloud.gateway.routes[0].id'].value)
    assert.equal('lb://orders', by_key['spring.cloud.gateway.routes[0].uri'].value)
    assert.equal('Method=GET', by_key['spring.cloud.gateway.routes[0].predicates[1]'].value)
    assert.equal(14, by_key['spring.cloud.gateway.routes[0].predicates[0]'].value_col)
  end)
end)

describe('gateway routes', function()
  it('ignores keys outside a route', function()
    assert.is_nil(routes.route_field('spring.cloud.gateway.discovery.locator.enabled'))
    assert.is_nil(routes.route_field('server.port'))
  end)

  it('cannot follow a route that rewrites its path', function()
    local r = {
      predicates = { { value = 'Path=/api/orders/**' } },
      filters = { { value = 'RewritePath=/api/(?<s>.*), /${s}' } },
    }

    assert.is_nil(routes.forwarded_paths(r))
  end)

  it('applies StripPrefix and PrefixPath to the Path predicates', function()
    local r = {
      predicates = { { value = 'Path=/api/orders/**,/api/carts/{id}' } },
      filters = { { value = 'StripPrefix=1' }, { value = 'PrefixPath=/v1' } },
    }

    assert.same({ '/v1/orders/**', '/v1/carts/{id}' }, routes.forwarded_paths(r))
  end)

  it('reads the long form with name and args', function()
    local lines = yaml.walk_yaml(fixture.lines('spring/cloud/long-form-route.yml'))

    local r = routes.routes(lines)[1]
    assert.equal('carts', r.id)
    assert.equal('Path=/carts/**', r.predicates[1].value)
  end)
end)
