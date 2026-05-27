local protocol = require('java-tools.tools.test.protocol')

describe('test runner protocol', function()
  it('splits on unescaped commas', function()
    assert.same({ 'a', 'b,c', 'd' }, protocol.split('a,b\\,c,d'))
  end)

  it('reads class and method from runner names', function()
    local class, method = protocol.parse_name('addsNumbers(com.acme.MathTest)')
    assert.equal('com.acme.MathTest', class)
    assert.equal('addsNumbers', method)

    class, method = protocol.parse_name('com.acme.MathTest')
    assert.equal('com.acme.MathTest', class)
    assert.is_nil(method)

    local _, _, prefix = protocol.parse_name('@Ignore: skipped(com.acme.MathTest)')
    assert.equal('@Ignore: ', prefix)
  end)

  it('parses a run with a pass and a failure', function()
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
    assert.equal(2, #tests)
    assert.equal('passed', tests[1].status)
    assert.equal('failed', tests[2].status)
    assert.equal('5', tests[2].expected)
    assert.equal('4', tests[2].actual)
    assert.equal('org.opentest4j.AssertionFailedError: expected: <5> but was: <4>', tests[2].message)
    assert.equal(42, p.runtime)
    assert.equal('fails()', tests[2].display)
    assert.truthy(vim.list_contains(events, 'done'))
  end)

  it('handles data split across chunks', function()
    local p = protocol.new()
    p:feed('%TESTS  2,adds(com.a')
    p:feed('cme.T)\n%TES')
    p:feed('TE  2,adds(com.acme.T)\n')
    assert.equal('passed', p:tests()[1].status)
  end)

  it('treats assumption failures as skipped', function()
    local p = protocol.new()
    p:feed('%TESTS  2,x(com.T)\n%FAILED 2,@AssumptionFailure: x(com.T)\n%TESTE  2,x(com.T)\n')
    assert.equal('skipped', p:tests()[1].status)
  end)

  it('marks tests that never ended as failed on close', function()
    local p = protocol.new()
    p:feed('%TESTS  2,x(com.T)\n')
    p:close()
    assert.equal('failed', p:tests()[1].status)
  end)

  it('finds stack frames in a class', function()
    local trace = {
      'java.lang.IllegalStateException: boom',
      '\tat com.acme.Service.run(Service.java:10)',
      '\tat com.acme.ServiceTest.calls(ServiceTest.java:22)',
    }
    assert.same(
      { class = 'com.acme.ServiceTest', file = 'ServiceTest.java', line = 22 },
      protocol.frame_in(trace, 'com.acme.ServiceTest')
    )
    assert.equal(2, #protocol.frames(trace))
  end)
end)

describe('JUnit XML reports', function()
  local build = require('java-tools.tools.test.build')

  it('reads passes, failures and skips', function()
    local xml = [==[
<testsuite name="com.acme.MathTest" tests="3">
  <testcase name="adds" classname="com.acme.MathTest" time="0.012"/>
  <testcase name="fails" classname="com.acme.MathTest" time="0.003">
    <failure message="two ==&gt; expected: &lt;5&gt; but was: &lt;4&gt;" type="org.opentest4j.AssertionFailedError"><![CDATA[org.opentest4j.AssertionFailedError: two
	at com.acme.MathTest.fails(MathTest.java:17)]]></failure>
  </testcase>
  <testcase name="later" classname="com.acme.MathTest" time="0"><skipped/></testcase>
</testsuite>]==]
    local results = build.parse_report(xml)
    local by = {}

    for _, r in ipairs(results) do
      by[r.method] = r
    end

    assert.equal('passed', by.adds.status)
    assert.equal(12, by.adds.duration)
    assert.equal('failed', by.fails.status)
    assert.equal('5', by.fails.expected)
    assert.equal('4', by.fails.actual)
    assert.equal('skipped', by.later.status)
    assert.truthy(by.fails.trace[2]:find('MathTest.java:17', 1, true))
  end)

  it('builds Maven and Gradle filters', function()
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

describe('test navigation', function()
  local nav = require('java-tools.tools.test.navigate')

  it('splits a source path', function()
    local pkg, name, root, kind = nav.split('/p/src/main/java/com/acme/Foo.java')
    assert.equal('com/acme', pkg)
    assert.equal('Foo', name)
    assert.equal('/p', root)
    assert.equal('main', kind)
  end)

  it('suggests the test path of a class', function()
    local _, suggested = nav.candidates('/nowhere/src/main/java/com/acme/Foo.java')
    assert.equal('/nowhere/src/test/java/com/acme/FooTest.java', suggested)
  end)
end)
