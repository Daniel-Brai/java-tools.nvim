---@mod java-tools.tools.refactor.impl refactorings through jdtls
---
---@brief [[
---Extract, inline, change signature, move and the rest, with the prompts jdtls needs.
---@brief ]]

local async = require('java-tools.core.async')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

local function client_of(buf)
  return require('java-tools.core.jdtls').client(buf)
end

local function format_opts(buf)
  return {
    tabSize = vim.lsp.util.get_effective_tabstop(buf),
    insertSpaces = vim.bo[buf].expandtab,
  }
end

---Code action params for the cursor or a line range.
---@param buf integer
---@param opts? { range: integer, line1: integer, line2: integer }
---@return table
function M.params(buf, opts)
  local params

  if opts and opts.range == 2 then
    -- A visual selection: use the exact marks when they belong to these lines.
    local s, e = vim.api.nvim_buf_get_mark(buf, '<'), vim.api.nvim_buf_get_mark(buf, '>')

    if s[1] == opts.line1 and e[1] == opts.line2 then
      local last = vim.api.nvim_buf_get_lines(buf, e[1] - 1, e[1], false)[1] or ''
      local ecol = math.min(e[2] + 1, #last)
      params = vim.lsp.util.make_given_range_params({ s[1], s[2] }, { e[1], ecol }, buf, 'utf-16')
      -- make_given_range_params counts the end column inclusively; send the exclusive end.
      params.range['end'] = util.to_lsp(last, e[1] - 1, ecol, 'utf-16')
    else
      local last = vim.api.nvim_buf_get_lines(buf, opts.line2 - 1, opts.line2, false)[1] or ''
      params = {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = {
          start = { line = opts.line1 - 1, character = 0 },
          ['end'] = util.to_lsp(last, opts.line2 - 1, #last, 'utf-16'),
        },
      }
    end
  else
    params = vim.lsp.util.make_range_params(0, 'utf-16')
  end

  params.context = { diagnostics = {}, triggerKind = 1 }

  return params
end

local function is_empty(range)
  return range.start.line == range['end'].line and range.start.character == range['end'].character
end

---Applies what java/getRefactorEdit or java/move returns, then runs its follow-up command.
---@param client vim.lsp.Client
---@param result table|nil
---@param buf integer
---@param name? string Use this name when jdtls asks for a rename afterwards.
local function apply_result(client, result, buf, name)
  if not result then
    return
  end

  if result.errorMessage and not result.edit then
    util.error(result.errorMessage)
    return
  end

  if result.edit then
    vim.lsp.util.apply_workspace_edit(result.edit, 'utf-16')
  end

  if result.command then
    client:exec_cmd(result.command, { bufnr = buf, rename_to = name })
  elseif name then
    vim.lsp.buf.rename(name, { name = 'jdtls' })
  end
end

---Sends java/getRefactorEdit, asking before refactorings jdtls flags as risky.
---@param client vim.lsp.Client
---@param params table
---@param buf integer
---@param name? string
local function refactor_edit(client, params, buf, name)
  local err, result = async.request(client, 'java/getRefactorEdit', params, buf)

  if err then
    util.error('Refactoring failed: ' .. (err.message or vim.inspect(err)))
    return
  end

  if result and result.confirmationToken then
    if not ui.confirm('This may change behavior: ' .. (result.errorMessage or '') .. '. Continue?') then
      return
    end

    params.confirmationToken = result.confirmationToken
    err, result = async.request(client, 'java/getRefactorEdit', params, buf)

    if err then
      util.error('Refactoring failed: ' .. (err.message or vim.inspect(err)))
      return
    end
  end

  if not result then
    util.warn(('Cannot %s here'):format(params.command:gsub('(%u)', ' %1'):lower()))
    return
  end

  apply_result(client, result, buf, name)
end

---Asks jdtls which expressions the cursor could mean and picks one.
---@return table|nil selection
local function infer(client, command, params, buf)
  local err, choices = async.request(client, 'java/inferSelection', { command = command, context = params }, buf)

  if err or not choices or #choices == 0 then
    util.warn('Nothing here to ' .. command:gsub('(%u)', ' %1'):lower())
    return nil
  end

  return ui.pick_one(choices, 'Which expression', function(c)
    return c.name
  end, true)
end

---@param scopes string[]|nil
local function pick_scope(scopes)
  if not scopes or #scopes == 0 then
    return nil, true
  end

  local s = ui.pick_one(scopes, 'Initialize the field in', nil, true)

  return s, s ~= nil
end

---Runs one of jdtls' refactoring commands.
---@param command string extractMethod, extractVariable, extractConstant, extractField, extractInterface, ...
---@param buf integer
---@param params table code action params
---@param info? table command info jdtls sent with the code action
---@param name? string|fun(): string Rename the result to this afterwards.
function M.apply(command, buf, params, info, name)
  local client = client_of(buf)

  if not client then
    util.warn('jdtls is not running for this buffer')
    return
  end

  async.run(function()
    local args = {}

    if command == 'extractField' then
      if is_empty(params.range) then
        local expr = infer(client, command, params, buf)

        if not expr then
          return
        end

        local scope, ok = pick_scope(expr.params)

        if not ok then
          return
        end

        if scope then
          table.insert(args, scope)
        end

        table.insert(args, expr)
      else
        local scope, ok = pick_scope(info and info.initializedScopes)

        if not ok then
          return
        end

        if scope then
          table.insert(args, scope)
        end
      end
    elseif command == 'convertVariableToField' then
      local scope, ok = pick_scope(info and info.initializedScopes)

      if not ok then
        return
      end

      if scope then
        table.insert(args, scope)
      end
    elseif
      vim.list_contains(
        { 'extractMethod', 'extractVariable', 'extractVariableAllOccurrence', 'extractConstant' },
        command
      )
    then
      if is_empty(params.range) then
        local expr = infer(client, command, params, buf)

        if not expr then
          return
        end

        table.insert(args, expr)
      end
    elseif command == 'extractInterface' then
      local err, status = async.request(client, 'java/checkExtractInterfaceStatus', params, buf)

      if err or not status then
        util.error('Cannot extract an interface here')
        return
      end

      local members = ui.pick_many(status.members or {}, 'Members of the interface', function(m)
        return m.parameters and ('%s(%s)'):format(m.name, table.concat(m.parameters, ', ')) or m.name
      end)

      if not members or #members == 0 then
        return
      end

      local iname = ui.input('Interface name', status.subTypeName)

      if not iname then
        return
      end

      local dests = vim.tbl_get(status, 'destinationResponse', 'destinations') or {}
      table.sort(dests, function(a, b)
        return (a.isParentOfSelectedFile and 0 or 1) < (b.isParentOfSelectedFile and 0 or 1)
      end)
      local dest = ui.pick_one(dests, 'Package', function(d)
        return (d.isParentOfSelectedFile and '* ' or '') .. d.displayName .. '  ' .. (d.path or '')
      end, true)

      if not dest then
        return
      end

      args = {
        vim.tbl_map(function(m)
          return m.handleIdentifier
        end, members),
        iname,
        dest,
      }
    elseif command == 'changeSignature' then
      return M.change_signature(client, buf, params, info)
    end

    local n = type(name) == 'function' and name() or name

    refactor_edit(client, {
      command = command,
      context = params,
      options = format_opts(buf),
      commandArguments = args,
    }, buf, type(n) == 'string' and n ~= '' and n or nil)
  end)
end

---The `java.action.applyRefactoringCommand` client command.
---@param cmd lsp.Command
---@param ctx table
function M.client_command(cmd, ctx)
  local args = cmd.arguments or {}
  local command, params, info = args[1], args[2], args[3]
  local buf = ctx.bufnr or vim.api.nvim_get_current_buf()
  params = (type(params) == 'table' and params.textDocument) and params or ctx.params

  if
    command == 'moveFile'
    or command == 'moveInstanceMethod'
    or command == 'moveStaticMember'
    or command == 'moveType'
  then
    return M.move(command, buf, params, info)
  end

  M.apply(command, buf, params, info)
end

---`java.action.rename`: jdtls put the cursor somewhere new and wants a rename there.
---@param cmd lsp.Command
---@param ctx table
function M.rename_at(cmd, ctx)
  local target = (cmd.arguments or {})[1]

  if type(target) ~= 'table' or not target.uri then
    return
  end

  local buf = vim.uri_to_bufnr(target.uri)

  if buf ~= vim.api.nvim_get_current_buf() then
    return
  end

  local text = util.buf_text(buf)
  -- jdtls counts the offset in UTF-16 code units of the whole document.
  local byte = vim.str_byteindex(text, 'utf-16', target.offset, false)
  local row, col = util.offset_to_pos(text, byte + 1)
  pcall(vim.api.nvim_win_set_cursor, 0, { row + 1, col })

  -- One rename, a moment after the edit, so jdtls has the edited text first.
  -- With a name given up front it renames straight away instead of asking.
  vim.defer_fn(function()
    if vim.api.nvim_get_current_buf() == buf then
      vim.lsp.buf.rename(ctx and ctx.rename_to or nil, { name = 'jdtls' })
    end
  end, 50)
end

---Searches symbols for move destinations.
local function search_types(client, buf, project_name)
  local err, res =
    async.request(client, 'java/searchSymbols', { query = '*', projectName = project_name, sourceOnly = true }, buf)

  if err then
    util.error(err.message)
    return {}
  end

  return res or {}
end

---Move refactorings: a file to a package, a type, a static member or an instance method.
function M.move(command, buf, params, info)
  local client = client_of(buf)

  if not client then
    return
  end

  async.run(function()
    local function do_move(move_params)
      local err, result = async.request(client, 'java/move', move_params, buf)

      if err then
        util.error('Move failed: ' .. (err.message or vim.inspect(err)))
        return
      end

      apply_result(client, result, buf)
    end

    if command == 'moveFile' then
      local uri = (info and info.uri) or params.textDocument.uri
      local err, res = async.request(
        client,
        'java/getMoveDestinations',
        { moveKind = 'moveResource', sourceUris = { uri }, params = vim.NIL },
        buf
      )

      if err or not res or not res.destinations then
        util.error('No packages to move to: ' .. (err and err.message or (res and res.errorMessage) or ''))
        return
      end

      local dests = vim.tbl_filter(function(d)
        return not d.isDefaultPackage
      end, res.destinations)
      local dest = ui.pick_one(dests, 'Move to package', function(d)
        local set = (d.path or ''):match('src/(%a+)/') or ''
        return ('%s%s  %s %s'):format(d.isParentOfSelectedFile and '* ' or '', d.displayName, d.project or '', set)
      end)

      if dest then
        do_move {
          moveKind = 'moveResource',
          sourceUris = { uri },
          params = params,
          destination = dest,
          updateReferences = true,
        }
      end
    elseif command == 'moveInstanceMethod' then
      local err, res = async.request(
        client,
        'java/getMoveDestinations',
        { moveKind = 'moveInstanceMethod', sourceUris = { params.textDocument.uri }, params = params },
        buf
      )

      if err or not res or not res.destinations or #res.destinations == 0 then
        util.error('No destinations: ' .. (err and err.message or (res and res.errorMessage) or ''))
        return
      end

      local dest = ui.pick_one(res.destinations, 'Move method to', function(d)
        return (d.isField and 'field ' or 'parameter ') .. d.type .. ' ' .. d.name
      end)

      if dest then
        do_move {
          moveKind = 'moveInstanceMethod',
          sourceUris = { params.textDocument.uri },
          params = params,
          destination = dest,
          updateReferences = true,
        }
      end
    elseif command == 'moveStaticMember' or command == 'moveType' then
      local kind = command

      if command == 'moveType' then
        local kinds = info and info.supportedDestinationKinds or { 'newFile', 'class' }
        local pick = ui.pick_one(kinds, 'Move type', function(k)
          return k == 'newFile' and 'To a new file' or 'Into another class'
        end, true)

        if not pick then
          return
        end

        if pick == 'newFile' then
          return do_move { moveKind = 'moveTypeToNewFile', sourceUris = { params.textDocument.uri }, params = params }
        end

        kind = 'moveTypeToClass'
      end

      local symbols = search_types(client, buf, info and info.projectName)
      local enclosing = info and info.enclosingTypeName
      symbols = vim.tbl_filter(function(s)
        local full = s.containerName and (s.containerName .. '.' .. s.name) or s.name
        return full ~= enclosing
      end, symbols)

      local dest = ui.pick_one(symbols, 'Move to class', function(s)
        return (s.containerName and (s.containerName .. '.') or '') .. s.name
      end)

      if dest then
        do_move { moveKind = kind, sourceUris = { params.textDocument.uri }, params = params, destination = dest }
      end
    end
  end)
end

---Change signature in an editable float. Leaving it (`:w`, `q` or closing) applies the change.
function M.change_signature(client, buf, params, info)
  local cmd_name = 'changeSignature'
  local sig = info

  if not sig or not sig.methodIdentifier then
    local err, res = async.request(client, 'java/getChangeSignatureInfo', params, buf)

    if err or not res then
      util.error('Cannot change the signature here')
      return
    end

    if res.errorMessage then
      util.warn(res.errorMessage)
      return
    end

    sig = res
  end

  local lines = {
    'Access: ' .. (sig.modifier or 'public'),
    'Name: ' .. sig.methodName,
    'Return: ' .. sig.returnType,
    'Parameters:',
  }

  for _, p in ipairs(sig.parameters or {}) do
    table.insert(lines, ('- %d: %s %s'):format(p.originalIndex, p.type, p.name))
  end

  table.insert(lines, 'Exceptions:')

  for _, e in ipairs(sig.exceptions or {}) do
    table.insert(lines, ('- %s'):format(type(e) == 'table' and e.type or e))
  end

  vim.list_extend(lines, {
    '',
    '# Edit, then :w to apply or :q! to cancel.',
    '# Existing parameter:  - <index>: <type> <name>   (keep the index, reorder lines freely)',
    '# New parameter:       - <type> <name> <default value>',
    '# Exception:           - <type>',
  })

  local ebuf = vim.api.nvim_create_buf(false, true)
  vim.bo[ebuf].buftype = 'acwrite'
  vim.bo[ebuf].bufhidden = 'wipe'
  pcall(vim.api.nvim_buf_set_name, ebuf, 'java-tools://change-signature/' .. sig.methodName)
  vim.api.nvim_buf_set_lines(ebuf, 0, -1, false, lines)
  vim.bo[ebuf].modified = false

  local width = math.min(100, math.floor(vim.o.columns * 0.8))
  local height = math.min(#lines + 2, math.floor(vim.o.lines * 0.7))
  vim.api.nvim_open_win(ebuf, true, {
    relative = 'editor',
    border = 'rounded',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    title = ' Change signature ',
    title_pos = 'center',
  })
  vim.bo[ebuf].filetype = 'java-tools-signature'

  vim.api.nvim_create_autocmd('BufWriteCmd', {
    buffer = ebuf,
    callback = function()
      local parsed = M.parse_signature(vim.api.nvim_buf_get_lines(ebuf, 0, -1, false), sig)
      vim.bo[ebuf].modified = false
      vim.cmd('close')

      async.run(function()
        refactor_edit(client, {
          command = cmd_name,
          context = params,
          options = format_opts(buf),
          commandArguments = {
            sig.methodIdentifier,
            false,
            parsed.name,
            parsed.access,
            parsed.return_type,
            parsed.parameters,
            parsed.exceptions,
            false,
          },
        }, buf)
      end)
    end,
  })
end

---Reads the change-signature buffer back. Pure, for the specs.
---@param lines string[]
---@param sig table the original signature info
---@return { access: string, name: string, return_type: string, parameters: table[], exceptions: table[] }
function M.parse_signature(lines, sig)
  local out = {
    access = sig.modifier,
    name = sig.methodName,
    return_type = sig.returnType,
    parameters = {},
    exceptions = {},
  }
  local section
  local next_index = #(sig.parameters or {})

  for _, line in ipairs(lines) do
    if line:match('^#') or line == '' then
      goto continue
    end

    if line:match('^Access:') then
      out.access = vim.trim(line:sub(8))
    elseif line:match('^Name:') then
      out.name = vim.trim(line:sub(6))
    elseif line:match('^Return:') then
      out.return_type = vim.trim(line:sub(8))
    elseif line:match('^Parameters:') then
      section = 'parameters'
    elseif line:match('^Exceptions:') then
      section = 'exceptions'
    elseif section == 'parameters' and line:match('^%- ') then
      local idx, ptype, pname = line:match('^%- (%d+):%s*(.-)%s+([%w_$]+)%s*$')

      if idx then
        table.insert(out.parameters, { originalIndex = tonumber(idx), type = ptype, name = pname })
      else
        local t, n, default = line:match('^%- (%S+)%s+([%w_$]+)%s*(.*)$')

        if t then
          table.insert(out.parameters, { originalIndex = next_index, type = t, name = n, defaultValue = default })
          next_index = next_index + 1
        end
      end
    elseif section == 'exceptions' and line:match('^%- ') then
      local t = vim.trim(line:sub(3))
      local handle

      for _, e in ipairs(sig.exceptions or {}) do
        if type(e) == 'table' and e.type == t then
          handle = e.typeHandleIdentifier
        end
      end

      table.insert(out.exceptions, { type = t, typeHandleIdentifier = handle })
    end

    ::continue::
  end

  return out
end

---Organize imports, asking when a name is ambiguous.
---@param buf integer
function M.organize_imports(buf)
  local client = client_of(buf)

  if not client then
    return
  end

  async.run(function()
    local params = M.params(buf)
    local err, edit = async.request(client, 'java/organizeImports', params, buf)

    if err then
      util.error('Organize imports: ' .. (err.message or vim.inspect(err)))
      return
    end

    if edit then
      vim.lsp.util.apply_workspace_edit(edit, 'utf-16')
    end
  end)
end

---Runs the first code action of a kind (inline, introduce parameter, ...).
---@param kind string
---@param title_pattern? string
---@param opts? table range options
function M.code_action(kind, title_pattern, opts)
  local buf = vim.api.nvim_get_current_buf()
  local params = M.params(buf, opts)

  vim.lsp.buf.code_action {
    context = { only = { kind }, diagnostics = {} },
    range = opts and opts.range == 2 and {
      start = { opts.line1, 0 },
      ['end'] = { opts.line2, #(vim.api.nvim_buf_get_lines(buf, opts.line2 - 1, opts.line2, false)[1] or '') },
    } or nil,
    filter = function(a)
      return title_pattern == nil or (a.title or ''):lower():find(title_pattern) ~= nil
    end,
    apply = true,
  }

  return params
end

return M
