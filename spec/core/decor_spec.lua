local config = require('java-tools.config.internal')
local decor = require('java-tools.core.decor')
local lens = require('java-tools.core.lens')
local stub = require('spec.support.stub')
local support = require('spec.support.lens')

describe('switching the decorations', function()
  local restores, ns

  ---A diagnostic of each severity, one to a line, from the plugin's own server.
  local function diagnose(buf)
    local S = vim.diagnostic.severity
    local list = {}

    for i, severity in ipairs { S.ERROR, S.WARN, S.HINT } do
      table.insert(list, { lnum = i - 1, col = 0, message = 'm' .. severity, severity = severity })
    end

    vim.diagnostic.set(ns, buf, list)
    vim.diagnostic.show(ns, buf)
  end

  ---The messages the diagnostics draw at the end of their line.
  local function texts(buf)
    local virt = vim.diagnostic.get_namespace(ns).user_data.virt_text_ns
    local out = {}

    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, virt, 0, -1, { details = true })) do
      for _, chunk in ipairs(m[4].virt_text) do
        if chunk[1]:find('m%d$') then
          table.insert(out, vim.trim(chunk[1]))
        end
      end
    end

    return out
  end

  setup(function()
    lens.setup()
    decor.setup()
    lens.DELAY = 20
  end)

  before_each(function()
    restores = {}
    decor.state = { lenses = true, inlay_hints = true, inline_hints = true }
    ns = vim.lsp.diagnostic.get_namespace(77, false)
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end

    vim.diagnostic.reset(ns)
    vim.diagnostic.config({ virtual_text = nil }, ns)
    vim.cmd('silent! %bwipeout!')
  end)

  it('starts from the ui config', function()
    assert.same({ lenses = true, inlay_hints = false, inline_hints = true }, config.ui)
  end)

  it('switches one kind, or all of them', function()
    assert.is_false(decor.toggle('lenses'))
    assert.is_false(decor.is('lenses'))
    assert.is_true(decor.is('inlay_hints'))

    assert.is_false(decor.all())
    assert.is_false(decor.is('inline_hints'))

    assert.is_true(decor.all())
    assert.is_true(decor.is('lenses'))

    decor.set('inlay_hints', false)

    assert.is_false(decor.all(false))
  end)

  it('takes lenses off every Java buffer at once and puts them back', function()
    local client = support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference') } })
    restores[#restores + 1] = support.attach { client }
    local first = support.open('Library.java')
    lens.attach(first)
    local second = support.open('Library.java')
    lens.attach(second)

    assert.equal(1, #support.marks(first, 1))
    assert.equal(1, #support.marks(second, 1))

    decor.set('lenses', false)

    assert.equal(0, #support.marks(first, 0))
    assert.equal(0, #support.marks(second, 0))

    decor.set('lenses', true)

    assert.equal(1, #support.marks(first, 1))
    assert.equal(1, #support.marks(second, 1))
  end)

  it('keeps lenses off in a buffer opened later', function()
    decor.set('lenses', false)
    local client = support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference') } })
    restores[#restores + 1] = support.attach { client }
    local buf = support.open('Library.java')
    lens.attach(buf)
    vim.wait(100)

    assert.equal(0, #support.marks(buf, 0))
    assert.same({}, client.requests)
  end)

  it('switches inlay hints in Java buffers only', function()
    local java = support.open('Library.java')
    local text = support.open('notes.txt')

    decor.set('inlay_hints', false)
    assert.is_false(vim.lsp.inlay_hint.is_enabled { bufnr = java })

    decor.set('inlay_hints', true)
    assert.is_true(vim.lsp.inlay_hint.is_enabled { bufnr = java })
    assert.is_false(vim.lsp.inlay_hint.is_enabled { bufnr = text })
  end)

  it('turns inlay hints on for a buffer a client attaches to later', function()
    local buf = support.open('Library.java')
    decor.set('inlay_hints', false)
    decor.attach({ name = 'jdtls', id = 1 }, buf)
    assert.is_false(vim.lsp.inlay_hint.is_enabled { bufnr = buf })

    decor.state.inlay_hints = true
    decor.attach({ name = 'jdtls', id = 1 }, buf)
    assert.is_true(vim.lsp.inlay_hint.is_enabled { bufnr = buf })
  end)

  it('hides only the end-of-line text of hint diagnostics', function()
    restores[#restores + 1] = stub.stub(vim.lsp.diagnostic, {
      get_namespace = function()
        return ns
      end,
    })
    decor.attach({ name = 'java-tools', id = 77 }, support.open('Library.java'))
    local buf = vim.api.nvim_get_current_buf()
    vim.diagnostic.config { virtual_text = true }
    diagnose(buf)

    assert.equal(3, #texts(buf))

    decor.set('inline_hints', false)

    assert.same({ 'm1', 'm2' }, texts(buf))
    assert.equal(3, #vim.diagnostic.get(buf, { namespace = ns }))
    assert.equal(1, #vim.diagnostic.get(buf, { namespace = ns, severity = vim.diagnostic.severity.HINT }))

    decor.set('inline_hints', true)

    assert.equal(3, #texts(buf))
  end)

  it('leaves the global diagnostic config and other namespaces alone', function()
    restores[#restores + 1] = stub.stub(vim.lsp.diagnostic, {
      get_namespace = function()
        return ns
      end,
    })
    decor.attach({ name = 'java-tools', id = 77 }, support.open('Library.java'))
    vim.diagnostic.config { virtual_text = { prefix = '>' } }
    decor.set('inline_hints', false)

    assert.same({ prefix = '>' }, vim.diagnostic.config().virtual_text)
    assert.is_nil(vim.diagnostic.config(nil, vim.api.nvim_create_namespace('java-tools.spec.other')).virtual_text)
  end)

  it('draws no hint text when the user has no virtual text at all', function()
    restores[#restores + 1] = stub.stub(vim.lsp.diagnostic, {
      get_namespace = function()
        return ns
      end,
    })
    decor.attach({ name = 'java-tools', id = 77 }, support.open('Library.java'))
    local buf = vim.api.nvim_get_current_buf()
    vim.diagnostic.config { virtual_text = false }
    diagnose(buf)
    decor.set('inline_hints', false)
    decor.set('inline_hints', true)

    assert.same({}, texts(buf))
  end)

  it('maps tools.run.lens = false onto ui.lenses', function()
    local saved = vim.g.java_tools
    vim.g.java_tools = { tools = { run = { lens = false } } }
    package.loaded['java-tools.config.internal'] = nil
    local cfg = require('java-tools.config.internal')

    assert.is_false(cfg.ui.lenses)
    assert.is_false(cfg.ui.inlay_hints)
    assert.is_true(cfg.ui.inline_hints)

    vim.g.java_tools = saved
    package.loaded['java-tools.config.internal'] = config
  end)
end)
