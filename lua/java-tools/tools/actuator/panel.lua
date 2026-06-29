---@mod java-tools.tools.actuator.panel live app panel
---
---@brief [[
---A live view of a running Spring Boot app through Actuator. Views:
---
---  1  metrics   heap, non-heap, threads, GC, CPU, uptime, HTTP requests (refreshes every 2s)
---  2  health
---  3  env       property sources and values
---  4  beans
---  5  mappings  every request mapping
---  6  loggers   with `<CR>` to change a level live
---
---  r  refresh    /  filter (env, beans, mappings, loggers)   q  close   ?  help
---
---Metrics refresh only while the panel is on screen.
---@brief ]]

local client = require('java-tools.tools.actuator.client')
local util = require('java-tools.core.util')

local M = {}

local ns = vim.api.nvim_create_namespace('java-tools.actuator')
local VIEWS = { 'metrics', 'health', 'env', 'beans', 'mappings', 'loggers' }

---@class java-tools.actuator.State
local state = {
  buf = nil, ---@type integer|nil
  port = nil, ---@type integer|nil
  view = 'metrics',
  filter = nil, ---@type string|nil
  timer = nil, ---@type uv.uv_timer_t|nil
  rows = {}, ---@type table<integer, any>
  last_error = nil, ---@type string|nil
  history = {}, ---@type table<string, number[]>
}

M.state = state

local function win()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return nil
  end

  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_buf(w) == state.buf then
      return w
    end
  end
end

