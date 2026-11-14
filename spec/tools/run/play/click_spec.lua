local click = require('java-tools.tools.run.play.click')
local lens = require('java-tools.tools.run.play.lens')
local play = require('spec.support.play')
local support = require('spec.support.stub')

describe('clicking a lens', function()
  local restores, win, text_row, executed

  ---A Run and Debug lens on line 7 of the buffer, drawn above it as Neovim draws it, and a lens
  ---of another server after them.
  local function open(opts)
    play.open('classic/Inventory.java', { java = '17' })
    win = vim.api.nvim_get_current_win()
    executed = {}

    local function make(title, command, character)
      return {
        range = { start = { line = 6, character = character }, ['end'] = { line = 6, character = character } },
        command = { title = title, command = command },
      }
    end

    local client = {
      name = 'java-tools',
      exec_cmd = function(_, command)
        executed[#executed + 1] = command.title
      end,
    }

    local lenses = {
      { client_id = 1, lens = make('Debug', lens.DEBUG, 5) },
      { client_id = 1, lens = make('3 references', 'java.show.references', 20) },
      { client_id = 1, lens = make('▶ Run', lens.RUN, 4) },
    }

    restores[#restores + 1] = support.stub(vim.lsp.codelens, {
      get = function()
        return lenses
      end,
    })
    restores[#restores + 1] = support.stub(vim.lsp, {
      get_client_by_id = function()
        return client
      end,
    })

    local ns = vim.api.nvim_create_namespace('spec.run.click')
    vim.o.number = opts and opts.number
    vim.api.nvim_buf_set_extmark(0, ns, 6, 0, {
      virt_lines = { { { '    ▶ Run | Debug | 3 references', 'Comment' } } },
      virt_lines_above = true,
    })
    vim.cmd('redraw')
    text_row = vim.fn.screenpos(win, 7, 1).row
  end

  ---A click in a window at a screen row and a text cell.
  local function at(row, cell, textoff)
    return { winid = win, line = 7, screenrow = row, wincol = (textoff or 0) + cell + 1, column = 1 }
  end

  before_each(function()
    restores = {}
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end

    vim.o.number = false
  end)

  it('leaves a click outside any window alone', function()
    open()

    assert.is_nil(click.hit { winid = 0, line = 0, screenrow = 1, wincol = 1 })
  end)

  it('leaves a click on a line without a lens alone', function()
    open()

    assert.is_nil(click.hit { winid = win, line = 3, screenrow = 3, wincol = 5 })
  end)

  it('leaves a click on the code of the main alone', function()
    open()

    assert.is_nil(click.hit(at(text_row, 12)))
  end)

  it('runs Run when the lens line is clicked over it', function()
    open()

    assert.equal('▶ Run', click.hit(at(text_row - 1, 6)).lens.command.title)
    assert.equal('▶ Run', click.hit(at(text_row - 1, 0)).lens.command.title)
  end)

  it('runs Debug when the lens line is clicked over it', function()
    open()

    assert.equal('Debug', click.hit(at(text_row - 1, 14)).lens.command.title)
  end)

  it('takes the nearest lens when the click lands on the separator', function()
    open()

    assert.equal('▶ Run', click.hit(at(text_row - 1, 9)).lens.command.title)
    assert.equal('Debug', click.hit(at(text_row - 1, 11)).lens.command.title)
  end)

  it('counts the number column out of the cell', function()
    open { number = true }
    local textoff = vim.fn.getwininfo(win)[1].textoff

    assert.is_true(textoff > 0)
    assert.equal('Debug', click.hit(at(text_row - 1, 14, textoff)).lens.command.title)
  end)

  it('leaves a click on the lens of another server to the default', function()
    open()

    assert.is_nil(click.hit(at(text_row - 1, 25)))
  end)

  it('runs the lens when the number column of the main is clicked', function()
    open { number = true }

    assert.equal('▶ Run', click.hit(at(text_row, 0, 0)).lens.command.title)
  end)

  it('runs the lens that was hit and clicks as usual', function()
    open()
    restores[#restores + 1] = support.stub(vim.fn, {
      getmousepos = function()
        return at(text_row - 1, 14)
      end,
    })

    assert.equal('<LeftMouse>', click.click())
    vim.wait(100, function()
      return #executed > 0
    end, 10)
    assert.same({ 'Debug' }, executed)
  end)

  it('does not run anything when the click is somewhere else', function()
    open()
    restores[#restores + 1] = support.stub(vim.fn, {
      getmousepos = function()
        return at(text_row, 12)
      end,
    })

    assert.equal('<LeftMouse>', click.click())
    vim.wait(50)
    assert.same({}, executed)
  end)
end)

describe('turning lenses and the click on', function()
  local restores, enabled, client

  ---Attaches a client to the current buffer, with the options of the run tool.
  local function attach(opts)
    restores[#restores + 1] = support.stub(require('java-tools.config.internal'), { tools = { run = opts } })
    click.setup()
    vim.api.nvim_exec_autocmds('LspAttach', { buffer = 0, data = { client_id = 1 } })
  end

  local function mapped()
    return vim.fn.maparg('<LeftMouse>', 'n', false, true).buffer == 1
  end

  before_each(function()
    restores, enabled, client = {}, {}, { name = 'java-tools' }
    restores[#restores + 1] = support.stub(vim.lsp.codelens, {
      enable = function(on, filter)
        enabled[#enabled + 1] = { on, filter.bufnr }
      end,
    })
    restores[#restores + 1] = support.stub(vim.lsp, {
      get_client_by_id = function()
        return client
      end,
    })
    play.open('classic/Inventory.java', { java = '17' })
  end)

  after_each(function()
    pcall(vim.keymap.del, 'n', '<LeftMouse>', { buffer = 0 })
    pcall(vim.api.nvim_del_augroup_by_name, 'java-tools.run.click')

    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  it('turns code lenses on for the Java buffer and maps the click', function()
    attach {}

    assert.same({ { true, vim.api.nvim_get_current_buf() } }, enabled)
    assert.is_true(mapped())
  end)

  it('leaves the mouse alone with `click = false`, and keeps the lenses', function()
    attach { click = false }

    assert.equal(1, #enabled)
    assert.is_false(mapped())
  end)

  it('turns neither on with `lens = false`', function()
    attach { lens = false }

    assert.same({}, enabled)
    assert.is_false(mapped())
  end)

  it('ignores the other language servers', function()
    client.name = 'jdtls'
    attach {}

    assert.same({}, enabled)
    assert.is_false(mapped())
  end)

  it('ignores a buffer that is not Java', function()
    vim.bo.filetype = 'xml'
    attach {}

    assert.same({}, enabled)
    assert.is_false(mapped())
  end)
end)
