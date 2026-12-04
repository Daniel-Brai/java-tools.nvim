local fixture = require('spec.support.fixture')
local impl = require('java-tools.tools.imports.impl')
local jdtls = require('java-tools.core.jdtls')
local support = require('spec.support.stub')

describe('imports added while jdtls answers', function()
  local buf, client, resolves, restore

  ---An unresolved-type diagnostic on `name` in the buffer.
  local function unresolved(name)
    for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      local col = line:find(name, 1, true)

      if col then
        return {
          lnum = row - 1,
          col = col - 1,
          end_col = col - 1 + #name,
          code = '16777218',
          message = name .. ' cannot be resolved to a type',
          user_data = { lsp = { message = name .. ' cannot be resolved to a type' } },
        }
      end
    end
  end

  ---The edit that adds `import <qualified>;` after the package line.
  local function import_edit(qualified)
    return {
      changes = {
        [vim.uri_from_bufnr(buf)] = {
          {
            range = { start = { line = 1, character = 0 }, ['end'] = { line = 1, character = 0 } },
            newText = '\nimport ' .. qualified .. ';\n',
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
    resolves = {}
    impl.busy = {}

    client = {
      id = 4242,
      offset_encoding = 'utf-16',
      request = function(_, method, params, cb)
        if method == 'textDocument/codeAction' then
          local name = params.context.diagnostics[1].message:match('^(%w+)')
          local pkg = name == 'List' and 'java.util' or 'org.springframework.data.jpa.repository'

          vim.schedule(function()
            cb(nil, { { title = ("Import '%s' (%s)"):format(name, pkg), data = { name = name, pkg = pkg } } })
          end)
        elseif method == 'codeAction/resolve' then
          resolves[#resolves + 1] = function()
            cb(nil, { title = params.title, edit = import_edit(params.data.pkg .. '.' .. params.data.name) })
          end
        end
      end,
    }

    restore = support.stub(jdtls, {
      client = function()
        return client
      end,
    })

    local ns = vim.lsp.diagnostic.get_namespace(client.id)
    vim.diagnostic.set(ns, buf, { unresolved('List'), unresolved('Query') })
  end)

  after_each(function()
    restore()
    vim.diagnostic.reset(vim.lsp.diagnostic.get_namespace(client.id), buf)
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  local function settle()
    vim.wait(200, function()
      return false
    end)
  end

  it('drops a resolved import that comes back after the file changed', function()
    impl.resolve_all(buf)
    settle()

    vim.api.nvim_buf_set_lines(buf, 3, 3, false, { '    // typed while jdtls was busy' })
    resolves[1]()

    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
    assert.is_nil(text:find('import ', 1, true))
  end)

  it('adds one import at a time, so the second never lands on lines the first moved', function()
    impl.resolve_all(buf)
    settle()

    assert.equal(1, #resolves)

    resolves[1]()

    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local imports = vim.tbl_filter(function(l)
      return l:match('^import ')
    end, lines)

    assert.equal(1, #imports)
    assert.equal('package com.example.bookshelf.repository;', lines[1])
  end)
end)
