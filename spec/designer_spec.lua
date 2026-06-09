local source = require('java-tools.tools.designer.source')
local scanner = require('java-tools.java.scanner')

local PLAIN = [[
package com.shop.order;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;

@Entity
public class Order {

    @Id
    private Long id;

    /** The note. */
    @Column(nullable = false)
    private String note;

    public String getNote() {
        return note;
    }

    public void setNote(String note) {
        this.note = note;
    }
}]]

local LOMBOK = [[
package com.shop.order;

import jakarta.persistence.*;
import lombok.Getter;
import lombok.Setter;

@Entity
@Getter
@Setter
public class Customer {
    @Id
    private Long id;
}]]

describe('designer adding a field', function()
  it('refuses a class that is not in the file', function()
    local out, err = source.add_field(PLAIN, 'Invoice', { name = 'x', type = 'String', annotations = {} })
    assert.is_nil(out)
    assert.truthy(err:find('Invoice'))
  end)

  it('refuses a field name the class already has', function()
    local out, err = source.add_field(PLAIN, 'Order', { name = 'note', type = 'String', annotations = {} })
    assert.is_nil(out)
    assert.truthy(err:find('already'))
  end)

  it('adds to an empty class right after its opening brace', function()
    local out = assert(source.add_field('class Empty {\n}', 'Empty', {
      name = 'name',
      type = 'String',
      annotations = {},
      accessors = false,
    }))
    assert.equal('class Empty {\n\n    private String name;\n}', out)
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
    assert.truthy(out:find('import java.util.ArrayList;\nimport java.util.List;', 1, true))
    assert.truthy(out:find('    private List<Order> orders = new ArrayList<>();\n}', 1, true))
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
    assert.truthy(out:find('import jakarta.persistence.Column;\nimport java.time.LocalDateTime;', 1, true))
    assert.truthy(
      out:find(
        '    private String note;\n\n    @Column(name = "placed_at", nullable = false)\n    private LocalDateTime placedAt;',
        1,
        true
      )
    )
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

  it('removes the field with its Javadoc, annotations and accessors', function()
    local out = assert(source.remove_field(PLAIN, 'Order', 'note'))

    assert.is_nil(out:find('note', 1, true))
    assert.is_nil(out:find('@Column', 1, true))
    assert.truthy(out:find('    @Id\n    private Long id;\n}', 1, true))
  end)
end)

describe('designer annotations', function()
  local form = require('java-tools.tools.designer.form')

  it('leaves the text alone when dropping an annotation that is not there', function()
    assert.equal(PLAIN, source.set_annotation(PLAIN, 'Order', 'id', 'Column', nil))
  end)

  it('drops an annotation and the line it stood on', function()
    local out = assert(source.set_annotation(PLAIN, 'Order', 'note', 'Column', nil))
    assert.truthy(out:find('/** The note. */\n    private String note;', 1, true))
  end)

  it('adds a new annotation right above the declaration, with its import', function()
    local out = assert(source.set_annotation(PLAIN, 'Order', 'id', 'GeneratedValue', '@GeneratedValue', {
      'jakarta.persistence.GeneratedValue',
    }))
    assert.truthy(out:find('    @Id\n    @GeneratedValue\n    private Long id;', 1, true))
    assert.truthy(out:find('import jakarta.persistence.GeneratedValue;', 1, true))
  end)

  it('rebuilds an annotation, keeping the arguments it does not change', function()
    local full = 'class X { @Column(name = "e", nullable = false, columnDefinition = "text") String e; }'
    local ann = scanner.scan(full).types[1].fields[1].annotations[1]

    assert.equal(
      '@Column(name = "e", unique = true, columnDefinition = "text")',
      form.rebuild(ann, 'Column', { nullable = '', unique = 'true' }, full)
    )
  end)
end)
