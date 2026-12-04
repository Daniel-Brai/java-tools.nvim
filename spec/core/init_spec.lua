local util = require('java-tools.core.util')
local fixture = require('spec.support.fixture')

describe('util names', function()
  it('writes snake case the way Hibernate does', function()
    assert.equal('order_line', util.snake('orderLine'))
    assert.equal('url_key', util.snake('URLKey'))
    assert.equal('address2_line', util.snake('address2Line'))
    assert.equal('id', util.snake('id'))
  end)

  it('turns snake case back into Java names', function()
    assert.equal('orderLine', util.camel('order_line'))
    assert.equal('OrderLine', util.pascal('order_line'))
  end)

  it('finds a row and column from a byte offset', function()
    local row, col = util.offset_to_pos(fixture.text('core/three-lines.txt'), 5)
    assert.equal(1, row)
    assert.equal(1, col)
  end)
end)

describe('config check', function()
  local check = require('java-tools.config.check')
  local function base()
    return {
      install = { dir = '/x', auto = true, versions = {} },
      runtimes = 'auto',
      jdtls = { jvm_args = {}, settings = {}, root_markers = {}, workspace_dir = '/w', lombok = true },
      keymaps = { prefix = '<leader>j' },
      ui = { lenses = true, inlay_hints = true, inline_hints = true },
      tools = {},
    }
  end

  it('accepts the defaults', function()
    assert.is_nil(check.validate(base()))
  end)

  it('reports a wrong value', function()
    local cfg = base()
    cfg.runtimes = 'sometimes'
    assert.truthy(check.validate(cfg):find('runtimes'))

    cfg = base()
    cfg.tools = { maven = { enabled = 'yes' } }
    assert.truthy(check.validate(cfg):find('tools.maven.enabled'))
  end)

  it('checks the ui switches', function()
    local cfg = base()
    cfg.ui.inline_hints = 'no'
    assert.truthy(check.validate(cfg):find('ui.inline_hints'))

    cfg = base()
    cfg.ui = { lenses = 1 }
    assert.truthy(check.validate(cfg):find('ui.lenses'))

    cfg = base()
    cfg.ui = false
    assert.truthy(check.validate(cfg):find('ui'))
  end)
end)

describe('project facts', function()
  local project = require('java-tools.core.project')

  local function make(files)
    local dir = vim.fn.tempname()

    for name, text in pairs(files) do
      vim.fn.mkdir(vim.fs.dirname(dir .. '/' .. name), 'p')
      vim.fn.writefile(vim.split(text, '\n'), dir .. '/' .. name)
    end

    return dir
  end

  it('reads a Spring Boot Maven build', function()
    local root = make {
      ['pom.xml'] = fixture.text('core/boot-maven-pom.xml'),
      mvnw = '#!/bin/sh',
    }

    local p = project.get(root)
    assert.equal('maven', p.build)
    assert.equal('25', p.java_version)
    assert.equal('4.0.7', p.spring_boot)
    assert.is_true(p.uses.jpa)
    assert.is_true(p.uses.flyway)
    assert.is_nil(p.uses.thymeleaf)
    assert.equal(root .. '/mvnw', p.wrapper)
  end)

  it('reads a Gradle Kotlin DSL build with a toolchain', function()
    local root = make {
      ['settings.gradle.kts'] = 'rootProject.name = "x"',
      ['build.gradle.kts'] = fixture.text('core/spring-toolchain.gradle.kts'),
    }

    local p = project.get(root)
    assert.equal('gradle', p.build)
    assert.is_true(p.kotlin_dsl)
    assert.equal('21', p.java_version)
    assert.equal('3.5.0', p.spring_boot)
    assert.is_true(p.uses.thymeleaf)
  end)

  it('sees changes to a build file', function()
    local root = make { ['pom.xml'] = '<project></project>' }
    assert.is_nil(project.get(root).uses.lombok)

    vim.uv.sleep(10)
    vim.fn.writefile({ '<project><artifactId>lombok</artifactId></project>' }, root .. '/pom.xml')
    vim.uv.fs_utime(root .. '/pom.xml', os.time() + 5, os.time() + 5)
    assert.is_true(project.get(root).uses.lombok)
  end)
end)

