local fixture = require('spec.support.fixture')
local scanner = require('java-tools.java.scanner')
local paths = require('java-tools.tools.spring.security.paths')
local rules = require('java-tools.tools.spring.security.rules')
local inspect = require('java-tools.tools.spring.security.inspect')
local api = require('java-tools.tools.spring.security.api')

-- Applies offset edits of one file, last first so earlier offsets stay right.
local function apply(text, edits)
  table.sort(edits, function(a, b)
    return a.s > b.s
  end)

  for _, e in ipairs(edits) do
    text = text:sub(1, e.s - 1) .. e.text .. text:sub(e.e)
  end

  return text
end

local function codes(problems)
  return vim.tbl_map(function(p)
    return p.code
  end, problems)
end

local function by_code(problems, code)
  for _, p in ipairs(problems) do
    if p.code == code then
      return p
    end
  end
end

---The text of a source under spec/fixtures/spring/security.
---@param rel string
---@return string
local function source(rel)
  return fixture.text('spring/security/' .. rel)
end

---What a fix of a source has to give, the `.expected` file beside it.
---@param rel string
---@return string
local function expected(rel)
  return fixture.text('spring/security/' .. rel .. '.expected')
end

local function check_rules(text, model)
  return inspect.rules(text, scanner.tokenize(text), '/nowhere', model or { mappings = {} })
end

local function check_api(text, major)
  return api.check(text, scanner.tokenize(text), major)
end

describe('matcher paths', function()
  it('tells paths that do not match apart', function()
    assert.is_false(paths.matches('/api/*', '/api/books/1'))
    assert.is_false(paths.matches('/admin/**', '/administrator'))
    assert.is_false(paths.covers('/api/**', '/apis/x'))
    assert.is_false(paths.covers('/api/*/x/**', '/api/a/x/y'))
  end)

  it('serves mappings behind each addPathPrefix too', function()
    local served = paths.served({ mappings = { { path = '/jobs' }, { path = '' } } }, { '/api' })
    assert.same({ '/jobs', '/api/jobs' }, served)
  end)

  it('matches wildcards and path variables the way request matchers do', function()
    assert.is_true(paths.matches('/api/**', '/api'))
    assert.is_true(paths.matches('/api/**', '/api/books/{id}'))
    assert.is_true(paths.matches('/books/*', '/books/{id}'))
    assert.is_true(paths.matches('/books/{id}/reviews', '/books/{bookId}/reviews'))
    assert.is_true(paths.covers('/api/**', '/api/admin/**'))
    assert.is_true(paths.covers('/**', '/anything'))
  end)

  it('leaves the moved actuator base path and war-style static files alone', function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. '/src/main/resources/config', 'p')
    vim.fn.mkdir(root .. '/src/main/webapp/i18n', 'p')
    vim.fn.writefile(
      fixture.lines('spring/security/management-base-path.yml'),
      root .. '/src/main/resources/application.yml'
    )

    assert.is_true(paths.served_elsewhere(root, '/management/health'))
    assert.is_true(paths.served_elsewhere(root, '/i18n/**'))
    assert.is_false(paths.served_elsewhere(root, '/reports/**'))
  end)
end)

