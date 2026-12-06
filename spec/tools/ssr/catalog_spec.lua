local catalog = require('java-tools.tools.ssr.catalog')
local fixture = require('spec.support.fixture')
local ssr = require('spec.support.ssr')

---Runs the entry over spec/fixtures/ssr/catalog/<id>/<name>.java.
local function run(id, name, opts)
  return ssr.run(id, ('ssr/catalog/%s/%s.java'):format(id, name), opts)
end

---The lines of the file that fired, to read in a failure.
local function rows(result)
  return vim.tbl_map(function(r)
    return r.row + 1
  end, result.results)
end

local function expected(id, name)
  return fixture.raw(('ssr/catalog/%s/%s.expected'):format(id, name))
end

describe('ssr catalog entries', function()
  it('have a unique id, a name and a description', function()
    local seen = {}

    for _, e in ipairs(catalog.entries) do
      assert.is_nil(seen[e.id], e.id)
      seen[e.id] = true
      assert.is_true(#e.name > 0 and #e.desc > 0, e.id)
      assert.is_true(#e.rules > 0, e.id)
    end
  end)

  it('parse, constraints included', function()
    for _, e in ipairs(catalog.entries) do
      assert.has_no.errors(function()
        catalog.rules(e, 28)
      end, e.id)
    end
  end)

  it('say they need jdtls when a rule checks a type', function()
    for _, e in ipairs(catalog.entries) do
      for _, rule in ipairs(catalog.rules(e, 28)) do
        for _, v in pairs(rule.pattern.vars) do
          assert.is_true(not v.type or e.types == true, e.id)
        end
      end
    end
  end)
end)

describe('ssr optional-ternary', function()
  local types = {
    nickname = 'Optional<String>',
    other = 'Optional<String>',
    flag = 'Optional<Boolean>',
    home = 'Optional<Path>',
    tags = 'Optional<List<String>>',
    user = 'Optional<User>',
    ['settings.nickname'] = 'java.util.Optional<String>',
  }

  it('leaves code that is not the same after the rewrite', function()
    assert.same({}, rows(run('optional-ternary', 'Keep', { types = types })))
  end)

  it('needs the name to be an Optional', function()
    local other = { nickname = 'List<String>', home = 'Path', tags = 'List<String>', user = 'User' }
    assert.same({}, rows(run('optional-ternary', 'Fix', { types = other })))
    assert.same({}, rows(run('optional-ternary', 'Fix')))
  end)

  it('uses orElse for a default that is only a name, a literal or a constant', function()
    local text = run('optional-ternary', 'Fix', { types = types }).text
    assert.truthy(text:find('return nickname.orElse("anonymous");', 1, true))
    assert.truthy(text:find('shown = nickname.orElse(DEFAULT_NAME);', 1, true))
    assert.truthy(text:find('settings.nickname.orElse("none")', 1, true))
  end)

  it('uses orElseGet for a default that is a call, new or an expression', function()
    local text = run('optional-ternary', 'Fix', { types = types }).text
    assert.truthy(text:find('home.orElseGet(() -> defaultHome())', 1, true))
    assert.truthy(text:find('tags.orElseGet(() -> new ArrayList<>())', 1, true))
    assert.truthy(text:find('nickname.orElseGet(() -> DEFAULT_NAME + suffix)', 1, true))
  end)

  it('rewrites an if without braces like one with braces', function()
    local text = run('optional-ternary', 'Fix', { types = types }).text
    assert.truthy(text:find('user.ifPresent(value -> notify(value));', 1, true))
    assert.truthy(text:find('user.ifPresent(value -> value.touch(clock));', 1, true))
    assert.falsy(text:find('if (user.isPresent())', 1, true))
  end)

  it('rewrites the whole file', function()
    assert.equal(expected('optional-ternary', 'Fix'), run('optional-ternary', 'Fix', { types = types }).text)
  end)
end)

describe('ssr map-lookup', function()
  local types = {
    counts = 'Map<String, Integer>',
    bytes = 'HashMap<String, Long>',
    groups = 'Map<String, List<String>>',
    archive = 'Map<String, List<String>>',
    ['registry.counts()'] = 'Map<String, Integer>',
  }

  it('leaves code that is not the same after the rewrite', function()
    assert.same({}, rows(run('map-lookup', 'Keep', { types = types })))
  end)

  it('needs the name to be a Map', function()
    local lists = { counts = 'List<String>', bytes = 'List<Long>', groups = 'List<String>' }
    assert.same({}, rows(run('map-lookup', 'Fix', { types = lists })))
    assert.same({}, rows(run('map-lookup', 'Fix')))
  end)

  it('needs the value type to match the counter', function()
    local longs = { counts = 'Map<String, Long>', bytes = 'Map<String, Integer>', groups = 'Map<String, Integer>' }
    local text = run('map-lookup', 'Fix', { types = longs }).text
    assert.falsy(text:find('Integer::sum', 1, true))
    assert.falsy(text:find('Long::sum', 1, true))
  end)

  it('rewrites the whole file', function()
    assert.equal(expected('map-lookup', 'Fix'), run('map-lookup', 'Fix', { types = types }).text)
  end)
end)

describe('ssr remove-if', function()
  local types = {
    jobs = 'List<Job>',
    names = 'List<String>',
    ['byName.values()'] = 'Collection<Job>',
  }

  it('leaves loops that do more than remove, or whose iterator is used again', function()
    assert.same({}, rows(run('remove-if', 'Keep', { types = types })))
  end)

  it('needs a collection', function()
    local iterables = { jobs = 'Iterable<Job>', ['byName.values()'] = 'Stream<Job>' }
    assert.same({}, rows(run('remove-if', 'Fix', { types = iterables })))
    assert.same({}, rows(run('remove-if', 'Fix')))
  end)

  it('rewrites the whole file', function()
    assert.equal(expected('remove-if', 'Fix'), run('remove-if', 'Fix', { types = types }).text)
  end)
end)

describe('ssr boolean-return', function()
  local types = { ready = 'boolean', done = 'boolean', flag = 'Boolean', count = 'int', a = 'boolean' }

  it('leaves returns that are not a plain true and false', function()
    assert.same({}, rows(run('boolean-return', 'Keep', { types = types })))
  end)

  it('compares only a primitive boolean with true or false', function()
    local wrapped = { ready = 'Boolean', done = 'Boolean' }
    local text = run('boolean-return', 'Fix', { types = wrapped }).text
    assert.truthy(text:find('return ready == true && done == false;', 1, true))
    -- The same lines fire once the type says primitive.
    assert.same({ 53, 57 }, rows(run('boolean-return', 'Keep', { types = { flag = 'boolean' } })))
  end)

  it('rewrites the whole file', function()
    assert.equal(expected('boolean-return', 'Fix'), run('boolean-return', 'Fix', { types = types }).text)
  end)
end)

describe('ssr url-constructor', function()
  it('leaves the constructors with more than one argument', function()
    assert.same({}, rows(run('url-constructor', 'Keep')))
  end)

  it('leaves a URL class that is not java.net.URL', function()
    assert.same({}, rows(run('url-constructor', 'Other')))
  end)

  it('rewrites the whole file and imports URI', function()
    assert.equal(expected('url-constructor', 'Fix'), run('url-constructor', 'Fix').text)
  end)
end)

describe('ssr missing-charset', function()
  local types = { s = 'String', bytes = 'byte[]', file = 'File', name = 'String' }

  it('leaves calls that pass a charset', function()
    assert.same({}, rows(run('missing-charset', 'Keep', { types = types })))
  end)

  it('needs the types: a String, a byte array, a File or a name', function()
    assert.same({ 22, 26 }, rows(run('missing-charset', 'Fix', { types = { s = 'char[]' }, java = 8 })))
  end)

  it('leaves FileReader and FileWriter before Java 11', function()
    assert.same({ 14, 18, 22, 26 }, rows(run('missing-charset', 'Fix', { types = types, java = 10 })))
    assert.same({ 14, 18, 22, 26, 30, 34 }, rows(run('missing-charset', 'Fix', { types = types, java = 11 })))
  end)

  it('keeps those two rules out when the Java version is unknown', function()
    local entry = catalog.get('missing-charset')
    assert.equal(4, #catalog.rules(entry, nil))
    assert.equal(6, #catalog.rules(entry, 11))
  end)

  it('rewrites the whole file and imports StandardCharsets', function()
    assert.equal(expected('missing-charset', 'Fix'), run('missing-charset', 'Fix', { types = types }).text)
  end)
end)

describe('ssr severity', function()
  local function levels(java)
    local rules = catalog.rules(catalog.get('missing-charset'), java)

    return vim.tbl_map(function(r)
      return r.severity or 'none'
    end, rules)
  end

  it('is none for an entry that gives none', function()
    for _, r in ipairs(catalog.rules(catalog.get('map-lookup'), 17)) do
      assert.is_nil(r.severity)
    end
  end)

  it('keeps the level of an entry without a Java table for every rule', function()
    local entry =
      { id = 'x', rules = { { search = 'a()' }, { search = 'b()', severity = 'info' } }, severity = 'warning' }
    assert.same(
      { 'warning', 'info' },
      vim.tbl_map(function(r)
        return r.severity
      end, catalog.rules(entry, 17))
    )
  end)

  it('has no level for the charset fix before Java 18', function()
    assert.same({ 'none', 'none', 'none', 'none', 'none', 'none' }, levels(17))
    assert.same({ 'none', 'none', 'none', 'none' }, levels(nil))
  end)

  it('makes the charset fix a hint from Java 18', function()
    assert.same({ 'hint', 'hint', 'hint', 'hint', 'hint', 'hint' }, levels(18))
    assert.same({ 'hint', 'hint', 'hint', 'hint', 'hint', 'hint' }, levels(25))
  end)

  it('reaches the results and the quickfix list', function()
    local state = require('java-tools.tools.ssr.run.state')
    local hint = run('missing-charset', 'Fix', { types = { s = 'String' }, java = 18 })
    local plain = run('missing-charset', 'Fix', { types = { s = 'String' }, java = 17 })
    assert.equal('hint', hint.results[1].severity)
    assert.is_nil(plain.results[1].severity)

    state.last = { job = { name = 'x', root = '.' }, results = hint.results }
    require('java-tools.tools.ssr.run.results').to_quickfix()
    assert.equal('N', vim.fn.getqflist()[1].type)
    state.last = nil
  end)
end)
