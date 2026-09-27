local support = require('spec.support.aop')

local case, ctx_of, project = support.case, support.ctx_of, support.project
local fixture = require('spec.support.fixture')

describe('aop code actions', function()
  it('turns the fixes into edits of the buffer', function()
    local _, at = project(case('plain-aspect'))

    local ctx = ctx_of(at('Plain.java'))
    local provider = require('java-tools.tools.spring.aop.provider')
    local range = { start = { line = 5, character = 1 }, ['end'] = { line = 5, character = 1 } }
    local actions = provider.code_actions(ctx, range)

    assert.equal(1, #actions)
    assert.equal('Add @Component to Plain', actions[1].title)

    local edits = actions[1].edit.changes[vim.uri_from_bufnr(ctx.buf)]
    local inserted = vim.tbl_filter(function(e)
      return e.newText == '@Component\n'
    end, edits)
    assert.equal(5, inserted[1].range.start.line)
    assert.equal(1, #provider.diagnostics(ctx))
  end)
end)

describe('aop navigation', function()
  it('jumps from a named pointcut to its method', function()
    local _, at = project(case('navigation'))
    local path = at('LoggingAspect.java')
    local ctx = ctx_of(path, fixture.text('spring/aop/cases/navigation/LoggingAspect.java.cursor'))
    local found = require('java-tools.tools.spring.aop.navigate').definition(ctx)

    assert.equal(1, #found)
    assert.equal(vim.uri_from_fname(path), found[1].uri)
    assert.equal(12, found[1].range.start.line)
  end)

  it('shows the advice on an advised method and jumps to it', function()
    local _, at = project(case('navigation'))
    local ctx = ctx_of(at('OrderService.java'))
    local navigate = require('java-tools.tools.spring.aop.navigate')
    local lenses = navigate.code_lens(ctx)
    local titles = vim.tbl_map(function(l)
      return l.command.title
    end, lenses)

    assert.same({ 'Advised by LoggingAspect.before' }, vim.list_slice(titles, 1, 1))

    local target = lenses[1].command.arguments[1][1]
    assert.equal(at('LoggingAspect.java'), target.path)
    assert.truthy(target.label:find('@Before', 1, true))

    local hover = require('java-tools.tools.spring.aop.hover')
    local line = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local row
    for i, l in ipairs(line) do
      if l:find('cancel', 1, true) then
        row = i - 1
      end
    end

    local position = { line = row, character = line[row + 1]:find('cancel', 1, true) }
    local at_cancel = require('java-tools.core.server').ctx(vim.uri_from_bufnr(0), position)
    assert.truthy(hover.hover(at_cancel):find('LoggingAspect.before', 1, true))
  end)

  it('lists every method an advice applies to', function()
    local _, at = project(case('advice-on-service'))
    local ctx = ctx_of(at('LoggingAspect.java'))
    local lines = ctx.lines
    local row

    for i, l in ipairs(lines) do
      if l:find('public void before', 1, true) then
        row = i
      end
    end

    vim.api.nvim_win_set_cursor(0, { row, 4 })

    local shown
    local select = vim.ui.select
    vim.ui.select = function(items)
      shown = vim.tbl_map(function(i)
        return i.label
      end, items)
    end

    require('java-tools.tools.spring.aop.navigate').advised()
    vim.ui.select = select

    assert.truthy(shown)
    assert.equal(4, #shown)
    assert.is_true(vim.list_contains(shown, 'OrderService.cancel(Long)'))
  end)
end)

describe('aop completion and hover', function()
  local function complete(text)
    local _, at = project(case('completion'))
    local path = at('LoggingAspect.java')
    local source = table.concat(vim.fn.readfile(path), '\n')
    local ctx = ctx_of(path, (source:gsub('@Before%("X"%)', function()
      return '@Before("' .. text .. '")'
    end)))

    return require('java-tools.tools.spring.aop.complete').completion(ctx), ctx
  end

  local function labels(items)
    return vim.tbl_map(function(i)
      return i.label
    end, items or {})
  end

  it('offers designators and named pointcuts at the start of a term', function()
    local items = complete('orders() && |')
    assert.is_true(vim.list_contains(labels(items), '@annotation'))
    assert.is_true(vim.list_contains(labels(items), 'orders()'))
  end)

  it('offers packages, types and methods of the project', function()
    local items = complete('execution(* com.shop.Order|')
    assert.is_true(vim.list_contains(labels(items), 'OrderService'))

    items = complete('execution(* com.shop.OrderService.|')
    assert.is_true(vim.list_contains(labels(items), 'cancel'))

    items = complete('@annotation(Aud|')
    assert.is_true(vim.list_contains(labels(items), 'Audited'))
    assert.is_true(vim.list_contains(labels(items), 'Transactional'))
  end)

  it('offers the parameters a designator can bind', function()
    local items = complete('execution(* *(..)) && @annotation(|')
    assert.is_false(vim.list_contains(labels(items), 'joinPoint'))
  end)

  it('hover tells how many methods match and what a designator means', function()
    local _, at = project(case('hover-execution'))
    local cursor = fixture.text('spring/aop/cases/hover-execution/LoggingAspect.java.cursor')
    local ctx = ctx_of(at('LoggingAspect.java'), cursor)
    local md = require('java-tools.tools.spring.aop.hover').hover(ctx)

    assert.truthy(md:find('**execution**', 1, true))
    assert.truthy(md:find('Matches 4 methods', 1, true))
    assert.truthy(md:find('OrderService.cancel(Long)', 1, true))
  end)
end)
