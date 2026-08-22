local scanner = require('java-tools.java.scanner')
local paths = require('java-tools.tools.security.paths')
local rules = require('java-tools.tools.security.rules')
local inspect = require('java-tools.tools.security.inspect')
local api = require('java-tools.tools.security.api')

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

local function check_rules(text, model)
  return inspect.rules(text, scanner.tokenize(text), '/nowhere', model or { mappings = {} })
end

local function check_api(text)
  return api.check(text, scanner.tokenize(text))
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
end)

describe('authorization rules', function()
  it('finds none outside an authorize block', function()
    assert.same({}, rules.find('class A { void m() { list.requestMatchers("/a").permitAll(); } }'))
  end)

  it('reads the lambda DSL and the chained form in order', function()
    local lambda = rules.find([[
      http.authorizeHttpRequests(auth -> auth
        .requestMatchers(HttpMethod.GET, "/books/**").permitAll()
        .anyRequest().authenticated());
    ]])[1].rules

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
    local text = table.concat({
      'http.authorizeHttpRequests(auth -> auth',
      '    .requestMatchers("/api/**").permitAll()',
      '    .requestMatchers("/api/admin/**").hasRole("ADMIN")',
      '    .anyRequest().authenticated());',
    }, '\n')
    local p = by_code(check_rules(text), 'security.unreachable-rule')

    assert.truthy(p.message:find("'/api/**' above already matches it", 1, true))
    assert.equal(
      table.concat({
        'http.authorizeHttpRequests(auth -> auth',
        '    .requestMatchers("/api/admin/**").hasRole("ADMIN")',
        '    .requestMatchers("/api/**").permitAll()',
        '    .anyRequest().authenticated());',
      }, '\n'),
      apply(text, p.fix.edits)
    )
  end)

  it('flags anyRequest() before other rules and moves it to the end', function()
    local text = 'http.authorizeHttpRequests(a -> a.anyRequest().authenticated().requestMatchers("/x").permitAll());'
    local p = by_code(check_rules(text), 'security.any-not-last')

    assert.equal(1, p.severity)
    assert.equal(
      'http.authorizeHttpRequests(a -> a.requestMatchers("/x").permitAll().anyRequest().authenticated());',
      apply(text, p.fix.edits)
    )
  end)

  it('calls a covered rule with the same access redundant', function()
    local text =
      'http.authorizeHttpRequests(a -> a.requestMatchers("/**").permitAll().requestMatchers("/x").permitAll());'
    assert.same({ 'security.redundant-rule' }, codes(check_rules(text)))
  end)

  it('leaves rules for other HTTP methods and the right order alone', function()
    assert.same(
      {},
      check_rules([[http.authorizeHttpRequests(a -> a
        .requestMatchers("/api/admin/**").hasRole("ADMIN")
        .requestMatchers(HttpMethod.GET, "/api/**").permitAll()
        .requestMatchers(HttpMethod.POST, "/api/books").authenticated()
        .anyRequest().authenticated());]])
    )
  end)
end)

describe('open and unmapped paths', function()
  it('points at permitAll on admin and actuator paths but not health', function()
    local text = [[http.authorizeHttpRequests(a -> a
      .requestMatchers("/actuator/health", "/actuator/info").permitAll()
      .requestMatchers("/admin/**").permitAll()
      .requestMatchers("/actuator/**").permitAll());]]

    assert.same({ 'security.open-sensitive-path', 'security.open-sensitive-path' }, codes(check_rules(text)))
  end)

  it('points at matcher paths no mapping serves, past static files and login', function()
    local model = { mappings = { { path = '/books/{id}' }, { path = '/admin/users' } } }
    local text = [[http.authorizeHttpRequests(a -> a
      .requestMatchers("/css/**", "/login", "/favicon.ico").permitAll()
      .requestMatchers("/books/*", "/admin/**").authenticated()
      .requestMatchers("/reports/**").hasRole("A"));]]
    local found = check_rules(text, model)

    assert.same({ 'security.unmapped-path' }, codes(found))
    assert.truthy(found[1].message:find('/reports/**', 1, true))
  end)
end)

