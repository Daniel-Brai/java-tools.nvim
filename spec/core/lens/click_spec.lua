local click = require('java-tools.core.lens.click')
local decor = require('java-tools.core.decor')
local lens = require('java-tools.core.lens')
local play = require('java-tools.tools.run.play.lens')
local stub = require('spec.support.stub')
local support = require('spec.support.lens')

describe('clicking a lens at the end of the line', function()
  local restores, win, buf, width, clients

  ---`▶ Run  Debug  1 reference` on the main of Library.java, line 7, from two clients.
  local function open()
    clients = {
      support.client(1, 'jdtls', { lenses = { support.lens(6, '1 reference', 'java.show.references', 4) } }),
      support.client(2, 'java-tools', {
        lenses = { support.lens(6, '▶ Run', play.RUN, 4), support.lens(6, 'Debug', play.DEBUG, 5) },
      }),
    }
    restores[#restores + 1] = support.attach(clients)
    buf = support.open('Library.java')
    win = vim.api.nvim_get_current_win()
    lens.attach(buf)
    support.marks(buf, 1)
    vim.cmd('redraw')
    width = vim.fn.strdisplaywidth(vim.api.nvim_buf_get_lines(buf, 6, 7, false)[1])
  end

  ---A click on line 7 at a cell counted from the end of its text.
  local function after(cell, extra)
    local textoff = vim.fn.getwininfo(win)[1].textoff

    return vim.tbl_extend('force', {
      winid = win,
      line = 7,
      screenrow = vim.fn.screenpos(win, 7, 1).row,
      wincol = textoff + width + cell + 1,
    }, extra or {})
  end

  local function title(pos)
    local hit = click.hit(pos)

    return hit and hit.title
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

    vim.o.number = false
    vim.cmd('silent! %bwipeout!')
  end)

  it('leaves a click outside any window alone', function()
    open()

    assert.is_nil(click.hit { winid = 0, line = 0, screenrow = 1, wincol = 1 })
  end)

  it('leaves a click on a line without a lens alone', function()
    open()

    assert.is_nil(click.hit { winid = win, line = 3, screenrow = 3, wincol = 5 })
  end)

  it('leaves a click on the code of the line alone', function()
    open()

    assert.is_nil(click.hit(after(-10)))
    assert.is_nil(click.hit(after(-1)))
  end)

  it('hits each title of the text', function()
    open()

    -- Two cells of padding, then `▶ Run`, two spaces, `Debug`, two spaces, `1 reference`.
    assert.equal('▶ Run', title(after(2)))
    assert.equal('▶ Run', title(after(6)))
    assert.equal('Debug', title(after(9)))
    assert.equal('Debug', title(after(13)))
    assert.equal('1 reference', title(after(16)))
    assert.equal('1 reference', title(after(26)))
  end)

  it('leaves the padding, the gaps and what follows the text alone', function()
    open()

    assert.is_nil(click.hit(after(0)))
    assert.is_nil(click.hit(after(1)))
    assert.is_nil(click.hit(after(7)))
    assert.is_nil(click.hit(after(8)))
    assert.is_nil(click.hit(after(14)))
    assert.is_nil(click.hit(after(15)))
    assert.is_nil(click.hit(after(27)))
    assert.is_nil(click.hit(after(40)))
  end)

  it('counts the number column out of the cell', function()
    vim.o.number = true
    open()

    assert.is_true(vim.fn.getwininfo(win)[1].textoff > 0)
    assert.equal('Debug', title(after(9)))
  end)

  it('runs the command of the title that was hit through its own client, and clicks as usual', function()
    open()
    restores[#restores + 1] = stub.stub(vim.fn, {
      getmousepos = function()
        return after(9)
      end,
    })

    assert.equal('<LeftMouse>', click.click())
    vim.wait(100, function()
      return #clients[2].executed > 0
    end, 10)
    assert.equal(play.DEBUG, clients[2].executed[1].command)
    assert.same({}, clients[1].executed)
  end)

  it('runs a references lens too', function()
    open()
    restores[#restores + 1] = stub.stub(vim.fn, {
      getmousepos = function()
        return after(20)
      end,
    })

    click.click()
    vim.wait(100, function()
      return #clients[1].executed > 0
    end, 10)
    assert.equal('java.show.references', clients[1].executed[1].command)
  end)

  it('runs nothing when the click is somewhere else', function()
    open()
    restores[#restores + 1] = stub.stub(vim.fn, {
      getmousepos = function()
        return after(-5)
      end,
    })

    assert.equal('<LeftMouse>', click.click())
    vim.wait(50)
    assert.same({}, clients[1].executed)
    assert.same({}, clients[2].executed)
  end)

  it('maps the click on the buffer', function()
    open()

    assert.equal(1, vim.fn.maparg('<LeftMouse>', 'n', false, true).buffer)
  end)
end)
