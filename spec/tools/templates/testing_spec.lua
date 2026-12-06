local fixture = require('spec.support.fixture')

describe('test snippets in live templates', function()
  local complete = require('java-tools.tools.templates.complete')

  local TEST = '/p/src/test/java/shop/OrderServiceTest.java'

  ---@param name string Fixture under templates/testing.
  ---@param project string Fixture project under templates/testing.
  ---@param path? string
  local function ctx(name, project, path)
    local text = fixture.text('templates/testing/' .. name .. '.java')
    local lines = vim.split(text, '\n', { plain = true })

    return {
      filetype = 'java',
      lines = lines,
      text = text,
      row = #lines - 1,
      col = #lines[#lines],
      line = lines[#lines],
      before = lines[#lines],
      root = fixture.project('templates/testing/' .. project),
      buf = 0,
      path = path or TEST,
    }
  end

  local function labels(items)
    return vim.tbl_map(function(i)
      return i.label
    end, items or {})
  end

  local function insert(items)
    return items[1].textEdit.newText
  end

  it('offers no parameterized test on JUnit 4', function()
    assert.same({}, labels(complete.items(ctx('ClassPtest', 'junit4'))))
    assert.same({ 'ptest' }, labels(complete.items(ctx('ClassPtest', 'bare'))))
  end)

  it('writes test and before for JUnit 5', function()
    local test = complete.items(ctx('ClassTest', 'bare'))
    local before = complete.items(ctx('ClassBefore', 'bare'))

    assert.equal(fixture.text('templates/testing/test.junit5.expected'), insert(test))
    assert.equal('org.junit.jupiter.api.Test', test[1].additionalTextEdits[1].newText:match('import ([%w_.]+);'))
    assert.equal(fixture.text('templates/testing/before.junit5.expected'), insert(before))
  end)

  it('writes public test and @Before methods for JUnit 4', function()
    local test = complete.items(ctx('ClassTest', 'junit4'))
    local before = complete.items(ctx('ClassBefore', 'junit4'))

    assert.equal(fixture.text('templates/testing/test.junit4.expected'), insert(test))
    assert.equal('org.junit.Test', test[1].additionalTextEdits[1].newText:match('import ([%w_.]+);'))
    assert.equal(fixture.text('templates/testing/before.junit4.expected'), insert(before))
    assert.equal('org.junit.Before', before[1].additionalTextEdits[1].newText:match('import ([%w_.]+);'))
  end)

  it('keeps every test snippet out of main sources', function()
    local main = '/p/src/main/java/shop/OrderService.java'

    assert.same({}, labels(complete.items(ctx('ClassAaa', 'bare', main))))
    assert.same({}, labels(complete.items(ctx('MethodAte', 'assertj', main))))
    assert.same({}, labels(complete.items(ctx('MethodWhenr', 'mockito', main))))
  end)

  it('shows no AssertJ snippet when AssertJ is not on the classpath', function()
    assert.same({}, labels(complete.items(ctx('MethodAte', 'bare'))))
    assert.same({}, labels(complete.items(ctx('MethodAtx', 'mockito'))))
  end)

  it('shows no Mockito snippet when Mockito is not on the classpath', function()
    assert.same({}, labels(complete.items(ctx('MethodWhenr', 'bare'))))
    assert.same({}, labels(complete.items(ctx('MethodVer', 'assertj'))))
  end)

  it('keeps the statement snippets out of a class body and the member snippet out of a method', function()
    assert.same({}, labels(complete.items(ctx('ClassAte', 'assertj'))))
    assert.same({}, labels(complete.items(ctx('MethodAaa', 'assertj'))))
  end)

  it('writes a test with Arrange, Act and Assert sections for JUnit 5', function()
    local items = complete.items(ctx('ClassAaa', 'bare'))

    assert.same({ 'aaa' }, labels(items))
    assert.equal(fixture.text('templates/testing/aaa.junit5.expected'), insert(items))
    assert.equal('org.junit.jupiter.api.Test', items[1].additionalTextEdits[1].newText:match('import ([%w_.]+);'))
  end)

  it('writes a public test method and the JUnit 4 import for JUnit 4', function()
    local items = complete.items(ctx('ClassAaa', 'junit4'))

    assert.equal(fixture.text('templates/testing/aaa.junit4.expected'), insert(items))
    assert.equal('org.junit.Test', items[1].additionalTextEdits[1].newText:match('import ([%w_.]+);'))
  end)

  it('offers the AssertJ snippets with their static imports', function()
    local ate = complete.items(ctx('MethodAte', 'assertj'))
    local atx = complete.items(ctx('MethodAtx', 'assertj'))

    assert.equal(fixture.text('templates/testing/ate.expected'), insert(ate))
    assert.truthy(
      ate[1].additionalTextEdits[1].newText:find('import static org.assertj.core.api.Assertions.assertThat;', 1, true)
    )
    assert.equal(fixture.text('templates/testing/atx.expected'), insert(atx))
    assert.truthy(atx[1].additionalTextEdits[1].newText:find('Assertions.assertThatThrownBy;', 1, true))
  end)

  it('offers the Mockito snippets with their static imports', function()
    local whenr = complete.items(ctx('MethodWhenr', 'mockito'))
    local ver = complete.items(ctx('MethodVer', 'junit4'))

    assert.equal(fixture.text('templates/testing/whenr.expected'), insert(whenr))
    assert.truthy(whenr[1].additionalTextEdits[1].newText:find('import static org.mockito.Mockito.when;', 1, true))
    assert.equal(fixture.text('templates/testing/ver.expected'), insert(ver))
    assert.truthy(ver[1].additionalTextEdits[1].newText:find('import static org.mockito.Mockito.verify;', 1, true))
  end)
end)
