local fixture = require('spec.support.fixture')
local histogram = require('java-tools.tools.jvm.histogram')

describe('class histogram', function()
  it('has nothing to show for output without classes', function()
    assert.is_nil(histogram.parse(''))
    assert.is_nil(histogram.parse('4242:\nNo such process'))
  end)

  it('keeps an ordinary class name and drops the module', function()
    assert.equal('com.acme.shop.Order', histogram.class_name('com.acme.shop.Order'))
    assert.equal('java.lang.String', histogram.class_name('java.lang.String (java.base@21.0.5)'))
  end)

  it('writes array classes the way Java does', function()
    assert.equal('byte[]', histogram.class_name('[B (java.base@21.0.5)'))
    assert.equal('int[][]', histogram.class_name('[[I'))
    assert.equal('java.lang.Object[]', histogram.class_name('[Ljava.lang.Object; (java.base@21.0.5)'))
    assert.equal('com.acme.shop.Item[]', histogram.class_name('[Lcom.acme.shop.Item;'))
  end)

  it('sorts by size and takes the totals from the report', function()
    local parsed = assert(histogram.parse(fixture.text('jvm/histogram-8.txt')))

    assert.equal(3, parsed.classes)
    assert.same(
      { 'byte[]', 'char[]', 'java.lang.String' },
      vim.tbl_map(function(r)
        return r.name
      end, parsed.rows)
    )
    assert.equal(10500, parsed.instances)
    assert.equal(1720000, parsed.bytes)
  end)

  it('reads the Java 9 and newer format with modules', function()
    local parsed = assert(histogram.parse(fixture.text('jvm/histogram-21.txt')))

    assert.equal(8, parsed.classes)
    assert.equal('byte[]', parsed.rows[1].name)
    assert.equal(52113, parsed.rows[1].instances)
    assert.equal(8279312, parsed.bytes)
  end)

  it('writes a table of the biggest classes', function()
    local parsed = assert(histogram.parse(fixture.text('jvm/histogram-21.txt')))
    local lines = histogram.lines(parsed, 4242, 3)

    assert.equal('Top 3 of 8 classes of pid 4242: 7.9 MB in 151,090 objects', lines[1])
    assert.is_truthy(lines[3]:find('Instances', 1, true))
    assert.is_truthy(lines[4]:find('52,113', 1, true))
    assert.is_truthy(lines[4]:find('4.2 MB', 1, true))
    assert.equal(6, #lines)
  end)

  it('never lists more rows than there are classes', function()
    local parsed = assert(histogram.parse(fixture.text('jvm/histogram-8.txt')))

    assert.equal(6, #histogram.lines(parsed, 1))
  end)
end)
