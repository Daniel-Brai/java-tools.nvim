local parser = require('java-tools.tools.spring.aop.pointcut.parser')
local pattern = require('java-tools.tools.spring.aop.pointcut.pattern')

describe('pointcut parser', function()
  local function fails(text)
    local node, err = parser.parse(text)
    assert.is_nil(node)

    return err
  end

  it('says where the expression is wrong', function()
    local err = fails('execution(* *(..)')
    assert.equal(10, err.s)
    assert.truthy(err.message:find('never closed', 1, true))

    err = fails('execution(foo())')
    assert.equal(11, err.s)
    assert.truthy(err.message:find('return type', 1, true))

    err = fails('call(* foo())')
    assert.equal(1, err.s)
    assert.equal(4, err.e)
    assert.truthy(err.message:find("doesn't support call", 1, true))

    err = fails('within(com.shop..*) &&')
    assert.truthy(err.message:find('more was expected', 1, true))

    err = fails('args(String, )')
    assert.equal(12, err.s)

    err = fails('within(com.*+.Foo)')
    assert.equal(8, err.s)
    assert.truthy(err.message:find("'+'", 1, true))

    err = fails('')
    assert.equal('The pointcut is empty', err.message)

    err = fails('within(com.shop..*) within(a.B)')
    assert.equal(21, err.s)

    err = fails('execution(* a.B.c(String) throws)')
    assert.truthy(err.message:find('throws', 1, true))
  end)

  it('reads every designator with its operators', function()
    local node = parser.parse('!within(com.a..*) || (bean(*Service) and args(Long, ..) && @annotation(audited))')
    assert.equal('or', node.k)
    assert.equal('not', node.l.k)
    assert.equal('and', node.r.k)

    local kinds = {}
    parser.walk(node, function(n)
      if n.k == 'des' then
        table.insert(kinds, n.name)
      end
    end)
    assert.same({ 'within', 'bean', 'args', '@annotation' }, kinds)

    local expressions = {
      'this(a.B)',
      'target(a.B+)',
      '@within(x.Y)',
      '@target(x.Y)',
      '@args(x.Y, ..)',
      'not within(a.B) or within(c.D)',
    }

    for _, text in ipairs(expressions) do
      assert.truthy(parser.parse(text), text)
    end
  end)

  it('splits an execution pattern into its parts', function()
    local node = parser.parse(
      'execution(public !static java.util.List<String> com.shop..*Service+.find*(String, ..)'
        .. ' throws java.io.IOException)'
    )
    assert.same({ { name = 'public', negated = false }, { name = 'static', negated = true } }, node.mods)
    assert.equal('java.util.List<String>', node.ret.text)
    assert.equal('com.shop..*Service+', node.decl.text)
    assert.is_true(node.decl.subtypes)
    assert.equal('find*', node.method.text)
    assert.equal(2, #node.params)
    assert.is_true(node.params[2].dots)
    assert.equal('java.io.IOException', node.throws[1].text)

    local short = parser.parse('execution(* *(..))')
    assert.is_nil(short.decl)

    local ref = parser.parse('Pointcuts.orders(id)')
    assert.equal('ref', ref.k)
    assert.same({ 'id' }, ref.args)
  end)

  it('matches the AspectJ wildcards', function()
    local function accepts(p, name)
      return pattern.accepts(pattern.compile(p), name)
    end

    assert.is_true(accepts('com.shop.*', 'com.shop.Order'))
    assert.is_false(accepts('com.shop.*', 'com.shop.api.Order'))
    assert.is_true(accepts('com.shop..*', 'com.shop.api.v1.Order'))
    assert.is_true(accepts('com.shop..*', 'com.shop.Order'))
    assert.is_true(accepts('com..*Service', 'com.shop.OrderService'))
    assert.is_false(accepts('com..*Service', 'com.shop.OrderServiceImpl'))
    assert.is_true(accepts('*', 'anything.At.All'))
  end)
end)
