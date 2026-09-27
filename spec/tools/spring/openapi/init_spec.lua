local fixture = require('spec.support.fixture')
local yaml = require('java-tools.tools.spring.openapi.yaml')

describe('openapi yaml', function()
  it('reports a line it cannot read', function()
    local doc, err = yaml.decode(fixture.text('spring/openapi/unreadable.yaml'))
    assert.is_nil(doc)
    assert.truthy(err:find('line', 1, true))
  end)

  it('quotes strings that would read back as something else', function()
    local m = yaml.map()
    m.a = 'true'
    m.b = '200'
    m.c = 'x: y'
    m.d = ''
    local back = yaml.decode(yaml.encode(m))
    assert.equal('true', back.a)
    assert.equal('200', back.b)
    assert.equal('x: y', back.c)
    assert.equal('', back.d)
  end)

  it('keeps empty lists and maps apart', function()
    local m = yaml.map()
    m.security = yaml.list()
    m.schema = yaml.map()
    assert.equal(fixture.raw('spring/openapi/empty-collections.yaml'), yaml.encode(m))
  end)

  it('reads the YAML people write by hand', function()
    local doc = assert(yaml.decode(fixture.text('spring/openapi/hand-written.yaml')))
    assert.equal('3.1.0', doc.openapi)
    assert.equal('Shop', doc.info.title)
    assert.same({ 'orders', 'users' }, { doc.tags[1], doc.tags[2] })
    assert.equal('Line one\nLine two', doc.paths['/orders/{id}'].get.description)
    local p = doc.paths['/orders/{id}'].get.parameters[1]
    assert.equal('id', p.name)
    assert.is_true(p.required)
  end)

  it('writes keys in the order they were set and reads them back the same', function()
    local doc = yaml.map()
    doc.openapi = '3.1.0'
    doc.paths = yaml.map()
    doc.paths['/b'] = yaml.map()
    doc.paths['/a'] = yaml.map()
    local text = yaml.encode(doc)
    assert.truthy(text:find('/b', 1, true) < text:find('/a', 1, true))
    assert.equal(text, yaml.encode(yaml.decode(text)))
  end)
end)

describe('openapi source', function()
  local source = require('java-tools.tools.spring.openapi.source')

  it('turns down text that is not a spec', function()
    assert.is_nil(source.parse('{ not json'))
  end)

  it('reads JSON and YAML specs', function()
    assert.equal('3.1.0', source.parse('{"openapi": "3.1.0", "paths": {}}').openapi)
    assert.equal('3.0.1', source.parse(fixture.raw('spring/openapi/minimal.yaml')).openapi)
  end)
end)

describe('openapi compare', function()
  local compare = require('java-tools.tools.spring.openapi.compare')

  local function spec(paths, schemas)
    return { openapi = '3.1.0', paths = paths, components = { schemas = schemas or {} } }
  end

  it('finds nothing between equal specs', function()
    local a = spec { ['/x'] = { get = { responses = { ['200'] = {} } } } }
    local _, count = compare.report(a, vim.deepcopy(a), { 'app', 'file' })
    assert.equal(0, count)
  end)

  it('copes with specs that have no paths or components', function()
    local _, count = compare.report({ openapi = '3.1.0' }, { openapi = '3.0.0' }, { 'a', 'b' })
    assert.equal(0, count)
  end)

  it('names each side in what differs', function()
    local a = spec({
      ['/orders'] = { get = { parameters = { { name = 'page', ['in'] = 'query' } }, responses = { ['200'] = {} } } },
      ['/new'] = { post = { responses = { ['201'] = {} } } },
    }, { Order = { properties = { id = {}, total = {} } } })
    local b = spec({
      ['/orders'] = { get = { responses = { ['200'] = {}, ['404'] = {} } } },
    }, { Order = { properties = { id = {} } }, Old = {} })

    local lines, count = compare.report(a, b, { 'the app', 'openapi.yaml' })
    local text = table.concat(lines, '\n')

    assert.equal(4, count)
    assert.truthy(text:find('+ POST /new   only in the app', 1, true))
    assert.truthy(text:find('    + parameter query:page', 1, true))
    assert.truthy(text:find('    - response 404', 1, true))
    assert.truthy(text:find('    + property total', 1, true))
    assert.truthy(text:find('- schema Old   only in openapi.yaml', 1, true))
  end)
end)

