local fixture = require('spec.support.fixture')
local idx = require('java-tools.java.index')
local provider = require('java-tools.tools.spring.cloud.provider')
local server = require('java-tools.core.server')
local workspace = require('java-tools.tools.spring.cloud.workspace')

local SERVICES = { 'orders', 'inventory', 'gateway' }

---Copies the services of spec/fixtures/spring/cloud/shop side by side under one folder.
---@return string parent
local function shop()
  local parent = fixture.project('spring/cloud/shop')

  workspace.clear()

  for _, name in ipairs(SERVICES) do
    idx.wait(parent .. '/' .. name, 10000)
  end

  return parent
end

---A server context for `path` with the cursor on the first `needle`, `offset` bytes in.
---@param path string
---@param needle? string
---@param offset? integer
---@return java-tools.server.Ctx
local function ctx_at(path, needle, offset)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = path:match('%.java$') and 'java' or 'yaml'
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local row, col = 0, 0

  if needle then
    for i, l in ipairs(lines) do
      local s = l:find(needle, 1, true)

      if s then
        row, col = i - 1, s - 1 + (offset or 0)
        break
      end
    end
  end

  return server.ctx(vim.uri_from_fname(path), { line = row, character = col }) --[[@as java-tools.server.Ctx]]
end

---@param list lsp.Diagnostic[]|nil
---@param text string
---@return lsp.Diagnostic|nil
local function with_message(list, text)
  for _, d in ipairs(list or {}) do
    if d.message:find(text, 1, true) then
      return d
    end
  end
end

---@param items lsp.CompletionItem[]|nil
---@return string[]
local function labels(items)
  return vim.tbl_map(function(i)
    return i.label
  end, items or {})
end

describe('microservices workspace', function()
  local parent

  setup(function()
    parent = shop()
  end)

  local function inv(path)
    return parent .. '/inventory/src/main/java/com/shop/inventory/' .. path
  end

  local function ord(path)
    return parent .. '/orders/src/main/java/com/shop/orders/' .. path
  end

  local GATEWAY_YML = function()
    return parent .. '/gateway/src/main/resources/application.yml'
  end

  it('finds the three services with their names and ports', function()
    local ws = workspace.get(parent .. '/orders')

    assert.same(
      { 'gateway', 'inventory', 'orders' },
      vim.tbl_map(function(s)
        return s.name
      end, ws.services)
    )
    assert.equal(8081, ws.by_name.orders.port)
  end)

  it('warns about a client path no endpoint serves', function()
    local d = with_message(provider.diagnostics(ctx_at(inv('OrdersClient.java'))), 'No endpoint of orders')

    assert.truthy(d)
    assert.truthy(d.message:find('DELETE /orders/{orderId}/lines', 1, true))
    assert.equal(12, d.range.start.line)
  end)

  it('flags a listened topic nobody sends to, and a breaker name without config', function()
    local list = provider.diagnostics(ctx_at(inv('Stock.java')))

    assert.truthy(with_message(list, 'Nothing in the workspace sends to order-cancelled'))
    assert.is_nil(with_message(list, 'sends to order-created'))
    assert.truthy(with_message(list, 'resilience4j.retry.instances.flaky'))
    assert.is_nil(with_message(list, 'circuitbreaker.instances.orders'))
  end)

  it('flags config instances no annotation uses', function()
    local path = parent .. '/inventory/src/main/resources/application.yml'
    local list = provider.diagnostics(ctx_at(path))

    assert.truthy(with_message(list, 'No @CircuitBreaker uses the instance unused'))
    assert.is_nil(with_message(list, 'instance orders'))
  end)

  it('goes from a client method to the controller method it calls', function()
    local locs = provider.definition(ctx_at(inv('OrdersClient.java'), 'Order find'))

    assert.equal(1, #locs)
    assert.equal(vim.uri_from_fname(ord('OrderController.java')), locs[1].uri)
    assert.equal(16, locs[1].range.start.line)
  end)

  it('finds the clients that call an endpoint', function()
    local locs = provider.references(ctx_at(ord('OrderController.java'), 'public Order get'))

    assert.equal(1, #locs)
    assert.equal(vim.uri_from_fname(inv('OrdersClient.java')), locs[1].uri)
  end)

  it('goes from a send to its listener and back', function()
    local to_listener = provider.definition(ctx_at(ord('OrderController.java'), '"order-created"', 2))
    assert.equal(vim.uri_from_fname(inv('Stock.java')), to_listener[1].uri)

    local to_sender = provider.definition(ctx_at(inv('Stock.java'), '"order-created"', 2))
    assert.equal(vim.uri_from_fname(ord('OrderController.java')), to_sender[1].uri)
  end)

  it('completes endpoint paths of the target service in a client mapping', function()
    local items = labels(provider.completion(ctx_at(inv('OrdersClient.java'), '"/{orderId}"', 1)))

    assert.truthy(vim.list_contains(items, '/{id}'))
  end)

  it('flags a route to an unknown service and a path its service does not serve', function()
    local list = provider.diagnostics(ctx_at(GATEWAY_YML()))

    assert.truthy(with_message(list, 'No service named payments'))
    assert.truthy(with_message(list, 'carts forwards /carts/**, which no endpoint of orders serves'))
    assert.is_nil(with_message(list, 'orders forwards'))
  end)

  it('completes lb:// services in a route uri and filters in a filter item', function()
    local uris = labels(provider.completion(ctx_at(GATEWAY_YML(), 'lb://orders', 11)))
    assert.truthy(vim.list_contains(uris, 'lb://inventory'))

    local ctx = ctx_at(GATEWAY_YML(), '            - ', 14)
    ctx.row = #ctx.lines - 1
    ctx.line = ctx.lines[#ctx.lines]
    ctx.col = #ctx.line
    ctx.before = ctx.line
    local filters = labels(provider.completion(ctx))

    assert.truthy(vim.list_contains(filters, 'StripPrefix'))
    assert.truthy(vim.list_contains(filters, 'CircuitBreaker'))
  end)

  it('completes Path= values from the endpoints of the route service', function()
    local paths = labels(provider.completion(ctx_at(GATEWAY_YML(), 'Path=/carts', 5)))

    assert.truthy(vim.list_contains(paths, 'Path=/orders/**'))
    assert.truthy(vim.list_contains(paths, 'Path=/orders/*'))

    for _, p in ipairs(paths) do
      assert.truthy(p:match('^Path=/'), p)
    end
  end)

  it('hovers a route uri with its service', function()
    local md = provider.hover(ctx_at(GATEWAY_YML(), 'lb://orders', 6))

    assert.truthy(md:find('**orders** on port 8081', 1, true))
  end)
end)