describe('authorization rules', function()
  it('finds none outside an authorize block', function()
    assert.same({}, rules.find(source('rules/not-authorize-block/SecurityConfig.java')))
  end)

  it('reads the lambda DSL and the chained form in order', function()
    local lambda = rules.find(source('rules/lambda-rules/SecurityConfig.java'))[1].rules

    assert.equal(2, #lambda)
    assert.equal('GET', lambda[1].http_method)
    assert.equal('/books/**', lambda[1].patterns[1].v)
    assert.equal('permitAll', lambda[1].access.v)
    assert.is_true(lambda[2].any)

    local chained = rules.find('http.authorizeRequests().antMatchers("/a").hasRole("X").and().formLogin();')[1].rules
    assert.equal(1, #chained)
    assert.equal('hasRole', chained[1].access.v)
  end)
end)

describe('rule order', function()
  it('flags a narrower rule under a broader one, and moves it above', function()
    local text = source('order/unreachable-rule/SecurityConfig.java')
    local p = by_code(check_rules(text), 'security.unreachable-rule')

    assert.truthy(p.message:find("'/api/**' above already matches it", 1, true))
    assert.equal(expected('order/unreachable-rule/SecurityConfig.java'), apply(text, p.fix.edits))
  end)

  it('flags anyRequest() before other rules and moves it to the end', function()
    local text = source('order/any-request-first/SecurityConfig.java')
    local p = by_code(check_rules(text), 'security.any-not-last')

    assert.equal(1, p.severity)
    assert.equal(expected('order/any-request-first/SecurityConfig.java'), apply(text, p.fix.edits))
  end)

  it('calls a covered rule with the same access redundant', function()
    assert.same({ 'security.redundant-rule' }, codes(check_rules(source('order/redundant-rule/SecurityConfig.java'))))
  end)

  it('leaves rules for other HTTP methods and the right order alone', function()
    assert.same({}, check_rules(source('order/right-order/SecurityConfig.java')))
  end)
end)

describe('open and unmapped paths', function()
  it('points at permitAll on admin and actuator paths but not health', function()
    local text = source('paths/open-sensitive/SecurityConfig.java')

    assert.same({ 'security.open-sensitive-path', 'security.open-sensitive-path' }, codes(check_rules(text)))
  end)

  it('points at matcher paths no mapping serves, past static files and login', function()
    local model = { mappings = { { path = '/books/{id}' }, { path = '/admin/users' } } }
    local found = check_rules(source('paths/unmapped-path/SecurityConfig.java'), model)

    assert.same({ 'security.unmapped-path' }, codes(found))
    assert.truthy(found[1].message:find('/reports/**', 1, true))
  end)
end)

describe('security API use', function()
  local legacy = source('api/legacy-config/SecurityConfig.java')

  local function severities(found)
    return vim.tbl_map(function(p)
      return p.severity
    end, found)
  end

  it('says nothing about an API before the version that deprecated it', function()
    assert.same({}, check_api(source('api/authorize-requests-and/SecurityConfig.java'), '5.7'))
    assert.same({}, check_api(source('api/mvc-matcher/SecurityConfig.java'), '6.3'))
  end)

  it('calls an API an error only on the Spring Security that removed it', function()
    assert.same({ 1, 2, 1 }, severities(check_api(legacy, '6.3')))
    assert.same({ 1, 1, 1 }, severities(check_api(legacy, '7.0')))
    assert.same({ 2 }, severities(check_api(legacy, '5.7')))
    assert.truthy(check_api(legacy, '7.0')[2].message:find('was removed in Spring Security 7.0', 1, true))
    local deprecated = 'deprecated since Spring Security 6.1, and Spring Security 7.0 removes it'
    assert.truthy(check_api(legacy, '6.3')[2].message:find(deprecated, 1, true))
  end)

  it('only hints when the Security version is unknown', function()
    assert.same({ 3, 3, 3 }, severities(check_api(legacy)))
  end)

  it('renames the mechanical ones, but not to requestMatchers before it exists', function()
    local found = check_api(legacy, '6.3')

    assert.is_nil(found[1].fix)
    assert.equal('authorizeHttpRequests', apply(legacy, found[2].fix.edits):match('http%.(%w+)'))
    assert.truthy(apply(legacy, found[3].fix.edits):find('.requestMatchers("/a")', 1, true))
    assert.is_nil(check_api(legacy, '5.7')[1].fix)
  end)

  it('flags the matcher classes 7.0 removed, but not their import line', function()
    local found = check_api(source('api/ant-path-matcher/SecurityConfig.java'), '7.0')

    assert.equal(1, #found)
    assert.equal(1, found[1].severity)
  end)

  it('keeps authorizeRequests when access() takes a string, which the new API does not', function()
    local found = check_api(source('api/access-with-string/SecurityConfig.java'))
    assert.is_nil(found[1].fix)
  end)

  it('flags and() and configurers without a lambda, and rewrites disable()', function()
    local text = source('api/csrf-disable-chain/SecurityConfig.java')
    local found = check_api(text)
    local deprecated = vim.tbl_filter(function(p)
      return p.code == 'security.deprecated'
    end, found)

    assert.equal(3, #deprecated)
    assert.equal(expected('api/csrf-disable-chain/SecurityConfig.java'), apply(text, deprecated[1].fix.edits))
  end)

  it('warns about CSRF off with form login, and says when it is fine', function()
    local form = check_api(source('api/csrf-form-login/SecurityConfig.java'))
    assert.equal(2, by_code(form, 'security.csrf-disabled').severity)

    local form_off = check_api(source('api/csrf-form-login-off/SecurityConfig.java'))
    assert.equal(3, by_code(form_off, 'security.csrf-disabled').severity)

    local bare = check_api(source('api/csrf-bare/SecurityConfig.java'))
    assert.equal(3, by_code(bare, 'security.csrf-disabled').severity)

    local stateless = check_api(source('api/csrf-stateless/SecurityConfig.java'))
    assert.is_nil(by_code(stateless, 'security.csrf-disabled'))
  end)

  it('flags hasRole("ROLE_X"), which fails at startup, and drops the prefix', function()
    local text = source('api/role-prefix/SecurityConfig.java')
    local p = by_code(check_api(text), 'security.role-prefix')

    assert.equal(1, p.severity)
    assert.equal(expected('api/role-prefix/SecurityConfig.java'), apply(text, p.fix.edits))
  end)

  it('accepts a configuration written for 6.x and 7.x', function()
    assert.same({}, check_api(source('api/modern-config/SecurityConfig.java')))
  end)

  it('turns @EnableGlobalMethodSecurity into @EnableMethodSecurity with its import', function()
    local text = source('api/global-method-security/SecurityConfig.java')
    local p = by_code(check_api(text), 'security.deprecated')

    assert.equal(expected('api/global-method-security/SecurityConfig.java'), apply(text, p.fix.edits))
  end)
end)

describe('method security switched on', function()
  local method = require('java-tools.tools.spring.security.method')

  local function project(files)
    local root = vim.fn.tempname()

    for name, text in pairs(files) do
      local path = vim.fs.joinpath(root, 'src', 'main', 'java', 'app', name .. '.java')
      vim.fn.mkdir(vim.fs.dirname(path), 'p')
      vim.fn.writefile(vim.split(text, '\n'), path)
    end

    vim.fn.writefile(vim.split(source('pom.xml'), '\n'), root .. '/pom.xml')
    require('java-tools.java.index').wait(root)

    return root
  end

  local service = source('method/BookService.java')

  it('warns when nothing turns method security on, and adds it to the configuration', function()
    local config = source('method/none/SecurityConfig.java')
    local root = project { BookService = service, SecurityConfig = config }
    local found = method.check(scanner.tokenize(service), root)

    assert.equal(2, #found)
    assert.truthy(found[1].message:find('no class has @EnableMethodSecurity', 1, true))
    assert.equal(expected('method/none/SecurityConfig.java'), apply(config, vim.deepcopy(found[2].fix.edits)))
  end)

  it('asks for securedEnabled when only pre and post are on', function()
    local config = source('method/pre-post-only/SecurityConfig.java')
    local root = project { BookService = service, SecurityConfig = config }
    local found = method.check(scanner.tokenize(service), root)

    assert.equal(1, #found)
    assert.truthy(found[1].message:find('securedEnabled = true', 1, true))
    assert.equal(expected('method/pre-post-only/SecurityConfig.java'), apply(config, found[1].fix.edits))
  end)

  it('accepts annotations that are switched on', function()
    local config = source('method/all-on/SecurityConfig.java')
    local root = project { BookService = service, SecurityConfig = config }
    assert.same({}, method.check(scanner.tokenize(service), root))
  end)
end)
