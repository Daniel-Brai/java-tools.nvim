local roles = require('java-tools.tools.security.roles')
local matchers = require('java-tools.tools.security.matchers')

describe('security roles', function()
  it('finds nothing in code without roles', function()
    assert.same({ roles = {}, authorities = {} }, roles.in_text('class A { void m() { call("ADMIN"); } }'))
  end)

  it('reads roles and authorities from expressions, annotations and configuration', function()
    local found = roles.in_text([[
      @PreAuthorize("hasRole('ADMIN') or hasAuthority('book:write')")
      @Secured("ROLE_EDITOR")
      @RolesAllowed("AUDITOR")
      .requestMatchers("/admin/**").hasRole("OWNER")
      User.withUsername("u").roles("USER")
    ]])
    table.sort(found.roles)
    table.sort(found.authorities)

    assert.same({ 'ADMIN', 'AUDITOR', 'EDITOR', 'OWNER', 'USER' }, found.roles)
    assert.same({ 'ROLE_EDITOR', 'book:write' }, found.authorities)
  end)
end)

describe('request matchers', function()
  it('ignores strings of other calls', function()
    assert.same({}, matchers.find('http.formLogin(f -> f.loginPage("/login"));'))
  end)

  it('finds each path argument', function()
    local found = matchers.find('a.requestMatchers("/api/**", "/public").permitAll();')

    assert.equal(2, #found)
    assert.equal('/api/**', found[1][1].v)
    assert.equal('/public', found[2][1].v)
  end)
end)
