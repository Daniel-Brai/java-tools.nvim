local fixture = require('spec.support.fixture')
local templates = require('java-tools.tools.generate.templates')
local libs = require('java-tools.tools.test.libs')

describe('generate: Mockito fields from constructor dependencies', function()
  local function deps(name)
    return templates.constructor_deps(fixture.text('generate/mockito/' .. name .. '.java'), name)
  end

  local function service_test(name, cls, o)
    local source = fixture.text('generate/mockito/' .. name .. '.java')

    return table.concat(
      templates.render(
        'test',
        vim.tbl_extend('force', {
          pkg = 'com.acme.shop',
          cls = cls,
          subject = name,
          subject_kind = 'service',
          deps = templates.constructor_deps(source, name),
        }, o or {})
      ),
      '\n'
    ) .. '\n'
  end

  it('finds no dependencies in a class with a no-arg constructor', function()
    assert.same({}, deps('GreetingService'))
  end)

  it('finds no dependencies in a class without a constructor', function()
    assert.same({}, deps('CounterService'))
  end)

  it('ignores a private constructor, which Spring and Mockito do not call', function()
    assert.same({}, deps('Registry'))
  end)

  it('finds nothing for a class that is not in the source', function()
    assert.same({}, templates.constructor_deps(fixture.text('generate/mockito/OrderService.java'), 'Missing'))
  end)

  it('writes no @Mock and no Mockito import for a service without dependencies', function()
    local text = service_test('GreetingService', 'GreetingServiceTest')

    assert.equal(fixture.raw('generate/mockito/GreetingServiceTest.expected'), text)
    assert.falsy(text:find('@Mock\n', 1, true))
  end)

  it('prefers the @Autowired constructor, then the one with the most parameters', function()
    assert.same(
      { 'invoices' },
      vim.tbl_map(function(d)
        return d.name
      end, deps('InvoiceService'))
    )

    assert.same(
      { 'orders', 'paymentClient', 'warehouses' },
      vim.tbl_map(function(d)
        return d.name
      end, deps('OrderService'))
    )
  end)

  local function names(name)
    return vim.tbl_map(function(d)
      return d.name
    end, deps(name))
  end

  describe('with Lombok', function()
    it('takes no dependencies from fields when no constructor annotation is there', function()
      assert.same({}, deps('PlainFields'))
    end)

    it('takes the final fields without a value and the @NonNull ones for @RequiredArgsConstructor', function()
      assert.same({ 'orders', 'names', 'prefix' }, names('RequiredArgsService'))
    end)

    it('skips static fields, fields with a value and plain fields for @RequiredArgsConstructor', function()
      local found = names('RequiredArgsService')

      for _, skipped in ipairs { 'LOG', 'LIMIT', 'clock', 'counter' } do
        assert.falsy(vim.list_contains(found, skipped), skipped)
      end
    end)

    it('takes every field without a value for @AllArgsConstructor, static ones aside', function()
      assert.same({ 'orders', 'prefix', 'other' }, names('AllArgsService'))
    end)

    it('lets an explicit constructor win over the annotation', function()
      assert.same({ 'orders' }, names('LombokWithConstructor'))
    end)

    it('takes nothing for @Data or @Value when a constructor annotation is on the class', function()
      assert.same({}, names('DataNoArgs'))
      assert.same({}, names('ValueNoArgs'))
    end)

    it('lets an explicit constructor win over @Data', function()
      assert.same({ 'payments' }, names('DataWithConstructor'))
    end)

    it('treats @Data like @RequiredArgsConstructor', function()
      assert.same({ 'orders', 'prefix' }, names('DataService'))
    end)

    it('treats @Value like @AllArgsConstructor', function()
      assert.same({ 'orders', 'prefix', 'counter' }, names('ValueService'))
    end)

    it('imports the types of the fields', function()
      local found = deps('RequiredArgsService')

      assert.same({ 'java.util.List' }, found[2].imports)
    end)
  end)

  describe('for a test in another package', function()
    local root

    before_each(function()
      root = fixture.project('generate/mockito/project')
    end)

    local function imports(pkg)
      local text = fixture.text('generate/mockito/project/src/main/java/com/shop/order/OrderService.java')
      local found = templates.constructor_deps(text, 'OrderService', { pkg = pkg, root = root })

      return vim.tbl_map(function(d)
        return d.imports
      end, found)
    end

    it('needs no import for types of the same package when the test is in it too', function()
      assert.same({ {}, { 'com.shop.billing.PaymentClient' }, { 'java.util.Optional' }, {} }, imports('com.shop.order'))
    end)

    it('finds a type of the subject package that is in the test sources', function()
      local text = fixture.text('generate/mockito/project/src/main/java/com/shop/order/GatewayService.java')
      local found = templates.constructor_deps(text, 'GatewayService', { pkg = 'com.shop.web', root = root })

      assert.same({ 'com.shop.order.FakeGateway' }, found[1].imports)
    end)

    it('imports the types of the subject package, and never java.lang types', function()
      assert.same({
        { 'com.shop.order.OrderRepository' },
        { 'com.shop.billing.PaymentClient' },
        { 'java.util.Optional', 'com.shop.order.OrderRepository' },
        {},
      }, imports('com.shop.web'))
    end)
  end)

  it('takes the imports of the types from the imports of the class', function()
    local found = deps('OrderService')

    assert.same({}, found[1].imports)
    assert.same({ 'com.acme.billing.PaymentClient' }, found[2].imports)
    assert.same({ 'java.util.List', 'com.acme.stock.Warehouse' }, found[3].imports)
  end)

  it('writes a @Mock above @InjectMocks for each parameter, with JUnit 5', function()
    assert.equal(
      fixture.raw('generate/mockito/OrderServiceTest.junit5.expected'),
      service_test('OrderService', 'OrderServiceTest', { boot_major = 3 })
    )
  end)

  it('runs the mocks with MockitoJUnitRunner on JUnit 4', function()
    assert.equal(
      fixture.raw('generate/mockito/OrderServiceTest.junit4.expected'),
      service_test('OrderService', 'OrderServiceTest', { junit4 = true })
    )
  end)
end)

describe('which JUnit a project writes tests with', function()
  local function flavour(name)
    return libs.flavour(require('java-tools.core.project').get(fixture.project('templates/testing/' .. name)))
  end

  it('writes JUnit 5 when the build names nothing else', function()
    assert.equal('junit5', flavour('bare'))
  end)

  it('writes JUnit 5 when the build has JUnit 4 beside Jupiter', function()
    assert.equal('junit5', flavour('both'))
  end)

  it('writes JUnit 4 when the build only names JUnit 4', function()
    assert.equal('junit4', flavour('junit4'))
  end)
end)
