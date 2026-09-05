-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local provider = require('java-tools.tools.modern.provider')
local fixture = require('spec.support.fixture')

local SOURCE = fixture.text('modern/provider/Mixed.java')

---A buffer holding `text` inside a project of the given Java version.
---@param text string
---@param java integer
---@return integer buf, java-tools.server.Ctx ctx
local function open(text, java)
  local root = vim.fn.tempname()
  local path = root .. '/src/main/java/Sample.java'

  vim.fn.mkdir(root .. '/src/main/java', 'p')
  vim.fn.writefile(vim.split(support.pom(java), '\n'), root .. '/pom.xml')
  vim.fn.writefile(vim.split(text, '\n'), path)

  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  vim.bo[buf].filetype = 'java'

  return buf, require('java-tools.core.server.context').of(vim.uri_from_bufnr(buf))
end

local WHOLE = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } }

describe('the modern provider', function()
  it('stays quiet on a file that is not Java', function()
    local _, ctx = open(SOURCE, 17)
    ctx.filetype = 'text'

    assert.is_nil(provider.diagnostics(ctx))
    assert.is_nil(provider.code_actions(ctx, WHOLE))
  end)

  it('gives hints, never anything stronger', function()
    local _, ctx = open(SOURCE, 17)
    local diagnostics = provider.diagnostics(ctx)

    assert.is_true(#diagnostics >= 5)

    for _, d in ipairs(diagnostics) do
      assert.equal(vim.diagnostic.severity.HINT, d.severity)
      assert.equal('modern', d.source)
    end
  end)

  it('offers nothing on a project older than the features', function()
    local _, ctx = open(SOURCE, 8)

    assert.same({}, provider.diagnostics(ctx))
    assert.is_nil(provider.fix_all(ctx))
  end)

  it('offers the fix under the cursor and Modernize this file', function()
    local _, ctx = open(SOURCE, 17)
    local at_if = { start = { line = 16, character = 14 }, ['end'] = { line = 16, character = 14 } }
    local titles = vim.tbl_map(function(a)
      return a.title
    end, provider.code_actions(ctx, at_if))

    assert.is_true(vim.list_contains(titles, 'Use a pattern variable instead of the cast'))
    assert.is_truthy(vim.iter(titles):find(function(t)
      return vim.startswith(t, 'Modernize this file')
    end))
    assert.is_false(vim.list_contains(titles, 'Convert to a text block'))
  end)

  it('applies every safe fix at once, and the result compiles on 17', function()
    local buf, ctx = open(SOURCE, 17)
    local all = provider.fix_all(ctx)

    assert.is_true(all.count >= 5)
    vim.lsp.util.apply_workspace_edit(all.edit, 'utf-16')

    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')

    assert.is_truthy(text:find('value instanceof Customer customer', 1, true))
    assert.is_truthy(text:find('label = switch (day) {', 1, true))
    assert.is_truthy(text:find('"""', 1, true))
    assert.is_truthy(text:find('text.isBlank()', 1, true))
    assert.is_truthy(text:find('.toList().size()', 1, true))
    assert.is_truthy(text:find('Customer customer = new Customer();', 1, true))
    support.compiles(text, 17)
  end)

  it('leaves out what is not safe everywhere, even though it is offered one by one', function()
    local money = fixture.text('modern/provider/Money.java')

    local _, ctx = open(money, 17)

    assert.equal(1, #provider.diagnostics(ctx))
    assert.is_nil(provider.fix_all(ctx))
    assert.equal(1, #provider.code_actions(ctx, WHOLE))
  end)

  it('suggests var only when the config turns it on', function()
    local _, ctx = open(SOURCE, 17)
    local options = require('java-tools.config.internal').tool('modern')
    local function has_var()
      return vim.iter(provider.diagnostics(ctx)):any(function(d)
        return d.code == 'modern.var'
      end)
    end

    assert.is_false(has_var())

    options.var = true
    assert.is_true(has_var())
    options.var = nil
    assert.is_false(has_var())
  end)

  it('caches until the text changes, and forgets a buffer that goes away', function()
    local buf, ctx = open(SOURCE, 17)
    local first = provider.diagnostics(ctx)

    assert.equal(#first, #provider.diagnostics(ctx))
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'class Customer {}' })
    assert.same({}, provider.diagnostics(require('java-tools.core.server.context').of(vim.uri_from_bufnr(buf))))
    require('java-tools.core.server').forget(buf)
  end)
end)

describe('the modern tool', function()
  it('has its action, its server and a key group', function()
    local tool = require('java-tools.tools.modern')

    assert.is_function(tool.actions.file.impl)
    assert.is_function(tool.server.code_actions)
    assert.equal('file', tool.keys[1][2])
    assert.equal('Modern Java', require('java-tools.core.commands.keys').GROUPS.y)
  end)

  it('`:Java modern file` rewrites the current buffer and says how much changed', function()
    local util = require('java-tools.core.util')
    local buf = open(SOURCE, 17)
    local notify, said = util.notify, nil

    -- Caught here, so the message doesn't reach whichever spec runs next.
    util.notify = function(msg)
      said = msg
    end

    vim.api.nvim_set_current_buf(buf)
    require('java-tools.tools.modern').actions.file.impl({}, {})
    util.notify = notify

    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')

    assert.is_truthy(text:find('text.isBlank()', 1, true))
    assert.equal('Modernized 5 places', said)
  end)
end)
