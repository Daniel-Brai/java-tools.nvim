local extras = require('java-tools.tools.new.java.extras')
local fixture = require('spec.support.fixture')
local model = require('java-tools.tools.new.java.model')
local util = require('java-tools.core.util')
local wizard = require('spec.support.wizard')

local function generate(name, opts)
  local parent = vim.fn.tempname()
  vim.fn.mkdir(parent, 'p')

  local run = wizard.run(wizard.answers(wizard.CASES[name], parent), opts)

  assert(run.ok, vim.inspect(run))

  return wizard.tree(vim.fs.joinpath(parent, run.spec.name)), run
end

local function keys(map)
  local out = vim.tbl_keys(map)
  table.sort(out)

  return out
end

describe('new Java project files', function()
  for name in pairs(wizard.CASES) do
    it(('writes the %s project like its fixture'):format(name), function()
      local files = generate(name)
      local expected = fixture.dir('new/' .. name)

      assert.are.same(keys(expected), keys(files))

      for path, text in pairs(expected) do
        assert.are.equal(text, files[path], path)
      end
    end)
  end

  it('writes the README without a wrapper like its fixture', function()
    local files = generate('maven_app_lib', { wrapper = false })

    assert.are.equal(fixture.text('new/maven_app_lib_no_wrapper/README.md'), files['README.md'])
  end)

  describe('every case', function()
    for name in pairs(wizard.CASES) do
      it(('has Java files in the layout of a careful developer in %s'):format(name), function()
        local files = generate(name)
        local count = 0

        for path, text in pairs(files) do
          if path:match('%.java$') then
            count = count + 1

            assert.is_nil(text:find('\t', 1, true), path)
            assert.is_nil(text:find('[ \t]\n'), path)
            assert.is_nil(text:find('\n\n\n'), path)
            assert.is_not_nil(text:match('^package [%w.]+;\n\n'), path)
            assert.is_not_nil(text:match('\n\n[^\n]*class [%w]+ {\n\n    '), path)
            assert.are.equal('}', text:sub(-1), path)

            for line in text:gmatch('[^\n]+') do
              assert.are.equal(0, #line:match('^ *') % 4, path .. ': ' .. line)
            end
          end
        end

        assert.is_true(count >= 2)
      end)

      it(('has a main method in every application and a test in every module in %s'):format(name), function()
        local files = generate(name)
        local mains, tests = 0, 0

        for path, text in pairs(files) do
          if text:find('public static void main(String[] args)', 1, true) then
            mains = mains + 1
          end

          if path:match('Test%.java$') and text:find('@Test', 1, true) then
            tests = tests + 1
          end
        end

        local case = wizard.CASES[name]
        local apps = case.apps and #vim.split(case.apps, '[, ]+') or (case.shape == 'Library' and 0 or 1)
        local modules = case.shape:find('and', 1, true) and 2 or 1

        if case.libs then
          modules = #vim.split(case.libs, '[, ]+') + apps
        end

        assert.are.equal(apps, mains)
        assert.are.equal(modules, tests)
      end)
    end
  end)

  describe('what each tool writes', function()
    it('writes one pom for a single Maven module and no parent', function()
      local files = generate('maven_lib')

      assert.are.same({
        '.gitignore',
        'README.md',
        'pom.xml',
        'src/main/java/com/acme/shop/Greeter.java',
        'src/test/java/com/acme/shop/GreeterTest.java',
      }, keys(files))
      assert.is_nil(files['pom.xml']:find('<modules>', 1, true))
      assert.is_nil(files['pom.xml']:find('exec-maven-plugin', 1, true))
    end)

    it('writes a parent pom with the modules and one pom per module', function()
      local files = generate('maven_libs_apps')

      assert.is_not_nil(files['pom.xml']:find('<packaging>pom</packaging>', 1, true))

      for _, module in ipairs { 'core', 'util', 'cli', 'web' } do
        assert.is_not_nil(files['pom.xml']:find('<module>' .. module .. '</module>', 1, true))
        assert.is_not_nil(files[module .. '/pom.xml'])
      end
    end)

    it('keeps the plugin versions and the release in properties of the parent', function()
      local pom = generate('maven_libs_apps')['pom.xml']

      local props = { 'maven.compiler.release', 'maven-compiler-plugin.version', 'maven-surefire-plugin.version' }

      for _, prop in ipairs(vim.list_extend(props, { 'junit.version' })) do
        assert.is_not_nil(pom:find('<' .. prop .. '>', 1, true), prop)
      end

      assert.is_nil(generate('maven_libs_apps')['cli/pom.xml']:find('<version>6.1.0', 1, true))
    end)

    it('uses a catalog, a convention plugin and no repeated block for Gradle with several modules', function()
      local files = generate('gradle_kotlin_libs_apps')

      assert.is_not_nil(files['gradle/libs.versions.toml'])
      assert.is_not_nil(files['buildSrc/src/main/kotlin/java-conventions.gradle.kts'])
      assert.is_not_nil(files['buildSrc/build.gradle.kts']:find('kotlin-dsl', 1, true))

      for _, module in ipairs { 'core', 'util', 'cli', 'web' } do
        assert.is_nil(files[module .. '/build.gradle.kts']:find('useJUnitPlatform', 1, true), module)
        assert.is_nil(files[module .. '/build.gradle.kts']:find('mavenCentral', 1, true), module)
      end
    end)

    it('keeps a single Gradle module in one build script, with no buildSrc', function()
      local files = generate('gradle_groovy_lib')

      assert.are.same({
        '.gitignore',
        'README.md',
        'build.gradle',
        'gradle/libs.versions.toml',
        'settings.gradle',
        'src/main/java/com/acme/shop/Greeter.java',
        'src/test/java/com/acme/shop/GreeterTest.java',
      }, keys(files))
      assert.is_not_nil(files['build.gradle']:find("id 'java-library'", 1, true))
      assert.is_not_nil(files['build.gradle']:find('options.release.set(25)', 1, true))
    end)

    it('uses the java-library plugin for libraries and application with a main class for apps', function()
      local files = generate('gradle_kotlin_libs_apps')

      assert.is_not_nil(files['core/build.gradle.kts']:find('`java-library`', 1, true))
      assert.is_not_nil(files['cli/build.gradle.kts']:find('mainClass.set("com.acme.shop.cli.Main")', 1, true))
      assert.is_not_nil(files['cli/build.gradle.kts']:find('implementation(project(":util"))', 1, true))
      assert.is_nil(files['core/build.gradle.kts']:find('application', 1, true))
    end)

    it('does not tell Maven projects about Gradle and the other way round', function()
      assert.is_nil(generate('maven_app_lib')['.gitignore']:find('.gradle', 1, true))
      assert.is_nil(generate('gradle_kotlin_app_lib')['.gitignore']:find('target/', 1, true))
    end)
  end)

  describe('the README', function()
    it('has no em dashes and never mentions another IDE', function()
      for name in pairs(wizard.CASES) do
        local readme = generate(name)['README.md']

        assert.is_nil(readme:find('\226\128\148', 1, true), name)
        assert.is_nil(readme:lower():find('intellij', 1, true), name)
      end
    end)

    it('lists a module that uses several libraries', function()
      local readme = generate('maven_libs_apps')['README.md']

      assert.is_not_nil(readme:find('`cli`, an application that uses `core` and `util`', 1, true))
      assert.is_not_nil(readme:find('A Java 25 project with 2 libraries and 2 applications', 1, true))
    end)

    it('can be written for a project that was never generated', function()
      local spec = assert(model.build {
        tool = 'gradle-kotlin',
        name = 'x',
        group = 'a.b',
        package = 'a.b',
        java = 21,
        dir = '',
        modules = { { name = 'x', kind = 'lib' } },
      })

      assert.is_true(util.exists('spec/fixtures/new/maven_lib/pom.xml'))
      assert.is_not_nil(extras.readme(spec, true):find('./gradlew build', 1, true))
    end)
  end)
end)
