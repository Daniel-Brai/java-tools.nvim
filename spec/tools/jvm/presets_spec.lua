local presets = require('java-tools.tools.jvm.presets')

describe('out of memory preset', function()
  local oom = presets.oom('/work/shop')

  it('adds all three to empty options', function()
    local words, what = presets.toggle({}, oom)

    assert.equal('added', what)
    assert.same(oom, words)
  end)

  it('does not repeat options that are there, whatever their value', function()
    local words, what = presets.toggle({ '-Xmx1g', '-XX:HeapDumpPath=/elsewhere' }, oom)

    assert.equal('added', what)
    assert.same(
      { '-Xmx1g', '-XX:HeapDumpPath=/elsewhere', '-XX:+HeapDumpOnOutOfMemoryError', '-XX:+ExitOnOutOfMemoryError' },
      words
    )
  end)

  it('writes the dump folder under the project', function()
    assert.same({
      '-XX:+HeapDumpOnOutOfMemoryError',
      '-XX:HeapDumpPath=/work/shop/.java-tools/dumps',
      '-XX:+ExitOnOutOfMemoryError',
    }, oom)
  end)

  it('toggles off when every option is there and keeps the others', function()
    local on = presets.toggle({ '-Xmx1g' }, oom)
    local words, what = presets.toggle(on, oom)

    assert.equal('removed', what)
    assert.same({ '-Xmx1g' }, words)
  end)
end)

describe('GC log preset', function()
  it('sees existing GC logging', function()
    assert.is_false(presets.has_gc_log { '-Xmx1g' })
    assert.is_true(presets.has_gc_log { '-Xlog:gc' })
    assert.is_true(presets.has_gc_log { '-Xloggc:gc.log' })
  end)

  it('writes unified logging from Java 9', function()
    assert.same({
      '-Xlog:gc*:file=/work/shop/.java-tools/gc.log:time,uptime,level,tags:filecount=5,filesize=10m',
    }, presets.gc('/work/shop', 9))
    assert.equal(1, #presets.gc('/work/shop', 21))
  end)

  it('writes the old flags on Java 8', function()
    assert.same({
      '-XX:+PrintGCDetails',
      '-XX:+PrintGCDateStamps',
      '-Xloggc:/work/shop/.java-tools/gc.log',
    }, presets.gc('/work/shop', 8))
  end)
end)
