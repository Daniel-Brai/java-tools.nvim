local pom = require('java-tools.tools.maven.pom')
local central = require('java-tools.tools.maven.central')
local tree = require('java-tools.tools.maven.tree')

local POM = [[
<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
    <modelVersion>4.0.0</modelVersion>
    <parent>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-parent</artifactId>
        <version>4.0.7</version>
        <relativePath/> <!-- lookup parent from repository -->
    </parent>
    <groupId>com.example</groupId>
    <artifactId>demo</artifactId>
    <properties>
        <java.version>25</java.version>
        <jjwt.version>0.12.0</jjwt.version>
    </properties>
    <dependencies>
        <!-- web -->
        <dependency>
            <groupId>org.springframework.boot</groupId>
            <artifactId>spring-boot-starter-webmvc</artifactId>
        </dependency>
        <dependency>
            <groupId>io.jsonwebtoken</groupId>
            <artifactId>jjwt-api</artifactId>
            <version>${jjwt.version}</version>
        </dependency>
        <dependency>
            <groupId>org.jsoup</groupId>
            <artifactId>jsoup</artifactId>
            <version>1.17.1</version>
            <scope>test</scope>
        </dependency>
    </dependencies>
    <profiles>
        <profile>
            <id>dev</id>
            <activation><activeByDefault>true</activeByDefault></activation>
        </profile>
        <profile><id>prod</id></profile>
    </profiles>
    <build>
        <plugins>
            <plugin>
                <groupId>org.springframework.boot</groupId>
                <artifactId>spring-boot-maven-plugin</artifactId>
            </plugin>
        </plugins>
    </build>
</project>]]

local function lines(s)
  return vim.split(s, '\n', { plain = true })
end

