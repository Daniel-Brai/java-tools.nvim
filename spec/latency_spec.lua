local idx = require('java-tools.java.index')
local scanner = require('java-tools.java.scanner')
local server = require('java-tools.core.server')
local shape = require('java-tools.java.index.shape')
local watch = require('java-tools.core.watch')
local fixture = require('spec.support.fixture')

---Writes a Spring Boot project and returns its root and a path helper.
---@param files table<string, string>
local function project(files)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  vim.fn.writefile({ '<project><artifactId>spring-boot-starter-web</artifactId></project>' }, root .. '/pom.xml')

  local function at(name)
    return root .. '/src/main/java/com/shop/' .. name
  end

  for name, text in pairs(files) do
    vim.fn.mkdir(vim.fs.dirname(at(name)), 'p')
    vim.fn.writefile(vim.split(text, '\n'), at(name))
  end

  idx.wait(root, 10000)

  return root, at
end

---Opens a file in a buffer and returns it.
local function open(path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = 'java'

  return buf
end

local SERVICE = fixture.text('latency/Greeter.java')

describe('an edit inside a method body', function()
  local root, at, buf, path

  before_each(function()
    root, at = project { ['Greeter.java'] = SERVICE }
    path = vim.fs.normalize(at('Greeter.java'))
    buf = open(path)
    idx.update(path)
  end)

  it('keeps the model and the bean graph, and moves the positions in them', function()
    local graph = require('java-tools.tools.spring.beans.graph')
    local state = idx.get(root)
    local model = idx.model(root)
    local g = graph.of(model)
    local file = state.files[path].file
    local generation, revision = state.generation, state.revision
    local bean_row = vim.tbl_filter(function(b)
      return b.name == 'other'
    end, model.beans)[1].row

    vim.api.nvim_buf_set_lines(buf, 9, 9, false, { '        int first = 1;', '        int second = 2;' })
    idx.update(path)

    assert.equals(generation, state.generation)
    assert.is_true(state.revision > revision)
    assert.equals(model, idx.model(root))
    assert.equals(g, graph.of(idx.model(root)))
    assert.equals(file, state.files[path].file)

    local other = vim.tbl_filter(function(b)
      return b.name == 'other'
    end, model.beans)[1]
    local in_graph = vim.tbl_filter(function(b)
      return b.name == 'other'
    end, g.beans)[1]

    assert.equals(bean_row + 2, other.row)
    assert.equals(bean_row + 2, in_graph.row)
    local scanned = scanner.scan(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n'))

    assert.equals(scanned.types[1].methods[2].row, other.row)
  end)

  it('does not announce a change nobody needs to hear about', function()
    vim.wait(100)

    local heard = 0
    local id = vim.api.nvim_create_autocmd('User', {
      pattern = 'JavaToolsIndex',
      callback = function()
        heard = heard + 1
      end,
    })

    vim.api.nvim_buf_set_lines(buf, 9, 9, false, { '        // a note on the next line' })
    idx.update(path)
    vim.wait(50)

    assert.equals(0, heard)

    vim.api.nvim_buf_set_lines(buf, 7, 7, false, { '    private int more;' })
    idx.update(path)
    vim.wait(200, function()
      return heard > 0
    end)

    assert.equals(1, heard)
    vim.api.nvim_del_autocmd(id)
  end)

  it('still counts as a change when a declaration changes', function()
    local state = idx.get(root)
    local generation = state.generation

    vim.api.nvim_buf_set_lines(buf, 7, 7, false, { '    private int more;' })
    idx.update(path)

    assert.equals(generation + 1, state.generation)
    assert.is_nil(state.model)
  end)

  it('counts a changed returned view name, which the model reads from the body', function()
    local state = idx.get(root)
    local generation = state.generation

    vim.api.nvim_buf_set_text(buf, 9, 15, 9, 19, { '"bye"' })
    idx.update(path)

    assert.equals(generation + 1, state.generation)
  end)
end)

describe('the shape of a scanned file', function()
  it('ignores positions and nothing else', function()
    local printer = scanner.scan('class Printer { void print() { return; } }')
    local moved = scanner.scan(fixture.text('latency/PrinterMoved.java'))
    local renamed = scanner.scan('class Printer { void render() { return; } }')

    assert.is_true(shape.same(printer, moved))
    assert.is_false(shape.same(printer, renamed))
  end)

  it('moves the positions of the older scan onto the newer one in place', function()
    local old = scanner.scan('class Printer { void print() {} }')
    local method = old.types[1].methods[1]
    shape.move(old, scanner.scan(fixture.text('latency/PrinterShifted.java')))

    assert.equals(method, old.types[1].methods[1])
    assert.equals(2, method.row)
  end)
end)

describe('the analysis shared by the providers', function()
  local buf

  before_each(function()
    local _, at = project { ['Greeter.java'] = SERVICE }
    buf = open(at('Greeter.java'))
  end)

  it('gives the tokens, line starts and scan a fresh read would give', function()
    local ctx = server.ctx(vim.uri_from_bufnr(buf))

    assert.same(scanner.tokenize(ctx.text), ctx.tokens)
    assert.same(scanner.line_starts(ctx.text), ctx.starts)
    assert.is_true(shape.same(scanner.scan(ctx.text), ctx.scan))
  end)

  it('reads a text once, however many providers ask', function()
    local first = server.ctx(vim.uri_from_bufnr(buf))
    local second = server.ctx(vim.uri_from_bufnr(buf))

    assert.equals(first.tokens, second.tokens)
    assert.equals(first.scan, second.scan)

    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { '// edit' })

    assert.are_not.equals(first.tokens, server.ctx(vim.uri_from_bufnr(buf)).tokens)
  end)

  it('finds the same queries as a fresh read of the text', function()
    local queries = require('java-tools.tools.jpa.queries')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, fixture.lines('latency/RoleRepository.java'))

    local shared = queries.of_buffer(buf)
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')

    assert.same(queries.find(text), shared)
    assert.equals('select r from Role r', shared[1].text)
  end)

  it('forgets a buffer when it is wiped out', function()
    local ctx = server.ctx(vim.uri_from_bufnr(buf))
    local cache = server.track {}
    cache[buf] = true
    assert.is_not_nil(ctx.tokens)

    vim.cmd.enew()
    vim.api.nvim_buf_delete(buf, { force = true })

    assert.is_nil(cache[buf])
  end)
end)

