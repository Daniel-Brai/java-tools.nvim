-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local fixture = require('spec.support.fixture')
local templates = require('java-tools.tools.generate.templates')
local prompts = require('java-tools.tools.generate.prompts')

describe('generate: names', function()
  it('puts a bare name in the current package', function()
    local pkg, cls = templates.parse_name('Order', 'com.acme')
    assert.equal('com.acme', pkg)
    assert.equal('Order', cls)
  end)

  it('puts a dotted name relative to the current package when it starts with a dot', function()
    local pkg, cls = templates.parse_name('.web.OrderController', 'com.acme')
    assert.equal('com.acme.web', pkg)
    assert.equal('OrderController', cls)
  end)

  it('takes a fully qualified name as is', function()
    local pkg, cls = templates.parse_name('org.x.Invoice.java', 'com.acme')
    assert.equal('org.x', pkg)
    assert.equal('Invoice', cls)
  end)

  it('rejects names that are not Java identifiers', function()
    assert.is_nil((templates.parse_name('1Order', 'com.acme')))
    assert.is_nil((templates.parse_name('', 'com.acme')))
  end)

  it('reads the package from a source path', function()
    local pkg, root = templates.package_of_path('/p/mod/src/main/java/com/acme/web/Order.java')
    assert.equal('com.acme.web', pkg)
    assert.equal('/p/mod/src/main/java', root)
    assert.equal('/p/mod/src/main/java/com/acme/Invoice.java', templates.path_for(root, 'com.acme', 'Invoice'))
  end)
end)

describe('generate: templates', function()
  local function render(kind, o)
    return table.concat(
      templates.render(kind, vim.tbl_extend('force', { pkg = 'com.acme', cls = 'Order' }, o or {})),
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
    local text = table.concat(templates.render('class', { pkg = '', cls = 'Order' }), '\n')

    assert.equal(fixture.text('generate/DefaultPackageClass.expected'), text)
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
    local web4 = render('test', {
      cls = 'OrderControllerTest',
      subject = 'OrderController',
      subject_kind = 'controller',
      boot_major = 4,
    })
    assert.truthy(web4:find('@WebMvcTest(OrderController.class)', 1, true))
    assert.truthy(web4:find('org.springframework.boot.webmvc.test.autoconfigure.WebMvcTest', 1, true))

    local web3 = render('test', { subject = 'OrderController', subject_kind = 'controller', boot_major = 3 })
    assert.truthy(web3:find('org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest', 1, true))

    local svc = render('test', { cls = 'OrderServiceTest', subject = 'OrderService', subject_kind = 'service' })
    assert.truthy(svc:find('@InjectMocks', 1, true))
    assert.truthy(svc:find('private OrderService orderService;', 1, true))

    assert.truthy(render('test', { subject_kind = 'repository' }):find('@DataJpaTest', 1, true))
    assert.truthy(render('test'):find('import static org.junit.jupiter.api.Assertions.*;', 1, true))
  end)

  it('tells controllers, repositories and services apart', function()
    assert.equal('controller', templates.subject_kind(fixture.text('generate/kinds/Controller.java')))
    assert.equal('repository', templates.subject_kind('interface Orders extends JpaRepository<Order, Long> {}'))
    assert.equal('service', templates.subject_kind('@Service class OrderService {}'))
    assert.equal('plain', templates.subject_kind('class Order {}'))
  end)
end)

describe('generate: spacing generated members', function()
  it('puts a blank line between methods jdtls inserted back to back', function()
    local lines = fixture.lines('generate/spacing/BackToBack.java')
    assert.same({ 2, 5 }, prompts.blank_rows(lines, 3, 8))
  end)

  it('keeps fields together and leaves the closing brace alone', function()
    local lines = fixture.lines('generate/spacing/Fields.java')
    assert.same({}, prompts.blank_rows(lines, 1, 4))
  end)

  it('only touches the generated span', function()
    local lines = fixture.lines('generate/spacing/Span.java')
    assert.same({ 3 }, prompts.blank_rows(lines, 4, 5))
  end)
end)

describe('generate: builder', function()
  local builder = require('java-tools.tools.generate.builder')
  local opts = { indent = '    ', lombok = false }

  local function generate(src, row, o)
    local lines = vim.split(src, '\n')
    local edits, reason = builder.edits(src, lines, row, o or opts)

    if not edits then
      return nil, reason
    end

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.lsp.util.apply_text_edits(edits, buf, 'utf-16')

    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  end

  ---Compiles the files and runs the class `main`, returning what it printed.
  local function run(files, main)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    local paths = {}

    for name, text in pairs(files) do
      local path = dir .. '/' .. name .. '.java'
      vim.fn.writefile(vim.split(text, '\n'), path)
      table.insert(paths, path)
    end

    local javac = vim.system(vim.list_extend({ 'javac', '-d', dir }, paths)):wait()
    assert(javac.code == 0, javac.stderr)

    return vim.trim(vim.system({ 'java', '-cp', dir, main }):wait().stdout)
  end

  it('refuses outside a class and when a builder exists', function()
    local outside = fixture.text('generate/builder/PackageOnly.java')
    assert.same({ nil, 'Put the cursor in a class or record' }, { generate(outside, 0) })

    local _, reason = generate(fixture.text('generate/builder/ExistingBuilder.java'), 1)
    assert.equal('Order already has a Builder', reason)
  end)

  it('says from a scan alone whether a builder fits', function()
    local scanner = require('java-tools.java.scanner')
    local existing = fixture.text('generate/builder/ExistingBuilder.java')
    local person = fixture.text('generate/builder/Person.java')

    assert.equal('Order already has a Builder', builder.blocked(builder.type_at(scanner.scan(existing), existing, 1)))
    assert.is_nil(builder.blocked(builder.type_at(scanner.scan(person), person, 5)))
  end)

  it('works with the cursor on the class line, modifiers and all', function()
    local out = generate(fixture.text('generate/builder/FinalClass.java'), 2)
    assert.truthy(out and out:find('public static final class Builder', 1, true))
  end)

  it('adds @Builder with its import in Lombok projects', function()
    local src = fixture.text('generate/builder/LombokOrder.java')
    local out = generate(src, 5, { indent = '    ', lombok = true })
    assert.equal(fixture.text('generate/builder/LombokOrder.expected'), out)
  end)

  if vim.fn.executable('javac') == 0 then
    return
  end

  it('builds a class that compiles, keeps `new` working and skips initialized finals', function()
    local person = generate(fixture.text('generate/builder/Person.java'), 5)
    local printer = fixture.text('generate/builder/PersonPrinter.java')

    assert.equal('Ada 36 []', run({ Person = person, PersonPrinter = printer }, 'PersonPrinter'))
    assert.falsy(person:find('count(', 1, true))
    assert.falsy(person:find('tags(', 1, true))
  end)

  it('builds records and generic classes with their type parameters', function()
    local point = generate('record Point(int x, int y) {}', 0)
    local box = generate(fixture.text('generate/builder/Box.java'), 1)
    local printer = fixture.text('generate/builder/PointBoxPrinter.java')
    local files = { Point = point, Box = box, PointBoxPrinter = printer }

    assert.equal('Point[x=1, y=2] 7', run(files, 'PointBoxPrinter'))
  end)
end)
