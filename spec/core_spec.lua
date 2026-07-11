local util = require('java-tools.core.util')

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
    local row, col = util.offset_to_pos('ab\ncd\nef', 5)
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
      ['pom.xml'] = [[
<project>
  <parent>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-parent</artifactId>
    <version>4.0.7</version>
  </parent>
  <properties><java.version>25</java.version></properties>
  <dependencies>
    <dependency><artifactId>spring-boot-starter-data-jpa</artifactId></dependency>
    <dependency><artifactId>flyway-core</artifactId></dependency>
  </dependencies>
</project>]],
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
      ['build.gradle.kts'] = [[
plugins { id("org.springframework.boot") version "3.5.0" }
java { toolchain { languageVersion = JavaLanguageVersion.of(21) } }
dependencies { implementation("org.springframework.boot:spring-boot-starter-thymeleaf") }]],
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

    rpc.request(
      'textDocument/hover',
      { textDocument = { uri = 'file:///nowhere.java' }, position = { line = 0, character = 0 } },
      function(err, result)
        assert.is_nil(err)
        got, done = result, true
      end
    )

    vim.wait(1000, function()
      return done
    end)
    assert.is_nil(got)
  end)
end)
