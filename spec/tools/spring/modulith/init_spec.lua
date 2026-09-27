local idx = require('java-tools.java.index')
local events = require('java-tools.tools.spring.modulith.events')
local inspect = require('java-tools.tools.spring.modulith.inspect')
local model = require('java-tools.tools.spring.modulith.model')
local verify = require('java-tools.tools.spring.modulith.verify')
local fixture = require('spec.support.fixture')
local util = require('java-tools.core.util')

---Writes a Modulith project under com.shop and returns its root and a path helper.
---@param files table<string, string>
local function project(files)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  vim.fn.writefile(vim.split(fixture.text('spring/modulith/pom.xml'), '\n'), root .. '/pom.xml')

  local function at(name)
    return root .. '/src/main/java/com/shop/' .. name
  end

  files['ShopApplication.java'] = fixture.text('spring/modulith/shared/ShopApplication.java')

  for name, text in pairs(files) do
    vim.fn.mkdir(vim.fs.dirname(at(name)), 'p')
    vim.fn.writefile(vim.split(text, '\n'), at(name))
  end

  idx.wait(root, 10000)

  return root, at
end

---Diagnostics of one file.
local function findings(root, path)
  local structure = model.of(idx.model(root))
  local lines = util.lines(util.file_text(path))
  return inspect.file(root, structure, idx.file(path), path, lines)
end

---The orders module of spec/fixtures/spring/modulith/orders, with the sources of a case on top.
---@param case? string A folder under spec/fixtures/spring/modulith, its paths are under com/shop.
---@param extra? table<string, string>
local function with_orders(case, extra)
  local files = {}

  for name, text in pairs(fixture.dir('spring/modulith/orders')) do
    files['orders/' .. name] = text
  end

  if case then
    files = vim.tbl_extend('force', files, fixture.dir('spring/modulith/' .. case))
  end

  return vim.tbl_extend('force', files, extra or {})
end

describe('modulith boundaries', function()
  it("flags an import of another module's internal type", function()
    local root, at = project(with_orders('internal-import'))

    local d = findings(root, at('billing/Billing.java'))
    assert.equal(1, #d)
    assert.equal('modulith.internal', d[1].code)
    assert.equal(2, d[1].row)
    assert.truthy(d[1].message:find("OrderRepository is internal to module 'orders'", 1, true))
  end)

  it('flags a fully qualified internal type used in code, not only imports', function()
    local root, at = project(with_orders('qualified'))

    local d = findings(root, at('billing/Billing.java'))

    assert.equal(2, #d)
    assert.same({ 3, 3 }, { d[1].row, d[2].row })
    assert.equal('modulith.internal', d[1].code)
    assert.truthy(d[2].col > d[1].col)
  end)

  it('flags a module its allowedDependencies leave out', function()
    local root, at = project(with_orders('allowed'))

    local d = findings(root, at('billing/Billing.java'))
    assert.equal(1, #d)
    assert.equal('modulith.not-allowed', d[1].code)
    assert.truthy(d[1].message:find("may only depend on stock, not 'orders'", 1, true))
  end)

  it('flags modules that depend on each other', function()
    local root, at = project(fixture.dir('spring/modulith/cycle'))

    local d = findings(root, at('orders/Order.java'))
    assert.equal(1, #d)
    assert.equal('modulith.cycle', d[1].code)
  end)

  it('accepts the API, named interfaces, open modules and its own internals', function()
    local root, at = project(with_orders('accepts'))

    assert.same({}, findings(root, at('billing/Billing.java')))

    local orders = model.of(idx.model(root)).modules.orders
    assert.same(
      { 'OrderRepository' },
      vim.tbl_map(function(r)
        return r.name
      end, orders.internal)
    )
    assert.truthy(orders.interfaces.spi)
  end)
end)

describe('modulith events', function()
  it('ignores publishEvent calls whose event type it cannot tell', function()
    assert.same({}, events.published('events.publishEvent(build());'))
  end)

  it('finds published events, through new and through variables', function()
    local found = events.published(fixture.text('spring/modulith/publishers/Publishers.java'))

    assert.same(
      { 'OrderPlaced', 'OrderPaid', 'OrderShipped' },
      vim.tbl_map(function(p)
        return p.event
      end, found)
    )
  end)

  it('links a listener to its publishers', function()
    local root, at = project(fixture.dir('spring/modulith/events'))

    local sites = events.sites(root, idx.model(root))
    local event, side = events.at(sites, at('stock/Stock.java'), 6, '    void on(OrderPlaced event) {')

    assert.equal('OrderPlaced', event)
    assert.equal('publish', side)
    assert.equal(1, #events.of(sites, event, side))
    assert.equal(12, events.of(sites, event, side)[1].row)
  end)
end)

describe('modulith verification test', function()
  it('writes a test for the application class where none exists', function()
    local root = project(with_orders())
    local structure = model.of(idx.model(root))

    assert.same({}, verify.find(root))

    local path = verify.generate(root, structure)
    assert.truthy(path:find('/src/test/java/com/shop/ModularityTests.java', 1, true))
    assert.truthy(util.file_text(path):find('ApplicationModules.of(ShopApplication.class).verify();', 1, true))
    assert.same({ path }, verify.find(root))
  end)
end)