describe('pom.read', function()
  local info = pom.read(POM)

  it('reads coordinates, parent and properties', function()
    assert.are.equal('com.example', info.g)
    assert.are.equal('demo', info.a)
    assert.are.equal('4.0.7', info.parent.v)
    assert.are.equal('25', info.properties['java.version'].value)
  end)

  it('reads dependencies, plugins and profiles', function()
    assert.are.equal(3, #info.deps)
    assert.are.equal('test', info.deps[3].scope)
    assert.are.equal('${jjwt.version}', info.deps[2].v)
    assert.are.equal('0.12.0', pom.resolve(info, info.deps[2].v))
    assert.are.equal('spring-boot-maven-plugin', info.plugins[1].a)
    assert.are.same(
      { { id = 'dev', active_by_default = true }, { id = 'prod', active_by_default = false } },
      info.profiles
    )
  end)
end)

describe('pom.add_dependency', function()
  it('inserts above </dependencies> with the file indentation', function()
    local edit = pom.add_dependency(POM, { g = 'org.postgresql', a = 'postgresql', scope = 'runtime' })
    local out = pom.apply(lines(POM), edit)
    local joined = table.concat(out, '\n')

    assert.truthy(joined:find(
      [[
        </dependency>
        <dependency>
            <groupId>org.postgresql</groupId>
            <artifactId>postgresql</artifactId>
            <scope>runtime</scope>
        </dependency>
    </dependencies>]],
      1,
      true
    ))
    assert.truthy(joined:find('<!-- web -->', 1, true))
    assert.are.equal(4, #pom.read(joined).deps)
  end)

  it('refuses a duplicate', function()
    local edit, why = pom.add_dependency(POM, { g = 'org.jsoup', a = 'jsoup' })
    assert.is_nil(edit)
    assert.truthy(why:find('already'))
  end)

  it('creates <dependencies> before <build> when missing', function()
    local text = [[
<project>
  <artifactId>x</artifactId>
  <build>
  </build>
</project>]]
    local out = table.concat(pom.apply(lines(text), pom.add_dependency(text, { g = 'g', a = 'a', v = '1' })), '\n')

    assert.are.equal(
      [[
<project>
  <artifactId>x</artifactId>
  <dependencies>
    <dependency>
      <groupId>g</groupId>
      <artifactId>a</artifactId>
      <version>1</version>
    </dependency>
  </dependencies>

  <build>
  </build>
</project>]],
      out
    )
  end)
end)

describe('pom.set_version', function()
  it('edits a literal version in place', function()
    local info = pom.read(POM)
    local out = table.concat(pom.apply(lines(POM), pom.set_version(POM, info.deps[3], '1.24.1')), '\n')
    assert.truthy(out:find('<version>1.24.1</version>', 1, true))
    assert.falsy(out:find('1.17.1', 1, true))
  end)

  it('edits the property a version refers to', function()
    local info = pom.read(POM)
    local out = table.concat(pom.apply(lines(POM), pom.set_version(POM, info.deps[2], '0.13.0')), '\n')
    assert.truthy(out:find('<jjwt.version>0.13.0</jjwt.version>', 1, true))
    assert.truthy(out:find('<version>${jjwt.version}</version>', 1, true))
  end)
end)

describe('pom.remove_dependency', function()
  it('removes the whole block', function()
    local out = table.concat(pom.apply(lines(POM), pom.remove_dependency(POM, 'org.jsoup', 'jsoup')), '\n')
    assert.falsy(out:find('jsoup', 1, true))
    assert.are.equal(2, #pom.read(out).deps)
  end)
end)

describe('central versions', function()
  it('compares versions like Maven', function()
    assert.are.equal(1, central.compare('1.10.0', '1.9.9'))
    assert.are.equal(-1, central.compare('1.0-RC1', '1.0'))
    assert.are.equal(1, central.compare('2.0.0', '2.0.0-M3'))
    assert.are.equal(0, central.compare('3.1', '3.1'))
  end)

  it('skips pre-releases unless already on one', function()
    local vs = { '3.0.0-M1', '2.5.0', '2.5.0-RC1', '2.4.9' }
    assert.are.equal('2.5.0', central.latest_stable(vs, '2.4.0'))
    assert.are.equal('3.0.0-M1', central.latest_stable(vs, '3.0.0-M0'))
    assert.is_true(central.is_prerelease('1.0.0-SNAPSHOT'))
    assert.is_true(central.is_prerelease('6.0.0.Beta2'))
    assert.is_false(central.is_prerelease('1.18.48'))
  end)
end)

describe('dependency:tree parsing', function()
  local out = [[
[INFO] --- dependency:3.8.1:tree (default-cli) @ jobportal ---
[INFO] com.github.danielbrai:jobportal:jar:0.0.1-SNAPSHOT
[INFO] +- org.springframework.boot:spring-boot-starter-data-jpa:jar:4.0.7:compile
[INFO] |  +- org.springframework.boot:spring-boot-starter:jar:4.0.7:compile
[INFO] |  |  \- org.yaml:snakeyaml:jar:2.5:compile
[INFO] |  \- org.hibernate.orm:hibernate-core:jar:7.2.0.Final:compile
[INFO] \- com.h2database:h2:jar:2.4.240:runtime
[INFO] ------------------------------------------------------------------------
]]

  it('builds the tree with depth, scope and version', function()
    local roots = tree.parse(lines(out))
    assert.are.equal(1, #roots)
    local root = roots[1]
    assert.are.equal('jobportal', root.a)
    assert.are.equal(2, #root.children)
    assert.are.equal('hibernate-core', root.children[1].children[2].a)
    assert.are.equal('7.2.0.Final', root.children[1].children[2].v)
    assert.are.equal('snakeyaml', root.children[1].children[1].children[1].a)
    assert.are.equal('runtime', root.children[2].scope)
  end)

  it('reads verbose conflicts', function()
    local verbose = [[
[INFO] com.x:app:jar:1.0
[INFO] +- a:b:jar:1.0:compile
[INFO] |  \- (c:d:jar:2.0:compile - omitted for conflict with 3.0)
[INFO] \- c:d:jar:3.0:compile
]]
    local roots = tree.parse(lines(verbose))
    local conflicts = tree.conflicts(roots)
    assert.are.equal(1, #conflicts)
    assert.are.equal('c:d', conflicts[1].id)
    assert.are.same({ '2.0', '3.0' }, conflicts[1].versions)
  end)
end)

describe('Maven Central ranking', function()
  local function top(results, words)
    central.rank(results, words)
    return results[1].g .. ':' .. results[1].a
  end

  it('ranks test artifacts and plugin repackages last', function()
    assert.equal(
      'org.projectlombok:lombok',
      top({
        { g = 'name.remal.gradle-plugins.lombok', a = 'lombok', v = '3.2.0' },
        { g = 'org.projectlombok', a = 'lombok', v = '1.18.48' },
      }, { 'lombok' })
    )
    assert.equal(
      'org.springdoc:springdoc-openapi-starter-webmvc-ui',
      top({
        { g = 'org.springdoc', a = 'springdoc-openapi-actuator-webmvc-tests', v = '3.0.0' },
        { g = 'org.springdoc', a = 'springdoc-openapi-starter-webmvc-ui', v = '3.2.1' },
      }, { 'springdoc', 'webmvc' })
    )
  end)

  it("prefers the project's own group over forks", function()
    assert.equal(
      'org.jsoup:jsoup',
      top({
        { g = 'com.github.hazendaz.jsoup', a = 'jsoup', v = '1.15.1' },
        { g = 'org.jsoup', a = 'jsoup', v = '1.24.1' },
      }, { 'jsoup' })
    )
  end)
end)
