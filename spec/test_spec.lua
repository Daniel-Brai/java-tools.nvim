local protocol = require('java-tools.tools.test.protocol')

describe('test runner protocol', function()
  it('marks a test that never ended as failed when the runner goes away', function()
    local p = protocol.new()
    p:feed('%TESTS  2,x(com.T)\n')
    p:close()

    assert.equal('failed', p:tests()[1].status)
  end)

  it('treats assumption failures as skipped, not failed', function()
    local p = protocol.new()
    p:feed('%TESTS  2,x(com.T)\n%FAILED 2,@AssumptionFailure: x(com.T)\n%TESTE  2,x(com.T)\n')

    assert.equal('skipped', p:tests()[1].status)
  end)

  it('copes with messages split across socket reads', function()
    local p = protocol.new()
    p:feed('%TESTS  2,adds(com.a')
    p:feed('cme.T)\n%TES')
    p:feed('TE  2,adds(com.acme.T)\n')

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

    p:feed(table.concat({
      '%TESTC  2 v2',
      '%TSTTREE1,com.acme.MathTest,true,2,false,-1,MathTest,,',
      '%TSTTREE2,adds(com.acme.MathTest),false,1,false,1,adds(),,',
      '%TSTTREE3,fails(com.acme.MathTest),false,1,false,1,fails(),,',
      '%TESTS  2,adds(com.acme.MathTest)',
      '%TESTE  2,adds(com.acme.MathTest)',
      '%TESTS  3,fails(com.acme.MathTest)',
      '%FAILED 3,fails(com.acme.MathTest)',
      '%EXPECTS',
      '5',
      '%EXPECTE',
      '%ACTUALS',
      '4',
      '%ACTUALE',
      '%TRACES ',
      'org.opentest4j.AssertionFailedError: expected: <5> but was: <4>',
      '\tat com.acme.MathTest.fails(MathTest.java:17)',
      '%TRACEE ',
      '%TESTE  3,fails(com.acme.MathTest)',
      '%RUNTIME42',
    }, '\n') .. '\n')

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
    local xml = [==[
<testsuite name="com.acme.MathTest" tests="3">
  <testcase name="adds" classname="com.acme.MathTest" time="0.012"/>
  <testcase name="fails" classname="com.acme.MathTest" time="0.003">
    <failure message="two ==&gt; expected: &lt;5&gt; but was: &lt;4&gt;" type="org.opentest4j.AssertionFailedError"><![CDATA[org.opentest4j.AssertionFailedError: two
	at com.acme.MathTest.fails(MathTest.java:17)]]></failure>
  </testcase>
  <testcase name="later" classname="com.acme.MathTest" time="0"><skipped/></testcase>
</testsuite>]==]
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
    local xml =
      '<testcase name="boom" classname="com.acme.T"><error message="NPE" type="java.lang.NullPointerException"/></testcase>'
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
    local _, suggested = nav.candidates('/nowhere/src/main/java/com/acme/Foo.java')
    assert.equal('/nowhere/src/test/java/com/acme/FooTest.java', suggested)
  end)

  it('knows the package, class and source set of a file', function()
    assert.same({ 'com/acme', 'Foo', '/p', 'main' }, { nav.split('/p/src/main/java/com/acme/Foo.java') })
  end)
end)
