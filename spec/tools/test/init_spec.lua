local protocol = require('java-tools.tools.test.protocol')
local fixture = require('spec.support.fixture')

describe('test runner protocol', function()
  it('marks a test that never ended as failed when the runner goes away', function()
    local p = protocol.new()
    p:feed(fixture.raw('test/protocol-never-ended.txt'))
    p:close()

    assert.equal('failed', p:tests()[1].status)
  end)

  it('treats assumption failures as skipped, not failed', function()
    local p = protocol.new()
    p:feed(fixture.raw('test/protocol-assumption.txt'))

    assert.equal('skipped', p:tests()[1].status)
  end)

  it('copes with messages split across socket reads', function()
    local p = protocol.new()
    local stream = fixture.raw('test/protocol-split.txt')

    p:feed(stream:sub(1, 20))
    p:feed(stream:sub(21, 38))
    p:feed(stream:sub(39))

    assert.equal('passed', p:tests()[1].status)
  end)

  it('keeps escaped commas inside names', function()
    assert.same({ 'a', 'b,c', 'd' }, protocol.split('a,b\\,c,d'))
  end)

  it('reports a pass and a failure with expected, actual and the assertion message', function()
    local events = {}
    local p = protocol.new(function(kind)
      table.insert(events, kind)
    end)

    p:feed(fixture.raw('test/protocol-math.txt'))

    local tests = p:tests()
    assert.same({ 'passed', 'failed' }, { tests[1].status, tests[2].status })
    assert.same({ '5', '4' }, { tests[2].expected, tests[2].actual })
    assert.equal('org.opentest4j.AssertionFailedError: expected: <5> but was: <4>', tests[2].message)
    assert.equal('fails()', tests[2].display)
    assert.equal(42, p.runtime)
    assert.truthy(vim.list_contains(events, 'done'))
  end)

  it('finds the frame of a failure inside the test class', function()
    local trace = {
      'java.lang.IllegalStateException: boom',
      '\tat com.acme.Service.run(Service.java:10)',
      '\tat com.acme.ServiceTest.calls(ServiceTest.java:22)',
    }

    assert.same(
      { class = 'com.acme.ServiceTest', file = 'ServiceTest.java', line = 22 },
      protocol.frame_in(trace, 'com.acme.ServiceTest')
    )
  end)
end)

describe('JUnit XML reports from Maven and Gradle', function()
  local build = require('java-tools.tools.test.build')

  it('reads failures with expected and actual, skips and passes', function()
    local xml = fixture.text('test/report-math.xml')
    local by = {}

    for _, r in ipairs(build.parse_report(xml)) do
      by[r.method] = r
    end

    assert.equal('failed', by.fails.status)
    assert.same({ '5', '4' }, { by.fails.expected, by.fails.actual })
    assert.truthy(by.fails.trace[2]:find('MathTest.java:17', 1, true))
    assert.equal('skipped', by.later.status)
    assert.equal('passed', by.adds.status)
    assert.equal(12, by.adds.duration)
  end)

  it('treats an error like a failure', function()
    local xml = fixture.text('test/report-error.xml')
    local r = build.parse_report(xml)[1]

    assert.equal('failed', r.status)
    assert.equal('java.lang.NullPointerException: NPE', r.message)
  end)

  it('filters single tests and whole classes for Maven and Gradle', function()
    local items = { { fullName = 'com.acme.MathTest#adds()' }, { fullName = 'com.acme.OtherTest' } }

    assert.same(
      { '-Dtest=com.acme.MathTest#adds,com.acme.OtherTest', '-Dsurefire.failIfNoSpecifiedTests=false' },
      build.filter_args(items, 'maven')
    )
    assert.same(
      { '--tests', 'com.acme.MathTest.adds', '--tests', 'com.acme.OtherTest' },
      build.filter_args(items, 'gradle')
    )
  end)
end)

