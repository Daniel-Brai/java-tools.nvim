---A Java buffer and fake language clients for the lens specs. A fake client answers
---`textDocument/codeLens` and `codeLens/resolve` from tables, and keeps every request it got.
local fixture = require('spec.support.fixture')
local stub = require('spec.support.stub')

local M = {}

---@class java-tools.spec.FakeClient
---@field id integer
---@field name string
---@field lenses lsp.CodeLens[]|nil Answer to codeLens. An error when nil.
---@field resolved? table<string, lsp.Command> Command by lens data, for codeLens/resolve.
---@field requests { method: string, params: table }[]
---@field executed lsp.Command[]
---@field server_capabilities table
---@field supports boolean

---@param id integer
---@param name string
---@param opts { lenses?: lsp.CodeLens[], resolved?: table<string, lsp.Command>, supports?: boolean }
---@return java-tools.spec.FakeClient
function M.client(id, name, opts)
  local client = {
    id = id,
    name = name,
    lenses = opts.lenses,
    resolved = opts.resolved,
    supports = opts.supports ~= false,
    requests = {},
    executed = {},
    server_capabilities = { codeLensProvider = { resolveProvider = opts.resolved ~= nil } },
  }

  function client:request(method, params, handler)
    table.insert(self.requests, { method = method, params = params })

    vim.schedule(function()
      if method == 'textDocument/codeLens' then
        handler(not self.lenses and { code = -32603, message = 'failed' } or nil, self.lenses)
      else
        local command = self.resolved[params.data]
        handler(not command and { code = -32603, message = 'failed' } or nil, command and { command = command })
      end
    end)

    return true
  end

  function client:exec_cmd(command)
    table.insert(self.executed, command)
  end

  return client
end

---A lens on a line.
---@param line integer 0-based
---@param title string|nil Nil leaves it unresolved, with `data`.
---@param command? string
---@param character? integer
---@return lsp.CodeLens
function M.lens(line, title, command, character)
  local pos = { line = line, character = character or 4 }

  return {
    range = { start = pos, ['end'] = pos },
    command = title and { title = title, command = command or 'noop' } or nil,
    data = title == nil and ('lens-' .. line) or nil,
  }
end

---Stubs the clients of every buffer.
---@param clients java-tools.spec.FakeClient[]
---@return fun() restore
function M.attach(clients)
  local by_id = {}

  for _, c in ipairs(clients) do
    by_id[c.id] = c
  end

  local restores = {
    stub.stub(vim.lsp, {
      get_clients = function(filter)
        if filter and filter.method then
          return vim.tbl_filter(function(c)
            return c.supports
          end, clients)
        end

        return clients
      end,
      get_client_by_id = function(id)
        return by_id[id]
      end,
      buf_is_attached = function()
        return true
      end,
    }),
  }

  return function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end
end

---Opens a copy of a fixture file under spec/fixtures/lens as a Java buffer.
---@param name string
---@return integer buf
function M.open(name)
  local path = vim.fn.tempname() .. '/' .. name

  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  vim.fn.writefile(fixture.lines('lens/' .. name), path)
  vim.cmd.edit(vim.fn.fnameescape(path))

  if vim.endswith(name, '.java') then
    vim.bo.filetype = 'java'
  end

  return vim.api.nvim_get_current_buf()
end

---Waits until the buffer shows `count` lens extmarks.
---@param buf integer
---@param count integer
---@return table[] marks
function M.marks(buf, count)
  local ns = require('java-tools.core.lens').ns

  vim.wait(1000, function()
    return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}) == count
  end, 10)

  return vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
end

---The text of a lens extmark.
---@param mark table
---@return string
function M.text(mark)
  return mark[4].virt_text[1][1]
end

return M
