local ask = require('java-tools.tools.new.java.ask')
local model = require('java-tools.tools.new.java.model')
local stub = require('spec.support.stub')
local versions = require('java-tools.tools.new.java.versions')
local wizard = require('spec.support.wizard')
local wrapper = require('java-tools.tools.new.java.wrapper')

local function project(modules)
  return {
    tool = 'maven',
    name = 'shop',
    group = 'com.acme',
    package = 'com.acme',
    java = 21,
    dir = '',
    modules = modules,
  }
end

local function lib(name, uses)
  return { name = name, kind = 'lib', uses = uses or {} }
end

local function app(name, uses)
  return { name = name, kind = 'app', uses = uses or {} }
end

local function names(modules)
  return vim.tbl_map(function(m)
    return m.name
  end, modules)
end

describe('new Java project model', function()
  describe('refusing a project', function()
    it('refuses a library that uses itself', function()
      local _, err = model.build(project { lib('core', { 'core' }), app('cli', { 'core' }) })

      assert.is_true(err:find('core -> core', 1, true) ~= nil)
    end)

    it('names the whole circle of three libraries', function()
      local libs = { lib('a', { 'b' }), lib('b', { 'c' }), lib('c', { 'a' }), app('cli', { 'a' }) }
      local _, err = model.build(project(libs))

      assert.is_true(err:find('a -> b -> c -> a', 1, true) ~= nil)
    end)

    it('names a circle that does not include the first library', function()
      local _, err = model.build(project { lib('a', { 'b' }), lib('b', { 'c' }), lib('c', { 'b' }) })

      assert.is_true(err:find('b -> c -> b', 1, true) ~= nil)
    end)

    it('refuses to use a module that does not exist', function()
      local _, err = model.build(project { lib('a'), app('cli', { 'nope' }) })

      assert.are.equal('cli uses nope, which is not one of the modules.', err)
    end)

    it('refuses to use an application', function()
      local _, err = model.build(project { app('web'), app('cli', { 'web' }) })

      assert.is_true(err:find('an application cannot be used', 1, true) ~= nil)
    end)

    it('refuses a library named like a class that would clash with the tests', function()
      for _, bad in ipairs { 'main', 'test', 'string', 'object', 'assertions' } do
        local _, err = model.build(project { lib(bad), app('cli') })

        assert.is_not_nil(err, bad)
      end
    end)

    it('refuses names that give the same package', function()
      local _, err = model.build(project { lib('my-lib'), lib('my_lib'), app('cli') })

      assert.is_true(err:find('Two modules', 1, true) ~= nil)
    end)

    it('refuses a bad group, package and project name', function()
      local bad_group = project { app('cli') }
      bad_group.group = 'Com.Acme'
      assert.is_not_nil(select(2, model.build(bad_group)))

      local bad_package = project { app('cli') }
      bad_package.package = 'com.acme.int'
      assert.is_true(select(2, model.build(bad_package)):find('int is a Java keyword', 1, true) ~= nil)

      local bad_name = project { app('cli') }
      bad_name.name = 'My Shop'
      assert.is_not_nil(select(2, model.build(bad_name)))
    end)
  end)

  describe('building the model', function()
    it('puts a library before everything that uses it', function()
      local spec = assert(model.build(project { app('cli', { 'util' }), lib('util', { 'core' }), lib('core') }))

      assert.are.same({ 'core', 'util', 'cli' }, names(spec.modules))
    end)

    it('gives each module of several a package, class and folder', function()
      local spec = assert(model.build(project { lib('pricing-core'), app('web-app', { 'pricing-core' }) }))
      local core, web = spec.modules[1], spec.modules[2]

      assert.is_false(spec.single)
      assert.are.same({ 'com.acme.pricingcore', 'PricingCore', 'pricing-core' }, { core.pkg, core.class, core.dir })
      assert.are.same({ 'com.acme.webapp', 'Main', 'web-app' }, { web.pkg, web.class, web.dir })
      assert.are.equal(core, web.deps[1])
    end)

    it('keeps a single module in the base package and the project folder', function()
      local spec = assert(model.build(project { lib('shop') }))

      assert.is_true(spec.single)
      assert.are.same({ 'com.acme', 'Shop', '.' }, { spec.modules[1].pkg, spec.modules[1].class, spec.modules[1].dir })
    end)

    it('splits a list of names on commas and spaces, and reads - as none', function()
      assert.are.same({ 'a', 'b', 'c' }, model.names('a, b  c'))
      assert.are.same({}, model.names('-'))
      assert.are.same({}, model.names('none'))
    end)

    it('derives a package from a group id', function()
      assert.are.equal('com.mycompany.tools', model.package_of_group('com.my-company.tools'))
    end)
  end)

  describe('the Java versions offered', function()
    it('puts the newest installed LTS first and the others after, newest first', function()
      local jdks = { { major = 21 }, { major = 27 }, { major = 25 }, { major = 26 }, { major = 25 } }
      local choices = ask.java_choices(jdks)

      assert.are.same(
        { 25, 27, 26, 21 },
        vim.tbl_map(function(c)
          return c.major
        end, choices)
      )
      assert.are.equal('Java 25 (LTS, default)', choices[1].label)
      assert.are.equal('Java 21 (LTS)', choices[4].label)
      assert.are.equal('Java 27', choices[2].label)
    end)

    it('defaults to the newest when no LTS is installed', function()
      local choices = ask.java_choices { { major = 26 }, { major = 27 } }

      assert.are.equal('Java 27 (default)', choices[1].label)
    end)

    it('offers 21 and 17 when no JDK is found', function()
      local choices = ask.java_choices {}

      assert.are.same(
        { 21, 17 },
        vim.tbl_map(function(c)
          return c.major
        end, choices)
      )
    end)

    it('leaves out versions older than 8', function()
      local choices = ask.java_choices { { major = 7 }, { major = 11 } }

      assert.are.same(
        { 11 },
        vim.tbl_map(function(c)
          return c.major
        end, choices)
      )
    end)
  end)

  describe('versions', function()
    local function resolve(spec, central)
      local found
      local restore = stub.stub(require('java-tools.tools.maven.central'), {
        latest = function(g, a, cb)
          vim.schedule(function()
            cb(central[g .. ':' .. a])
          end)
        end,
      })

      require('java-tools.core.async').run(function()
        found = versions.resolve(spec)
      end)
      vim.wait(2000, function()
        return found ~= nil
      end, 5)
      restore()

      return found
    end

    it('takes the latest stable versions from Maven Central', function()
      local spec = assert(model.build(project { app('cli') }))

      assert.are.same(
        { junit = '6.1.0', compiler = '3.15.0', surefire = '3.5.4', exec = '3.6.0' },
        resolve(spec, wizard.CENTRAL)
      )
    end)

    it('falls back to pinned versions offline', function()
      local spec = assert(model.build(project { app('cli') }))

      assert.are.same(versions.PINNED, resolve(spec, {}))
    end)

    it('asks only for JUnit when the build is Gradle', function()
      local spec = assert(model.build(project { app('cli') }))
      spec.tool = 'gradle-kotlin'

      assert.are.same({ junit = '6.1.0' }, resolve(spec, wizard.CENTRAL))
    end)

    it('leaves out the exec plugin for a library', function()
      local spec = assert(model.build(project { lib('core') }))

      assert.is_nil(resolve(spec, wizard.CENTRAL).exec)
    end)

    it('keeps JUnit 5 for a Java older than 17', function()
      local spec = assert(model.build(project { lib('core') }))
      spec.java = 11

      assert.are.equal('5.13.4', resolve(spec, wizard.CENTRAL).junit)
    end)
  end)

  describe('the wrapper', function()
    it('says Maven is missing when mvn is not installed', function()
      local restore = stub.stub(vim.fn, {
        executable = function()
          return 0
        end,
      })
      local cmd, note = wrapper.command { tool = 'maven' }
      restore()

      assert.is_nil(cmd)
      assert.is_true(note:find('Maven is not installed', 1, true) ~= nil)
      assert.is_true(note:find('mvn wrapper:wrapper', 1, true) ~= nil)
    end)

    it('says Gradle is missing when there is no gradle', function()
      local restore = stub.stub(require('java-tools.tools.gradle.actions.scaffold'), {
        gradle_binary = function() end,
      })
      local cmd, note = wrapper.command { tool = 'gradle-kotlin' }
      restore()

      assert.is_nil(cmd)
      assert.is_true(note:find('Gradle is not installed', 1, true) ~= nil)
    end)

    it('writes the wrapper with the installed tool', function()
      local gradle = stub.stub(require('java-tools.tools.gradle.actions.scaffold'), {
        gradle_binary = function()
          return '/opt/gradle/bin/gradle'
        end,
      })

      local cmd = wrapper.command { tool = 'gradle-groovy' }

      assert.are.same({ '/opt/gradle/bin/gradle', 'wrapper', '--quiet', '--no-daemon' }, cmd)
      gradle()

      local mvn = stub.stub(vim.fn, {
        executable = function()
          return 1
        end,
      })

      assert.are.same({ 'mvn', '-q', 'wrapper:wrapper' }, (wrapper.command { tool = 'maven' }))
      mvn()
    end)
  end)
end)
