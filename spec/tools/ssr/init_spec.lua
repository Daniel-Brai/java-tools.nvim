local engine = require('java-tools.tools.ssr.engine')
local fixture = require('spec.support.fixture')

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
    assert.same({}, find('$x$.equals("")', 'boolean blank = name.isEmpty();'))
  end)

  it('survives code that does not compile', function()
    local found = find('$x$.equals("")', 'void check( { if (name.equals("") ) ) } }')
    assert.equal(1, #found)
    assert.equal('name', found[1].binds.x)
  end)

  it('needs the same code for a repeated variable', function()
    local found = find('$a$ = $a$ + 1;', 'total = total + 1; count = other + 1;')
    assert.equal(1, #found)
    assert.equal('total', found[1].binds.a)
  end)

  it('takes one argument when the variable is not a list', function()
    local found = find('register($x$)', 'register(first, second); register(third);')
    assert.equal(1, #found)
    assert.equal('third', found[1].binds.x)
  end)

  it('applies regex and not constraints', function()
    local code = 'System.out.println(header); System.err.println(error); System.out.print(footer);'
    local found = find('System.$s$.$m$($a*$);', code, { s = { regex = '^out$' }, m = { ['not'] = '^print$' } })
    assert.equal(1, #found)
    assert.equal('header', found[1].binds.a)
  end)

  it('ignores spacing, line breaks and comments', function()
    local found = find('$x$.equals("")', fixture.text('ssr/matching/SpacedEquals.java'))
    assert.equal(1, #found)
    assert.equal('name', found[1].binds.x)
  end)

  it('matches a whole member chain', function()
    local found = find('$x$.equals("")', 'boolean blank = user.getName().trim().equals("");')
    assert.equal('user.getName().trim()', found[1].binds.x)
  end)

  it('takes the whole expression for a variable that ends the template', function()
    local found = find('ok = $x$', 'ok = base + extra(1);')
    assert.equal('base + extra(1)', found[1].binds.x)
  end)

  it('keeps an expression inside its operator', function()
    local found = find('$a$ == $s$', 'if (valid && name == "x" || admin) {}', { s = { regex = '^".*"$' } })
    assert.equal('name', found[1].binds.a)
    assert.equal('"x"', found[1].binds.s)
  end)

  it('reads >= as a comparison', function()
    local found = find('if ($c$) $s$;', 'if (age >= limit) run();')
    assert.equal('age >= limit', found[1].binds.c)
  end)

  it('matches generic types with commas', function()
    local found = find('new $T:type$()', 'var scores = new HashMap<String, List<Integer>>();')
    assert.equal('HashMap<String, List<Integer>>', found[1].binds.T)

    found = find('new ArrayList<$T$>()', 'List<Job> jobs = new ArrayList<Job>(); List<Task> tasks = new ArrayList<>();')
    assert.equal(1, #found)
    assert.equal('Job', found[1].binds.T)
  end)

  it('matches argument lists of any length', function()
    local code = 'System.out.println(); System.out.println(total, format(price, tax));'
    local found = find('System.out.println($args*$);', code)
    assert.equal('', found[1].binds.args)
    assert.equal('total, format(price, tax)', found[2].binds.args)
  end)

  it('matches statements in blocks', function()
    local code = fixture.text('ssr/matching/TryCatchBlocks.java')
    local found = find('try { $body$ } catch ($E$ $e:ident$) { }', code)
    assert.equal(1, #found)
    assert.equal('IOException', found[1].binds.E)
    assert.equal(fixture.text('ssr/matching/TryCatchBlocks.body.expected'), found[1].binds.body)
  end)

  it('stops statements at the end of the block', function()
    local found = find('{ $a:stmts$ return $x$; }', 'void total() { int sum = 1; sum++; return sum; }')
    assert.equal('int sum = 1; sum++;', found[1].binds.a)
    assert.equal('sum', found[1].binds.x)
  end)

  it('matches modifiers and field declarations', function()
    local code = fixture.text('ssr/matching/Injected.java')
    local found = find('@Autowired $m:mods$ $T:type$ $f:ident$;', code)
    assert.equal(2, #found)
    assert.equal('private', found[1].binds.m)
    assert.equal('Repo<Job, Long>', found[2].binds.T)
    assert.equal('repo', found[2].binds.f)
  end)
end)

describe('ssr replace', function()
  it('leaves code without matches alone', function()
    local code = 'class OrderService { void place() { audit(); } }'
    assert.equal(code, replace('legacyAudit();', 'audit.log();', code))
  end)

  it('rewrites matches and keeps the rest', function()
    local out = replace('$x$.equals("")', '$x$.isEmpty()', 'if (name.equals("") || user.title().equals("")) {}')
    assert.equal('if (name.isEmpty() || user.title().isEmpty()) {}', out)
  end)

  it('indents later lines like the match', function()
    local code = fixture.text('ssr/replace/IndentedCall.java')
    local out = replace('legacyAudit();', fixture.text('ssr/replace/audit.template'), code)
    assert.equal(fixture.text('ssr/replace/IndentedCall.expected'), out)
  end)

  it('drops inline kinds from the replacement', function()
    local search = '@Autowired $m:mods$ $T:type$ $f:ident$;'
    local out = replace(search, 'private final $T:type$ $f$;', '@Autowired private Clock clock;')
    assert.equal('private final Clock clock;', out)
  end)
end)

describe('ssr catalog', function()
  local catalog = require('java-tools.tools.ssr.catalog')

  it('annotates a class once', function()
    local text = fixture.text('ssr/catalog/AnnotatedService.java')
    local out = catalog.annotate_class(text, '@RequiredArgsConstructor', 'OrderService')
    assert.equal(fixture.text('ssr/catalog/AnnotatedService.expected'), out)
    assert.equal(out, catalog.annotate_class(out, '@RequiredArgsConstructor', 'OrderService'))
  end)

  it('turns field injection into constructor injection without Lombok', function()
    local entry = catalog.get('field-injection')
    local text = fixture.raw('ssr/catalog/FieldInjection.java')
    local out = entry.post(replace(entry.rules[1].search, entry.rules[1].replace, text), { lombok = false })

    assert.equal(fixture.raw('ssr/catalog/FieldInjection.expected'), out)
  end)
end)

describe('ssr type checks', function()
  local types = require('java-tools.tools.ssr.run.types')

  local function hover(code)
    local value = fixture.text('ssr/templates/hover.md'):gsub('@CODE@', function()
      return code
    end)

    return { contents = { kind = 'markdown', value = value } }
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

describe('ssr type hovers from jdtls', function()
  local types = require('java-tools.tools.ssr.run.types')

  local function type_of(code)
    local hover = { contents = { { language = 'java', value = code }, 'Source: *[types](file:///x/Samples.java#14)*' } }

    return types.type_from_hover(hover)
  end

  it('reads a local or a parameter with the method that owns it', function()
    assert.equal('Optional<String>', type_of('Optional<String> nickLocal - com.example.types.Samples.locals()'))
    assert.equal('byte[]', type_of('byte[] dataParam - com.example.types.Samples.parameters(Optional<String>, byte[])'))
    assert.equal('boolean', type_of('boolean readyLocal - com.example.types.Samples.locals()'))
    assert.equal('File', type_of('File fileParam - com.example.types.Samples.parameters(Optional<String>, File)'))
  end)

  it('reads a field and the result of a method', function()
    assert.equal('ConcurrentHashMap<String, Integer>', type_of('ConcurrentHashMap<String, Integer> hitsField'))
    assert.equal('Map<String, Integer>', type_of('Map<String, Integer> com.example.types.Samples.counts()'))
    assert.equal('Set<String>', type_of('Set<String> java.util.Map.keySet()'))
  end)
end)

describe('ssr template buffer', function()
  local editor = require('java-tools.tools.ssr.editor')

  it('turns down a template without a search', function()
    local tpl, err = editor.parse(fixture.lines('ssr/templates/no-search.template'))
    assert.is_nil(tpl)
    assert.truthy(err)
  end)

  it('treats an empty replace as search only', function()
    local back = assert(editor.parse(fixture.lines('ssr/templates/empty-replace.template')))
    assert.is_nil(back.replace)
  end)

  it('reads back what it wrote', function()
    local tpl = {
      search = fixture.text('ssr/templates/two-calls.template'),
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
