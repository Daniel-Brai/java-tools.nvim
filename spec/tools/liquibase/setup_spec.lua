local fixture = require('spec.support.fixture')
local setup = require('java-tools.tools.liquibase.actions.setup.gradle')
local setup_maven = require('java-tools.tools.liquibase.actions.setup.maven')
local support = require('spec.support.liquibase')

local lines = support.lines

local SETUP = {
  plugin = '3.1.1',
  core = '5.0.4',
  runtime = { 'org.liquibase:liquibase-core:5.0.4', 'info.picocli:picocli:4.7.7', 'org.postgresql:postgresql:42.7.8' },
  changelog = 'db/changelog/db.changelog-master.yaml',
  resources = 'src/main/resources',
  url = 'jdbc:postgresql://localhost:5432/shop',
  username = "me'o",
}

local function applied(src, edits)
  local out = vim.split(src, '\n', { plain = true })
  table.sort(edits, function(a, b)
    return a.row > b.row
  end)

  for _, e in ipairs(edits) do
    for _ = 1, e.del do
      table.remove(out, e.row + 1)
    end

    for i = #e.lines, 1, -1 do
      table.insert(out, e.row + 1, e.lines[i])
    end
  end

  return table.concat(out, '\n')
end

describe('liquibase gradle setup', function()
  local KTS = fixture.text('liquibase/setup/kotlin.build.gradle.kts')

  it('does nothing without a plugins block, since the plugin has to go there', function()
    local edits, why = setup.edits(lines("apply plugin: 'java'"), false, SETUP)
    assert.is_nil(edits)
    assert.is_truthy(why:find('plugins', 1, true))
  end)

  it('sets up a Kotlin script: classpath, plugin, runtime and activity', function()
    local out = applied(KTS, setup.edits(lines(KTS), true, SETUP))
    assert.are.equal(fixture.text('liquibase/setup/kotlin.build.gradle.kts.expected'), out)
  end)

  it('sets up a Groovy script in its own syntax, with no literal password', function()
    local groovy = KTS:gsub('id%("([^"]+)"%) version "([^"]+)"', "id '%1' version '%2'"):gsub('%("([^"]+)"%)', " '%1'")
    local out = applied(groovy, setup.edits(lines(groovy), false, SETUP))
    assert.is_truthy(out:find("classpath 'org.liquibase:liquibase-core:5.0.4'", 1, true))
    assert.is_truthy(out:find(fixture.text('liquibase/setup/groovy-plugin-line.expected'), 1, true))
    assert.is_truthy(out:find(fixture.text('liquibase/setup/groovy-runtime-line.expected'), 1, true))
    assert.is_truthy(out:find(fixture.text('liquibase/setup/groovy-activity.expected'), 1, true))
  end)

  it('creates the dependencies block when the script has none', function()
    local src = fixture.text('liquibase/setup/plugins-only.build.gradle.kts')
    local out = applied(src, setup.edits(lines(src), true, SETUP))
    local created = fixture.text('liquibase/setup/created-dependencies.expected')

    assert.is_truthy(out:find('\n' .. created, 1, true))
    assert.are.equal(1, select(2, out:gsub('\ndependencies {', '')))
  end)

  it('puts Liquibase into a buildscript block the script already has, and adds nothing twice', function()
    local src = fixture.text('liquibase/setup/buildscript.build.gradle.kts')
    local edits = setup.edits(lines(src), true, SETUP)
    local out = applied(src, edits)
    assert.is_nil(out:find('liquibase-core:5.0.4', 1, true))
    assert.is_truthy(out:find('liquibaseRuntime("info.picocli:picocli:4.7.7")', 1, true))
    assert.are.equal(1, select(2, out:gsub('org.liquibase.gradle', '')))
    assert.are.equal(1, select(2, out:gsub('\nliquibase {', '')))
    assert.are.equal(1, select(2, out:gsub('org.postgresql:postgresql', '')))
  end)

  it('adds a dependencies block to a buildscript that has repositories only', function()
    local src = fixture.text('liquibase/setup/buildscript-repositories-only.build.gradle.kts')
    local out = applied(src, setup.edits(lines(src), true, SETUP))
    local block = fixture.text('liquibase/setup/buildscript-classpath.expected')
    assert.is_truthy(out:find(block, 1, true))
  end)
end)

describe('liquibase maven setup', function()
  local MAVEN = {
    version = '${liquibase.version}',
    driver = 'org.postgresql:postgresql:42.7.8',
    changelog = 'db/changelog/db.changelog-master.yaml',
    resources = 'src/main/resources',
    username = 'me',
  }

  it('needs a project element', function()
    local edits, why = setup_maven.edits('<settings/>', MAVEN)
    assert.is_nil(edits)
    assert.is_truthy(why)
  end)

  it('adds the plugin with the driver, and the datasource defaults as properties, with no literal password', function()
    local text = fixture.text('liquibase/setup/pom-with-plugin.xml')
    local out = applied(text, setup_maven.edits(text, MAVEN))
    local props = fixture.raw('liquibase/setup/maven-properties-start.expected')

    assert.is_truthy(out:find(fixture.text('liquibase/setup/maven-plugin.expected.xml'), 1, true))
    assert.is_truthy(out:find(props, 1, true))
    local search = '<liquibase.searchPath>${project.basedir}/src/main/resources</liquibase.searchPath>'
    assert.is_truthy(out:find(search, 1, true))
    assert.is_truthy(out:find('<liquibase.username>me</liquibase.username>', 1, true))
    assert.is_nil(out:find('<liquibase.url>', 1, true))
  end)

  it('adds to the properties and build the pom already has', function()
    local text = fixture.text('liquibase/setup/pom-with-properties.xml')
    local out = applied(text, setup_maven.edits(text, MAVEN))
    assert.is_truthy(out:find(fixture.text('liquibase/setup/maven-properties-merged.expected'), 1, true))
    assert.are.equal(1, select(2, out:gsub('<properties>', '')))
    assert.is_truthy(out:find(fixture.raw('liquibase/setup/maven-build-added.expected'), 1, true))
    assert.is_truthy(out:find(fixture.text('liquibase/setup/maven-build-closed.expected'), 1, true))
  end)
end)
