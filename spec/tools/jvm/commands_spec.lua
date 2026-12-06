local commands = require('java-tools.tools.jvm.commands')
local fixture = require('spec.support.fixture')

describe('jvm commands', function()
  it('cannot record on Java 9 and 10', function()
    assert.is_nil(commands.recording(9))
    assert.is_nil(commands.recording(10))
    assert.is_nil(commands.recording(7))
  end)

  it('records on Java 8 as a file and on 11 and newer in full', function()
    assert.equal('file', commands.recording(8))
    assert.equal('full', commands.recording(11))
    assert.equal('full', commands.recording(25))
  end)

  it('has jfr view from Java 21', function()
    assert.is_false(commands.has_view(17))
    assert.is_true(commands.has_view(21))
  end)

  it('builds the recording commands', function()
    assert.same({ 'jcmd', '42', 'JFR.start', 'name=java-tools', 'settings=profile' }, commands.record_start('jcmd', 42))
    assert.same(
      { 'jcmd', '42', 'JFR.dump', 'name=java-tools', 'filename=/x.jfr' },
      commands.record_dump('jcmd', 42, '/x.jfr')
    )
    assert.same({ 'jcmd', '42', 'JFR.stop', 'name=java-tools' }, commands.record_stop('jcmd', 42))
  end)

  it('builds the heap commands', function()
    assert.same({ 'jcmd', '42', 'GC.class_histogram' }, commands.histogram('jcmd', 42))
    assert.same({ 'jcmd', '42', 'GC.heap_info' }, commands.heap_info('jcmd', 42))
    assert.same({ 'jcmd', '42', 'GC.heap_dump', '/x.hprof' }, commands.heap_dump('jcmd', 42, '/x.hprof'))
  end)

  it('summarises with the GC pause events before Java 21', function()
    local steps = commands.summary('jfr', '/x.jfr', 17)

    assert.equal(2, #steps)
    assert.same({ 'jfr', 'summary', '/x.jfr' }, steps[1].cmd)
    assert.same({ 'jfr', 'print', '--events', 'jdk.GCPhasePause', '/x.jfr' }, steps[2].cmd)
  end)

  it('summarises with hot methods and GC views from Java 21', function()
    local steps = commands.summary('jfr', '/x.jfr', 21)

    assert.equal(3, #steps)
    assert.same({ 'jfr', 'view', 'hot-methods', '/x.jfr' }, steps[2].cmd)
    assert.same({ 'jfr', 'view', 'gc', '/x.jfr' }, steps[3].cmd)
  end)

  it('names files under .java-tools by time', function()
    local time = os.time { year = 2026, month = 12, day = 4, hour = 9, min = 5, sec = 7 }

    assert.equal('/work/.java-tools/jfr/20261204-090507.jfr', commands.artifact('/work', 'jfr', 'jfr', time))
    assert.equal('/work/.java-tools/dumps/20261204-090507.hprof', commands.artifact('/work', 'dumps', 'hprof', time))
  end)

  it('says when a recording has no GC pauses', function()
    assert.same({ 'No GC pauses in the recording.' }, commands.pause_lines(''))
  end)

  it('says pause for a single one', function()
    local lines = commands.pause_lines(fixture.text('jvm/jfr-gc-pauses-25.txt'))

    assert.same({ '1 pause, 4.1 ms in total, 4.1 ms the longest.' }, lines)
  end)

  it('reads the Java version of a JVM from VM.version', function()
    assert.is_nil(commands.parse_version(''))
    assert.is_nil(commands.parse_version('4242:\nNo such process'))
    assert.equal(25, commands.parse_version(fixture.text('jvm/vm-version-25.txt')))
    assert.equal(17, commands.parse_version(fixture.text('jvm/vm-version-17.txt')))

    local major, update = commands.parse_version(fixture.text('jvm/vm-version-8.txt'))
    assert.equal(8, major)
    assert.equal(262, update)
    assert.same({ 8, 252 }, { commands.parse_version(fixture.text('jvm/vm-version-8-old.txt')) })
  end)

  it('records on Java 8 only from update 262', function()
    assert.is_nil(commands.recording(8, 252))
    assert.equal('file', commands.recording(8, 262))
    assert.equal('file', commands.recording(8))
  end)

  it('counts GC pauses in any unit', function()
    local lines = commands.pause_lines(fixture.text('jvm/jfr-gc-pauses.txt'))

    assert.same({ '3 pauses, 815.7 ms in total, 800.0 ms the longest.' }, lines)
  end)
end)
