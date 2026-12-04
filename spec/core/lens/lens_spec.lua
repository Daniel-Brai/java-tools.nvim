local decor = require('java-tools.core.decor')
local lens = require('java-tools.core.lens')
local play = require('java-tools.tools.run.play.lens')
local support = require('spec.support.lens')

describe('code lenses at the end of the line', function()
  local restores, buf

  ---@param clients java-tools.spec.FakeClient[]
  ---@param name? string
  local function open(clients, name)
    restores[#restores + 1] = support.attach(clients)
    buf = support.open(name or 'Library.java')
    lens.attach(buf)
  end

  local function virt_lines()
    local marks = vim.api.nvim_buf_get_extmarks(buf, lens.ns, 0, -1, { details = true })

    return vim.tbl_filter(function(m)
      return m[4].virt_lines ~= nil
    end, marks)
  end

  setup(function()
    lens.setup()
    decor.setup()
    lens.DELAY = 20
  end)

  before_each(function()
    restores = {}
    decor.state = { lenses = true, inlay_hints = false, inline_hints = true }
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end

    vim.cmd('silent! %bwipeout!')
  end)

  it('asks nothing of a client without code lens support', function()
    local client = support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference') }, supports = false })
    open { client }

    assert.equal(0, #support.marks(buf, 0))
    assert.same({}, client.requests)
  end)

  it('draws nothing when a client fails', function()
    local client = support.client(1, 'jdtls', {})
    open { client }
    vim.wait(100, function()
      return #client.requests > 0
    end, 10)

    assert.equal(1, #client.requests)
    assert.equal(0, #support.marks(buf, 0))
  end)

  it('draws nothing when there are no lenses', function()
    open { support.client(1, 'jdtls', { lenses = {} }) }

    assert.equal(0, #support.marks(buf, 0))
  end)

  it('draws nothing for a lens that does not resolve', function()
    local client = support.client(1, 'jdtls', { lenses = { support.lens(6, nil) }, resolved = {} })
    open { client }
    vim.wait(100, function()
      return #client.requests > 1
    end, 10)

    assert.equal('codeLens/resolve', client.requests[2].method)
    assert.equal(0, #support.marks(buf, 0))
  end)

  it('is off when switched off before the attach', function()
    decor.state.lenses = false
    local client = support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference') } })
    open { client }
    vim.wait(100)

    assert.same({}, client.requests)
    assert.equal(0, #support.marks(buf, 0))
  end)

  it('leaves a buffer that is not Java alone', function()
    local client = support.client(1, 'jdtls', { lenses = { support.lens(0, '1 reference') } })
    open({ client }, 'notes.txt')
    vim.wait(100)

    assert.same({}, client.requests)
    assert.equal(0, #support.marks(buf, 0))
  end)

  it('puts every lens of a line in one text at its end, in order', function()
    local jdtls = support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference', 'java.show.references', 4) } })
    local ours = support.client(2, 'java-tools', {
      lenses = {
        support.lens(6, 'Debug', play.DEBUG, 5),
        support.lens(6, '▶ Run', play.RUN, 4),
      },
    })
    open { jdtls, ours }
    local marks = support.marks(buf, 1)

    assert.equal(6, marks[1][2])
    assert.equal('  ▶ Run  Debug  1 reference', support.text(marks[1]))
    assert.equal('eol', marks[1][4].virt_text_pos)
    assert.equal('JavaToolsLens', marks[1][4].virt_text[1][2])
    assert.same({}, virt_lines())
  end)

  it('draws one text per line and never a virtual line', function()
    open {
      support.client(1, 'jdtls', {
        lenses = { support.lens(6, '2 references'), support.lens(11, '0 references'), support.lens(15, '1 reference') },
      }),
    }
    local marks = support.marks(buf, 3)

    assert.same(
      { 6, 11, 15 },
      vim.tbl_map(function(m)
        return m[2]
      end, marks)
    )
    assert.same({}, virt_lines())
  end)

  it('shortens and tidies a long title', function()
    open { support.client(1, 'jdtls', { lenses = { support.lens(6, 'Advised by\n  ' .. ('Aspect'):rep(12)) } }) }
    local text = support.text(support.marks(buf, 1)[1])

    assert.is_nil(text:find('\n'))
    assert.is_true(vim.fn.strdisplaywidth(text) <= 2 + require('java-tools.core.lens.draw').MAX)
    assert.equal('…', vim.fn.strcharpart(text, vim.fn.strchars(text) - 1))
  end)

  it('resolves the lenses of the window and none far below it', function()
    local far = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].height * 3
    local lines = {}

    for i = 1, far + 40 do
      lines[i] = '    // line ' .. i
    end

    local client = support.client(1, 'jdtls', {
      lenses = { support.lens(2, nil), support.lens(far + 30, nil) },
      resolved = { ['lens-2'] = { title = '3 references', command = 'refs' } },
    })
    restores[#restores + 1] = support.attach { client }
    buf = support.open('Library.java')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    lens.attach(buf)
    local marks = support.marks(buf, 1)

    assert.equal(2, marks[1][2])
    assert.equal('  3 references', support.text(marks[1]))
    assert.equal(2, #client.requests)
    assert.equal('codeLens/resolve', client.requests[2].method)
  end)

  it('does not ask again for every key typed in insert mode', function()
    local client = support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference') } })
    open { client }
    support.marks(buf, 1)
    local asked = #client.requests

    vim.cmd.startinsert()
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { '// a' })
    vim.api.nvim_exec_autocmds('TextChangedI', { buffer = buf })
    vim.api.nvim_exec_autocmds('TextChangedI', { buffer = buf })
    vim.wait(100)

    assert.equal(asked, #client.requests)

    vim.cmd.stopinsert()
    vim.api.nvim_exec_autocmds('InsertLeave', { buffer = buf })
    vim.wait(200, function()
      return #client.requests > asked
    end, 10)

    assert.equal(asked + 1, #client.requests)
  end)

  it('collapses a burst of changes into one request', function()
    local client = support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference') } })
    open { client }
    support.marks(buf, 1)
    local asked = #client.requests

    for _ = 1, 5 do
      vim.api.nvim_exec_autocmds('TextChanged', { buffer = buf })
    end

    vim.wait(200, function()
      return #client.requests > asked
    end, 10)
    vim.wait(60)

    assert.equal(asked + 1, #client.requests)
  end)

  it('asks again when the server says its lenses changed', function()
    local client = support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference') } })
    open { client }
    support.marks(buf, 1)
    client.lenses = { support.lens(6, '2 references') }

    vim.lsp.handlers['workspace/codeLens/refresh'](nil, nil, { client_id = 1 })
    vim.wait(300, function()
      local marks = vim.api.nvim_buf_get_extmarks(buf, lens.ns, 0, -1, { details = true })

      return marks[1] and support.text(marks[1]):find('2 references')
    end, 10)

    assert.equal('  2 references', support.text(support.marks(buf, 1)[1]))
  end)
end)
