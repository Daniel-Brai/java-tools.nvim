---@mod java-tools.tools.database.redis_ui Redis key browser and console
---
---@brief [[
---The key browser lists keys matching a pattern (SCAN, never KEYS), with their
---type and TTL.
---
---Keys in the browser:
---  <CR>  show the value, laid out for its type
---  /     change the pattern
---  r     reload
---  dd    delete the key (asks first)
---  R     rename the key
---  t     set the TTL in seconds (-1 removes it)
---  c     open the command console
---  q     close, ? help
---
---In the console, <CR> on a line runs it like redis-cli and prints the reply below.
---@brief ]]

local redis = require('java-tools.tools.database.redis')
local resp = require('java-tools.tools.database.resp')
local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

local MAX_KEYS = 5000

local function config()
  return require('java-tools.config.internal').tool('database')
end

---@class java-tools.db.RedisBrowser
---@field buf integer
---@field src java-tools.db.Source
---@field pattern string
---@field keys { name: string, type?: string, ttl?: integer }[]
---@field truncated boolean

local ns = vim.api.nvim_create_namespace('java-tools.database.redis')

---@param ttl integer|nil
---@return string
local function ttl_text(ttl)
  if not ttl or ttl == -1 then
    return ''
  end

  if ttl == -2 then
    return 'gone'
  end

  if ttl >= 86400 then
    return ('%dd'):format(math.floor(ttl / 86400))
  elseif ttl >= 3600 then
    return ('%dh'):format(math.floor(ttl / 3600))
  elseif ttl >= 60 then
    return ('%dm'):format(math.floor(ttl / 60))
  end

  return ttl .. 's'
end