---@param lines string[]
---@param hls? { [1]: integer, [2]: integer, [3]: integer, [4]: string }[]
local function draw(lines, hls)
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end

  local tabs = {}

  for i, v in ipairs(VIEWS) do
    table.insert(tabs, (v == state.view and '[%d %s]' or ' %d %s '):format(i, v))
  end

  local head = { ('localhost:%s  %s'):format(state.port or '?', table.concat(tabs, ' ')), '' }

  if state.filter then
    head[2] = 'filter: ' .. state.filter
  end

  -- The panel is often narrow, so a long hint wraps instead of running off the edge.
  local error_rows = {}

  if state.last_error then
    local panel_win = vim.fn.bufwinid(state.buf)
    local width = math.max(30, (panel_win ~= -1 and vim.api.nvim_win_get_width(panel_win) or 80) - 2)
    local line = ''

    for word in state.last_error:gmatch('%S+') do
      if line ~= '' and #line + 1 + #word > width then
        table.insert(head, line)
        table.insert(error_rows, #head - 1)
        line = word
      else
        line = line == '' and word or (line .. ' ' .. word)
      end
    end

    table.insert(head, line)
    table.insert(error_rows, #head - 1)
  end

  local all = vim.list_extend(head, lines)

  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, all)
  vim.bo[state.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(state.buf, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(state.buf, ns, 0, 0, { end_col = #all[1], hl_group = 'Title' })

  for _, row in ipairs(error_rows) do
    vim.api.nvim_buf_set_extmark(state.buf, ns, row, 0, { end_col = #all[row + 1], hl_group = 'DiagnosticError' })
  end

  for _, h in ipairs(hls or {}) do
    pcall(vim.api.nvim_buf_set_extmark, state.buf, ns, h[1] + #head, h[2], { end_col = h[3], hl_group = h[4] })
  end
end

---@param bytes number|nil
---@return string
local function mb(bytes)
  if not bytes then
    return '?'
  end

  return ('%.1f MB'):format(bytes / 1048576)
end

---@param secs number|nil
---@return string
local function duration(secs)
  if not secs then
    return '?'
  end

  secs = math.floor(secs)

  return ('%dh %02dm %02ds'):format(secs / 3600, secs % 3600 / 60, secs % 60)
end

---A value of a metric body by statistic name.
---@param body table|nil
---@param stat? string
---@return number|nil
local function stat_of(body, stat)
  for _, m in ipairs(body and body.measurements or {}) do
    if m.statistic == (stat or 'VALUE') then
      return m.value
    end
  end
end

---A tiny sparkline of recent values.
---@param key string
---@param value number|nil
---@return string
local function spark(key, value)
  local h = state.history[key] or {}

  if value then
    table.insert(h, value)

    if #h > 30 then
      table.remove(h, 1)
    end
  end

  state.history[key] = h

  local max = 0

  for _, v in ipairs(h) do
    max = math.max(max, v)
  end

  local bars = { '▁', '▂', '▃', '▄', '▅', '▆', '▇', '█' }
  local out = {}

  for _, v in ipairs(h) do
    table.insert(out, bars[max > 0 and math.max(1, math.ceil(v / max * 8)) or 1])
  end

  return table.concat(out)
end

local METRICS = {
  { key = 'heap_used', path = '/metrics/jvm.memory.used?tag=area:heap' },
  { key = 'heap_max', path = '/metrics/jvm.memory.max?tag=area:heap' },
  { key = 'heap_committed', path = '/metrics/jvm.memory.committed?tag=area:heap' },
  { key = 'nonheap_used', path = '/metrics/jvm.memory.used?tag=area:nonheap' },
  { key = 'threads', path = '/metrics/jvm.threads.live' },
  { key = 'threads_peak', path = '/metrics/jvm.threads.peak' },
  { key = 'gc', path = '/metrics/jvm.gc.pause' },
  { key = 'cpu', path = '/metrics/process.cpu.usage' },
  { key = 'sys_cpu', path = '/metrics/system.cpu.usage' },
  { key = 'uptime', path = '/metrics/process.uptime' },
  { key = 'http', path = '/metrics/http.server.requests' },
  { key = 'classes', path = '/metrics/jvm.classes.loaded' },
  { key = 'db', path = '/metrics/hikaricp.connections.active' },
}

local function render_metrics()
  local paths = vim.tbl_map(function(m)
    return m.path
  end, METRICS)

  client.get_many(state.port, paths, function(res, err)
    if state.view ~= 'metrics' then
      return
    end

    if not res then
      state.last_error = err
      draw {}
      return
    end

    local v = {}

    for i, m in ipairs(METRICS) do
      local r = res[i]

      if r and r.code == 200 then
        v[m.key] = r.body
      elseif r and (r.code == 401 or r.code == 403) then
        state.last_error = ('HTTP %d: the actuator needs credentials. Set tools.actuator.user and password.'):format(
          r.code
        )
      elseif r and r.code == 404 and m.key == 'heap_used' then
        state.last_error =
          'Metrics are not exposed over HTTP. Add management.endpoints.web.exposure.include=* to application.properties, then restart the app.'
      end
    end

    if v.heap_used then
      state.last_error = nil
    end

    local heap = stat_of(v.heap_used)
    local heap_max = stat_of(v.heap_max)
    local cpu = stat_of(v.cpu)
    local reqs = stat_of(v.http, 'COUNT')
    local req_time = stat_of(v.http, 'TOTAL_TIME')
    local lines = {
      ('Heap        %-12s of %-12s committed %-10s %s'):format(
        mb(heap),
        heap_max and heap_max > 0 and mb(heap_max) or 'no limit',
        mb(stat_of(v.heap_committed)),
        spark('heap', heap)
      ),
      ('Non-heap    %s'):format(mb(stat_of(v.nonheap_used))),
      ('Threads     %s live, %s peak   %s'):format(
        stat_of(v.threads) or '?',
        stat_of(v.threads_peak) or '?',
        spark('threads', stat_of(v.threads))
      ),
      ('GC pauses   %s, %.0f ms total, %.0f ms max'):format(
        stat_of(v.gc, 'COUNT') or 0,
        (stat_of(v.gc, 'TOTAL_TIME') or 0) * 1000,
        (stat_of(v.gc, 'MAX') or 0) * 1000
      ),
      ('CPU         process %.1f%%  system %.1f%%   %s'):format(
        (cpu or 0) * 100,
        (stat_of(v.sys_cpu) or 0) * 100,
        spark('cpu', cpu)
      ),
      ('Classes     %s loaded'):format(stat_of(v.classes) or '?'),
      ('Uptime      %s'):format(duration(stat_of(v.uptime))),
      ('HTTP        %s requests, %.1f ms average, %.0f ms max'):format(
        reqs or 0,
        reqs and reqs > 0 and (req_time or 0) / reqs * 1000 or 0,
        (stat_of(v.http, 'MAX') or 0) * 1000
      ),
    }

    if v.db then
      table.insert(lines, ('DB pool     %s active connections'):format(stat_of(v.db) or '?'))
    end

    local hls = {}

    for i in ipairs(lines) do
      table.insert(hls, { i - 1, 0, 11, 'Identifier' })
    end

    draw(lines, hls)
  end)
end

---@param text string
---@return boolean
local function keep(text)
  return not state.filter or text:lower():find(state.filter:lower(), 1, true) ~= nil
end

local function render_health()
  client.get(state.port, '/health', function(body, err)
    if state.view ~= 'health' then
      return
    end

    state.last_error = err

    if not body then
      draw {}
      return
    end

    local lines = { 'Status: ' .. tostring(body.status) }

    for name, comp in pairs(body.components or {}) do
      table.insert(lines, ('  %-20s %s'):format(name, comp.status))

      for k, val in pairs(comp.details or {}) do
        table.insert(lines, ('      %s: %s'):format(k, type(val) == 'table' and vim.json.encode(val) or tostring(val)))
      end
    end

    draw(lines, { { 0, 8, -1, body.status == 'UP' and 'DiagnosticOk' or 'DiagnosticError' } })
  end)
end

local function render_env()
  client.get(state.port, '/env', function(body, err)
    if state.view ~= 'env' then
      return
    end

    state.last_error = err
    local lines, hls = {}, {}

    for _, src in ipairs(body and body.propertySources or {}) do
      local props = {}

      for k, val in pairs(src.properties or {}) do
        local text = ('    %s = %s'):format(k, tostring(val.value))

        if keep(text) then
          table.insert(props, text)
        end
      end

      if #props > 0 then
        table.sort(props)
        table.insert(lines, src.name)
        table.insert(hls, { #lines - 1, 0, #src.name, 'Title' })
        vim.list_extend(lines, props)
      end
    end

    draw(lines, hls)
  end)
end

local function render_beans()
  client.get(state.port, '/beans', function(body, err)
    if state.view ~= 'beans' then
      return
    end

    state.last_error = err
    local lines = {}

    for _, ctx in pairs(body and body.contexts or {}) do
      local names = vim.tbl_keys(ctx.beans or {})
      table.sort(names)

      for _, name in ipairs(names) do
        local b = ctx.beans[name]
        local text = ('%-50s %s'):format(name, b.type or '')

        if keep(text) then
          table.insert(lines, text)
        end
      end
    end

    draw(lines)
  end)
end

local function render_mappings()
  client.get(state.port, '/mappings', function(body, err)
    if state.view ~= 'mappings' then
      return
    end

    state.last_error = err
    local lines = {}

    for _, ctx in pairs(body and body.contexts or {}) do
      local servlets = vim.tbl_get(ctx, 'mappings', 'dispatcherServlets')
        or vim.tbl_get(ctx, 'mappings', 'dispatcherHandlers')
        or {}

      for _, list in pairs(servlets) do
        for _, m in ipairs(list) do
          local cond = vim.tbl_get(m, 'details', 'requestMappingConditions')
          local handler = vim.tbl_get(m, 'details', 'handlerMethod')

          if cond then
            local methods = table.concat(cond.methods or {}, ',')
            local patterns = table.concat(cond.patterns or {}, ' ')
            local target = handler and (handler.className:match('[^.]+$') .. '.' .. handler.name) or ''
            local text = ('%-8s %-45s %s'):format(methods ~= '' and methods or 'ANY', patterns, target)

            if keep(text) then
              table.insert(lines, text)
            end
          end
        end
      end
    end

    table.sort(lines, function(a, b)
      return a:sub(10) < b:sub(10)
    end)

    draw(lines)
  end)
end

local function render_loggers()
  client.get(state.port, '/loggers', function(body, err)
    if state.view ~= 'loggers' then
      return
    end

    state.last_error = err
    state.rows = {}
    state.levels = body and body.levels or {}
    local names = vim.tbl_keys(body and body.loggers or {})
    table.sort(names)
    local lines, hls = {}, {}

    for _, name in ipairs(names) do
      local l = body.loggers[name]
      local text = ('%-60s %-6s %s'):format(name, l.effectiveLevel or '', l.configuredLevel and '(set)' or '')

      if keep(text) then
        table.insert(lines, text)
        state.rows[#lines] = name

        if l.configuredLevel then
          table.insert(hls, { #lines - 1, 61, 67, 'DiagnosticInfo' })
        end
      end
    end

    draw(lines, hls)
  end)
end

local RENDER = {
  metrics = render_metrics,
  health = render_health,
  env = render_env,
  beans = render_beans,
  mappings = render_mappings,
  loggers = render_loggers,
}

function M.refresh()
  if win() and state.port then
    RENDER[state.view]()
  end
end

local function stop_timer()
  if state.timer then
    state.timer:stop()
  end
end

local function start_timer()
  state.timer = state.timer or vim.uv.new_timer()
  state.timer:stop()
  state.timer:start(
    0,
    2000,
    vim.schedule_wrap(function()
      if not win() then
        stop_timer()
      elseif state.view == 'metrics' then
        M.refresh()
      end
    end)
  )
end

---@param view string
local function show(view)
  state.view = view
  state.filter = nil
  state.last_error = nil
  draw { 'Loading…' }

  if view == 'metrics' then
    start_timer()
  else
    stop_timer()
    M.refresh()
  end
end

---Asks for a level and sets the logger under the cursor.
local function set_level()
  local name = state.rows[vim.api.nvim_win_get_cursor(0)[1] - (state.last_error and 3 or 2)]

  if state.view ~= 'loggers' or not name then
    return
  end

  local levels = vim.list_extend({ 'reset' }, state.levels or { 'TRACE', 'DEBUG', 'INFO', 'WARN', 'ERROR', 'OFF' })

  vim.ui.select(levels, { prompt = 'Level of ' .. name }, function(level)
    if not level then
      return
    end

    M.set_level(state.port, name, level, function()
      M.refresh()
    end)
  end)
end

---Sets a logger's level on a running app.
---@param port integer
---@param name string
---@param level string `reset` clears it.
---@param cb? fun()
function M.set_level(port, name, level, cb)
  local data = { configuredLevel = level ~= 'reset' and level or vim.NIL }

  client.post(port, '/loggers/' .. name, data, function(err)
    if err then
      util.error('Could not set the level: ' .. err)
    else
      util.notify(('%s is now %s'):format(name, level))
    end

    if cb then
      cb()
    end
  end)
end

local HELP = {
  '1-6  switch view: metrics health env beans mappings loggers',
  'r    refresh',
  '/    filter',
  '<CR> change the level of a logger (loggers view)',
  'q    close',
}

local function setup()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].filetype = 'javaactuator'
  pcall(vim.api.nvim_buf_set_name, buf, 'java-tools://actuator')

  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true, desc = desc })
  end

  for i, v in ipairs(VIEWS) do
    map(tostring(i), function()
      show(v)
    end, v)
  end

  map('r', M.refresh, 'Refresh')
  map('/', function()
    require('java-tools.core.ui').prompt({ prompt = 'Filter: ', default = state.filter or '' }, function(input)
      state.filter = input ~= '' and input or nil
      M.refresh()
    end)
  end, 'Filter')
  map('<CR>', set_level, 'Change level')
  map('<2-LeftMouse>', set_level, 'Change level')
  map('q', '<cmd>close<cr>', 'Close')
  map('?', function()
    vim.notify(table.concat(HELP, '\n'), vim.log.levels.INFO, { title = 'Actuator' })
  end, 'Help')

  vim.api.nvim_create_autocmd({ 'BufWinLeave', 'BufWipeout' }, { buffer = buf, callback = stop_timer })
  vim.api.nvim_create_autocmd('BufWinEnter', {
    buffer = buf,
    callback = function()
      if state.view == 'metrics' then
        start_timer()
      end
    end,
  })

  return buf
end

---Opens the panel for an app.
---@param port? integer|string
---@param view? string
function M.open(port, view)
  client.with_port(port, function(p)
    if state.port ~= p then
      state.history = {}
    end

    state.port = p

    if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
      state.buf = setup()
    end

    if not win() then
      vim.cmd('botright vsplit')
      vim.api.nvim_win_set_buf(0, state.buf)
      vim.api.nvim_win_set_width(0, math.max(70, math.floor(vim.o.columns * 0.45)))
      vim.wo.number = false
      vim.wo.relativenumber = false
      vim.wo.wrap = false
      vim.wo.signcolumn = 'no'
    end

    show(view or state.view)
  end)
end

function M.close()
  local w = win()

  if w then
    vim.api.nvim_win_close(w, true)
  end

  stop_timer()
end

return M