describe('security API use', function()
  it('flags APIs removed in 6.0 and renames the mechanical ones', function()
    local text =
      'class C extends WebSecurityConfigurerAdapter { void c(HttpSecurity http) { http.authorizeRequests().antMatchers("/a").permitAll(); } }'
    local found = check_api(text)

    assert.same({ 'security.deprecated', 'security.deprecated', 'security.deprecated' }, codes(found))
    assert.equal(1, found[1].severity)
    assert.is_nil(found[1].fix)
    assert.equal('authorizeHttpRequests', apply(text, found[2].fix.edits):match('http%.(%w+)'))
    assert.truthy(apply(text, found[3].fix.edits):find('.requestMatchers("/a")', 1, true))
  end)

  it('keeps authorizeRequests when access() takes a string, which the new API does not', function()
    local found =
      check_api('void c(HttpSecurity http) { http.authorizeRequests().antMatchers("/a").access("hasRole(\'A\')"); }')
    assert.is_nil(found[1].fix)
  end)

  it('flags and() and configurers without a lambda, and rewrites disable()', function()
    local text = 'void c(HttpSecurity http) { http.csrf().disable().and().httpBasic(); }'
    local found = check_api(text)
    local deprecated = vim.tbl_filter(function(p)
      return p.code == 'security.deprecated'
    end, found)

    assert.equal(3, #deprecated)
    assert.equal(
      'void c(HttpSecurity http) { http.csrf(c -> c.disable()).and().httpBasic(); }',
      apply(text, deprecated[1].fix.edits)
    )
  end)

  it('warns about CSRF off with form login, and says when it is fine', function()
    local form =
      check_api('void c(HttpSecurity http) { http.csrf(AbstractHttpConfigurer::disable).formLogin(withDefaults()); }')
    assert.equal(2, by_code(form, 'security.csrf-disabled').severity)

    local form_off =
      check_api('void c(HttpSecurity http) { http.csrf(c -> c.disable()).formLogin(AbstractHttpConfigurer::disable); }')
    assert.equal(3, by_code(form_off, 'security.csrf-disabled').severity)

    local bare = check_api('void c(HttpSecurity http) { http.csrf(c -> c.disable()); }')
    assert.equal(3, by_code(bare, 'security.csrf-disabled').severity)

    local stateless = check_api(
      'void c(HttpSecurity http) { http.csrf(c -> c.disable()).sessionManagement(s -> s.sessionCreationPolicy(SessionCreationPolicy.STATELESS)); }'
    )
    assert.is_nil(by_code(stateless, 'security.csrf-disabled'))
  end)

  it('flags hasRole("ROLE_X"), which fails at startup, and drops the prefix', function()
    local text = 'a.requestMatchers("/a").hasRole("ROLE_ADMIN");'
    local p = by_code(check_api(text), 'security.role-prefix')

    assert.equal(1, p.severity)
    assert.equal('a.requestMatchers("/a").hasRole("ADMIN");', apply(text, p.fix.edits))
  end)

  it('accepts a configuration written for 6.x and 7.x', function()
    assert.same(
      {},
      check_api([[SecurityFilterChain chain(HttpSecurity http) {
        return http.authorizeHttpRequests(a -> a.requestMatchers("/a").hasRole("A").anyRequest().authenticated())
          .formLogin(Customizer.withDefaults())
          .csrf(Customizer.withDefaults())
          .build();
      }]])
    )
  end)

  it('turns @EnableGlobalMethodSecurity into @EnableMethodSecurity with its import', function()
    local text = 'import x.EnableGlobalMethodSecurity;\n@EnableGlobalMethodSecurity(prePostEnabled = true) class C {}'
    local p = by_code(check_api(text), 'security.deprecated')

    assert.equal(
      'import x.EnableMethodSecurity;\n@EnableMethodSecurity(prePostEnabled = true) class C {}',
      apply(text, p.fix.edits)
    )
  end)
end)

describe('method security switched on', function()
  local method = require('java-tools.tools.security.method')

  local function project(files)
    local root = vim.fn.tempname()

    for name, text in pairs(files) do
      local path = vim.fs.joinpath(root, 'src', 'main', 'java', 'app', name .. '.java')
      vim.fn.mkdir(vim.fs.dirname(path), 'p')
      vim.fn.writefile(vim.split(text, '\n'), path)
    end

    vim.fn.writefile({ '<project><artifactId>spring-boot-starter-security</artifactId></project>' }, root .. '/pom.xml')
    require('java-tools.java.index').wait(root)

    return root
  end

  local service =
    'package app;\nclass S {\n  @PreAuthorize("isAuthenticated()") void a() {}\n  @Secured("ROLE_A") void b() {}\n}'

  it('warns when nothing turns method security on, and adds it to the configuration', function()
    local config =
      'package app;\n\nimport x.Y;\n\n@Configuration\nclass Config { SecurityFilterChain chain(HttpSecurity http) { return null; } }'
    local root = project { S = service, Config = config }
    local found = method.check(scanner.tokenize(service), root)

    assert.equal(2, #found)
    assert.truthy(found[1].message:find('no class has @EnableMethodSecurity', 1, true))

    local edited = apply(config, vim.deepcopy(found[2].fix.edits))
    assert.truthy(edited:find('@EnableMethodSecurity(securedEnabled = true)\n@Configuration', 1, true))
    assert.truthy(
      edited:find(
        'import x.Y;\nimport org.springframework.security.config.annotation.method.configuration.EnableMethodSecurity;',
        1,
        true
      )
    )
  end)

  it('asks for securedEnabled when only pre and post are on', function()
    local config = 'package app;\n@EnableMethodSecurity\nclass Config {}'
    local root = project { S = service, Config = config }
    local found = method.check(scanner.tokenize(service), root)

    assert.equal(1, #found)
    assert.truthy(found[1].message:find('securedEnabled = true', 1, true))
    assert.truthy(apply(config, found[1].fix.edits):find('@EnableMethodSecurity(securedEnabled = true)', 1, true))
  end)

  it('accepts annotations that are switched on', function()
    local root =
      project { S = service, Config = 'package app;\n@EnableMethodSecurity(securedEnabled = true)\nclass Config {}' }
    assert.same({}, method.check(scanner.tokenize(service), root))
  end)
end)
