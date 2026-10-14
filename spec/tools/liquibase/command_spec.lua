local fixture = require('spec.support.fixture')
local command = require('java-tools.tools.liquibase.actions.command')
local support = require('spec.support.liquibase')

local MASTER = support.MASTER
local PROPS = support.PROPS
local gradle_project = support.gradle_project
local project = support.project

describe('liquibase goal commands', function()
  it('has no command without a build', function()
    assert.is_nil(command.build(project { ['README'] = 'x' }, 'update'))
  end)

  it('runs a Gradle goal with the changelog in the arguments and the datasource in the environment', function()
    local root = gradle_project()
    local cmd, env = command.build(root, 'update')
    assert.are.same({
      root .. '/gradlew',
      '--console=plain',
      'update',
      '-PliquibaseChangelogFile=db/changelog/db.changelog-master.yaml',
      '-PliquibaseSearchPath=' .. root .. '/src/main/resources',
    }, cmd)
    assert.are.same({
      LIQUIBASE_COMMAND_PASSWORD = 'pw',
      LIQUIBASE_COMMAND_URL = 'jdbc:postgresql://localhost:5432/shop',
      LIQUIBASE_COMMAND_USERNAME = 'me',
    }, env)
  end)

  it('passes the count of a rollback as an argument with the 3.x plugin', function()
    local cmd = command.build(gradle_project(), 'rollbackCount', 2)
    assert.are.equal('rollbackCount', cmd[3])
    assert.is_true(vim.list_contains(cmd, '-PliquibaseCount=2'))
  end)

  it('passes it as the command value, and the older changelog name, with the 2.x plugin', function()
    local root = gradle_project { ['build.gradle.kts'] = support.GRADLE_PLUGIN:format('2.2.2') }
    local cmd = command.build(root, 'rollbackCount', 2)
    assert.are.equal(2, command.gradle_plugin_major(root))
    assert.is_true(vim.list_contains(cmd, '-PliquibaseCommandValue=2'))
    assert.is_true(vim.list_contains(cmd, '-PliquibaseChangeLogFile=db/changelog/db.changelog-master.yaml'))
    assert.is_false(vim.list_contains(cmd, '-PliquibaseCount=2'))
  end)

  it('reads the plugin version from Groovy, a version catalog entry and the classpath form', function()
    local function major(files)
      return command.gradle_plugin_major(project(files))
    end

    local catalog = 'lb = { id = "org.liquibase.gradle", version = "2.2.0" }'

    assert.are.equal(2, major { ['build.gradle'] = "plugins { id 'org.liquibase.gradle' version '2.1.1' }" })
    assert.are.equal(2, major { ['build.gradle'] = 'x', ['gradle/libs.versions.toml'] = catalog })
    assert.are.equal(2, major { ['build.gradle'] = "classpath 'org.liquibase:liquibase-gradle-plugin:2.2.2'" })
    local indirect = "plugins { id 'org.liquibase.gradle' version libs.versions.lb.get() }"
    assert.are.equal(3, major { ['build.gradle'] = indirect })
  end)

  it('names the Gradle tasks the plugin makes, and runs in the project that applies it', function()
    local root = gradle_project {
      ['build.gradle.kts'] = 'plugins { java }',
      ['settings.gradle.kts'] = 'include("app")',
      ['app/build.gradle.kts'] = support.GRADLE_PLUGIN:format('3.1.1'),
      ['app/' .. MASTER] = 'databaseChangeLog: []',
      ['app/src/main/resources/application.properties'] = PROPS,
    }
    vim.fn.delete(root .. '/src', 'rf')

    local tasks = { clearCheckSums = ':app:clearChecksums', updateSQL = ':app:updateSql', history = ':app:history' }

    for goal, task in pairs(tasks) do
      assert.are.equal(task, command.build(root, goal)[3])
    end

    local search_path = '-PliquibaseSearchPath=' .. root .. '/app/src/main/resources'
    assert.is_true(vim.list_contains(command.build(root, 'update'), search_path))
  end)

  it('knows whether the Gradle build declares the plugin', function()
    assert.is_true(command.target(gradle_project()).declared)
    assert.is_false(command.target(gradle_project { ['build.gradle.kts'] = 'plugins { java }' }).declared)
  end)

  describe('with Maven', function()
    local root = project {
      ['pom.xml'] = '<project><artifactId>liquibase-maven-plugin</artifactId></project>',
      ['mvnw'] = '',
      ['src/main/resources/application.properties'] = PROPS,
      [MASTER] = 'databaseChangeLog: []',
    }

    it('keeps the goal names and the changelog arguments', function()
      local cmd = command.build(root, 'clearCheckSums')
      assert.are.equal('liquibase:clearCheckSums', cmd[2])
      assert.is_true(vim.list_contains(cmd, '-Dliquibase.changeLogFile=db/changelog/db.changelog-master.yaml'))
      assert.are.equal('liquibase:rollback', command.build(root, 'rollbackCount', 3)[2])
      assert.is_true(vim.list_contains(command.build(root, 'rollbackCount', 3), '-Dliquibase.rollbackCount=3'))
      assert.is_true(vim.list_contains(command.build(root, 'status'), '-Dliquibase.verbose=true'))
    end)

    it('keeps the datasource out of the arguments, in a private file that cleanup removes', function()
      local cmd, env, cleanup = command.build(root, 'update')
      assert.is_nil(env)

      for _, arg in ipairs(cmd) do
        assert.is_nil(arg:find('pw', 1, true))
        assert.is_nil(arg:find('jdbc:', 1, true))
      end

      assert.is_true(vim.list_contains(cmd, '-Dliquibase.propertyFile=jt.properties'))

      local dir = vim
        .iter(cmd)
        :map(function(a)
          return a:match('^%-Dliquibase%.searchPath=.+,(.+)$')
        end)
        :next()
      local written = fixture.lines('liquibase/command/jt.properties.expected')

      assert.same(written, vim.fn.readfile(dir .. '/jt.properties'))
      cleanup()
      assert.are.equal(0, vim.fn.isdirectory(dir))
    end)
  end)
end)