describe('jdtls root', function()
  local jdtls = require('java-tools.core.jdtls')

  it('uses the top of a multi-module Maven build', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. '/api/src/main/java/a', 'p')
    vim.fn.writefile({ '<project/>' }, dir .. '/pom.xml')
    vim.fn.writefile({ '<project/>' }, dir .. '/api/pom.xml')

    assert.equal(dir, jdtls.root(dir .. '/api/src/main/java/a/A.java'))
  end)

  it('uses the folder with the Gradle wrapper', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. '/app/src/main/java', 'p')
    vim.fn.writefile({ '' }, dir .. '/gradlew')
    vim.fn.writefile({ '' }, dir .. '/settings.gradle')
    vim.fn.writefile({ '' }, dir .. '/app/build.gradle')

    assert.equal(dir, jdtls.root(dir .. '/app/src/main/java/A.java'))
  end)
end)

describe('the project root asked for again and again', function()
  local project = require('java-tools.core.project')

  it('is remembered for the folder, until the facts are cleared', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. '/api/src/main/java/a', 'p')
    vim.fn.writefile({ '<project/>' }, dir .. '/api/pom.xml')
    local file = dir .. '/api/src/main/java/a/A.java'

    assert.equal(dir .. '/api', project.root(file))

    vim.fn.writefile({ '<project/>' }, dir .. '/pom.xml')
    assert.equal(dir .. '/api', project.root(file))

    project.clear()
    assert.equal(dir, project.root(file))
  end)

  it('belongs to the working directory for a buffer without a file', function()
    local buf = vim.api.nvim_create_buf(false, true)

    assert.equal(project.root(vim.fs.joinpath(vim.fn.getcwd(), 'x')), project.root_of(buf))
  end)
end)

describe('util.plural', function()
  it('handles the words a plain s gets wrong', function()
    assert.equal('categories', util.plural('category'))
    assert.equal('addresses', util.plural('address'))
    assert.equal('boxes', util.plural('box'))
    assert.equal('people', util.plural('person'))
    assert.equal('order_people', util.plural('order_person'))
  end)

  it('adds s to everything else', function()
    assert.equal('books', util.plural('book'))
    assert.equal('days', util.plural('day'))
  end)
end)

describe('the in-process server', function()
  it('answers an empty hover with nil, like a real server sends null', function()
    local server = require('java-tools.core.server')
    local d = { notification = function() end, on_exit = function() end }
    local rpc = server._start(d)
    local got, done = 'unset', false

    local params = {
      textDocument = { uri = 'file:///nowhere.java' },
      position = { line = 0, character = 0 },
    }

    rpc.request('textDocument/hover', params, function(err, result)
      assert.is_nil(err)
      got, done = result, true
    end)

    vim.wait(1000, function()
      return done
    end)
    assert.is_nil(got)
  end)
end)

describe('project versions', function()
  local project = require('java-tools.core.project')

  local function make(pom)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile(vim.split(pom, '\n'), dir .. '/pom.xml')
    return project.get(dir).versions
  end

  local function boot(v, extra)
    return fixture.text('core/boot-parent-pom.xml'):format(v, extra or '')
  end

  it('knows nothing about libraries in a plain Java project', function()
    local v = make('<project><artifactId>lib</artifactId></project>')
    assert.is_nil(v.boot)
    assert.is_nil(v.security)
    assert.is_false(v.jakarta)
  end)

  it('resolves a Boot version kept in a property, like an imported BOM', function()
    local v = make(fixture.text('core/bom-property-pom.xml'))

    assert.same({ 2, 5, 5, false }, { v.boot, v.security, v.hibernate, v.jakarta })
  end)

  it('knows the Security minor that the Boot minor ships, or the one the build names', function()
    assert.equal('5.7', make(boot('2.7.3')).security_version)
    assert.equal('6.3', make(boot('3.3.4')).security_version)
    local pinned = boot('3.3.4', '<spring-security.version>6.5.1</spring-security.version>')

    assert.equal('6.5', make(pinned).security_version)
  end)

  it('lets an explicit version property win over what Boot ships', function()
    local v = make(boot('3.5.0', '<hibernate.version>7.0.1</hibernate.version>'))
    assert.equal(7, v.hibernate)
    assert.equal(6, v.security)
  end)

  it('follows what each Boot major ships', function()
    local v2, v3, v4 = make(boot('2.7.18')), make(boot('3.5.0')), make(boot('4.0.7'))

    assert.same({ 2, 5, 5, false }, { v2.boot, v2.security, v2.hibernate, v2.jakarta })
    assert.same({ 3, 6, 6, 2, true }, { v3.boot, v3.security, v3.hibernate, v3.jackson, v3.jakarta })
    assert.same({ 4, 7, 7, 3, 6 }, { v4.boot, v4.security, v4.hibernate, v4.jackson, v4.junit })
  end)
end)

