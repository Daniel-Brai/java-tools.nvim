-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local fixture = require('spec.support.fixture')

local check, fixed, compiles = support.check, support.fixed, support.compiles

local SHAPES = fixture.text('modern/patterns/Shapes.java')

describe('a switch over patterns', function()
  it('needs Java 21, or a preview build before it', function()
    assert.same({}, check('patterns', SHAPES, 17))
    assert.same({}, check('patterns', SHAPES, 20))
    assert.equal(1, #check('patterns', SHAPES, 20, { preview = true }))
    assert.equal(1, #check('patterns', SHAPES, 21))
  end)

  it('is not offered when a tested type can have subtypes, because a case could dominate another', function()
    local text = fixture.text('modern/patterns/SubtypeDominance.java')

    assert.same({}, check('patterns', text, 21))
  end)

  it('is not offered for one test, for tests on two variables, or when a branch breaks a loop', function()
    local one = fixture.text('modern/patterns/ShapesOneTest.java')
    local two = SHAPES:gsub('shape instanceof Square square', 'other instanceof Square square')
    local looped = SHAPES:gsub('return 0;', 'break;')

    assert.same({}, check('patterns', one, 21))
    assert.same({}, check('patterns', two, 21))
    assert.same({}, check('patterns', looped, 21))
  end)

  it('is not offered when a comment would be lost', function()
    local commented = SHAPES:gsub('return 0;', 'return 0; // none')

    assert.same({}, check('patterns', commented, 21))
  end)

  it('turns the chain into a switch that keeps what null did, and compiles on 21', function()
    local text = fixed('patterns', SHAPES, 21)

    assert.is_truthy(text:find('switch (shape) {', 1, true))
    assert.is_truthy(text:find('case Circle circle -> {', 1, true))
    assert.is_truthy(text:find('case null, default -> {', 1, true))
    assert.is_nil(text:find('instanceof Circle circle', 1, true))
    compiles(text, 21)
  end)

  it('adds an empty default branch when the chain had no else', function()
    local without = fixture.text('modern/patterns/ShapesNoElse.java')
    local text = fixed('patterns', without, 21)

    assert.is_truthy(text:find('case null, default -> {}', 1, true))
    compiles(text, 21)
  end)

  it('is never offered for code that compiles on 17 and needs 21', function()
    assert.same({}, check('patterns', SHAPES, 17))
    assert.same({}, check('patterns', SHAPES, 19))
  end)
end)

describe('record patterns', function()
  local point = fixture.text('modern/patterns/PointPatterns.java')

  it('is not offered when the record variable is used again, or a component is not read', function()
    local used = point:gsub('return x %+ y;', 'return x + y + point.x();')
    local partial = fixture.text('modern/patterns/PointPatternsPartial.java')
    local retyped = point:gsub('int y = point.y', 'long y = point.y')

    assert.same({}, check('patterns', used, 21))
    assert.same({}, check('patterns', partial, 21))
    assert.same({}, check('patterns', retyped, 21))
  end)

  it('is not offered for a class that is not a record, or below Java 21', function()
    local plain = fixture.text('modern/patterns/PointClass.java')

    assert.same({}, check('patterns', plain, 21))
    assert.same({}, check('patterns', point, 17))
    assert.same({}, check('patterns', point, 20))
  end)

  it('deconstructs the record in the test and compiles on 21', function()
    local text = fixed('patterns', point, 21)

    assert.is_truthy(text:find('if (value instanceof Point(int x, int y)) {', 1, true))
    assert.is_nil(text:find('point.x()', 1, true))
    compiles(text, 21)
  end)

  it('orders the components like the record, whatever order they are read in', function()
    local swapped = fixture.text('modern/patterns/PointPatternsSwapped.java')

    assert.is_truthy(fixed('patterns', swapped, 21):find('Point(int x, int y)', 1, true))
  end)

  it('accepts var for a component', function()
    local text = fixed('patterns', (point:gsub('int x = point.x', 'var x = point.x')), 21)

    assert.is_truthy(text:find('Point(var x, int y)', 1, true))
    compiles(text, 21)
  end)
end)

describe('sealed hierarchies', function()
  local function project(text, java)
    local index = require('java-tools.java.index')
    local root = vim.fn.tempname()

    vim.fn.mkdir(root .. '/src/main/java', 'p')
    vim.fn.writefile(vim.split(support.pom(java or 21), '\n'), root .. '/pom.xml')
    vim.fn.writefile(vim.split(text, '\n'), root .. '/src/main/java/Sample.java')
    index.wait(root)

    return root
  end

  local hierarchy = fixture.text('modern/patterns/Hierarchy.java')

  it('is not offered before Java 17', function()
    assert.same({}, check('sealed', hierarchy, 16, { root = project(hierarchy, 16) }))
  end)

  it('is not offered when no switch covers every implementation', function()
    local partial = fixture.text('modern/patterns/HierarchyPartial.java')

    assert.same({}, check('sealed', partial, 21, { root = project(partial) }))
  end)

  it('is not offered for a functional interface, which a lambda may implement', function()
    local functional = fixture.text('modern/patterns/HierarchyFunctional.java')

    assert.same({}, check('sealed', functional, 21, { root = project(functional) }))
  end)

  it('is not offered when an implementation is in another file', function()
    local root = project(hierarchy)

    local triangle = vim.split(fixture.text('modern/patterns/Triangle.java'), '\n')

    vim.fn.writefile(triangle, root .. '/src/main/java/Triangle.java')
    require('java-tools.java.index').update(root .. '/src/main/java/Triangle.java')
    require('java-tools.java.index').wait(root)

    assert.same({}, check('sealed', hierarchy, 21, { root = root }))
  end)

  it('is not offered while the project index is not built', function()
    assert.same({}, check('sealed', hierarchy, 21, { root = vim.fn.tempname() }))
  end)

  it('lists the implementations, keeps open classes extensible and compiles', function()
    local text = fixed('sealed', hierarchy, 21, { root = project(hierarchy) })

    assert.is_truthy(text:find('sealed interface Shape permits Circle, Square {', 1, true))
    assert.is_truthy(text:find('non-sealed class Square implements Shape', 1, true))
    assert.is_nil(text:find('sealed record', 1, true))
    compiles(text, 21)
  end)

  it('is not part of the whole-file fix', function()
    local problem = check('sealed', hierarchy, 21, { root = project(hierarchy) })[1]

    assert.is_false(problem.fix.bulk)
  end)
end)
