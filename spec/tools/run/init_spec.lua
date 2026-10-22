local configs = require('java-tools.tools.run.configs')
local fixture = require('spec.support.fixture')

describe('.idea run configuration import', function()
  local xml = fixture.text('run/idea-run-configurations.xml')

  local list = configs.parse_idea(xml, '/proj')
  local by = {}

  for _, c in ipairs(list) do
    by[c.name] = c
  end

  it('keeps known types and skips templates', function()
    assert.equal(3, #list)
    assert.is_nil(by.Remote)
  end)

  it('reads Spring Boot configurations', function()
    local c = by.JobportalApplication
    assert.equal('spring-boot', c.type)
    assert.equal('com.acme.JobportalApplication', c.main)
    assert.equal('jobportal', c.project)
    assert.equal('dev,local', c.profiles)
    assert.equal('-Xmx512m -Dfoo="a b"', c.vm_options)
    assert.equal('--server.port=9090', c.args)
    assert.equal('/proj/app', c.cwd)
    assert.equal('false', c.env.SPRING_JPA_SHOW_SQL)
    assert.equal('jdbc:postgresql://localhost/x?a=1&b=2', c.env.DB_URL)
    assert.is_true(c.build_before)
  end)

  it('reads application and JUnit configurations', function()
    assert.equal('application', by.Main.type)
    assert.equal('com.acme.Main', by.Main.main)
    assert.is_false(by.Main.build_before)
    assert.equal('junit', by.OakTests.type)
    assert.equal('com.oak.OakTests', by.OakTests.test_class)
    assert.equal('loads', by.OakTests.test_method)
  end)
end)

describe('run configuration editing', function()
  it('round-trips through the edit buffer', function()
    local cfg = {
      name = 'App',
      type = 'spring-boot',
      main = 'com.acme.App',
      profiles = 'dev',
      vm_options = '-Xmx1g',
      build_before = false,
      env = { A = '1', B = 'two words' },
    }
    local back = configs.from_lines(configs.to_lines(cfg))
    assert.same(cfg, back)
  end)

  it('splits command lines with quotes', function()
    assert.same({ '-Xmx1g', '-Dfoo=a b', '--x=' }, configs.words('-Xmx1g "-Dfoo=a b"  --x='))
    assert.same({ 'a', '' }, configs.words("a ''"))
    assert.same({}, configs.words(nil))
  end)
end)

describe('port detection', function()
  local process = require('java-tools.tools.run.process')

  it('reads the port from startup logs', function()
    assert.equal(8080, process.port_in("Tomcat started on port 8080 (http) with context path '/'"))
    assert.equal(
      8081,
      process.port_in('o.s.b.w.embedded.tomcat.TomcatWebServer  : Tomcat started on port(s): 8081 (http)')
    )
    assert.equal(9000, process.port_in('Netty started on port 9000 (http)'))
    assert.is_nil(process.port_in('Started DemoApplication in 1.2 seconds'))
  end)
end)
