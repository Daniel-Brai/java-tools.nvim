local fixture = require('spec.support.fixture')
local roles = require('java-tools.tools.spring.security.roles')
local matchers = require('java-tools.tools.spring.security.matchers')

describe('security roles', function()
  it('finds nothing in code without roles', function()
    assert.same({ roles = {}, authorities = {} }, roles.in_text(fixture.text('spring/security/roles/Greeter.java')))
  end)

  it('reads roles and authorities from expressions, annotations and configuration', function()
    local found = roles.in_text(fixture.text('spring/security/roles/AccessRules.java'))
    table.sort(found.roles)
    table.sort(found.authorities)

    assert.same({ 'ADMIN', 'AUDITOR', 'EDITOR', 'OWNER', 'USER' }, found.roles)
    assert.same({ 'ROLE_EDITOR', 'book:write' }, found.authorities)
  end)
end)

describe('request matchers', function()
  it('ignores strings of other calls', function()
    assert.same({}, matchers.find('http.formLogin(form -> form.loginPage("/login"));'))
  end)

  it('finds each path argument', function()
    local found = matchers.find('a.requestMatchers("/api/**", "/public").permitAll();')

    assert.equal(2, #found)
    assert.equal('/api/**', found[1][1].v)
    assert.equal('/public', found[2][1].v)
  end)
end)

describe('what the security tool reads from every file of a project', function()
  local idx = require('java-tools.java.index')
  local util = require('java-tools.core.util')

  local function project()
    local root = vim.fn.tempname()
    local dir = root .. '/src/main/java/com/shop'

    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile({ '<project><artifactId>spring-boot-starter-security</artifactId></project>' }, root .. '/pom.xml')
    vim.fn.writefile(fixture.lines('spring/security/roles/Greeter.java'), dir .. '/Greeter.java')
    vim.fn.writefile(fixture.lines('spring/security/roles/AccessRules.java'), dir .. '/AccessRules.java')
    idx.wait(root, 10000)

    return root, dir
  end

  it('is read again only for the file that changed', function()
    local root, dir = project()
    local reads, read = 0, util.file_text

    util.file_text = function(path)
      reads = reads + 1

      return read(path)
    end

    local ok, err = pcall(function()
      assert.is_false(vim.list_contains(roles.of(root).roles, 'MODERATOR'))
      assert.equals(2, reads)

      vim.fn.writefile(fixture.lines('spring/security/roles/Moderation.java'), dir .. '/Moderation.java')
      idx.update(dir .. '/Moderation.java')

      assert.is_true(vim.list_contains(roles.of(root).roles, 'MODERATOR'))
      assert.equals(3, reads)
    end)

    util.file_text = read
    assert(ok, err)
  end)
end)
