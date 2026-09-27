local parser = require('java-tools.tools.spring.spel.parser')
local sites = require('java-tools.tools.spring.spel.sites')
local check = require('java-tools.tools.spring.spel.check')
local complete = require('java-tools.tools.spring.spel.complete')

local function names(list)
  return vim.tbl_map(function(n)
    return n.name
  end, list)
end

local function messages(problems)
  return vim.tbl_map(function(p)
    return p.message
  end, problems)
end

describe('SpEL parser', function()
  it('reports what is broken and where', function()
    assert.same({ 'String is not closed' }, messages(parser.parse("hasRole('ADMIN").errors))
    assert.same({ "Missing ')'" }, messages(parser.parse('hasRole(1').errors))
    assert.same({ "Missing the right side of 'and'" }, messages(parser.parse('isAuthenticated() and').errors))
    assert.same({ 'Empty expression' }, messages(parser.parse('').errors))

    local err = parser.parse('a ) b').errors[1]
    assert.equal(3, err.s)
  end)

  it('takes the grammar of the reference', function()
    local cases = {
      "hasRole('A') and !isAnonymous() or hasAuthority('x')",
      '#user.name ?: "nobody"',
      'books.?[price > 10].![title]',
      'T(java.lang.Math).random() * 100.0',
      "principal?.username matches '[a-z]+'",
      "{1, 2, 3}.size() == 3 ? 'three' : 'other'",
      "{name: 'Nikola', dob: '10-July-1856'}",
      'new java.util.ArrayList()',
      '2 between {1, 3} and 1 instanceof T(Integer)',
      '[0] + #p1',
      '@bookService.count() gt 0',
      '${app.limit:10} > 5',
    }

    for _, text in ipairs(cases) do
      assert.same({}, messages(parser.parse(text).errors), text)
    end
  end)

  it('keeps names inside a selection or projection off the root object', function()
    local parsed = parser.parse('books.?[price > 10]')

    assert.same({ 'books' }, names(parsed.props))
  end)

  it('collects root calls, variables, beans and string arguments', function()
    local parsed = parser.parse("hasRole('ADMIN') and #id == @guard.owner(#id)")

    assert.same({ 'hasRole' }, names(parsed.calls))
    assert.same({ 'id', 'id' }, names(parsed.vars))
    assert.same({ 'guard' }, names(parsed.beans))
    assert.equal('hasRole', parsed.strings[1].fn)
    assert.equal('ADMIN', parsed.strings[1].tok.v)
  end)

  it('reads an escaped Java double quote as a quote', function()
    assert.same({}, messages(parser.parse('hasRole(\\"ADMIN\\")').errors))
  end)
end)

describe('SpEL sites', function()
  it('finds no expression in plain text or an unclosed template', function()
    assert.same({}, sites.segments('${app.name}', 'template'))

    local open = sites.segments('#{1 + ', 'template')[1]
    assert.is_true(open.open)
  end)

  it('splits templates, queries and @ConditionalOnExpression', function()
    local seg = sites.segments('size: #{2 * ${n}} items', 'template')[1]
    assert.equal('2 * ${n}', seg.text)

    local query = sites.segments('select u from #{#entityName} u where u.name = :#{#user.name}', 'query')
    assert.equal('#entityName', query[1].text)
    assert.equal('#user.name', query[2].text)

    assert.equal('${a} and ${b}', sites.segments('${a} and ${b}', 'auto')[1].text)
    assert.equal('true', sites.segments('#{true}', 'auto')[1].text)
  end)
end)

