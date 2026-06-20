local engine = require('java-tools.tools.ssr.engine')

---Every match of `template` in `code`, with the text of each variable.
local function find(template, code, constraints)
  local ctx = engine.context(code)
  local pat = engine.parse(template, constraints)
  local out = {}

  for _, m in ipairs(engine.find_all(ctx, pat)) do
    local binds = {}

    for name, b in pairs(m.binds) do
      binds[name] = engine.span_text(ctx, b.s, b.e)
    end

    out[#out + 1] = { text = engine.span_text(ctx, m.s, m.e), binds = binds }
  end

  return out
end

---`code` with every match of `template` replaced.
local function replace(template, repl, code, constraints)
  local ctx = engine.context(code)
  local edits = {}

  for _, m in ipairs(engine.find_all(ctx, engine.parse(template, constraints))) do
    edits[#edits + 1] = { s = ctx.toks[m.s].s, e = ctx.toks[m.e].e, text = engine.render(repl, ctx, m) }
  end

  return engine.apply(code, edits)
end

describe('ssr templates', function()
  it('turns down an empty template', function()
    assert.has_error(function()
      engine.parse('  /* nothing */ ')
    end)
  end)

  it('turns down a bad regex constraint', function()
    assert.has_error(function()
      engine.parse('$x$', { x = { regex = '\\(' } })
    end)
  end)
end)

describe('ssr matching', function()
  it('finds nothing when the code has no match', function()
    assert.same({}, find('$x$.equals("")', 'class A { boolean f(String s) { return s.isEmpty(); } }'))
  end)

  it('survives code that does not compile', function()
    local found = find('$x$.equals("")', 'void f( { if (a.equals("") ) ) } }')
    assert.equal(1, #found)
    assert.equal('a', found[1].binds.x)
  end)

  it('needs the same code for a repeated variable', function()
    local found = find('$a$ = $a$ + 1;', 'x = x + 1; y = z + 1;')
    assert.equal(1, #found)
    assert.equal('x', found[1].binds.a)
  end)

  it('takes one argument when the variable is not a list', function()
    local found = find('foo($x$)', 'foo(a, b); foo(c);')
    assert.equal(1, #found)
    assert.equal('c', found[1].binds.x)
  end)

  it('applies regex and not constraints', function()
    local code = 'System.out.println(a); System.err.println(b); System.out.print(c);'
    local found = find('System.$s$.$m$($a*$);', code, { s = { regex = '^out$' }, m = { ['not'] = '^print$' } })
    assert.equal(1, #found)
    assert.equal('a', found[1].binds.a)
  end)

  it('ignores spacing, line breaks and comments', function()
    local found = find('$x$.equals("")', 'if (name /* c */ .\n  equals( "" )) {}')
    assert.equal(1, #found)
    assert.equal('name', found[1].binds.x)
  end)

  it('matches a whole member chain', function()
    local found = find('$x$.equals("")', 'boolean b = user.getName().trim().equals("");')
    assert.equal('user.getName().trim()', found[1].binds.x)
  end)

  it('keeps an expression inside its operator', function()
    local found = find('$a$ == $s$', 'if (ok && name == "x" || y) {}', { s = { regex = '^".*"$' } })
    assert.equal('name', found[1].binds.a)
    assert.equal('"x"', found[1].binds.s)
  end)

  it('reads >= as a comparison', function()
    local found = find('if ($c$) $s$;', 'if (a >= b) run();')
    assert.equal('a >= b', found[1].binds.c)
  end)

  it('matches generic types with commas', function()
    local found = find('new $T:type$()', 'var m = new HashMap<String, List<Integer>>();')
    assert.equal('HashMap<String, List<Integer>>', found[1].binds.T)

    found = find('new ArrayList<$T$>()', 'List<Job> a = new ArrayList<Job>(); List<X> b = new ArrayList<>();')
    assert.equal(1, #found)
    assert.equal('Job', found[1].binds.T)
  end)

  it('matches argument lists of any length', function()
    local found = find('System.out.println($args*$);', 'System.out.println(); System.out.println(a, f(b, c));')
    assert.equal('', found[1].binds.args)
    assert.equal('a, f(b, c)', found[2].binds.args)
  end)

  it('matches statements in blocks', function()
    local code = [[
      try { a(); if (x) { b(); } else { c(); } } catch (IOException e) { }
      try { d(); } catch (Exception e) { log(e); }
    ]]
    local found = find('try { $body$ } catch ($E$ $e:ident$) { }', code)
    assert.equal(1, #found)
    assert.equal('IOException', found[1].binds.E)
    assert.truthy(found[1].binds.body:find('else { c(); }', 1, true))
  end)

  it('stops statements at the end of the block', function()
    local found = find('{ $a:stmts$ return $x$; }', 'void f() { int y = 1; y++; return y; }')
    assert.equal('int y = 1; y++;', found[1].binds.a)
    assert.equal('y', found[1].binds.x)
  end)

  it('matches modifiers and field declarations', function()
    local code = '@Autowired private UserService users;\n@Autowired Repo<Job, Long> repo;\n@Autowired void set(X x) {}'
    local found = find('@Autowired $m:mods$ $T:type$ $f:ident$;', code)
    assert.equal(2, #found)
    assert.equal('private', found[1].binds.m)
    assert.equal('Repo<Job, Long>', found[2].binds.T)
    assert.equal('repo', found[2].binds.f)
  end)
end)

describe('ssr replace', function()
  it('leaves code without matches alone', function()
    local code = 'class A { void f() { g(); } }'
    assert.equal(code, replace('old();', 'new();', code))
  end)

  it('rewrites matches and keeps the rest', function()
    local out = replace('$x$.equals("")', '$x$.isEmpty()', 'if (a.equals("") || b.c().equals("")) {}')
    assert.equal('if (a.isEmpty() || b.c().isEmpty()) {}', out)
  end)

  it('indents later lines like the match', function()
    local code = 'class A {\n    void f() {\n        old();\n    }\n}'
    local out = replace('old();', 'one();\ntwo();', code)
    assert.equal('class A {\n    void f() {\n        one();\n        two();\n    }\n}', out)
  end)

  it('drops inline kinds from the replacement', function()
    local out =
      replace('@Autowired $m:mods$ $T:type$ $f:ident$;', 'private final $T:type$ $f$;', '@Autowired private Foo foo;')
    assert.equal('private final Foo foo;', out)
  end)
end)

describe('ssr catalog', function()
  local catalog = require('java-tools.tools.ssr.catalog')

  it('does not add an import twice', function()
    local text = 'package a;\n\nimport lombok.RequiredArgsConstructor;\n\nclass A {}'
    assert.equal(text, catalog.add_import(text, 'import lombok.RequiredArgsConstructor;'))
  end)

  it('adds an import after the package when there are none', function()
    assert.equal('package a;\n\nimport x.Y;\nclass A {}', catalog.add_import('package a;\nclass A {}', 'import x.Y;'))
  end)

  it('adds an import in sorted order', function()
    local text = 'package a;\n\nimport java.util.List;\nimport org.x.Y;\n\nclass A {}'
    local out = catalog.add_import(text, 'import lombok.RequiredArgsConstructor;')
    assert.equal(
      'package a;\n\nimport java.util.List;\nimport lombok.RequiredArgsConstructor;\nimport org.x.Y;\n\nclass A {}',
      out
    )
  end)

  it('keeps imports the code still uses', function()
    local text =
      'import static org.junit.Assert.assertEquals;\nimport static org.junit.Assert.assertTrue;\nclass T { void t() { assertTrue(x); } }'
    local out = catalog.drop_unused_imports(text, { 'org.junit.Assert.assertEquals', 'org.junit.Assert.assertTrue' })
    assert.falsy(out:find('assertEquals', 1, true))
    assert.truthy(out:find('import static org.junit.Assert.assertTrue;', 1, true))
  end)

  it('annotates a class once', function()
    local text = 'package a;\n\n@Service\npublic class A {\n}'
    local out = catalog.annotate_class(text, '@RequiredArgsConstructor', 'A')
    assert.equal('package a;\n\n@Service\n@RequiredArgsConstructor\npublic class A {\n}', out)
    assert.equal(out, catalog.annotate_class(out, '@RequiredArgsConstructor', 'A'))
  end)

  it('turns field injection into constructor injection without Lombok', function()
    local entry = catalog.get('field-injection')
    local text =
      'package a;\n\nimport org.springframework.beans.factory.annotation.Autowired;\n\npublic class A {\n    @Autowired\n    private Repo repo;\n}\n'
    local out = entry.post(replace(entry.rules[1].search, entry.rules[1].replace, text), { lombok = false })

    assert.falsy(out:find('Autowired', 1, true))
    assert.truthy(out:find('private final Repo repo;', 1, true))
    assert.truthy(out:find('public A(Repo repo) {\n        this.repo = repo;\n    }', 1, true))
  end)
end)

describe('ssr type checks', function()
  local types = require('java-tools.tools.ssr.run.types')

  local function hover(code)
    return { contents = { kind = 'markdown', value = '```java\n' .. code .. '\n```\n\ndocs' } }
  end

  it('finds no type in an empty hover', function()
    assert.is_nil(types.type_from_hover(nil))
    assert.is_nil(types.type_from_hover {})
  end)

  it('reads the type of variables, fields and method results', function()
    assert.equal('Optional<Company>', types.type_from_hover(hover('Optional<Company> company')))
    assert.equal('Optional<Company>', types.type_from_hover(hover('Optional<Company> com.x.Repo.findById(Long id)')))
    assert.equal('String', types.type_from_hover(hover('private final String name')))
    assert.equal('Map<String, List<Integer>>', types.type_from_hover(hover('Map<String, List<Integer>> counts')))
  end)
end)

describe('ssr template buffer', function()
  local editor = require('java-tools.tools.ssr.editor')

  it('turns down a template without a search', function()
    local tpl, err = editor.parse { 'search:', 'replace:', '  x();' }
    assert.is_nil(tpl)
    assert.truthy(err)
  end)

  it('treats an empty replace as search only', function()
    local back = assert(editor.parse { 'search:', '  a.b();', 'replace:', 'constraints:', 'scope: file' })
    assert.is_nil(back.replace)
  end)

  it('reads back what it wrote', function()
    local tpl = {
      search = 'foo($x$);\nbar();',
      replace = 'baz($x$);',
      constraints = { x = { regex = '^a', count = { 0, 2 }, type = 'String' } },
      scope = 'module',
    }
    local back = assert(editor.parse(editor.lines(tpl)))
    assert.equal(tpl.search, back.search)
    assert.equal(tpl.replace, back.replace)
    assert.same(tpl.constraints.x, back.constraints.x)
    assert.equal('module', back.scope)
  end)
end)
