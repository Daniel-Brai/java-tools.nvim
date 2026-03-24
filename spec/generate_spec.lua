-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local templates = require('java-tools.tools.generate.templates')
local prompts = require('java-tools.tools.generate.prompts')

describe('generate: names', function()
  it('puts a bare name in the current package', function()
    local pkg, cls = templates.parse_name('Foo', 'com.acme')
    assert.equal('com.acme', pkg)
    assert.equal('Foo', cls)
  end)

  it('puts a dotted name relative to the current package when it starts with a dot', function()
    local pkg, cls = templates.parse_name('.web.FooController', 'com.acme')
    assert.equal('com.acme.web', pkg)
    assert.equal('FooController', cls)
  end)

  it('takes a fully qualified name as is', function()
    local pkg, cls = templates.parse_name('org.x.Bar.java', 'com.acme')
    assert.equal('org.x', pkg)
    assert.equal('Bar', cls)
  end)

  it('rejects names that are not Java identifiers', function()
    assert.is_nil((templates.parse_name('1Foo', 'com.acme')))
    assert.is_nil((templates.parse_name('', 'com.acme')))
  end)

  it('reads the package from a source path', function()
    local pkg, root = templates.package_of_path('/p/mod/src/main/java/com/acme/web/Foo.java')
    assert.equal('com.acme.web', pkg)
    assert.equal('/p/mod/src/main/java', root)
    assert.equal('/p/mod/src/main/java/com/acme/Bar.java', templates.path_for(root, 'com.acme', 'Bar'))
  end)
end)

describe('generate: templates', function()
  local function render(kind, o)
    return table.concat(
      templates.render(kind, vim.tbl_extend('force', { pkg = 'com.acme', cls = 'Foo' }, o or {})),
      '\n'
    )
  end

  it('renders every kind with the package line first', function()
    for _, kind in ipairs(templates.ORDER) do
      local text = render(kind)
      assert.truthy(text:find('^package com%.acme;'), kind)
    end
  end)

  it('leaves out the package line in the default package', function()
    assert.equal('public class Foo {\n\n}', table.concat(templates.render('class', { pkg = '', cls = 'Foo' }), '\n'))
  end)

  it('adds Lombok to entities only in Lombok projects', function()
    assert.truthy(render('entity', { lombok = true }):find('@Getter', 1, true))
    local plain = render('entity', { lombok = false })
    assert.falsy(plain:find('lombok', 1, true))
    assert.truthy(plain:find('public Long getId()', 1, true))
    assert.truthy(plain:find('import jakarta.persistence.Entity;', 1, true))
    assert.truthy(render('entity', { persistence = 'javax' }):find('javax.persistence.Id', 1, true))
  end)

  it('types a repository by the entity its name points to', function()
    local text = table.concat(templates.render('repository', { pkg = 'a', cls = 'OrderRepository' }), '\n')
    assert.truthy(text:find('extends JpaRepository<Order, Long>', 1, true), text)
  end)

  it('shapes tests by what they test, with Boot 3 and Boot 4 packages', function()
    local web4 = render('test', { cls = 'FooControllerTest', subject = 'FooController', subject_kind = 'controller' })
    assert.truthy(web4:find('@WebMvcTest(FooController.class)', 1, true))
    assert.truthy(web4:find('org.springframework.boot.webmvc.test.autoconfigure.WebMvcTest', 1, true))

    local web3 = render('test', { subject = 'FooController', subject_kind = 'controller', boot_major = 3 })
    assert.truthy(web3:find('org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest', 1, true))

    local svc = render('test', { cls = 'FooServiceTest', subject = 'FooService', subject_kind = 'service' })
    assert.truthy(svc:find('@InjectMocks', 1, true))
    assert.truthy(svc:find('private FooService fooService;', 1, true))

    assert.truthy(render('test', { subject_kind = 'repository' }):find('@DataJpaTest', 1, true))
    assert.truthy(render('test'):find('import static org.junit.jupiter.api.Assertions.*;', 1, true))
  end)

  it('tells controllers, repositories and services apart', function()
    assert.equal('controller', templates.subject_kind('@RestController\nclass A {}'))
    assert.equal('repository', templates.subject_kind('interface R extends JpaRepository<A, Long> {}'))
    assert.equal('service', templates.subject_kind('@Service class S {}'))
    assert.equal('plain', templates.subject_kind('class P {}'))
  end)
end)

describe('generate: spacing generated members', function()
  it('puts a blank line between methods jdtls inserted back to back', function()
    local lines = {
      'class P {',
      '    private int x;',
      '    public int getX() {',
      '        return x;',
      '    }',
      '    public void setX(int x) {',
      '        this.x = x;',
      '    }',
      '}',
    }
    assert.same({ 2, 5 }, prompts.blank_rows(lines, 3, 8))
  end)

  it('keeps fields together and leaves the closing brace alone', function()
    local lines = { 'class P {', '    private int x;', '    private int y;', '}' }
    assert.same({}, prompts.blank_rows(lines, 1, 4))
  end)

  it('only touches the generated span', function()
    local lines = { '    }', '    void a() {', '    }', '    void b() {', '    }' }
    assert.same({ 3 }, prompts.blank_rows(lines, 4, 5))
  end)
end)