describe('SpEL checks', function()
  local model = { beans = { { name = 'guard', type = 'Guard' } } }

  local function site(context, ann, attr, text, params, extra)
    return vim.tbl_extend('force', {
      context = context,
      ann = { name = ann, args = {} },
      attr = attr,
      mode = 'expression',
      text = text,
      segments = sites.segments(text, 'expression'),
      method = params and { name = 'find', params = params } or nil,
    }, extra or {})
  end

  local cache = require('java-tools.tools.spring.spel.contexts.cache')
  local security = require('java-tools.tools.spring.security.context')

  it('flags #result outside unless and put expressions', function()
    local problems = check.site(site(cache, 'Cacheable', 'key', '#result.id', {}), model)
    assert.truthy(problems[1].message:find('only set in unless', 1, true))
  end)

  it('flags a variable that is not a parameter', function()
    local problems = check.site(site(cache, 'Cacheable', 'key', '#isbn', { { name = 'id', type = 'Long' } }), model)
    assert.same({ "'#isbn' is not a variable here" }, messages(problems))
  end)

  it('flags unknown functions, wrong argument counts and misplaced returnObject', function()
    local text = "hasRol('A') or hasRole('A', 'B') or returnObject.ok"
    local problems = check.site(site(security, 'PreAuthorize', 'value', text), model)

    assert.same({
      "'hasRol()' is not a function here",
      "'hasRole' takes 1 arguments, not 2",
      "'returnObject' is only set in @PostAuthorize",
    }, messages(problems))
  end)

  it('warns about beans the project does not have', function()
    local problems = check.site(site(security, 'PreAuthorize', 'value', '@nobody.ok()'), model)
    assert.same({ "No bean called 'nobody' in this project" }, messages(problems))
  end)

  it('accepts what each context offers', function()
    local id = { { name = 'id', type = 'Long' } }

    local unless = '#result == null and #root.methodName != #p0'
    local owner = 'returnObject.owner == authentication.name'
    local permission = "hasPermission(#id, 'Book', 'read') and @guard.ok(#id)"

    assert.same({}, check.site(site(cache, 'Cacheable', 'unless', unless, id), model))
    assert.same({}, check.site(site(cache, 'CachePut', 'key', '#result.id', id), model))
    assert.same({}, check.site(site(security, 'PostAuthorize', 'value', owner, id), model))
    assert.same({}, check.site(site(security, 'PreAuthorize', 'value', permission, id), model))
  end)

  it('offers to drop ROLE_ from hasRole, keeping the quotes as written', function()
    local text = 'hasRole(\'ROLE_ADMIN\') or hasAnyRole(\\"ROLE_X\\")'
    local problems = check.site(site(security, 'PreAuthorize', 'value', text), model)

    assert.equal(2, #problems)
    assert.equal("hasRole adds ROLE_ for you, so write the role as 'ADMIN'", problems[1].message)
    assert.equal('ROLE_ADMIN', text:sub(problems[1].fix.s, problems[1].fix.e))
    assert.equal('ROLE_X', text:sub(problems[2].fix.s, problems[2].fix.e))
    assert.equal('X', problems[2].fix.text)
  end)

  it('lets any variable pass on a class-level annotation', function()
    assert.same({}, check.site(site(security, 'PreAuthorize', 'value', '#anything != null'), model))
  end)
end)

describe('SpEL completion', function()
  local security = require('java-tools.tools.spring.security.context')
  local model = { beans = { { name = 'guard', type = 'Guard' } }, types = {} }

  local function at(text, ann)
    local s = {
      context = security,
      ann = { name = ann or 'PreAuthorize', args = {} },
      attr = 'value',
      mode = 'expression',
      text = text,
      segments = sites.segments(text, 'expression'),
      method = { name = 'find', params = { { name = 'id', type = 'Long' } } },
      root = '/nowhere',
    }
    local items = complete.complete(s, #text + 1, s.segments[1], model, '/nowhere')
    return vim.tbl_map(function(i)
      return i.label
    end, items)
  end

  it('offers nothing after a dot, where the type is unknown', function()
    assert.same({}, at('principal.'))
  end)

  it('offers the root object properties after #root.', function()
    assert.truthy(vim.list_contains(at('#root.'), 'principal'))
    assert.same({ 'authentication' }, at('#root.auth'))
  end)

  it('offers variables, beans and root functions by what is typed', function()
    assert.truthy(vim.list_contains(at('#'), 'id'))
    assert.truthy(vim.list_contains(at('#'), 'p0'))
    assert.same({ 'guard' }, at('@g'))
    assert.truthy(vim.list_contains(at('hasA'), 'hasAuthority'))
    assert.falsy(vim.list_contains(at('re'), 'returnObject'))
    assert.truthy(vim.list_contains(at('re', 'PostAuthorize'), 'returnObject'))
  end)
end)
