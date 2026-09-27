local idx = require('java-tools.java.index')
local provider = require('java-tools.tools.spring.thymeleaf.provider')
local fixture = require('spec.support.fixture')
local types = require('java-tools.tools.spring.thymeleaf.types')

---Writes a small Spring MVC project and returns its root.
---@param files table<string, string>
local function project(files)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. '/src/main/resources/templates', 'p')
  vim.fn.writefile(vim.split(fixture.text('spring/thymeleaf/pom.xml'), '\n'), root .. '/pom.xml')

  for name, text in pairs(files) do
    local path = root .. '/src/main/java/com/shop/' .. name
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(text, '\n'), path)
  end

  idx.wait(root, 10000)

  return root
end

local function names(props)
  local out = vim.tbl_map(function(p)
    return p.name
  end, props)

  table.sort(out)

  return out
end

local SHOP = fixture.dir('spring/thymeleaf/shop')

describe('thymeleaf model attribute types', function()
  it('leaves an attribute untyped when nothing says what it is', function()
    local root = project(SHOP)
    local attrs = provider.model_attributes(root, 'books/list')

    assert.is_nil(attrs.mystery.type)
    assert.same({}, types.properties(root, 'Unknown'))
  end)

  it('follows repository methods, inherited and declared, and services', function()
    local root = project(SHOP)
    local attrs = provider.model_attributes(root, 'books/list')

    assert.equal('List<Book>', attrs.all.type)
    assert.equal('Page<Book>', attrs.paged.type)
    assert.equal('Book', attrs.one.type)
    assert.equal('Page<BookView>', attrs.views.type)
  end)

  it('names an unnamed addObject after its type, in a ModelAndView built before it is returned', function()
    local root = project(fixture.dir('spring/thymeleaf/owners'))

    local attrs = provider.model_attributes(root, 'owners/details')
    assert.equal('Owner', attrs.owner.type)
    assert.equal('List<Owner>', attrs.ownerList.type)
  end)

  it('reads local variables, var included', function()
    local root = project(SHOP)
    local attrs = provider.model_attributes(root, 'books/list')

    assert.equal('List<Book>', attrs.mine.type)
    assert.equal('Map<String, Book>', attrs.byTitle.type)
  end)

  it('unwraps pages, streams and reactive types to what th:each iterates', function()
    assert.equal('BookView', require('java-tools.java.scanner').element('Page<BookView>'))
    assert.equal('Book', require('java-tools.java.scanner').element('Flux<Book>'))
    assert.equal('Book', require('java-tools.java.scanner').element('Stream<com.shop.Book>'))
    assert.equal('Book', require('java-tools.java.scanner').element('Book[]'))
    assert.equal('List<Book>', types.library_property('Page<Book>', 'content'))
    assert.equal('long', types.library_property('Page<Book>', 'totalElements'))
  end)

  it('lists what a Page or Slice offers while typing after the dot', function()
    local page = vim.tbl_map(function(p)
      return p.name .. ':' .. p.type
    end, types.properties('/nowhere', 'Page<Book>'))

    assert.truthy(vim.list_contains(page, 'content:List<Book>'))
    assert.truthy(vim.list_contains(page, 'totalPages:int'))

    local slice = vim.tbl_map(function(p)
      return p.name
    end, types.properties('/nowhere', 'Slice<Book>'))

    assert.is_false(vim.list_contains(slice, 'totalPages'))
    assert.truthy(vim.list_contains(slice, 'pageable'))
  end)

  it('lists what a template can read: components, getters, and inherited ones, never a private field', function()
    local root = project(fixture.dir('spring/thymeleaf/members'))

    assert.same({ 'pages', 'title' }, names(types.properties(root, 'BookView')))
    -- Person.name has no getter, so ${author.name} would fail at run time.
    assert.same({ 'alive', 'born' }, names(types.properties(root, 'Author')))
  end)
end)
