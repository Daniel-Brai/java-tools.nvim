---@mod java-tools.tools.jpa.capture statements of a debugged application
---
---@brief [[
---Records every SQL statement an application under the debugger runs, with its values,
---its time, its rows and the place in the project that caused it, and flags N+1 selects.
---Each one can run again in the SQL console, run again as JPQL, or show its plan.
---
---Starting it puts one logpoint on the line of Hibernate that has just acquired a JDBC
---connection. At the next database call of the application, the logpoint loads a small
---helper that swaps the source of connections for one that records, and connects back to
---Neovim. The logpoint is removed right after. From then on the debugger plays no part:
---nothing stops, nothing is evaluated per statement, and the editor never moves.
---
---Stopping, or ending the debug session, closes the connection and the helper puts every
---swapped field back. Only applications on this machine can be captured.
---
---Keys in the capture buffer:
---  <CR>  values and frames of the statement
---  gd    the place in the project that ran it
---  r     run it again in the SQL console
---  R     run its repository method in the JPQL console
---  e     its plan, E the measured plan
---  n     only N+1 selects, or everything
---  p     pause or resume
---  C     clear
---  S     stop capturing
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

local NAME = 'java-tools://capture'
local LOCAL = { ['127.0.0.1'] = true, localhost = true, ['::1'] = true }

---@class java-tools.capture.State
---@field root string
---@field session table The nvim-dap session.
---@field server java-tools.capture.Server
---@field store java-tools.capture.Store
---@field hello? table
---@field paused boolean
---@field stub? string Path of the placeholder source while the logpoint is set.
---@field view? java-tools.capture.View
---@field restore fun() Gives the session its own output handler back.

---@type java-tools.capture.State|nil
local active

---@type { store: java-tools.capture.Store, hello?: table, root: string }|nil
local last

---Package prefixes of the project, so frames of the project are told from the rest.
---@param root string
---@return string
local function packages(root)
  local seen = {}

  for _, file in pairs(require('java-tools.java.index').model(root).files) do
    if file.package and file.package:match('^[%w_.]+$') then
      seen[file.package] = true
    end
  end

  local list = vim.tbl_keys(seen)
  table.sort(list)

  local out = {}

  for _, p in ipairs(list) do
    if not (#out > 0 and vim.startswith(p .. '.', out[#out])) then
      out[#out + 1] = p .. '.'
    end
  end

  return table.concat(out, ',')
end

---The logpoint expression: loads the helper once per JVM and installs it. It must hold no
---closing brace, since the adapter ends the expression there.
---@param dir string
---@param address string
---@return string|nil
local function expression(dir, address)
  local path = (dir .. '/'):gsub('\\', '/')

  if path:find('[}"]') then
    return nil
  end

  return table.concat {
    'System.getProperty("java-tools.capture") != null ? "java-tools-capture installed" : ',
    '((java.lang.reflect.Method) new java.net.URLClassLoader(',
    ('java.util.List.of(new java.io.File("%s").toURI().toURL()).toArray(new java.net.URL[0]), '):format(path),
    'ClassLoader.getPlatformClassLoader()).loadClass("JavaToolsCapture")',
    '.getMethod("install", Object.class, String.class))',
    ('.invoke(null, this, "%s")'):format(address),
  }
end

---@param st java-tools.capture.State
---@param breakpoints table[]
---@param cb? fun(err: any)
local function logpoint(st, breakpoints, cb)
  st.session:request('setBreakpoints', { source = { path = st.stub }, breakpoints = breakpoints }, function(err)
    if cb then
      cb(err)
    end
  end)
end

---@param st java-tools.capture.State
local function remove_logpoint(st)
  if st.stub then
    logpoint(st, {})
    st.stub = nil
  end
end

---@return string
local function header()
  local st = active or last

  if not st then
    return ''
  end

  local h = st.hello or {}
  local s = st.store
  local status = active
      and (active.paused and 'paused' or (h.product and 'capturing' or 'waiting for the next database call'))
    or 'stopped'

  return ('%s  %s %s  Hibernate %s  %d statements, %d N+1%s  [? keys]'):format(
    status,
    h.product or '',
    (h.version or ''):match('^[^ ]*'),
    h.hibernate or '?',
    s.count,
    s.nplus1,
    s.dropped > 0 and (', ' .. s.dropped .. ' dropped') or ''
  )
end

---Stops capturing. The records stay in the buffer.
---@param why? string
function M.stop(why)
  local st = active

  if not st then
    return
  end

  active = nil
  last = { store = st.store, hello = st.hello, root = st.root }

  st.restore()
  pcall(remove_logpoint, st)
  st.server.send('stop')
  st.server.close()

  if st.view then
    require('java-tools.tools.jpa.capture.view').changed(st.view)
  end

  if why then
    util.notify(why)
  end
end

---@param st java-tools.capture.State
---@param msgs table[]
local function received(st, msgs)
  if not st.hello and msgs[1] and msgs[1].t == 'hello' then
    st.hello = table.remove(msgs, 1)
    remove_logpoint(st)
    util.notify(('Capturing the SQL of %s, through its %s'):format(st.hello.product or 'the app', st.hello.wrapped))
  end

  local store = require('java-tools.tools.jpa.capture.store')
  local added, removed, flagged = store.add(st.store, msgs)

  if st.view and (added > 0 or removed > 0) then
    vim.list_extend(st.view.flagged, flagged)
    require('java-tools.tools.jpa.capture.view').changed(st.view)
  end
end

---Opens the capture buffer.
---@param st java-tools.capture.State|table
local function open_view(st)
  local view = require('java-tools.tools.jpa.capture.view').open(NAME, st.store, header)
  st.view = view
  require('java-tools.tools.jpa.capture.keys').set(view, function()
    return active or last
  end, M)
end

---Pauses or resumes recording. Paused, the application records nothing at all.
function M.pause()
  local st = active

  if not st then
    return util.warn('Nothing is being captured')
  end

  st.paused = not st.paused
  st.server.send(st.paused and 'pause' or 'resume')

  if st.view then
    require('java-tools.tools.jpa.capture.view').changed(st.view)
  end
end

---@param st java-tools.capture.State
---@param jars string[]
local function install(st, jars)
  local hook = require('java-tools.tools.jpa.capture.hook')
  local jar = hook.jar(jars)

  if not jar then
    return M.stop('The capture needs Hibernate, and hibernate-core is not on the classpath of this project')
  end

  hook.line(jar, function(line, err)
    if active ~= st then
      return
    end

    if not line then
      return M.stop(err)
    end

    require('java-tools.tools.jpa.capture.build').classes(function(dir, build_err)
      if active ~= st then
        return
      end

      local expr = dir and expression(dir, ('%d:%s:%s'):format(st.server.port, st.server.token, packages(st.root)))

      if not expr then
        return M.stop(build_err or 'The cache folder of Neovim has a character the capture cannot pass on')
      end

      st.stub = hook.stub(line)
      logpoint(st, { { line = line, logMessage = '{' .. expr .. '}' } }, function(bp_err)
        if bp_err then
          M.stop('The debugger refused the capture: ' .. tostring(bp_err.message or bp_err))
        end
      end)
    end)
  end)
end

---Starts capturing the debug session of the current project, or stops.
function M.toggle()
  if active then
    return M.stop('Capture stopped')
  end

  local ok, dap = pcall(require, 'dap')
  local session = ok and dap.session()

  if not session or session.config.type ~= 'java' then
    return util.warn('Start or attach a Java debug session first, then capture its SQL')
  end

  if session.config.request == 'attach' and not LOCAL[session.config.hostName or 'localhost'] then
    return util.warn('Only applications on this machine can be captured')
  end

  local buf = vim.api.nvim_get_current_buf()
  local root = require('java-tools.core.project').root_of(buf)

  if vim.bo[buf].filetype ~= 'java' then
    buf = vim.iter(vim.api.nvim_list_bufs()):find(function(b)
      return vim.bo[b].filetype == 'java' and vim.startswith(vim.api.nvim_buf_get_name(b), root)
    end) or buf
  end

  local st ---@type java-tools.capture.State

  local server, err = require('java-tools.tools.jpa.capture.server').listen(function(msgs)
    received(st, msgs)
  end, function()
    if active == st then
      M.stop('The application closed the capture')
    end
  end)

  if not server then
    return util.error(err)
  end

  st = {
    root = root,
    session = session,
    server = server,
    store = require('java-tools.tools.jpa.capture.store').new(),
    paused = false,
  }
  active = st

  -- The logpoint's own line is ours, not the application's.
  local own = rawget(session, 'event_output')
  local output = session.event_output

  local function filtered(self, body)
    local text = body.output or ''

    if not text:find('java-tools-capture', 1, true) then
      return output(self, body)
    end

    if text:find('java-tools-capture failed', 1, true) and active == st then
      M.stop('The capture could not start: ' .. vim.trim((text:gsub('^.-failed ', ''))))
    end
  end

  session.event_output = filtered
  st.restore = function()
    if rawget(session, 'event_output') == filtered then
      session.event_output = own
    end
  end

  open_view(st)

  require('java-tools.tools.jpa.console.classpath').resolve(root, buf, function(cp, cp_err)
    vim.schedule(function()
      if active ~= st then
        return
      end

      if not cp then
        return M.stop(cp_err)
      end

      install(st, cp.all)
    end)
  end)

  dap.listeners.before.event_terminated['java-tools.capture'] = function(s)
    if active and active.session == s then
      M.stop('The debug session ended, so the capture stopped')
    end
  end
  dap.listeners.before.disconnect['java-tools.capture'] = dap.listeners.before.event_terminated['java-tools.capture']
end

---Opens the capture buffer of the running or the last capture.
function M.show()
  local st = active or last

  if not st then
    return util.warn('Nothing was captured yet. Start with :Java jpa capture during a debug session')
  end

  open_view(st)
end

return M
