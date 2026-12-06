local fixture = require('spec.support.fixture')
local javadoc = require('java-tools.tools.generate.javadoc')

describe('javadoc skeletons', function()
  local text = fixture.text('generate/javadoc/Library.java')
  local lines = vim.split(text, '\n', { plain = true })

  ---0-based row of the first line holding `needle`.
  local function row_of(needle)
    for i, line in ipairs(lines) do
      if line:find(needle, 1, true) then
        return i - 1
      end
    end

    error('no line with ' .. needle)
  end

  local function edits(needle, java)
    return javadoc.edits(text, lines, row_of(needle), java)
  end

  local function expected(name)
    return fixture.raw('generate/javadoc/' .. name .. '.expected')
  end

  describe('when it must not write anything', function()
    it('refuses a declaration that has a /** */ comment', function()
      local e, reason = edits('public int count()')

      assert.is_nil(e)
      assert.equal('count already has a doc comment', reason)
    end)

    it('refuses a declaration that has a /// comment, also on Java 23 and later', function()
      local _, reason = edits('public int lent()', 25)

      assert.equal('lent already has a doc comment', reason)
    end)

    it('refuses with the cursor anywhere in the body of a documented method', function()
      local _, reason = javadoc.edits(text, lines, row_of('public int count()') + 1)

      assert.equal('count already has a doc comment', reason)
    end)

    it('does not take a plain block comment for a doc comment', function()
      assert.is_nil(select(2, edits('public String label()')))
      assert.is_truthy(edits('public String label()'))
    end)

    it('writes nothing for an @Override method on Java 23 and later', function()
      local e, reason = edits('public int size()', 23)

      assert.is_nil(e)
      assert.truthy(reason:find('inherits', 1, true))
    end)

    it('refuses a cursor outside any class', function()
      local e, reason = javadoc.edits(text, lines, 2, 21)

      assert.is_nil(e)
      assert.equal('Put the cursor in a method, constructor, class or record', reason)
    end)

    it('knows a comment ends above the declaration, with blank lines between or not', function()
      assert.is_true(javadoc.has_doc({ '/** doc */', 'class A {}' }, 1))
      assert.is_true(javadoc.has_doc({ '/**', ' * doc', ' */', '', 'class A {}' }, 4))
      assert.is_true(javadoc.has_doc({ '/// doc', 'class A {}' }, 1))
      assert.is_false(javadoc.has_doc({ '// note', 'class A {}' }, 1))
      assert.is_false(javadoc.has_doc({ '/* note */', 'class A {}' }, 1))
      assert.is_false(javadoc.has_doc({ '    int a;', '    int b;' }, 1))
      assert.is_false(javadoc.has_doc({ 'class A {}' }, 0))
    end)
  end)

  describe('on Java before 23 or an unknown Java', function()
    it('writes @param, @return and one @throws per exception of a method', function()
      local e = edits('Optional<T> find(')

      assert.equal(expected('method'), e[1].newText)
      assert.equal(row_of('Optional<T> find('), e[1].range.start.line)
      assert.equal(0, e[1].range.start.character)
    end)

    it('writes the same on Java 22', function()
      assert.equal(expected('method'), edits('Optional<T> find(', 22)[1].newText)
    end)

    it('leaves out @return for a void method', function()
      assert.equal(expected('void'), edits('public void shelve')[1].newText)
    end)

    it('writes @param and @throws but no @return for a constructor', function()
      assert.equal(expected('constructor'), edits('public Library(')[1].newText)
    end)

    it('writes @param for the type parameters of a method before its value parameters', function()
      assert.equal(expected('generic-method'), edits('E max(')[1].newText)
    end)

    it('writes @param for the type parameters of a constructor', function()
      assert.equal(expected('generic-constructor'), edits('public <U> Library(')[1].newText)
    end)

    it('writes @param per type parameter for a generic class, at the class indent', function()
      local e = edits('public class Library')

      assert.equal(expected('class'), e[1].newText)
      assert.equal(row_of('public class Library'), e[1].range.start.line)
    end)

    it('writes @param per component for a record', function()
      assert.equal(expected('record'), edits('public record Loan')[1].newText)
    end)

    it('writes {@inheritDoc} for an @Override method, with no tags', function()
      assert.equal(expected('inherit'), edits('public int size()')[1].newText)
    end)

    it('goes above the annotations of a method', function()
      local e = edits('public String label()')

      assert.equal(row_of('@Deprecated'), e[1].range.start.line)
      assert.equal(expected('annotated'), e[1].newText)
    end)

    it('takes the method when the cursor is in its body', function()
      assert.equal(expected('annotated'), edits('return "library";')[1].newText)
    end)

    it('takes the class when the cursor is on a field', function()
      assert.equal(expected('class'), edits('private final List<T> books')[1].newText)
    end)

    it('puts the cursor on the summary line', function()
      local _, _, summary = edits('Optional<T> find(')

      assert.equal(row_of('Optional<T> find(') + 1, summary)
    end)
  end)

  describe('on Java 23 and later', function()
    it('writes Markdown comments for a method', function()
      assert.equal(expected('method.markdown'), edits('Optional<T> find(', 23)[1].newText)
      assert.equal(expected('method.markdown'), edits('Optional<T> find(', 25)[1].newText)
    end)

    it('writes Markdown comments for a record', function()
      assert.equal(expected('record.markdown'), edits('public record Loan', 25)[1].newText)
    end)
  end)
end)
