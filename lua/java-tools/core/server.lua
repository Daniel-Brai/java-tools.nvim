---@mod java-tools.server the in-process language server
---
---@brief [[
---A language server that runs inside Neovim, named `java-tools`. It has no process of
---its own: tools register providers and it answers completion, hover, definition,
---references, code actions, code lenses and diagnostics with them.
---
---That way what java-tools knows (JPQL, Flyway schemas, Thymeleaf models, Maven
---coordinates) reaches any completion plugin and every |lsp| feature, and it
---shows up next to jdtls without a second keymap.
---
---It attaches to the filetypes the providers ask for.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

M.NAME = 'java-tools'

-- How long hover waits for providers that ask other servers.
local HOVER_WAIT = 1500

---@class java-tools.server.Ctx
---@field buf integer
---@field path string
---@field filetype string
---@field text string Whole buffer.
---@field lines string[]
---@field row integer 0-based cursor row, when the request has a position.
---@field col integer 0-based byte column.
---@field line string Text of the cursor line.
---@field before string Text of the cursor line before the cursor.
---@field position? lsp.Position
---@field root string Project root.

---@return { tool: java-tools.Tool, provider: java-tools.ServerProvider }[]
local function providers()
  local list = {}

  require('java-tools.core.tools').each('server', function(tool, provider)
    table.insert(list, { tool = tool, provider = provider })
  end)

  return list
end

---@param provider java-tools.ServerProvider
---@param ft string
local function applies(provider, ft)
  return provider.filetypes == nil or vim.list_contains(provider.filetypes, ft)
end

---@return string[]
function M.filetypes()
  local fts = { java = true }

  for _, p in ipairs(providers()) do
    for _, ft in ipairs(p.provider.filetypes or {}) do
      fts[ft] = true
    end
  end

  return vim.tbl_keys(fts)
end

---@param uri string
---@param position? lsp.Position
---@return java-tools.server.Ctx|nil
function M.ctx(uri, position)
  local buf = vim.uri_to_bufnr(uri)

  if not vim.api.nvim_buf_is_loaded(buf) then
    return nil
  end

  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local path = vim.api.nvim_buf_get_name(buf)
  local ctx = {
    buf = buf,
    path = path,
    filetype = vim.bo[buf].filetype,
    lines = lines,
    text = table.concat(lines, '\n'),
    root = require('java-tools.core.jdtls').root(path),
    position = position,
  }

  if position then
    local row, col = util.to_byte(buf, position, 'utf-16')
    ctx.row = row
    ctx.col = col
    ctx.line = lines[row + 1] or ''
    ctx.before = ctx.line:sub(1, col)
  end

  return ctx --[[@as java-tools.server.Ctx]]
end

---Calls `field` on every provider for the buffer's filetype and joins the lists.
---@param field string
---@param ctx java-tools.server.Ctx
---@param ... any
---@return any[]
local function gather(field, ctx, ...)
  local out = {}

  for _, p in ipairs(providers()) do
    local fn = p.provider[field]

    if fn and applies(p.provider, ctx.filetype) then
      local ok, res = pcall(fn, ctx, ...)

      if not ok then
        vim.notify(('java-tools: %s.server.%s: %s'):format(p.tool.name, field, res), vim.log.levels.DEBUG)
      elseif type(res) == 'table' then
        vim.list_extend(out, res)
      end
    end
  end

  return out
end

local function trigger_characters()
  local chars = { '.', '"', "'", ':', '/', '{', '$', '@', '#', '*', ' ', '<', '(' }

  for _, p in ipairs(providers()) do
    for _, c in ipairs(p.provider.trigger_characters or {}) do
      if not vim.list_contains(chars, c) then
        table.insert(chars, c)
      end
    end
  end

  return chars
end

local function command_ids()
  local ids = {}

  for _, p in ipairs(providers()) do
    for id in pairs(p.provider.commands or {}) do
      table.insert(ids, id)
    end
  end

  return ids
end

local function run_command(params)
  for _, p in ipairs(providers()) do
    local fn = (p.provider.commands or {})[params.command]

    if fn then
      return fn(params.arguments or {}, params)
    end
  end
end

---Request handlers, by method.
---@type table<string, fun(params: table): any>
local methods = {
  ['initialize'] = function()
    return {
      capabilities = {
        textDocumentSync = { openClose = true, change = 1, save = { includeText = false } },
        completionProvider = { triggerCharacters = trigger_characters(), resolveProvider = false },
        hoverProvider = true,
        definitionProvider = true,
        referencesProvider = true,
        codeActionProvider = { resolveProvider = false },
        codeLensProvider = { resolveProvider = false },
        executeCommandProvider = { commands = command_ids() },
      },
      serverInfo = { name = M.NAME },
    }
  end,

  ['shutdown'] = function()
    return vim.NIL
  end,

  ['textDocument/completion'] = function(params)
    local ctx = M.ctx(params.textDocument.uri, params.position)

    if not ctx then
      return {}
    end

    return { isIncomplete = true, items = gather('completion', ctx) }
  end,

  ['textDocument/hover'] = function(params)
    local ctx = M.ctx(params.textDocument.uri, params.position)

    if not ctx then
      return vim.NIL
    end

    -- A provider answers with markdown, or with a function that calls back with it
    -- later, like one that asks another server first. The reply waits for all of
    -- them, never longer than HOVER_WAIT.
    return {
      later = function(reply)
        local parts = {}
        local pending = 0
        local sent = false

        local function finish()
          if sent then
            return
          end

          sent = true
          local text = {}

          for _, part in ipairs(parts) do
            if part and part ~= '' then
              table.insert(text, part)
            end
          end

          reply(#text > 0 and { contents = { kind = 'markdown', value = table.concat(text, '\n\n---\n\n') } } or nil)
        end

        for _, p in ipairs(providers()) do
          if p.provider.hover and applies(p.provider, ctx.filetype) then
            local ok, md = pcall(p.provider.hover, ctx)
            local slot = #parts + 1
            parts[slot] = false

            if ok and type(md) == 'function' then
              pending = pending + 1
              pcall(md, function(value)
                parts[slot] = value or false
                pending = pending - 1

                if pending == 0 then
                  finish()
                end
              end)
            elseif ok then
              parts[slot] = md or false
            end
          end
        end

        if pending == 0 then
          finish()
        else
          vim.defer_fn(finish, HOVER_WAIT)
        end
      end,
    }
  end,

  ['textDocument/definition'] = function(params)
    local ctx = M.ctx(params.textDocument.uri, params.position)
    return ctx and gather('definition', ctx) or {}
  end,

  ['textDocument/references'] = function(params)
    local ctx = M.ctx(params.textDocument.uri, params.position)
    return ctx and gather('references', ctx) or {}
  end,

  ['textDocument/codeAction'] = function(params)
    local ctx = M.ctx(params.textDocument.uri, params.range.start)
    return ctx and gather('code_actions', ctx, params.range) or {}
  end,

  ['textDocument/codeLens'] = function(params)
    local ctx = M.ctx(params.textDocument.uri)
    return ctx and gather('code_lens', ctx) or {}
  end,

  ['workspace/executeCommand'] = function(params)
    local res = run_command(params)
    return res == nil and vim.NIL or res
  end,
}

local dispatchers ---@type vim.lsp.rpc.Dispatchers|nil

---Recomputes diagnostics of a buffer and publishes them.
---@param buf integer
function M.diagnose(buf)
  if not dispatchers or not vim.api.nvim_buf_is_loaded(buf) then
    return
  end

  local uri = vim.uri_from_bufnr(buf)
  local ctx = M.ctx(uri)

  if not ctx then
    return
  end

  dispatchers.notification('textDocument/publishDiagnostics', { uri = uri, diagnostics = gather('diagnostics', ctx) })
end

local diagnose_later = {} ---@type table<integer, function>

local function schedule_diagnose(buf)
  if not diagnose_later[buf] then
    diagnose_later[buf] = util.debounce(400, function()
      M.diagnose(buf)
    end)
  end

  diagnose_later[buf]()
end

---Recomputes diagnostics of every attached buffer, after a project model changed.
function M.diagnose_all()
  local client = vim.lsp.get_clients({ name = M.NAME })[1]

  if client then
    for buf in pairs(client.attached_buffers) do
      schedule_diagnose(buf)
    end
  end
end

---Refreshes code lenses of every attached buffer.
function M.refresh_lens()
  local client = vim.lsp.get_clients({ name = M.NAME })[1]

  if client then
    for buf in pairs(client.attached_buffers) do
      pcall(vim.lsp.codelens.refresh, { bufnr = buf })
    end
  end
end

local notifications = {
  ['textDocument/didOpen'] = function(params)
    schedule_diagnose(vim.uri_to_bufnr(params.textDocument.uri))
  end,
  ['textDocument/didChange'] = function(params)
    schedule_diagnose(vim.uri_to_bufnr(params.textDocument.uri))
  end,
  ['textDocument/didSave'] = function(params)
    schedule_diagnose(vim.uri_to_bufnr(params.textDocument.uri))
  end,
}

---The in-process transport: an RPC client object built from the method tables.
---@param d vim.lsp.rpc.Dispatchers
---@return vim.lsp.rpc.PublicClient
local function start(d)
  dispatchers = d
  local closing = false
  local id = 0

  return {
    request = function(method, params, callback)
      id = id + 1
      local fn = methods[method]

      vim.schedule(function()
        if not fn then
          callback(nil, nil)
          return
        end

        local ok, res = pcall(fn, params or {})

        if ok and type(res) == 'table' and res.later then
          res.later(function(value)
            callback(nil, value)
          end)
        elseif ok then
          -- Over a real pipe JSON null decodes to nil, and Neovim's handlers expect
          -- that. vim.NIL would reach them as a table to index and crash hover.
          callback(nil, res ~= vim.NIL and res or nil)
        else
          callback({ code = -32603, message = tostring(res) }, nil)
        end
      end)

      return true, id
    end,
    notify = function(method, params)
      local fn = notifications[method]

      if fn then
        vim.schedule(function()
          pcall(fn, params or {})
        end)
      elseif method == 'exit' then
        closing = true
        dispatchers = nil
        vim.schedule(function()
          d.on_exit(0, 0)
        end)
      end

      return true
    end,
    is_closing = function()
      return closing
    end,
    terminate = function()
      closing = true
    end,
  }
end

function M.enable()
  if M.enabled then
    return
  end

  M.enabled = true

  vim.lsp.config(M.NAME, {
    cmd = start,
    filetypes = M.filetypes(),
    root_dir = function(buf, on_dir)
      local path = vim.api.nvim_buf_get_name(buf)

      if path ~= '' and not path:match('^%a+://') then
        on_dir(require('java-tools.core.jdtls').root(path))
      end
    end,
    -- One server for every project. Providers find the root of each buffer themselves.
    -- Neovim asks this about every running client, so it must check the name.
    reuse_client = function(client)
      return client.name == M.NAME
    end,
  })
  -- Enabling also attaches to buffers that are already open.
  vim.lsp.enable(M.NAME)
end

---The transport, for specs.
M._start = start

return M