describe('test coverage', function()
  local coverage = require('java-tools.tools.test.coverage')

  local detail = {
    {
      uriString = 'file:/p/src/main/java/a/Calc.java',
      lineCoverages = {
        { lineNumber = 3, hit = 1 },
        { lineNumber = 6, hit = 2, branchCoverages = { { hit = 2 }, { hit = 0 } } },
        { lineNumber = 7, hit = 0 },
        { lineNumber = 9, hit = 2 },
        { lineNumber = 13, hit = 0 },
        { lineNumber = 14, hit = 0 },
      },
    },
    {
      uriString = 'file:/p/src/main/java/a/App.java',
      lineCoverages = { { lineNumber = 5, hit = 0 } },
    },
    { uriString = 'file:/p/src/main/java/a/Empty.java', lineCoverages = {} },
  }

  it("reads the file paths of Java's file:/ URIs", function()
    assert.equal('/p/src/main/java/a/Calc.java', coverage.path_of('file:/p/src/main/java/a/Calc.java'))
    assert.equal('/p/x.java', coverage.path_of('file:///p/x.java'))
  end)

  it('counts a line with a branch never taken as partly covered, and still covered', function()
    local calc = coverage.summarize(detail)['/p/src/main/java/a/Calc.java']

    assert.equal('partly', calc.lines[6])
    assert.equal('missed', calc.lines[7])
    assert.equal('covered', calc.lines[9])
    assert.same({ 3, 6 }, { calc.covered, calc.total })
  end)

  it('lists the least covered file first, with missed lines as ranges', function()
    local items = coverage.report_items(coverage.summarize(detail))

    assert.equal('/p/src/main/java/a/App.java', items[1].filename)
    assert.equal('0% (0/1 lines), missed 5', items[1].text)
    assert.equal('/p/src/main/java/a/Calc.java', items[2].filename)
    assert.equal('50% (3/6 lines), missed 7, 13-14, partly 6', items[2].text)
    assert.equal(7, items[2].lnum)
  end)

  it('treats a file without code lines as fully covered', function()
    local items = coverage.report_items(coverage.summarize(detail))
    assert.equal('100% (0/0 lines)', items[3].text)
  end)
end)

describe('test navigation', function()
  local nav = require('java-tools.tools.test.navigate')

  it('suggests where the test of a class goes when there is none', function()
    local _, suggested = nav.candidates('/nowhere/src/main/java/com/acme/Order.java')
    assert.equal('/nowhere/src/test/java/com/acme/OrderTest.java', suggested)
  end)

  it('knows the package, class and source set of a file', function()
    assert.same({ 'com/acme', 'Order', '/p', 'main' }, { nav.split('/p/src/main/java/com/acme/Order.java') })
  end)
end)

describe('expected and actual of a failure', function()
  local compare = require('java-tools.tools.test.compare')

  it('finds nothing in a failure without values', function()
    assert.is_nil(compare.values { message = 'java.lang.NullPointerException', trace = { '\tat a.B.c(B.java:3)' } })
    assert.is_nil(compare.values {})
  end)

  it('prefers what the test runner sent', function()
    local e, a = compare.values { expected = '5', actual = '4', message = 'expected: <1> but was: <2>' }
    assert.equal('5', e)
    assert.equal('4', a)
  end)

  it('reads JUnit, opentest4j, AssertJ and Hamcrest messages', function()
    local e, a = compare.values { message = 'org.opentest4j.AssertionFailedError: expected: <5> but was: <4>' }
    assert.same({ '5', '4' }, { e, a })

    e, a = compare.values { message = fixture.text('test/messages/opentest4j-multiline.txt') }
    assert.same({ '2L', '1L' }, { e, a })

    e, a = compare.values { message = fixture.text('test/messages/assertion-failed-actual.txt') }
    assert.same({ '2L', '1L' }, { e, a })

    e, a = compare.values {
      message = fixture.text('test/messages/assertj.txt'),
      trace = { '\tat com.acme.BookTest.title(BookTest.java:12)' },
    }
    assert.same({ '"Emma"', '"Dune"' }, { e, a })

    e, a = compare.values { message = fixture.text('test/messages/hamcrest.txt') }
    assert.same({ 'is <3>', '<2>' }, { e, a })
  end)

  it('shows strings as their lines and JSON indented', function()
    assert.same({ 'a', 'b' }, compare.lines('"a\\nb"'))
    assert.same({ '{', '  "a": 1,', '  "b": [', '    2', '  ]', '}' }, compare.lines('{"b":[2],"a":1}'))
    assert.same({ 'plain' }, compare.lines('plain'))
  end)
end)
