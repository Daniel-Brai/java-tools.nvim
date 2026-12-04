local fixture = require('spec.support.fixture')
local impl = require('java-tools.tools.refactor.impl')
local imports = require('java-tools.tools.imports.impl')
local support = require('spec.support.stub')

describe('organize imports while the file changes', function()
  local buf, answers, restore

  ---The edit jdtls would send: the imports after the package line.
  local function organized()
    return {
      changes = {
        [vim.uri_from_bufnr(buf)] = {
          {
            range = { start = { line = 1, character = 0 }, ['end'] = { line = 1, character = 0 } },
            newText = '\nimport java.util.List;\n',
          },
        },
      },
    }
  end

  before_each(function()
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. '/BookRepository.java')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, fixture.lines('imports/BookRepository.java'))
    vim.api.nvim_set_current_buf(buf)
    answers = {}
    imports.busy = {}

    local client = {
      request = function(_, _, _, cb)
        answers[#answers + 1] = function()
          cb(nil, organized())
        end

        return true
      end,
    }

    restore = support.stub(require('java-tools.tools.refactor.impl.support'), {
      client_of = function()
        return client
      end,
    })
  end)

  after_each(function()
    restore()
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  local function settle()
    vim.wait(100, function()
      return false
    end)
  end

  local function imports_in()
    return #vim.tbl_filter(function(l)
      return l:match('^import ')
    end, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end

  it('asks again instead of applying an edit made for older text', function()
    impl.organize_imports(buf)
    assert.is_true(imports.busy[buf])

    vim.api.nvim_buf_set_lines(buf, 3, 3, false, { '    // typed while jdtls worked' })
    answers[1]()
    settle()

    assert.equal(0, imports_in())
    assert.equal(2, #answers)

    answers[2]()
    settle()

    assert.equal(1, imports_in())
    assert.is_nil(imports.busy[buf])
  end)

  it('applies the edit when the file stayed the same', function()
    impl.organize_imports(buf)
    answers[1]()
    settle()

    assert.equal(1, imports_in())
    assert.equal(1, #answers)
  end)
end)