describe('runtimes: JVM flags a java accepts', function()
  local runtimes = require('java-tools.core.runtimes')

  ---A fake java that rejects one flag, like a JDK that dropped it.
  local function fake_java(rejected)
    local path = vim.fn.tempname()
    local reject = ('for a in "$@"; do [ "$a" = "%s" ] && exit 1; done'):format(rejected)

    vim.fn.writefile({ '#!/bin/sh', reject, 'exit 0' }, path)
    vim.fn.setfperm(path, 'rwx------')
    return path
  end

  it('says no for a flag the JDK dropped, so it never stops a server from starting', function()
    local flag = '-XX:+AllowArchivingWithJavaAgent'

    assert.is_false(runtimes.accepts(fake_java(flag), { flag }))
  end)

  it('says yes for flags the JDK knows', function()
    assert.is_true(runtimes.accepts(fake_java('-XX:+Gone'), { '-XX:+UseParallelGC' }))
  end)
end)

describe('project build command', function()
  local project = require('java-tools.core.project')

  local function with_wrapper(mode)
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')
    vim.fn.writefile({ '<project/>' }, root .. '/pom.xml')
    vim.fn.writefile({ '#!/bin/sh' }, root .. '/mvnw')
    vim.fn.setfperm(root .. '/mvnw', mode)
    return root
  end

  it('runs a wrapper committed without its execute bit through sh', function()
    local root = with_wrapper('rw-r--r--')
    assert.same({ 'sh', root .. '/mvnw' }, project.build_cmd(root))
  end)

  it('runs an executable wrapper directly', function()
    local root = with_wrapper('rwxr-xr-x')
    assert.same({ root .. '/mvnw' }, project.build_cmd(root))
  end)
end)

describe('jdtls import failures', function()
  local jdtls = require('java-tools.core.jdtls')

  it('stays quiet about ordinary log lines', function()
    assert.is_nil(jdtls.import_failure('Initialized workspace in 812 ms'))
  end)

  it('says why the build did not import', function()
    assert.equal(
      'missing artifact org.projectlombok:lombok:jar:',
      jdtls.import_failure('Could not find artifact org.projectlombok:lombok:jar: in central')
    )
    assert.equal(
      'the Gradle version is too old for the JDK running it (class file 69)',
      jdtls.import_failure('BUG! exception in phase semantic analysis: Unsupported class file major version 69')
    )
  end)
end)

describe('glob over project paths', function()
  it('never runs a backtick command from a pattern taken from a project', function()
    local dir = vim.fn.tempname()
    local marker = dir .. '/pwned'
    vim.fn.mkdir(dir, 'p')

    assert.same({}, util.glob(dir, '`touch ' .. marker .. '`'))
    assert.is_false(util.exists(marker))
  end)

  it('matches files and folders by glob, nested ones too', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. '/db/migration/postgres', 'p')
    vim.fn.writefile({}, dir .. '/db/migration/postgres/V1__init.sql')

    assert.same({ dir .. '/db/migration/postgres' }, util.glob(dir, 'db/migration/*'))
    assert.same({ dir .. '/db/migration/postgres/V1__init.sql' }, util.glob(dir, '**/*.sql'))
  end)
end)

describe('project trust', function()
  local trust = require('java-tools.core.trust')

  it('keeps every part of an untrusted build from running', function()
    local java = {
      import = {
        maven = { enabled = true },
        gradle = { enabled = true, wrapper = { enabled = true }, annotationProcessing = { enabled = true } },
      },
      project = { referencedLibraries = { 'lib/**/*.jar' } },
    }

    trust.lock(java)

    assert.is_false(java.import.maven.enabled)
    assert.is_false(java.import.gradle.enabled)
    assert.is_false(java.import.gradle.wrapper.enabled)
    assert.is_false(java.import.gradle.annotationProcessing.enabled)
    assert.same({}, java.project.referencedLibraries)
  end)

  it('trusts without asking when there is no UI to ask in', function()
    local answer

    trust.check('/somewhere/cloned', function(t)
      answer = t
    end)

    assert.is_true(answer)
  end)
end)
