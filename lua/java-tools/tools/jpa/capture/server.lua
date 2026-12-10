---@mod java-tools.tools.jpa.capture.server the socket the application writes to
---
---@brief [[
---Listens on a free port of 127.0.0.1 for the helper inside the application. The first line
---the helper sends must be the token handed to it through the logpoint, or the connection is
---closed: another local process can't feed records in. Only one connection is accepted.
---
---Lines are decoded as they arrive and reach the callback in batches, one per chunk read,
---on the main loop.
---@brief ]]

local M = {}

local MAX_LINE = 4 * 1024 * 1024
local MAX_QUEUED = 32
local AUTH_TIMEOUT = 5000

---@class java-tools.capture.Server
---@field port integer
---@field token string
---@field send fun(line: string)
---@field close fun()

---@param on_messages fun(msgs: table[]) Decoded lines, in order.
---@param on_close fun() The application closed the connection, or it failed.
---@return java-tools.capture.Server|nil, string|nil err
function M.listen(on_messages, on_close)
  local server = vim.uv.new_tcp()
  local ok, err = server:bind('127.0.0.1', 0)

  if not ok then
    server:close()
    return nil, 'Could not open a local port for the capture: ' .. tostring(err)
  end

  local token = vim.fn.sha256(vim.uv.random(32) or tostring(vim.uv.hrtime())):sub(1, 32)
  local client ---@type uv.uv_tcp_t|nil
  local closed = false

  local function close()
    if closed then
      return
    end

    closed = true

    if client and not client:is_closing() then
      client:close()
    end

    if not server:is_closing() then
      server:close()
    end
  end

  local function lost()
    if not closed then
      close()
      vim.schedule(on_close)
    end
  end

  server:listen(1, function(listen_err)
    if listen_err or client then
      -- A second connection is refused by accepting and closing it.
      local extra = vim.uv.new_tcp()
      server:accept(extra)
      extra:close()
      return
    end

    client = vim.uv.new_tcp()
    server:accept(client)

    local authed, pending = false, ''
    local queued, reading = 0, true
    local on_read

    -- The helper sends its token right away. A client that doesn't would hold the only slot.
    vim.defer_fn(function()
      if not authed then
        lost()
      end
    end, AUTH_TIMEOUT)

    on_read = function(read_err, chunk)
      if read_err or not chunk then
        return lost()
      end

      local data = pending == '' and chunk or pending .. chunk
      local msgs, from = {}, 1

      while true do
        local nl = data:find('\n', from, true)

        if not nl then
          break
        end

        local line = data:sub(from, nl - 1)
        from = nl + 1

        if not authed then
          if line ~= token then
            return lost()
          end

          authed = true
        else
          local decoded, msg = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })

          if decoded and type(msg) == 'table' then
            msgs[#msgs + 1] = msg
          end
        end
      end

      pending = data:sub(from)

      -- A token is short and a record ends its line, so a long run without one is not the helper.
      if #pending > (authed and MAX_LINE or 128) then
        return lost()
      end

      if #msgs > 0 then
        queued = queued + 1

        -- While the main loop is busy, a prompt open say, stop reading. The socket fills, the
        -- helper's queue fills, and the application drops records instead of Neovim memory growing.
        if queued >= MAX_QUEUED and reading then
          reading = false
          client:read_stop()
        end

        vim.schedule(function()
          queued = queued - 1

          if not closed then
            on_messages(msgs)

            if not reading and queued < MAX_QUEUED / 4 and not client:is_closing() then
              reading = true
              client:read_start(on_read)
            end
          end
        end)
      end
    end

    client:read_start(on_read)
  end)

  return {
    port = server:getsockname().port,
    token = token,
    send = function(line)
      if client and not closed and not client:is_closing() then
        client:write(line .. '\n')
      end
    end,
    close = close,
  }
end

return M
