local fixture = require('spec.support.fixture')
local heap = require('java-tools.tools.jvm.heap')

describe('heap size', function()
  it('has no size for text that is not a heap report', function()
    assert.is_nil(heap.parse_info(''))
    assert.is_nil(heap.parse_info('4242:\nNo such process'))
    assert.is_nil(heap.max_from_flags('-XX:+UseG1GC'))
  end)

  it('reads the G1 heap of current JDKs, committed size first', function()
    local info = assert(heap.parse_info(fixture.text('jvm/heap-info-g1-25.txt')))

    assert.equal(65536 * 1024, info.total)
    assert.equal(9145 * 1024, info.used)
    assert.equal(65536 * 1024, info.max)
  end)

  it('reads ZGC of Java 25', function()
    local info = assert(heap.parse_info(fixture.text('jvm/heap-info-zgc-25.txt')))

    assert.equal(64 * 1024 ^ 2, info.total)
    assert.equal(22 * 1024 ^ 2, info.used)
  end)

  it('reads the G1 heap and leaves metaspace out', function()
    local info = assert(heap.parse_info(fixture.text('jvm/heap-info-g1.txt')))

    assert.equal(262144 * 1024, info.total)
    assert.equal(91234 * 1024, info.used)
  end)

  it('adds the generations of the Parallel collector', function()
    local info = assert(heap.parse_info(fixture.text('jvm/heap-info-parallel.txt')))

    assert.equal((76288 + 175104) * 1024, info.total)
    assert.equal((3932 + 1024) * 1024, info.used)
  end)

  it('reads ZGC', function()
    local info = assert(heap.parse_info(fixture.text('jvm/heap-info-z.txt')))

    assert.equal(64 * 1024 ^ 2, info.total)
    assert.equal(28 * 1024 ^ 2, info.used)
  end)

  it('reads the largest heap from the flags', function()
    assert.equal(4294967296, heap.max_from_flags(fixture.text('jvm/vm-flags.txt')))
  end)

  it('writes sizes people read', function()
    assert.equal('512 B', heap.human(512))
    assert.equal('1.5 KB', heap.human(1536))
    assert.equal('8.0 MB', heap.human(8 * 1024 ^ 2))
    assert.equal('4.0 GB', heap.human(4 * 1024 ^ 3))
  end)

  it('says what it knows of the heap', function()
    assert.equal('The heap uses 1.0 KB of 2.0 KB.', heap.describe({ used = 1024, total = 2048 }, nil))
    assert.equal('The heap can grow to 4.0 GB.', heap.describe(nil, 4 * 1024 ^ 3))
    assert.equal("The heap size isn't known.", heap.describe(nil, nil))
  end)
end)
