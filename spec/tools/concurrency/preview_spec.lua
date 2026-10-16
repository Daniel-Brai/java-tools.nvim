local facts = require('java-tools.tools.concurrency.facts')
local preview = require('java-tools.tools.concurrency.preview')
local fixture = require('spec.support.fixture')
local support = require('spec.support.concurrency')

local apply = support.apply
local by_code = support.by_code
local check = support.check
local project = support.project

describe('versions', function()
  it('knows when structured concurrency is preview and final', function()
    assert.equal('none', facts.structured(18))
    assert.equal('incubator', facts.structured(20))
    assert.equal('preview', facts.structured(21))
    assert.equal('preview', facts.structured(27))
    assert.equal('final', facts.structured(28))
    assert.equal(505, facts.structured_jep(25))
    assert.equal(533, facts.structured_jep(27))
  end)

  it('knows scoped values are final in 25 and pinning ends in 24', function()
    assert.equal('preview', facts.scoped_values(24))
    assert.equal('final', facts.scoped_values(25))
    assert.is_true(facts.pins_on_synchronized(23))
    assert.is_false(facts.pins_on_synchronized(24))
    assert.is_false(facts.pins_on_synchronized(17))
  end)
end)

describe('preview in the build', function()
  local code = fixture.text('concurrency/structured/ScopeJoined.java')

  it('reports structured concurrency without --enable-preview and fixes the pom', function()
    local root = project(25)
    local p = by_code(check(code, root, { 'structured' }), 'preview-compile')

    assert.equal(1, p.severity)
    assert.is_truthy(p.message:find('JEP 505', 1, true))

    local edits = vim.tbl_map(function(e)
      e.path = nil
      return e
    end, vim.deepcopy(p.fix.edits))
    local pom = apply(table.concat(vim.fn.readfile(root .. '/pom.xml'), '\n'), edits)

    assert.is_truthy(pom:find('<maven.compiler.enablePreview>true</maven.compiler.enablePreview>', 1, true))
    assert.is_truthy(pom:find('<argLine>--enable-preview</argLine>', 1, true))
  end)

  it('stays quiet once the build has the flag, and when the API is final', function()
    assert.same({}, check(code, project(25, support.PREVIEW_FLAGS), { 'structured' }))
    assert.same({}, check(code, project(28), { 'structured' }))
    assert.same({}, check(code, project(17), { 'structured' }))
  end)

  it('warns when only the compiler has the flag', function()
    local root = project(25, support.PREVIEW_COMPILER_ONLY)
    local p = by_code(check(code, root, { 'structured' }), 'preview-run')

    assert.equal(2, p.severity)
  end)

  it('treats ScopedValue as preview through 24 and final from 25', function()
    local text = fixture.text('concurrency/structured/ScopedValueKey.java')

    assert.is_not_nil(by_code(check(text, project(24), { 'structured' }), 'preview-compile'))
    assert.same({}, check(text, project(25), { 'structured' }))
  end)

  it('adds a block to a Gradle build', function()
    local root = project(21, nil, fixture.text('concurrency/gradle/build.gradle.kts'))
    local p = by_code(check(code, root, { 'structured' }), 'preview-compile')
    local edit = p.fix.edits[1]

    local flag = 'tasks.withType<JavaCompile>().configureEach { options.compilerArgs.add("--enable-preview") }'
    assert.is_truthy(edit.text:find(flag, 1, true))
    assert.is_truthy(edit.text:find('withType<Test>', 1, true))
  end)

  it('adds the flag to the JVM arguments of runs and tests', function()
    assert.same({}, preview.extend(project(25), {}))
    assert.same({ '-Xmx1g' }, preview.extend(project(25), { '-Xmx1g' }))

    local on = project(25, support.PREVIEW_COMPILER_ONLY)

    assert.same({ '--enable-preview', '-Xmx1g' }, preview.extend(on, { '-Xmx1g' }))
    assert.same({ '--enable-preview' }, preview.extend(on, { '--enable-preview' }))
  end)
end)
