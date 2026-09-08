local support = require('spec.support.mapstruct')
local provider = require('java-tools.tools.mapstruct.provider')
local fixture = require('spec.support.fixture')

local diagnostics, messages = support.diagnostics, support.messages
local mapper_diagnostics = support.mapper_diagnostics
local open, project, with_mapper = support.open, support.project, support.with_mapper

---A project with the person classes and a mapper, with the pom of this fixture.
local function person_project(pom)
  return project(support.case_files('unmapped-full-name'), fixture.text(pom))
end

describe('mapstruct diagnostics', function()
  it('stays quiet when the project does not use MapStruct', function()
    local root = person_project('mapstruct/pom-without-mapstruct.xml')

    assert.is_nil(provider.diagnostics(open(root, 'PersonMapper.java')))
  end)

  it('reports a target property that nothing maps, once for the method', function()
    local d = mapper_diagnostics('unmapped-full-name')

    assert.equal(1, #d)
    assert.equal('Unmapped target property: "fullName".', d[1].message)
    assert.equal(vim.diagnostic.severity.WARN, d[1].severity)
    assert.equal(6, d[1].range.start.line)
  end)

  it('lists every unmapped property in one message', function()
    local d = mapper_diagnostics('unmapped-from-address')

    assert.equal('Unmapped target properties: "id, fullName, name".', d[1].message)
  end)

  it('takes a name from a source that has it, and from @Mapping', function()
    assert.same({}, mapper_diagnostics('mapped-by-source'))
  end)

  it('lets ignore = true cover a property', function()
    assert.same({}, mapper_diagnostics('ignored-full-name'))
  end)

  it('follows unmappedTargetPolicy of the mapper, its config and the build', function()
    local on_mapper = with_mapper('policy-error')
    assert.equal(vim.diagnostic.severity.ERROR, diagnostics(on_mapper, 'PersonMapper.java')[1].severity)

    assert.same({}, mapper_diagnostics('policy-ignore'))

    local configured = with_mapper('policy-config')
    assert.equal(vim.diagnostic.severity.ERROR, diagnostics(configured, 'PersonMapper.java')[1].severity)
  end)

  it('reads the policy from the compiler argument of the build', function()
    local root = person_project('mapstruct/pom-compiler-arg.xml')

    assert.equal(vim.diagnostic.severity.ERROR, diagnostics(root, 'PersonMapper.java')[1].severity)
  end)
end)

describe('mapstruct names in @Mapping', function()
  it('flags a target that is not a property, and offers the closest one', function()
    local d = mapper_diagnostics('misspelled-target')

    assert.equal(1, #d)
    assert.equal('Unknown property "fulName" in result type PersonDto. Did you mean "fullName"?', d[1].message)
    assert.equal(vim.diagnostic.severity.ERROR, d[1].severity)
  end)

  it('flags a source that is not a property of the source type', function()
    local d = mapper_diagnostics('misspelled-source')

    assert.same({ 'No property named "nme" exists in source parameter(s). Did you mean "name"?' }, messages(d))
  end)

  it('resolves nested sources through the types', function()
    assert.same(
      { 'No property named "address.stret" exists in source parameter(s). Did you mean "address.street"?' },
      messages(mapper_diagnostics('misspelled-nested-source'))
    )

    assert.same({}, mapper_diagnostics('nested-source'))
  end)

  it('does not judge a path through a type it cannot see', function()
    assert.same({}, mapper_diagnostics('opaque-path'))
  end)

  it('asks a method with several sources to name the parameter', function()
    local d = mapper_diagnostics('several-sources')

    assert.same(
      { 'Method has no source parameter named "street". Method source parameters are: "person, home".' },
      messages(d)
    )
  end)

  it('flags a property name that two sources share', function()
    local d = mapper_diagnostics('shared-name')
    local text = table.concat(messages(d), '|')

    assert.truthy(text:find('Several possible source properties for target property "name".', 1, true))
  end)

  it('flags a read-only target that is given a source', function()
    local d = mapper_diagnostics('read-only-target')

    assert.truthy(table.concat(messages(d), '|'):find('Property "id" has no write accessor in PersonDto.', 1, true))
  end)
end)

describe('mapstruct type checks', function()
  it('flags a value mapped to a bean and a collection mapped to a value', function()
    local d = mapper_diagnostics('items', 'mapstruct/items')
    local text = table.concat(messages(d), '\n')

    assert.truthy(text:find('Can\'t map property "String label" to "Address label"', 1, true))
    assert.truthy(text:find('Can\'t map property "List<Address> places" to "String places"', 1, true))
    assert.is_nil(text:find('count', 1, true))
  end)

  it('accepts a mapper method that covers the pair', function()
    assert.same({}, mapper_diagnostics('items-with-methods', 'mapstruct/items'))
  end)

  it('accepts a conversion of a uses mapper, and leaves unseen ones alone', function()
    local path = with_mapper('uses-converters', 'mapstruct/items')
    local text = table.concat(messages(diagnostics(path, 'PersonMapper.java')), '\n')

    assert.is_nil(text:find('"Address label"', 1, true))
    assert.truthy(text:find('"String places"', 1, true))

    assert.same({}, mapper_diagnostics('uses-unknown', 'mapstruct/items'))
  end)

  it('leaves built-in conversions alone', function()
    assert.same({}, mapper_diagnostics('items', 'mapstruct/builtin'))
  end)
end)