---@param b java-tools.db.RedisBrowser
local function render(b)
  if not vim.api.nvim_buf_is_valid(b.buf) then
    return
  end

  local header = ('%s db %d · %s · %d keys%s · ? keys'):format(
    b.src.name,
    b.src.db or 0,
    b.pattern,
    #b.keys,
    b.truncated and '+' or ''
  )
  local lines = { header }
  local width = 0

  for _, k in ipairs(b.keys) do
    width = math.max(width, math.min(60, vim.fn.strdisplaywidth(k.name)))
  end

  for _, k in ipairs(b.keys) do
    table.insert(lines, ('%-' .. width .. 's  %-7s %s'):format(k.name, k.type or '…', ttl_text(k.ttl)))
  end

  vim.bo[b.buf].modifiable = true
  vim.api.nvim_buf_set_lines(b.buf, 0, -1, false, lines)
  vim.bo[b.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(b.buf, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(b.buf, ns, 0, 0, { end_col = #header, hl_group = 'Title' })

  for i = 2, #lines do
    local col = #b.keys[i - 1].name < width and width or #b.keys[i - 1].name
    pcall(vim.api.nvim_buf_set_extmark, b.buf, ns, i - 1, col, { end_col = #lines[i], hl_group = 'Comment' })
  end
end

---Loads keys, then their types and TTLs in one pipelined batch.
---@param b java-tools.db.RedisBrowser
local function reload(b)
  b.keys = {}
  render(b)

  redis.scan(b.src, b.pattern, config().redis_max_keys or MAX_KEYS, function(keys, err, truncated)
    if not keys then
      util.error('Redis: ' .. tostring(err))
      return
    end

    b.truncated = truncated
    b.keys = vim.tbl_map(function(k)
      return { name = k }
    end, keys)
    render(b)

    local left = #b.keys * 2

    if left == 0 then
      return
    end

    for _, k in ipairs(b.keys) do
      redis.call(b.src, { 'TYPE', k.name }, function(t)
        k.type = type(t) == 'string' and t or '?'
        left = left - 1

        if left == 0 then
          render(b)
        end
      end)
      redis.call(b.src, { 'TTL', k.name }, function(t)
        k.ttl = type(t) == 'number' and t or nil
        left = left - 1

        if left == 0 then
          render(b)
        end
      end)
    end
  end)
end

---@param b java-tools.db.RedisBrowser
---@return { name: string, type?: string }|nil
local function current(b)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  return b.keys[row - 1]
end

---Pretty JSON when a string holds JSON.
---@param s string
---@return string[], string filetype
local function maybe_json(s)
  if s:match('^%s*[{%[]') then
    local ok, v = pcall(vim.json.decode, s)

    if ok then
      local pok, pretty = pcall(vim.json.encode, v, { indent = '  ' })

      if pok then
        return vim.split(pretty, '\n', { plain = true }), 'json'
      end
    end
  end

  return vim.split(s, '\n', { plain = true }), 'text'
end

---Shows the value of a key, laid out for its type.
---@param src java-tools.db.Source
---@param key string
---@param kind string
function M.show_value(src, key, kind)
  local function open(lines, ft)
    util.scratch('java-tools://redis/' .. key, lines, { filetype = ft, split = 'botright vnew' })
  end

  local function pairs_view(reply, header)
    local lines = { header }

    for i = 1, #reply, 2 do
      table.insert(lines, ('%s  %s'):format(tostring(reply[i]), tostring(reply[i + 1]):gsub('\n', '↵')))
    end

    open(lines, 'text')
  end

  if kind == 'string' then
    redis.call(src, { 'GET', key }, function(v)
      if type(v) == 'string' then
        local lines, ft = maybe_json(v)
        open(lines, ft)
      else
        open(resp.format(v), 'text')
      end
    end)
  elseif kind == 'hash' then
    redis.call(src, { 'HGETALL', key }, function(v)
      pairs_view(v, '# hash ' .. key .. ' (field  value)')
    end)
  elseif kind == 'list' then
    redis.call(src, { 'LRANGE', key, 0, 999 }, function(v)
      local lines = { '# list ' .. key .. ' (first 1000)' }

      for i, item in ipairs(type(v) == 'table' and v or {}) do
        table.insert(lines, ('%4d  %s'):format(i - 1, tostring(item):gsub('\n', '↵')))
      end

      open(lines, 'text')
    end)
  elseif kind == 'set' then
    redis.call(src, { 'SSCAN', key, 0, 'COUNT', 1000 }, function(v)
      local lines = { '# set ' .. key }

      for _, item in ipairs(type(v) == 'table' and v[2] or {}) do
        table.insert(lines, tostring(item))
      end

      open(lines, 'text')
    end)
  elseif kind == 'zset' then
    redis.call(src, { 'ZRANGE', key, 0, 999, 'WITHSCORES' }, function(v)
      local lines = { '# sorted set ' .. key .. ' (score  member)' }

      for i = 1, #v, 2 do
        table.insert(lines, ('%s  %s'):format(tostring(v[i + 1]), tostring(v[i])))
      end

      open(lines, 'text')
    end)
  elseif kind == 'stream' then
    redis.call(src, { 'XREVRANGE', key, '+', '-', 'COUNT', 200 }, function(v)
      open(vim.list_extend({ '# stream ' .. key .. ' (newest 200)' }, resp.format(v)), 'text')
    end)
  elseif kind == 'ReJSON-RL' then
    redis.call(src, { 'JSON.GET', key }, function(v)
      open(type(v) == 'string' and (maybe_json(v)) or resp.format(v), 'json')
    end)
  else
    redis.call(src, { 'DUMP', key }, function(v)
      open({ '# ' .. kind .. ' ' .. key, ('%d bytes serialized'):format(type(v) == 'string' and #v or 0) }, 'text')
    end)
  end
end

local HELP = {
  '<CR>  show the value',
  '/     change the pattern',
  'r     reload',
  'dd    delete the key',
  'R     rename the key',
  't     set the TTL (-1 removes it)',
  'c     command console',
  'q     close',
}

---Opens the key browser of a Redis source.
---@param root string
---@param src java-tools.db.Source
function M.open(root, src)
  redis.connect(src, function(client, err)
    if not client then
      util.error(('Redis %s: %s'):format(src.name, err))
      return
    end

    vim.cmd('botright vertical 60split')
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, buf)
    vim.bo[buf].bufhidden = 'wipe'
    vim.bo[buf].filetype = 'java-tools-redis'
    pcall(vim.api.nvim_buf_set_name, buf, 'java-tools://redis/' .. src.id)
    vim.wo.number = false
    vim.wo.cursorline = true
    vim.wo.wrap = false

    ---@type java-tools.db.RedisBrowser
    local b = { buf = buf, src = src, pattern = '*', keys = {}, truncated = false }

    local function map(lhs, fn, desc)
      vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true, desc = desc })
    end

    local function show()
      local k = current(b)

      if k then
        M.show_value(src, k.name, k.type or 'string')
      end
    end

    map('<CR>', show, 'Show value')
    map('<2-LeftMouse>', show, 'Show value')
    map('/', function()
      ui.prompt({ prompt = 'Pattern: ', default = b.pattern }, function(p)
        if p and p ~= '' then
          b.pattern = p
          reload(b)
        end
      end)
    end, 'Filter')
    map('r', function()
      reload(b)
    end, 'Reload')
    map('dd', function()
      local k = current(b)

      if not k then
        return
      end

      vim.ui.select({ 'Delete', 'Cancel' }, { prompt = 'Delete ' .. k.name .. '?' }, function(c)
        if c == 'Delete' then
          redis.call(src, { 'DEL', k.name }, function()
            reload(b)
          end)
        end
      end)
    end, 'Delete key')
    map('R', function()
      local k = current(b)

      if not k then
        return
      end

      ui.prompt({ prompt = 'Rename to: ', default = k.name }, function(new)
        if new and new ~= '' and new ~= k.name then
          redis.call(src, { 'RENAMENX', k.name, new }, function(r)
            if r == 0 then
              util.warn(new .. ' already exists')
            elseif type(r) == 'table' and r.err then
              util.error(r.err)
            end

            reload(b)
          end)
        end
      end)
    end, 'Rename key')
    map('t', function()
      local k = current(b)

      if not k then
        return
      end

      ui.prompt({ prompt = 'TTL in seconds (-1 for none): ', default = tostring(k.ttl or -1) }, function(v)
        local n = tonumber(v)

        if not n then
          return
        end

        redis.call(src, n < 0 and { 'PERSIST', k.name } or { 'EXPIRE', k.name, n }, function()
          reload(b)
        end)
      end)
    end, 'Set TTL')
    map('c', function()
      M.console(root, src)
    end, 'Console')
    map('q', '<cmd>close<cr>', 'Close')
    map('?', function()
      vim.lsp.util.open_floating_preview(HELP, 'text', { border = 'rounded', title = ' Redis ' })
    end, 'Help')

    reload(b)
  end)
end

---Runs the command on the cursor line of a console and writes the reply below it.
---@param buf integer
---@param src java-tools.db.Source
function M.run_line(buf, src)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
  line = vim.trim(line:gsub('^>%s*', ''))

  if line == '' or line:match('^#') then
    return
  end

  local args = resp.split_command(line)
  local t0 = vim.uv.hrtime()

  redis.call(src, args, function(reply)
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end

    local out = resp.format(reply, '  ')
    table.insert(out, ('  # %.1f ms'):format((vim.uv.hrtime() - t0) / 1e6))
    table.insert(out, '')
    vim.api.nvim_buf_set_lines(buf, row, row, false, out)

    -- Leave the cursor on a fresh line for the next command.
    local after = row + #out

    if after >= vim.api.nvim_buf_line_count(buf) then
      vim.api.nvim_buf_set_lines(buf, after, after, false, { '' })
    end

    for _, win in ipairs(util.wins_of(buf)) do
      pcall(vim.api.nvim_win_set_cursor, win, { after + 1, 0 })
    end
  end)
end

---Opens the command console of a Redis source.
---@param root string
---@param src java-tools.db.Source
function M.console(root, src)
  local _ = root
  vim.cmd('botright new')
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  pcall(vim.api.nvim_buf_set_name, buf, 'java-tools://redis-console/' .. src.id)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    '# ' .. src.name .. ' · type a command, <CR> runs the line',
    '',
  })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })

  vim.keymap.set('n', '<CR>', function()
    M.run_line(buf, src)
  end, { buffer = buf, desc = 'Run the Redis command on this line' })
  vim.keymap.set('i', '<CR>', function()
    vim.cmd.stopinsert()
    vim.schedule(function()
      M.run_line(buf, src)
    end)
  end, { buffer = buf, desc = 'Run the Redis command on this line' })
end

return M
