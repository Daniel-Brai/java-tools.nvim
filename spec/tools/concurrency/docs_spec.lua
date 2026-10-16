local docs = require('java-tools.tools.concurrency.docs')
local render = require('java-tools.tools.concurrency.threads.render')
local templates = require('java-tools.tools.concurrency.templates')
local fixture = require('spec.support.fixture')
local support = require('spec.support.concurrency')

describe('hover and templates', function()
  it('says whether an API is preview or final on the project Java', function()
    assert.is_truthy(docs.hover('StructuredTaskScope', 25):find('**Preview API** on Java 25', 1, true))
    assert.is_truthy(docs.hover('StructuredTaskScope', 28):find('**Final** on Java 28', 1, true))
    assert.is_truthy(docs.hover('ScopedValue', 25):find('JEP 506', 1, true))
    assert.is_truthy(docs.hover('ShutdownOnFailure', 25):find('Removed', 1, true))
    assert.is_truthy(docs.hover('ShutdownOnFailure', 21):find('Cancels', 1, true))
    assert.is_nil(docs.hover('Unknown', 21))
  end)

  it('writes the scope block for the API of the project', function()
    assert.is_truthy(templates.LIST[1].body({ java = 25 }):find('StructuredTaskScope.open()', 1, true))
    assert.is_truthy(templates.LIST[1].body({ java = 21 }):find('new StructuredTaskScope.ShutdownOnFailure()', 1, true))
    assert.is_nil(templates.LIST[1].body { java = 17 })
    assert.is_nil(templates.LIST[2].body { java = 20 })
    assert.is_nil(templates.LIST[3].body { java = 17 })
  end)
end)

describe('thread dumps', function()
  local main = {
    tid = '1',
    name = 'main',
    state = 'WAITING',
    stack = { 'java.base/java.lang.Thread.sleep(Thread.java:1)' },
  }

  local function virtual(tid)
    return { tid = tid, name = '', virtual = true, state = 'WAITING', stack = { 'a.B.run(B.java:1)' } }
  end

  local dump = {
    processId = '42',
    runtimeVersion = '25',
    time = 't',
    threadContainers = {
      { container = '<root>', threads = { main } },
      {
        container = 'orders/jdk.internal.misc.ThreadFlock$ThreadContainerImpl@1',
        parent = '<root>',
        owner = '1',
        threads = { virtual('5'), virtual('6') },
      },
    },
  }

  it('groups containers, collapses identical virtual threads and keeps frames foldable', function()
    local text = table.concat(render.lines(dump), '\n')

    assert.is_truthy(text:find('3 threads: 1 platform, 2 virtual', 1, true))
    assert.is_truthy(text:find('scope orders, owner main', 1, true))
    assert.is_truthy(text:find('2 virtual threads  #5 #6', 1, true))
    assert.is_truthy(text:find('    at a.B.run(B.java:1)', 1, true))
    assert.is_nil(text:find('#6  virtual', 1, true))
  end)
end)

describe('the server provider', function()
  it('does nothing for files that mention no concurrency API', function()
    local provider = require('java-tools.tools.concurrency.provider')
    assert.is_nil(provider.diagnostics { filetype = 'java', text = 'class Order {}' })
    assert.is_nil(provider.diagnostics { filetype = 'xml', text = 'StructuredTaskScope' })
  end)

  it('knows the codes it reports', function()
    local root = support.project(25)
    local text = fixture.text('concurrency/structured/ScopeNeverJoinedOutsideTry.java')

    assert.same({ 'preview-compile', 'structured-unclosed' }, support.codes(support.check(text, root)))
  end)
end)