describe('openapi requests', function()
  local requests = require('java-tools.tools.spring.openapi.requests')

  it('builds no requests for a spec without paths', function()
    local list, vars = requests.build { openapi = '3.1.0' }
    assert.same({}, list)
    assert.same({ host = 'http://localhost:8080' }, vars)
  end)

  it('stops examples of self-referencing schemas', function()
    local node = { type = 'object', properties = { child = { ['$ref'] = '#/components/schemas/Node' } } }
    local doc = { components = { schemas = { Node = node } } }
    assert.has_no.errors(function()
      requests.example(doc, { ['$ref'] = '#/components/schemas/Node' })
    end)
  end)

  it('fills path variables, required query parameters and a JSON body', function()
    local doc = yaml.decode(fixture.text('spring/openapi/orders.yaml'))
    local list, vars = requests.build(doc)
    assert.equal(1, #list)
    assert.same({ host = 'http://localhost:9000/api', token = '' }, vars)
    assert.equal('PUT', list[1].verb)
    assert.equal('{{host}}/orders/1?notify=true', list[1].url)
    assert.same({ 'Authorization', 'Bearer {{token}}' }, list[1].headers[1])
    local body = table.concat(list[1].body, '\n')
    assert.truthy(body:find('"email": "user@example.com"', 1, true))
    assert.truthy(body:find('"status": "NEW"', 1, true))
  end)
end)

describe('openapi build plugins', function()
  local plugins = require('java-tools.tools.spring.openapi.plugins')
  local pom = require('java-tools.tools.maven.pom')

  local function apply(text, edits)
    local lines = vim.split(text, '\n', { plain = true })

    table.sort(edits, function(a, b)
      return a.row > b.row
    end)

    for _, e in ipairs(edits) do
      for _ = 1, e.del do
        table.remove(lines, e.row + 1)
      end

      for i = #e.lines, 1, -1 do
        table.insert(lines, e.row + 1, e.lines[i])
      end
    end

    return table.concat(lines, '\n')
  end

  it('needs a <project> to edit', function()
    local edits, why = plugins.maven_edits('<settings/>', '1.5', 'http://localhost:8080/v3/api-docs')
    assert.is_nil(edits)
    assert.truthy(why)
  end)

  it('needs a plugins block in a Gradle script', function()
    local edits, why = plugins.gradle_edits(fixture.lines('spring/openapi/no-plugins.gradle'), '1.9.0', false)
    assert.is_nil(edits)
    assert.truthy(why)
  end)

  it('adds a <build> to a pom without one', function()
    local text = fixture.text('spring/openapi/no-build.pom.xml')
    local out = apply(text, assert(plugins.maven_edits(text, '1.5', 'http://localhost:8080/v3/api-docs')))
    local info = pom.read(out)
    local plugin = pom.find(info.project, 'build/plugins/plugin')
    assert.equal('springdoc-openapi-maven-plugin', pom.child_text(plugin, 'artifactId'))
  end)

  it('starts the app around the integration tests with the boot plugin', function()
    local text = fixture.text('spring/openapi/boot-plugin.pom.xml')
    local out = apply(text, assert(plugins.maven_edits(text, '1.5', 'http://localhost:8081/v3/api-docs')))

    assert.equal(fixture.text('spring/openapi/boot-plugin.pom.xml.expected'), out)
    assert.truthy(out:find('<goal>stop</goal>', 1, true))
    assert.truthy(out:find('<apiDocsUrl>http://localhost:8081/v3/api-docs</apiDocsUrl>', 1, true))
    assert.truthy(pom.read(out).project)
  end)

  it('adds the start and stop to executions the boot plugin already has', function()
    local text = fixture.text('spring/openapi/executions.pom.xml')
    local out = apply(text, assert(plugins.maven_edits(text, '1.5', 'http://localhost:8080/v3/api-docs')))
    local boot = pom.find(pom.read(out).project, 'build/plugins/plugin')
    local ids = {}

    for _, e in ipairs(pom.child(boot, 'executions').children) do
      ids[#ids + 1] = pom.child_text(e, 'id')
    end

    assert.same({ 'process-aot', 'pre-integration-test', 'post-integration-test' }, ids)
    -- One <executions> for the boot plugin and one for springdoc, none added twice.
    assert.equal(2, select(2, out:gsub('<executions>', '')))
  end)

  it('adds the Gradle plugin in the DSL of the script', function()
    local groovy_script = fixture.lines('spring/openapi/groovy-plugins.gradle')
    local groovy = assert(plugins.gradle_edits(groovy_script, '1.9.0', false))[1]
    assert.same({ "    id 'org.springdoc.openapi-gradle-plugin' version '1.9.0'" }, groovy.lines)
    assert.equal(2, groovy.row)

    local kotlin_script = fixture.lines('spring/openapi/kotlin-plugins.gradle.kts')
    local kotlin = assert(plugins.gradle_edits(kotlin_script, '1.9.0', true))[1]
    assert.same({ '    id("org.springdoc.openapi-gradle-plugin") version "1.9.0"' }, kotlin.lines)
  end)
end)

describe('openapi generator', function()
  local generator = require('java-tools.tools.spring.openapi.generator')

  local function prop(args, name)
    local props = args[#args]
    return props:match(name .. '=([^,]+)')
  end

  it('leaves Lombok out when the project has none', function()
    local args = generator.args('/s.yaml', '/out', 'com.shop', false)
    assert.is_nil(prop(args, 'additionalModelTypeAnnotations'))
  end)

  it('asks the spring generator for interfaces on Jakarta EE', function()
    local args = generator.args('/s.yaml', '/out', 'com.shop', true)
    assert.equal('spring', args[3])
    assert.truthy(vim.list_contains(args, 'com.shop.api'))
    assert.truthy(vim.list_contains(args, 'com.shop.model'))
    assert.equal('true', prop(args, 'interfaceOnly'))
    assert.equal('true', prop(args, 'useJakartaEe'))
    assert.truthy(prop(args, 'additionalModelTypeAnnotations'):find('@lombok.Builder', 1, true))
  end)
end)
