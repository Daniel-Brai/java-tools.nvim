local picker = require('java-tools.core.picker')

describe('the live picker', function()
  local saved

  before_each(function()
    -- The plain floating picker, as when Telescope isn't installed.
    saved = package.loaded['telescope.pickers']
    package.loaded['telescope.pickers'] = nil
    package.preload['telescope.pickers'] = function()
      error('not installed')
    end
  end)

  after_each(function()
    package.preload['telescope.pickers'] = nil
    package.loaded['telescope.pickers'] = saved
  end)

  it('never searches once it has closed, even with a search still waiting', function()
    local searched = 0

    picker.live {
      title = 'Classes',
      debounce = 50,
      fetch = function(_, done)
        searched = searched + 1
        done {}
      end,
      format = tostring,
      on_select = function() end,
    }

    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'OrderService' })
    vim.wait(10)
    vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'x', false)

    vim.wait(200, function()
      return searched > 0
    end)

    assert.equal(0, searched)
  end)

  it('searches the text typed once it goes quiet', function()
    local queries = {}

    picker.live {
      title = 'Classes',
      debounce = 20,
      fetch = function(query, done)
        queries[#queries + 1] = query
        done {}
      end,
      format = tostring,
      on_select = function() end,
    }

    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'OrderService' })

    vim.wait(500, function()
      return #queries > 0
    end)

    vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'x', false)
    assert.same({ 'OrderService' }, queries)
  end)
end)
