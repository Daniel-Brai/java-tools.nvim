-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local apply = require('java-tools.tools.migrate.apply')
local fixture = require('spec.support.fixture')
local patch = require('java-tools.tools.migrate.patch')
local recipes = require('java-tools.tools.migrate.recipes')
local review = require('java-tools.tools.migrate.review')
local runner = require('java-tools.tools.migrate.runner')

---A project with the facts the recipes look at. `over` changes them.
---@param over? table
local function project(over)
  local p = {
    root = '/tmp/demo',
    build = 'maven',
    build_files = { '/tmp/demo/pom.xml' },
    text = '',
    uses = {},
    java_version = '25',
    spring_boot = '4.0.0',
    versions = { boot = 4, security = 7, security_version = '7.0', hibernate = 7, junit = 6, jakarta = true },
  }

  return vim.tbl_deep_extend('force', p, over or {})
end

---Recipe ids offered for a project.
local function ids(p)
  return vim.tbl_map(function(r)
    return r.id
  end, recipes.offers(p))
end

describe('migrate: recipes', function()
  it('offers no upgrade, only static analysis, when everything is current', function()
    assert.same({ 'static' }, ids(project()))
  end)

  it('offers nothing without a Maven or Gradle build', function()
    assert.same({}, ids(project { build = 'none' }))
  end)

  it('does not offer Java 21 or 25 when the Java version is unknown', function()
    local p = project()
    p.java_version = nil

    assert.same({ 'static' }, ids(p))
  end)

  it('does not offer Boot 4 from Boot 3.4, but 3.5 first', function()
    local p = project {
      spring_boot = '3.4.1',
      versions = { boot = 3, security = 6, hibernate = 6, junit = 5, jakarta = true },
    }

    assert.same({ 'boot3', 'static' }, ids(p))
  end)

  it('offers Boot 4 from Boot 3.5', function()
    local p = project {
      spring_boot = '3.5.0',
      versions = { boot = 3, security = 6, hibernate = 6, junit = 5, jakarta = true },
    }

    assert.same({ 'boot4', 'static' }, ids(p))
  end)

  it('leaves javax, Security and Hibernate to the Boot 3 recipe on Boot 2', function()
    local p = project {
      spring_boot = '2.7.18',
      java_version = '11',
      uses = { jpa = true },
      versions = { boot = 2, security = 5, hibernate = 5, junit = 5, jakarta = false },
    }

    assert.same({ 'boot3', 'java21', 'static' }, ids(p))
  end)

  it('offers JUnit 4 to 5 only when the build names JUnit 4', function()
    local with = project { text = '<artifactId>junit</artifactId>', versions = { junit = 5 } }

    assert.same({ 'junit5', 'static' }, ids(with))
    assert.same({ 'static' }, ids(project { versions = { junit = 5 } }))
  end)

  it('offers javax to jakarta, Security 5 and Hibernate 5 for a plain build', function()
    local p = project { java_version = '21', uses = { jpa = true } }
    p.spring_boot = nil
    p.versions = { security = 5, hibernate = 5, jakarta = false }

    assert.same({ 'java25', 'security6', 'hibernate6', 'jakarta', 'static' }, ids(p))
  end)

  it('names a real recipe and artifact for every entry', function()
    for _, r in ipairs(recipes.CATALOG) do
      assert.matches('^org%.openrewrite%.[%w_.]+$', r.recipe)
      assert.truthy(#r.artifacts > 0, r.id)
      assert.truthy(#r.desc > 0, r.id)
    end
  end)
end)

local SAMPLE = fixture.raw('migrate/sample.patch')

describe('migrate: patch', function()
  it('reads nothing from text that is no patch', function()
    assert.same({}, patch.parse('', '/p'))
    assert.same({}, patch.parse(fixture.raw('migrate/not-a-patch.txt'), '/p'))
  end)

  it('splits a patch into files with their kind and size', function()
    local files = patch.parse(SAMPLE, '/p')

    assert.equal(4, #files)
    local first = files[1]

    assert.same(
      { 'modified', 'pom.xml', 'pom.xml', 2, 1 },
      { first.kind, first.path, first.old_path, first.added, first.removed }
    )
    assert.same({ 'renamed', 'src/New.java', 'src/Old.java' }, { files[2].kind, files[2].path, files[2].old_path })
    assert.same({ 'deleted', 'src/Gone.java' }, { files[3].kind, files[3].path })
    assert.same({ 'added', 'src/Fresh.java' }, { files[4].kind, files[4].path })
    assert.equal('/p', files[1].base)
  end)

  it('applies only the accepted files, each block whole', function()
    local files = patch.parse(SAMPLE, '/p')
    local input = patch.apply_input(files, { ['pom.xml'] = true, ['src/Fresh.java'] = true })

    assert.equal(files[1].text .. files[4].text, input)
    assert.is_nil(input:find('Gone.java', 1, true))
    assert.equal('', patch.apply_input(files, {}))
  end)

  it('finds the files with uncommitted changes, by old or new path', function()
    local files = patch.parse(SAMPLE, '/p')

    assert.same({ 'src/New.java' }, patch.dirty(files, { 'src/Old.java', 'README.md' }))
    assert.same({}, patch.dirty(files, { 'README.md' }))
  end)

  it('reads a real dry run patch', function()
    local files = patch.parse(fixture.text('migrate/rewrite.patch'), '/p')

    assert.truthy(#files > 1)

    for _, file in ipairs(files) do
      assert.truthy(file.path ~= '')
      assert.truthy(file.added + file.removed > 0, file.path)
      assert.equal('diff --git', file.text:sub(1, 10))
    end
  end)
end)

describe('migrate: running', function()
  local versions = {
    plugin = '6.1.0',
    artifacts = { ['rewrite-spring'] = '6.2.0', ['rewrite-migrate-java'] = '3.3.0' },
  }
  local boot3 = recipes.CATALOG[5]

  it('runs the Maven plugin by its full name without editing the pom', function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')
    vim.fn.writefile({ '<project/>' }, root .. '/pom.xml')

    local cmd = runner.command(project { root = root }, boot3, versions)

    vim.fn.delete(root, 'rf')

    assert.equal('org.openrewrite.maven:rewrite-maven-plugin:6.1.0:dryRun', cmd[#cmd - 2])
    assert.equal('-Drewrite.recipeArtifactCoordinates=' .. table.concat({
      'org.openrewrite.recipe:rewrite-spring:6.2.0',
      'org.openrewrite.recipe:rewrite-migrate-java:3.3.0',
    }, ','), cmd[#cmd - 1])
    assert.equal('-Drewrite.activeRecipes=org.openrewrite.java.spring.boot3.UpgradeSpringBoot_3_5', cmd[#cmd])
  end)

  it('gives Gradle an init script that applies the plugin and the recipes', function()
    local script = runner.gradle_script(boot3, versions)

    assert.matches('org.openrewrite:plugin:6.1.0', script, 1, true)
    assert.matches('rewrite("org.openrewrite.recipe:rewrite-spring:6.2.0")', script, 1, true)
    assert.matches('activeRecipe("org.openrewrite.java.spring.boot3.UpgradeSpringBoot_3_5")', script, 1, true)
  end)

  it('lets the init script find its own dependencies on Maven Central too', function()
    local script = runner.gradle_script(boot3, versions)
    local repositories = script:match('initscript {(.-)dependencies')

    assert.matches('mavenCentral()', repositories, 1, true)
    assert.matches('plugins.gradle.org/m2', repositories, 1, true)
  end)

  it('ignores the Gradle wrapper and version catalogs when looking for patches', function()
    local paths = runner.patch_paths(project {
      build = 'gradle',
      build_files = {
        '/tmp/demo/build.gradle',
        '/tmp/demo/gradle/libs.versions.toml',
        '/tmp/demo/gradle/wrapper/gradle-wrapper.properties',
      },
    })

    assert.equal(1, #paths)
    assert.equal('/tmp/demo', paths[1].base)
  end)

  it('looks for the patch where each build writes it', function()
    local maven = runner.patch_paths(project())
    local gradle = runner.patch_paths(project {
      build = 'gradle',
      build_files = { '/tmp/demo/build.gradle', '/tmp/demo/app/build.gradle' },
    })

    assert.same({ { base = '/tmp/demo', path = '/tmp/demo/target/rewrite/rewrite.patch' } }, maven)
    assert.equal('/tmp/demo/build/reports/rewrite/rewrite.patch', gradle[1].path)
    assert.equal('/tmp/demo/app/build/reports/rewrite/rewrite.patch', gradle[2].path)
  end)
end)

describe('migrate: applying', function()
  local dir = vim.fn.tempname()

  ---Runs git in the temporary checkout.
  local function git(...)
    local cmd = vim.list_extend({ 'git', '-c', 'user.email=a@b', '-c', 'user.name=n' }, { ... })
    local res = vim.system(cmd, { cwd = dir, text = true }):wait()
    assert.equal(0, res.code, res.stderr)
  end

  before_each(function()
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile({ 'a', 'b' }, dir .. '/one.txt')
    vim.fn.writefile({ 'c' }, dir .. '/two.txt')
    git('init', '-q')
    git('add', '.')
    git('commit', '-qm', 'init')
  end)

  after_each(function()
    vim.fn.delete(dir, 'rf')
  end)

  local PATCH = fixture.raw('migrate/two-files.patch')

  ---Runs `fn` where the async helpers work and waits for it.
  local function await(fn)
    local result
    local finished = false

    require('java-tools.core.async').run(function()
      result = { fn() }
      finished = true
    end)
    vim.wait(10000, function()
      return finished
    end)

    return unpack(result)
  end

  it('applies the accepted file and leaves the skipped one alone', function()
    local files = patch.parse(PATCH, dir)
    local applied = await(function()
      return apply.apply(files, { ['one.txt'] = true })
    end)

    assert.equal(1, #applied)
    assert.same({ 'a', 'B' }, vim.fn.readfile(dir .. '/one.txt'))
    assert.same({ 'c' }, vim.fn.readfile(dir .. '/two.txt'))
  end)

  it('refuses to apply over a file with uncommitted changes unless confirmed', function()
    vim.fn.writefile({ 'a', 'b', 'mine' }, dir .. '/one.txt')

    local files = patch.parse(PATCH, dir)
    local dirty = await(function()
      return apply.uncommitted(dir, files)
    end)

    assert.same({ 'one.txt' }, dirty)

    local real = require('java-tools.core.ui').confirm
    require('java-tools.core.ui').confirm = function()
      return false
    end

    local applied, err = await(function()
      return apply.apply(files, { ['one.txt'] = true, ['two.txt'] = true })
    end)

    require('java-tools.core.ui').confirm = real

    assert.is_nil(applied)
    assert.matches('Commit or stash one.txt', err, 1, true)
    assert.same({ 'a', 'b', 'mine' }, vim.fn.readfile(dir .. '/one.txt'))
    assert.same({ 'c' }, vim.fn.readfile(dir .. '/two.txt'))
  end)

  it('summarises the files and the build files among them', function()
    local files = patch.parse(SAMPLE, '/p')
    local lines = apply.summary(recipes.CATALOG[5], files, false)
    local text = table.concat(lines, '\n')

    assert.matches('4 files changed', text, 1, true)
    assert.matches('Build files updated: pom.xml', text, 1, true)
    assert.matches(':Java test all', text, 1, true)
  end)

  it('marks each file in the review list by what was decided', function()
    local file = patch.parse(SAMPLE, '/p')[1]

    assert.equal('[x] M pom.xml  +2 -1', review.label(file, 'accepted'))
    assert.equal('[-] M pom.xml  +2 -1', review.label(file, 'skipped'))
    assert.equal('[ ] M pom.xml  +2 -1', review.label(file))
  end)
end)