describe('the Run and Debug lenses', function()
  local lens = require('java-tools.tools.run.play.lens')
  local play = require('spec.support.play')
  local util = require('java-tools.core.util')
  local restores, reads

  before_each(function()
    local tokenize, scan, file_text = scanner.tokenize, scanner.scan, util.file_text

    reads = 0
    restores = {
      require('spec.support.stub').stub(scanner, {
        tokenize = function(...)
          reads = reads + 1

          return tokenize(...)
        end,
        scan = function(...)
          reads = reads + 1

          return scan(...)
        end,
      }),
      require('spec.support.stub').stub(util, {
        file_text = function(...)
          reads = reads + 1

          return file_text(...)
        end,
      }),
    }
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('read nothing of a file that has no main in it', function()
    local ctx = play.open('none/Helper.java', { java = '21' })
    ctx.text = ctx.text:gsub('main', 'mean')
    reads = 0

    assert.same({}, lens.code_lens(ctx))
    assert.equal(0, reads)
  end)

  it('use the scan the other providers share, and read no file', function()
    local ctx = play.open('classic/Inventory.java', { java = '17' })
    local _ = ctx.scan
    reads = 0

    assert.equal(2, #lens.code_lens(ctx))
    assert.equal(2, #lens.code_lens(ctx))
    assert.equal(0, reads)
  end)

  it('find the main of a compact file in the shared tokens, and read no file', function()
    local ctx = play.open('compact/Hello.java')
    local _ = ctx.scan
    local _ = ctx.tokens
    reads = 0

    assert.equal(2, #lens.code_lens(ctx))
    assert.equal(0, reads)
  end)
end)

describe('the cursor in a string', function()
  local lsputil = require('java-tools.java.lsputil')

  it('is only possible after an unclosed quote, or anywhere in a text block', function()
    assert.is_true(lsputil.maybe_in_string { before = '  @Query("select e', text = 'x' })
    assert.is_false(lsputil.maybe_in_string { before = '  @Query("select e") String f', text = 'x' })
    local closed = [[  char quote = '"'; String text = "a\"b"; int x]]

    assert.is_false(lsputil.maybe_in_string { before = closed, text = 'x' })
    assert.is_true(lsputil.maybe_in_string { before = [[  String text = "a\"b]], text = 'x' })
    assert.is_true(lsputil.maybe_in_string {
      before = '        select e from',
      text = fixture.text('latency/TextBlockQuery.java'),
    })
  end)
end)

describe('what is read from files that rarely change', function()
  it('is checked again only when something could have changed it', function()
    local root = vim.fn.tempname()
    local migration = root .. '/src/main/resources/db/migration'

    vim.fn.mkdir(migration, 'p')
    vim.fn.writefile({ '<project><artifactId>spring-boot-starter-data-jpa</artifactId></project>' }, root .. '/pom.xml')
    vim.fn.writefile({ 'create table alpha (id bigint primary key);' }, migration .. '/V1__a.sql')

    local schema = require('java-tools.tools.flyway.schema')
    assert.is_not_nil(schema.get(root).tables.alpha)

    vim.fn.writefile({ 'create table beta (id bigint primary key);' }, migration .. '/V2__b.sql')
    assert.is_nil(schema.get(root).tables.beta)

    watch.invalidate()
    assert.is_not_nil(schema.get(root).tables.beta)
  end)

  it('notices a migration that is saved', function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. '/src/main/resources/db/migration', 'p')
    vim.fn.writefile({ '<project><artifactId>spring-boot-starter-data-jpa</artifactId></project>' }, root .. '/pom.xml')

    local schema = require('java-tools.tools.flyway.schema')
    schema.get(root)

    local file = root .. '/src/main/resources/db/migration/V1__a.sql'
    vim.cmd.edit(vim.fn.fnameescape(file))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'create table gamma (id bigint primary key);' })
    vim.cmd.write()

    assert.is_not_nil(schema.get(root).tables.gamma)
  end)
end)

describe('SQL completion in a migration', function()
  ---Table names offered after `from` in the second migration of a project.
  local function tables_offered(root)
    local second = root .. '/src/main/resources/db/migration/V2__b.sql'
    vim.cmd.edit(vim.fn.fnameescape(second))
    vim.bo.filetype = 'sql'

    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'select * from ' })

    local ctx = require('java-tools.core.server.context').of(vim.uri_from_bufnr(buf), { line = 0, character = 14 })
    local labels = {}

    for _, item in ipairs(require('java-tools.tools.flyway.provider').completion(ctx) or {}) do
      labels[item.label] = true
    end

    return labels
  end

  it('sees the migrations before it, and notices one of them saved', function()
    local root = vim.fn.tempname()
    local migration = root .. '/src/main/resources/db/migration'

    vim.fn.mkdir(migration, 'p')
    vim.fn.writefile({ '<project><artifactId>spring-boot-starter-data-jpa</artifactId></project>' }, root .. '/pom.xml')
    vim.fn.writefile({ 'create table alpha (id bigint primary key);' }, migration .. '/V1__a.sql')
    vim.fn.writefile({ 'select 1;' }, migration .. '/V2__b.sql')

    assert.is_true(tables_offered(root).alpha)

    vim.cmd.edit(vim.fn.fnameescape(migration .. '/V1__a.sql'))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'create table beta (id bigint primary key);' })
    vim.cmd.write()

    local offered = tables_offered(root)
    assert.is_true(offered.beta)
    assert.is_nil(offered.alpha)
  end)
end)

describe('the index without polling', function()
  it('picks up files added and deleted outside Neovim when told to refresh', function()
    local root, at = project { ['Greeter.java'] = SERVICE }
    local state = idx.get(root)

    vim.fn.writefile(fixture.lines('latency/Invoice.java'), at('Invoice.java'))
    idx.refresh_all()
    vim.wait(2000, function()
      return state.files[vim.fs.normalize(at('Invoice.java'))] ~= nil
    end, 5)

    assert.is_not_nil(state.files[vim.fs.normalize(at('Invoice.java'))])

    local generation = state.generation
    vim.fn.delete(at('Invoice.java'))
    idx.refresh_all()
    vim.wait(2000, function()
      return state.files[vim.fs.normalize(at('Invoice.java'))] == nil and not state.building
    end, 5)

    assert.is_nil(state.files[vim.fs.normalize(at('Invoice.java'))])
    assert.is_true(state.generation > generation)
  end)
end)

describe('commands that do not block', function()
  it('call back with the output, or the error', function()
    local exec = require('java-tools.core.exec')
    local out, err, done

    exec.run({ 'sh', '-c', 'echo hi' }, nil, function(o, e)
      out, err, done = o, e, true
    end)
    vim.wait(2000, function()
      return done
    end, 5)

    assert.equals('hi\n', out)
    assert.is_nil(err)

    done = false
    exec.run({ 'java-tools-no-such-command' }, nil, function(o, e)
      out, err, done = o, e, true
    end)
    vim.wait(2000, function()
      return done
    end, 5)

    assert.is_nil(out)
    assert.is_truthy(err)
  end)
end)

describe('parsers on hostile input', function()
  it('stop a pile of annotations in the scanner without overflowing', function()
    local ok, file = pcall(scanner.scan, ('@Marker('):rep(12500) .. 'class Subject {}')

    assert.is_true(ok)
    assert.is_table(file)
    assert.is_true(pcall(scanner.scan, '@Marker(' .. ('{'):rep(12500)))
  end)

  it('still reads a normal nested annotation', function()
    local file = scanner.scan(fixture.text('latency/NestedAnnotation.java'))

    assert.equals('annotation', file.types[1].annotations[1].args.first.kind)
  end)

  it('give a SpEL error for a pile of parentheses and for a pile of operators', function()
    local parser = require('java-tools.tools.spring.spel.parser')

    assert.equals('Expression is nested too deeply', parser.parse(('('):rep(5000)).errors[1].message)
    assert.equals('Expression is nested too deeply', parser.parse(('!'):rep(5000) .. 'a').errors[1].message)
  end)

  it('cap the SpEL errors and skip an expression that is far too long', function()
    local parser = require('java-tools.tools.spring.spel.parser')

    assert.equals(50, #parser.parse(('@ '):rep(4500)).errors)

    local started = vim.uv.hrtime()
    local skipped = parser.parse(('@'):rep(50000))

    assert.same({}, skipped.errors)
    assert.is_true((vim.uv.hrtime() - started) / 1e6 < 500)
  end)

  it('give a pointcut error for a pile of negations and for a very long pointcut', function()
    local pointcut = require('java-tools.tools.spring.aop.pointcut.parser')
    local node, err = pointcut.parse(('!'):rep(5000) .. 'within(a.B)')

    assert.is_nil(node)
    assert.equals('The pointcut is nested too deeply', err.message)
    assert.equals('The pointcut is too long to check', select(2, pointcut.parse(('!'):rep(50000))).message)
    assert.is_not_nil(pointcut.parse('!within(a.B) && (execution(* a..*(..)) || bean(x))'))
  end)

  it('read a deeply indented changelog quickly and report that it is too deep', function()
    local yaml = require('java-tools.tools.liquibase.yaml')
    local lines = {}

    for i = 0, 1999 do
      lines[#lines + 1] = (' '):rep(i * 2) .. 'k' .. i .. ':'
    end

    local started = vim.uv.hrtime()
    local value, _, err = yaml.parse(table.concat(lines, '\n'))

    assert.is_nil(value)
    assert.equals('nested too deeply', err)
    assert.is_true((vim.uv.hrtime() - started) / 1e6 < 2000)
    assert.is_table((yaml.parse(fixture.text('latency/nested.yaml'))))
  end)
end)

describe('the logging checks', function()
  local check = require('java-tools.tools.logging.check')
  local analysis = require('java-tools.tools.concurrency.analysis')

  ---A class with a few hundred methods that log, from the two fixtures.
  ---@param methods integer
  ---@return string
  local function logging_class(methods)
    local parts = { fixture.raw('latency/LoggingHead.java') }
    local method = fixture.raw('latency/LoggingMethod.java')

    for i = 1, methods do
      parts[#parts + 1] = method:gsub('@N@', tostring(i))
    end

    return table.concat(parts) .. '}'
  end

  it('read no tokens of a buffer that has nothing to do with logging', function()
    local _, at = project { ['Greeter.java'] = SERVICE }
    local buf = open(at('Greeter.java'))
    local ctx = server.ctx(vim.uri_from_bufnr(buf))

    assert.same({}, check.diagnostics(ctx))
    assert.is_nil(rawget(ctx, 'tokens'))
    assert.is_nil(rawget(ctx, 'scan'))
  end)

  it('use the tokens and the scan the other providers share', function()
    local _, at = project { ['Big.java'] = logging_class(3) }
    local buf = open(at('Big.java'))
    local ctx = server.ctx(vim.uri_from_bufnr(buf))

    assert.is_true(#check.diagnostics(ctx) > 0)
    assert.equals(ctx.tokens, require('java-tools.java.analysis').of(buf).tokens)
    assert.equals(ctx.scan, require('java-tools.java.analysis').of(buf).scan)
  end)

  it('answer again for the same text without reading it again', function()
    local _, at = project { ['Big.java'] = logging_class(3) }
    local buf = open(at('Big.java'))
    local new, reads = analysis.new, 0

    analysis.new = function(...)
      reads = reads + 1

      return new(...)
    end

    local first = check.diagnostics(server.ctx(vim.uri_from_bufnr(buf)))
    local again = check.diagnostics(server.ctx(vim.uri_from_bufnr(buf)))

    analysis.new = new

    assert.equals(1, reads)
    assert.same(first, again)
  end)

  it('read a file of two thousand lines inside the budget of a keystroke', function()
    local _, at = project { ['Big.java'] = logging_class(300) }
    local buf = open(at('Big.java'))
    local best = math.huge

    -- The best of three texts, so a busy machine does not fail what is fast.
    for round = 1, 3 do
      vim.api.nvim_buf_set_lines(buf, 0, 0, false, { '// ' .. round })

      local ctx = server.ctx(vim.uri_from_bufnr(buf))
      local start = vim.uv.hrtime()
      local found = check.diagnostics(ctx)

      best = math.min(best, (vim.uv.hrtime() - start) / 1e6)
      assert.equals(900, #found)
    end

    assert.is_true(best < 150, ('took %d ms'):format(best))
  end)
end)
