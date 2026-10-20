local fixture = require('spec.support.fixture')
local source = require('java-tools.tools.designer.source')
local scanner = require('java-tools.java.scanner')

local PLAIN = fixture.text('designer/Order.java')

local LOMBOK = fixture.text('designer/Customer.java')

describe('designer adding a field', function()
  it('refuses a class that is not in the file', function()
    local out, err = source.add_field(PLAIN, 'Invoice', { name = 'comment', type = 'String', annotations = {} })
    assert.is_nil(out)
    assert.truthy(err:find('Invoice'))
  end)

  it('refuses a field name the class already has', function()
    local out, err = source.add_field(PLAIN, 'Order', { name = 'note', type = 'String', annotations = {} })
    assert.is_nil(out)
    assert.truthy(err:find('already'))
  end)

  it('adds to an empty class right after its opening brace', function()
    local out = assert(source.add_field(fixture.text('designer/Warehouse.java'), 'Warehouse', {
      name = 'name',
      type = 'String',
      annotations = {},
      accessors = false,
    }))
    assert.equal(fixture.text('designer/Warehouse.expected'), out)
  end)

  it('lets Lombok write the accessors and skips imports a wildcard covers', function()
    local out = assert(source.add_field(LOMBOK, 'Customer', {
      name = 'orders',
      type = 'List<Order>',
      annotations = { '@OneToMany(mappedBy = "customer")' },
      imports = { 'jakarta.persistence.OneToMany', 'java.util.List', 'java.util.ArrayList' },
      init = 'new ArrayList<>()',
    }))

    assert.is_nil(out:find('getOrders', 1, true))
    assert.is_nil(out:find('import jakarta.persistence.OneToMany', 1, true))
    assert.equal(fixture.text('designer/CustomerWithOrders.expected'), out)
  end)

  it('adds the field after the last one, with its imports and accessors', function()
    local out = assert(source.add_field(PLAIN, 'Order', {
      name = 'placedAt',
      type = 'LocalDateTime',
      annotations = { '@Column(name = "placed_at", nullable = false)' },
      imports = { 'java.time.LocalDateTime', 'jakarta.persistence.Column', 'jakarta.persistence.Id' },
    }))

    local _, id_imports = out:gsub('import jakarta.persistence.Id;', '')
    assert.equal(1, id_imports)
    assert.equal(fixture.text('designer/OrderWithPlacedAt.expected'), out)
    assert.truthy(out:find('public LocalDateTime getPlacedAt() {', 1, true))
    assert.truthy(out:find('public void setPlacedAt(LocalDateTime placedAt) {', 1, true))
    assert.equal(3, #source.find_type(out, 'Order').fields)
  end)
end)

describe('designer removing a field', function()
  it('refuses a field the class does not have', function()
    local out, err = source.remove_field(PLAIN, 'Order', 'total')
    assert.is_nil(out)
    assert.truthy(err:find('total'))
  end)

  it('removes the field with its Javadoc, annotations, accessors and the import only it used', function()
    local out = assert(source.remove_field(PLAIN, 'Order', 'note'))

    assert.is_nil(out:find('note', 1, true))
    assert.is_nil(out:find('Column', 1, true))
    assert.equal(fixture.text('designer/OrderWithoutNote.expected'), out)
  end)
end)

describe('designer annotations', function()
  local form = require('java-tools.tools.designer.form')

  it('leaves the text alone when dropping an annotation that is not there', function()
    assert.equal(PLAIN, source.set_annotation(PLAIN, 'Order', 'id', 'Column', nil))
  end)

  it('drops an annotation, the line it stood on and its import', function()
    local out = assert(source.set_annotation(PLAIN, 'Order', 'note', 'Column', nil))
    assert.equal(fixture.text('designer/OrderPlainNote.expected'), out)
  end)

  it('adds a new annotation right above the declaration, with its import', function()
    local out = assert(source.set_annotation(PLAIN, 'Order', 'id', 'GeneratedValue', '@GeneratedValue', {
      'jakarta.persistence.GeneratedValue',
    }))
    assert.equal(fixture.text('designer/OrderGeneratedId.expected'), out)
    assert.truthy(out:find('import jakarta.persistence.GeneratedValue;', 1, true))
  end)

  it('rebuilds an annotation, keeping the arguments it does not change', function()
    local full = 'class Person { @Column(name = "email", nullable = false, columnDefinition = "text") String email; }'
    local ann = scanner.scan(full).types[1].fields[1].annotations[1]

    assert.equal(
      '@Column(name = "email", unique = true, columnDefinition = "text")',
      form.rebuild(ann, 'Column', { nullable = '', unique = 'true' }, full)
    )
  end)
end)
