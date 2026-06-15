---@mod java-tools.tools.actuator.client actuator HTTP client
---
---@brief [[
---Talks to Spring Boot Actuator with curl. Several endpoints are fetched by one curl
---process, so a refresh of the whole metrics view costs a single spawn.
---@brief ]]

local config = require('java-tools.config.internal')

local M = {}

local SEP = '\n<<java-tools-end %{http_code}>>\n'

---Base URL of the actuator of an app on a port.
---@param port integer|string
---@return string
function M.base(port)
  local opts = config.tool('actuator')
  local host = opts.host or 'localhost'
  local path = opts.base_path or '/actuator'

  return ('http://%s:%s%s'):format(host, port, path)
end

---Extra curl arguments: auth from `tools.actuator.user` / `password`.
---@return string[]
local function auth()
  local opts = config.tool('actuator')

  if opts.user then
    return { '-u', opts.user .. ':' .. (opts.password or '') }
  end

  return {}
end

---Splits the output of a multi-URL curl into bodies and status codes.
---@param out string
---@return { body: string, code: integer }[]
function M.split(out)
  local parts = {}
  local pos = 1

  while true do
    local s, e, code = out:find('\n<<java%-tools%-end (%d+)>>\n', pos)

    if not s then
      break
    end

    table.insert(parts, {
      body = out:sub(pos, s - 1),
      code = tonumber(code) --[[@as integer]],
    })
    pos = e + 1
  end

  return parts
end

---GETs several paths at once.
---@param port integer|string
---@param paths string[] Paths under the actuator base, like `/metrics/jvm.threads.live`.
---@param cb fun(results: { body: any, code: integer, raw: string }[]|nil, err: string|nil)
function M.get_many(port, paths, cb)
  local cmd = { 'curl', '-s', '--max-time', '3', '-w', SEP }
  vim.list_extend(cmd, auth())

  for _, p in ipairs(paths) do
    table.insert(cmd, M.base(port) .. p)
  end

  vim.system(cmd, { text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 and (res.stdout or '') == '' then
        cb(nil, 'Cannot reach ' .. M.base(port) .. ' (curl ' .. res.code .. ')')
        return
      end

      local out = {}

      for _, part in ipairs(M.split(res.stdout or '')) do
        local ok, body = pcall(vim.json.decode, part.body, { luanil = { object = true, array = true } })
        table.insert(out, { body = ok and body or nil, code = part.code, raw = part.body })
      end

      cb(out)
    end)
  end)
end

---GETs one path.
---@param port integer|string
---@param path string
---@param cb fun(body: any, err: string|nil)
function M.get(port, path, cb)
  M.get_many(port, { path }, function(res, err)
    if not res or not res[1] then
      cb(nil, err or 'no answer')
    elseif res[1].code >= 400 then
      cb(nil, ('HTTP %d from %s%s'):format(res[1].code, M.base(port), path))
    else
      cb(res[1].body)
    end
  end)
end

---POSTs JSON.
---@param port integer|string
---@param path string
---@param data table
---@param cb fun(err: string|nil)
function M.post(port, path, data, cb)
  local cmd = {
    'curl',
    '-s',
    '--max-time',
    '5',
    '-o',
    '/dev/null',
    '-w',
    '%{http_code}',
    '-X',
    'POST',
    '-H',
    'Content-Type: application/json',
    '--data-binary',
    vim.json.encode(data),
  }
  vim.list_extend(cmd, auth())
  table.insert(cmd, M.base(port) .. path)

  vim.system(cmd, { text = true }, function(res)
    vim.schedule(function()
      local code = tonumber(res.stdout or '') or 0

      if code >= 200 and code < 300 then
        cb(nil)
      else
        cb(('HTTP %s from %s%s'):format(res.stdout or '?', M.base(port), path))
      end
    end)
  end)
end

---The port of a running app: the given one, one from the run tool, or nil.
---@return integer|nil
function M.running_port()
  local ok, process = pcall(require, 'java-tools.tools.run.process')

  if not ok then
    return nil
  end

  for i = #process.list(), 1, -1 do
    local app = process.list()[i]

    if app.port and app.status == 'running' then
      return app.port
    end
  end
end

---Resolves a port and calls back with it, asking when nothing is running.
---@param port integer|string|nil
---@param cb fun(port: integer)
function M.with_port(port, cb)
  port = tonumber(port) or M.running_port()

  if port then
    cb(port --[[@as integer]])
    return
  end

  require('java-tools.core.ui').prompt({ prompt = 'Port of the app: ', default = '8080' }, function(input)
    if tonumber(input) then
      cb(tonumber(input) --[[@as integer]])
    end
  end)
end

return M
