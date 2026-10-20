local context = require('java-tools.tools.templates.context')
local postfix = require('java-tools.tools.templates.postfix')
local fixture = require('spec.support.fixture')
local imports = require('java-tools.java.imports')

local function where(text)
  return context.where(text, #text + 1)
end

describe('template context', function()
  it('offers nothing inside strings, text blocks, chars and comments', function()
    assert.equal('none', where('class Order { void place() { String sql = "sout'))
    assert.equal('none', where('class Order { void place() { String sql = "a\\"b'))
    assert.equal('none', where(fixture.text('templates/context/TextBlockWord.java')))
    assert.equal('none', where('class Order { void place() { // so'))
    assert.equal('none', where('class Order { /* so'))
  end)

  it('is at the top of a file outside any class', function()
    assert.equal('top', where(fixture.raw('templates/context/TopOfFile.java')))
  end)

  it('tells a class body from a method body', function()
    assert.equal('class', where(fixture.raw('templates/context/ClassBody.java')))
    assert.equal('statement', where(fixture.raw('templates/context/MethodBody.java')))
    assert.equal('statement', where('class Order { void place() { String sql = "a\\"b"; char brace = \'{\'; '))
    assert.equal('class', where('class Order { Runnable task = new Runnable() { '))
    assert.equal('class', where(fixture.raw('templates/context/EntityBody.java')))
  end)
end)

describe('variables in scope', function()
  ---The lines of a fixture with an empty line added, where the cursor is.
  local function cursor_lines(rel)
    local lines = fixture.lines(rel)
    lines[#lines + 1] = ''

    return lines
  end

  it('ignores returns and keywords that look like declarations', function()
    local lines = cursor_lines('templates/context/ReturnNotDeclaration.java')
    local vars = context.variables(lines, #lines - 1)
    assert.same(
      {},
      vim.tbl_map(function(v)
        return v.name
      end, vars)
    )
  end)

  it('lists locals, loop variables and parameters, nearest first', function()
    local lines = cursor_lines('templates/context/ScopeVariables.java')
    local names = vim.tbl_map(function(v)
      return v.name
    end, context.variables(lines, #lines - 1))

    assert.same({ 'book', 'sizes', 'title', 'names', 'count' }, names)
  end)

  it('knows iterable and nullable types', function()
    assert.is_true(context.iterable('List<String>'))
    assert.is_true(context.iterable('int[]'))
    assert.is_false(context.iterable('String'))
    assert.is_false(context.nullable('int'))
    assert.is_true(context.nullable('Integer'))
  end)
end)

describe('postfix expressions', function()
  local function expr(line)
    local dot = line:find('%.[%w]*$')
    local start = postfix.expression_start(line, dot - 1)
    return start and line:sub(start, dot - 1)
  end

  it('finds nothing after an operator or an unbalanced bracket', function()
    assert.is_nil(postfix.expression_start('x = ', 4))
    assert.is_nil(postfix.expression_start('foo)', 4))
  end)

  it('walks back over calls, indexing, strings and new', function()
    assert.equal('user.getName()', expr('    var x = user.getName().nn'))
    assert.equal('list.get(i + 1)', expr('    list.get(i + 1).sout'))
    assert.equal('matrix[i][j]', expr('    matrix[i][j].sout'))
    assert.equal('"a.b"', expr('    "a.b".sout'))
    assert.equal('new Book(title)', expr('    new Book(title).val'))
    assert.equal('b', expr('    int c = a + b.return'))
  end)

  it('names variables after the getter', function()
    local val = postfix.LIST[1]
    assert.equal('val', val.label)
    assert.truthy(val.body('user.getName()'):find('${1:name}', 1, true))
  end)
end)

describe('template imports', function()
  it('adds nothing for java.lang or for what is already imported', function()
    local lines = fixture.lines('templates/imports/WildcardImports.java')
    assert.same({}, imports.edits(lines, { 'java.lang.String', 'java.util.Optional', 'org.x.Test' }))
  end)

  it('starts a group for an import no group of the file takes, set apart by a blank line', function()
    local lines = fixture.lines('templates/imports/OtherGroup.java')
    local edits = imports.edits(lines, { 'lombok.Getter' })

    assert.equal(4, edits[1].range.start.line)
    assert.equal(fixture.raw('templates/imports/OtherGroup.expected'), edits[1].newText)
  end)

  it('keeps several imports for the same spot in order, in one edit', function()
    local lines = fixture.lines('templates/imports/OneGroup.java')
    local edits = imports.edits(lines, {
      'org.springframework.web.bind.annotation.GetMapping',
      'org.springframework.http.ResponseEntity',
    })

    assert.equal(1, #edits)
    assert.equal(fixture.raw('templates/imports/OneGroup.expected'), edits[1].newText)
  end)

  it('starts an import block after the package line', function()
    local edits = imports.edits(fixture.lines('templates/imports/NoImports.java'), { 'java.util.Optional' })

    assert.equal(1, edits[1].range.start.line)
    assert.equal(fixture.raw('templates/imports/NoImports.expected'), edits[1].newText)
  end)
end)

describe('template completion', function()
  local complete = require('java-tools.tools.templates.complete')

  local function ctx(text, path)
    local lines = vim.split(text, '\n', { plain = true })
    local row = #lines - 1
    return {
      filetype = 'java',
      lines = lines,
      text = text,
      row = row,
      col = #lines[#lines],
      line = lines[#lines],
      before = lines[#lines],
      root = vim.fn.tempname(),
      buf = 0,
      path = path or '/p/src/main/java/shop/OrderService.java',
    }
  end

  local function labels(items)
    return vim.tbl_map(function(i)
      return i.label
    end, items or {})
  end

  it('offers nothing in strings, comments or at the top of a file', function()
    assert.is_nil(complete.items(ctx('class Order { void place() { String sql = "so')))
    assert.is_nil(complete.items(ctx(fixture.text('templates/complete/TopLevelWord.java'))))
    assert.is_nil(complete.items(ctx(fixture.text('templates/complete/CommentedWord.java'))))
  end)

  it('offers statement templates in methods and member templates in classes', function()
    local in_method = ctx(fixture.text('templates/complete/MethodWord.java'))
    local in_class = ctx(fixture.text('templates/complete/ClassWord.java'))

    assert.same({ 'sout', 'soutv', 'souf' }, labels(complete.items(in_method)))
    assert.same({ 'psvm', 'psf', 'psfs', 'psfi' }, labels(complete.items(in_class)))
  end)

  it('replaces the whole expression for postfix items', function()
    local items = complete.items(ctx(fixture.text('templates/complete/PostfixWord.java')))
    local nn = items[1]

    assert.equal('nn', nn.label)
    assert.equal(8, nn.textEdit.range.start.character)
    assert.equal(fixture.text('templates/complete/NullCheck.expected'), nn.textEdit.newText)
    assert.equal(2, nn.insertTextFormat)
  end)

  it('keeps JUnit templates out of main sources', function()
    assert.same({}, labels(complete.items(ctx(fixture.text('templates/complete/TestWord.java')))))
  end)

  it('adds the imports a template needs', function()
    local text = fixture.text('templates/complete/TestWord.java')
    local items = complete.items(ctx(text, '/p/src/test/java/shop/OrderServiceTest.java'))

    assert.equal('test', items[1].label)
    local added = items[1].additionalTextEdits[1].newText:gsub('^\n', '')

    assert.equal(fixture.raw('templates/complete/TestWord.expected'), added)
  end)
end)
