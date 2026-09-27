local fixture = require('spec.support.fixture')
local idx = require('java-tools.java.index')
local inspect = require('java-tools.tools.spring.beans.inspect')
local urls = require('java-tools.tools.spring.urls')

---Writes a small Spring Boot project and returns its root and a path helper.
---@param files table<string, string>
local function project(files)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  vim.fn.writefile(vim.split(fixture.text('spring/beans/pom.xml'), '\n'), root .. '/pom.xml')

  for name, text in pairs(files) do
    local path = root .. '/src/main/java/com/shop/' .. name
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(text, '\n'), path)
  end

  idx.wait(root, 10000)

  return root, function(name)
    return root .. '/src/main/java/com/shop/' .. name
  end
end

local function findings(root, path)
  local text = table.concat(vim.fn.readfile(path), '\n')
  return inspect.file(idx.model(root), path, vim.split(text, '\n'))
end

---The sources of the shared application and a bean case, a folder of spec/fixtures/spring/beans/cases.
---@param case string
---@return table<string, string>
local function case(case_name)
  local files = fixture.dir('spring/beans/shared')

  return vim.tbl_extend('force', files, fixture.dir('spring/beans/cases/' .. case_name))
end

describe('bean wiring', function()
  it('flags an interface whose implementation is not a bean', function()
    local root, at = project(case('not-a-bean'))

    local d = findings(root, at('Checkout.java'))
    assert.equal(1, #d)
    assert.truthy(d[1].message:find('No bean of type Pricing', 1, true))
    assert.truthy(d[1].message:find('FlatPricing implements it but is not a bean', 1, true))
  end)

  it('flags two candidates with nothing to choose between them', function()
    local root, at = project(case('two-candidates'))

    local d = findings(root, at('Checkout.java'))
    assert.equal(1, #d)
    assert.truthy(d[1].message:find('2 beans of type Pricing', 1, true))
    assert.equal(8, d[1].row)
  end)

  it('flags beans that need each other through their constructors', function()
    local root, at = project(case('circular'))

    local d = findings(root, at('Orders.java'))
    assert.equal(1, #d)
    assert.truthy(d[1].message:find('Circular dependency', 1, true))
  end)

  it('accepts a @Primary bean, a @Qualifier, a parameter named like a bean and library types', function()
    local root, at = project(case('primary'))

    assert.same({}, findings(root, at('Checkout.java')))
  end)
end)

describe('URLs of your own endpoints', function()
  local mapping = { verb = 'GET', path = '/api/books/{id}' }

  it('rejects paths and verbs no mapping serves', function()
    assert.is_false(urls.matches(mapping.path, '/api/books'))
    assert.is_false(urls.matches(mapping.path, '/api/authors/1'))
    assert.is_false(urls.matches('/api/books', '/api/books/1/2'))
  end)

  it('ignores map.get("key") and other non-request calls', function()
    assert.is_nil(urls.context('map.get("/api'))
    assert.same({}, urls.literals('cache.get("/api/books/1")'))
  end)

  it('matches concrete paths, templates, query strings and path prefixes', function()
    assert.is_true(urls.matches(mapping.path, '/api/books/42'))
    assert.is_true(urls.matches(mapping.path, '/api/books/{bookId}?full=true'))
    assert.is_true(urls.matches(mapping.path, '/api/books/', true))
    assert.is_true(urls.matches('/files/**', '/files/a/b'))
  end)

  it('finds the path being typed in MockMvc, WebTestClient and RestTemplate calls', function()
    assert.same({ verb = 'GET', typed = '/api/bo' }, urls.context('mockMvc.perform(get("/api/bo'))
    assert.same({ verb = 'ANY', typed = '/x' }, urls.context('client.get().uri("/x'))
    assert.same({ verb = 'POST', typed = '' }, urls.context('rest.postForEntity("'))
  end)
end)

describe('bean wiring under profiles and properties', function()
  local conditions = require('java-tools.tools.spring.beans.conditions')

  local function wired(case_name)
    local root, at = project(case(case_name))

    return findings(root, at('Checkout.java'))
  end

  it('reads profile expressions with not, and, or and parentheses', function()
    assert.is_false(conditions.profile_holds('!prod', { prod = true }))
    assert.is_false(conditions.profile_holds('cloud & !prod', { cloud = true, prod = true }))
    assert.is_true(conditions.profile_holds('(dev | test) & !prod', { test = true }))
  end)

  it('names the profiles where two beans clash', function()
    local d = wired('profile-clash')

    assert.equal(1, #d)
    assert.equal(vim.diagnostic.severity.ERROR, d[1].severity)
    assert.truthy(d[1].message:find('2 beans of type Pricing with profile promo', 1, true))
  end)

  it('warns when some profiles define no bean at all', function()
    local d = wired('profile-gap')

    assert.equal(1, #d)
    assert.equal(vim.diagnostic.severity.WARN, d[1].severity)
    assert.truthy(d[1].message:find('No bean of type Pricing with no profile active', 1, true))
  end)

  it('accepts beans split by profile or by property value', function()
    assert.same({}, wired('profile-split'))
    assert.same({}, wired('property-split'))
  end)

  it('lets a @ConditionalOnMissingBean default back off', function()
    assert.same({}, wired('missing-bean-default'))
  end)

  it('takes the profile of a configuration class onto its @Bean methods', function()
    local d = wired('configuration-profile')

    assert.equal(1, #d)
    assert.truthy(d[1].message:find('with profile test: ', 1, true))
  end)

  it('judges only the profiles where the injecting bean exists', function()
    assert.same({}, wired('profiled-injector'))
  end)
end)
