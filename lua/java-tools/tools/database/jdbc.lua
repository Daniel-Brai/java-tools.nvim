---@mod java-tools.tools.database.jdbc the JDBC helper process
---
---@brief [[
---Runs `JavaToolsDb.java`, a small JDK-only program next to this file, as a
---long-lived process per project. It is compiled once into stdpath('cache'), so it
---starts in well under a second, and keeps one connection per datasource open, so
---queries come back without a reconnect.
---
---Requests and answers are lines of JSON over stdin and stdout, matched by id.
---Everything here is asynchronous: callbacks run on the main loop.
---
---The classpath holds the driver jars of the databases in use. Connecting to a
---database whose driver is missing restarts the helper with it added.
---@brief ]]

local ui = require('java-tools.core.ui')
local util = require('java-tools.core.util')

local M = {}

local SOURCE = vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, 'S').source:sub(2)), 'JavaToolsDb.java')

---@class java-tools.db.Proc
---@field sys vim.SystemObj
---@field jars string[]
---@field pending table<integer, fun(msg: table)>
---@field queue string[] Lines sent before the helper said it was ready.
---@field ready boolean
---@field drivers string[]
---@field next_id integer
---@field partial string
---@field connected table<string, table> Connection info by source id.
---@field connects table<string, table> The connect request of each source, replayed after a restart.
---@field log string[]

---@type table<string, java-tools.db.Proc>
local procs = {}

---@param cb fun(cmd: string[]|nil, err: string|nil) the java command before the classpath
local function helper_cmd(cb)
  local runtimes = require('java-tools.core.runtimes')
  local java = runtimes.server_java()

  if not java then
    return cb(nil, 'No JDK 21 or newer found to run the database helper')
  end

  local src = util.read_file(SOURCE)

  if not src then
    return cb(nil, 'JavaToolsDb.java is missing from the plugin')
  end

  local out = vim.fs.joinpath(
    vim.fn.stdpath('cache') --[[@as string]],
    'java-tools',
    'db',
    'helper-' .. vim.fn.sha256(src):sub(1, 12)
  )

  if util.exists(vim.fs.joinpath(out, 'JavaToolsDb.class')) then
    return cb({ java, '-XX:+UseSerialGC', '-Xss512k', '-XX:TieredStopAtLevel=1', '-cp' }, nil, out)
  end

  local javac = vim.fs.joinpath(vim.fs.dirname(java), util.is_win and 'javac.exe' or 'javac')

  if vim.fn.executable(javac) ~= 1 then
    -- A JRE has no javac. Java's source launcher still runs the file directly.
    return cb({ java, '-XX:+UseSerialGC', SOURCE, '--classpath-from-env' }, nil, nil)
  end

  vim.fn.mkdir(out, 'p')
  vim.system({ javac, '-nowarn', '-d', out, SOURCE }, { text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        cb(nil, 'Could not compile the database helper: ' .. (res.stderr or ''))
      else
        cb({ java, '-XX:+UseSerialGC', '-Xss512k', '-XX:TieredStopAtLevel=1', '-cp' }, nil, out)
      end
    end)
  end)
end

---@param proc java-tools.db.Proc
---@param line string
local function on_line(proc, line)
  -- Nulls stay vim.NIL, so a NULL cell keeps its place in a row.
  local ok, msg = pcall(vim.json.decode, line)

  if not ok then
    msg = nil
  end

  if type(msg) ~= 'table' then
    table.insert(proc.log, line)
    return
  end

  if msg.id == 0 and msg.ready then
    proc.ready = true
    proc.drivers = msg.drivers or {}

    for _, l in ipairs(proc.queue) do
      proc.sys:write(l)
    end

    proc.queue = {}
    return
  end

  local cb = proc.pending[msg.id]
  proc.pending[msg.id] = nil

  if cb then
    cb(msg)
  end
end

---Starts the helper for `root` with these jars, stopping an older one.
---@param root string
---@param jars string[]
---@param cb fun(proc: java-tools.db.Proc|nil, err: string|nil)
local function start(root, jars, cb)
  helper_cmd(function(cmd, err, classes)
    if not cmd then
      return cb(nil, err)
    end

    local old = procs[root]

    if old then
      M.stop(root)
    end

    local cp = vim.list_extend(classes and { classes } or {}, jars)
    local argv = vim.deepcopy(cmd)
    local env

    if classes then
      table.insert(argv, table.concat(cp, util.sep))
      table.insert(argv, 'JavaToolsDb')
    else
      -- Source-launcher mode: the classpath goes through the environment.
      table.remove(argv)
      env = { CLASSPATH = table.concat(cp, util.sep) }
    end

    ---@type java-tools.db.Proc
    local proc = {
      jars = jars,
      pending = {},
      queue = {},
      ready = false,
      drivers = {},
      next_id = 0,
      partial = '',
      connected = {},
      connects = {},
      log = {},
    }

    local ok, sys = pcall(vim.system, argv, {
      stdin = true,
      env = env,
      cwd = root,
      stdout = function(_, data)
        if not data then
          return
        end

        vim.schedule(function()
          local text = proc.partial .. data
          local last = 1

          for line, stop in text:gmatch('([^\n]*)\n()') do
            on_line(proc, line)
            last = stop
          end

          proc.partial = text:sub(last)
        end)
      end,
      stderr = function(_, data)
        if data then
          vim.schedule(function()
            table.insert(proc.log, data)

            if #proc.log > 200 then
              table.remove(proc.log, 1)
            end
          end)
        end
      end,
    }, function(res)
      vim.schedule(function()
        if procs[root] == proc then
          procs[root] = nil
        end

        for id, pcb in pairs(proc.pending) do
          proc.pending[id] = nil
          pcb { id = id, ok = false, error = 'the database helper stopped (exit ' .. res.code .. ')' }
        end
      end)
    end)

    if not ok then
      return cb(nil, tostring(sys))
    end

    proc.sys = sys
    procs[root] = proc

    -- Connections of the process this one replaces come back on their own.
    if old then
      for id, msg in pairs(old.connects) do
        proc.connects[id] = msg
        M.send(root, vim.deepcopy(msg), function(res)
          if res.ok then
            proc.connected[id] = res
          end
        end)
      end
    end

    cb(proc)
  end)
end

---Sends a request to the helper of `root` and calls back with the answer.
---@param root string
---@param msg table without id
---@param cb fun(res: table)
---@return integer|nil id
function M.send(root, msg, cb)
  local proc = procs[root]

  if not proc then
    cb { ok = false, error = 'not connected' }
    return nil
  end

  proc.next_id = proc.next_id + 1
  msg.id = proc.next_id
  proc.pending[msg.id] = cb
  local line = vim.json.encode(msg) .. '\n'

  if proc.ready then
    proc.sys:write(line)
  else
    table.insert(proc.queue, line)
  end

  return msg.id
end

---Makes sure the helper of `root` has these jars on its classpath.
---@param root string
---@param jars string[]
---@param cb fun(proc: java-tools.db.Proc|nil, err: string|nil)
function M.ensure(root, jars, cb)
  local proc = procs[root]

  if proc then
    local missing = vim.tbl_filter(function(j)
      return not vim.list_contains(proc.jars, j)
    end, jars)

    if #missing == 0 then
      return cb(proc)
    end

    -- Keep the drivers of the old process so its other connections can come back.
    jars = vim.list_extend(vim.deepcopy(proc.jars), missing)
  end

  start(root, jars, cb)
end

local session_passwords = require('java-tools.tools.database.sources').session_passwords

---Connects a datasource, finding its driver and asking for a password when needed.
---@param root string
---@param src java-tools.db.Source
---@param cb fun(info: table|nil, err: string|nil)
function M.connect(root, src, cb)
  local proc = procs[root]

  if proc and proc.connected[src.id] then
    return cb(proc.connected[src.id])
  end

  local sources = require('java-tools.tools.database.sources')
  local driver = sources.driver_for(src.url)

  if not driver then
    return cb(nil, 'No known driver for ' .. src.url)
  end

  local function with_jars(jars)
    M.ensure(root, jars, function(p, err)
      if not p then
        return cb(nil, err)
      end

      local password = src.password or session_passwords[src.id]

      local function go(pw)
        local msg = {
          op = 'connect',
          conn = src.id,
          url = src.url,
          user = src.user,
          password = pw,
          driver = src.driver or driver.class,
        }

        M.send(root, vim.deepcopy(msg), function(res)
          if not res.ok then
            -- A wrong or missing password: ask once, then try again.
            local auth = (res.error or ''):lower()

            if
              pw == nil
              and src.saved
              and (auth:find('password') or auth:find('authentication') or auth:find('access denied'))
            then
              ui.prompt({ prompt = 'Password for ' .. src.name .. ': ' }, function(typed)
                if typed then
                  session_passwords[src.id] = typed
                  go(typed)
                else
                  cb(nil, res.error)
                end
              end)

              return
            end

            return cb(nil, res.error)
          end

          if pw and not src.password then
            session_passwords[src.id] = pw
          end

          p.connected[src.id] = res
          p.connects[src.id] = msg
          cb(res)
        end)
      end

      go(password)
    end)
  end

  require('java-tools.tools.database.drivers').find(root, driver, function(jars)
    if #jars > 0 then
      return with_jars(jars)
    end

    vim.ui.select({ 'Download it from Maven Central', 'Cancel' }, {
      prompt = ('No %s JDBC driver in the project or the local Maven/Gradle caches'):format(driver.name),
    }, function(choice)
      if choice ~= 'Download it from Maven Central' then
        return cb(nil, 'No ' .. driver.name .. ' driver')
      end

      require('java-tools.tools.database.drivers').download(driver, function(jar, err)
        if not jar then
          return cb(nil, err)
        end

        with_jars { jar }
      end)
    end)
  end)
end

---Whether a source is connected right now.
---@param root string
---@param id string
---@return table|nil info
function M.connected(root, id)
  local proc = procs[root]
  return proc and proc.connected[id]
end

---Runs SQL on a connected source.
---@param root string
---@param src java-tools.db.Source
---@param sql string
---@param max integer
---@param cb fun(res: table)
---@return integer|nil request id, for cancel
function M.query(root, src, sql, max, cb)
  return M.send(root, { op = 'query', conn = src.id, sql = sql, max = max }, cb)
end

---@param root string
---@param cursor string
---@param max integer
---@param cb fun(res: table)
function M.fetch(root, cursor, max, cb)
  M.send(root, { op = 'fetch', cursor = cursor, max = max }, cb)
end

---@param root string
---@param id integer
function M.cancel(root, id)
  M.send(root, { op = 'cancel', target = id }, function() end)
end

---@param root string
---@param src java-tools.db.Source
---@param what 'schemas'|'tables'|'columns'|'indexes'|'keys'
---@param args table catalog, schema, table
---@param cb fun(res: table)
function M.meta(root, src, what, args, cb)
  M.send(root, vim.tbl_extend('force', { op = 'meta', conn = src.id, what = what }, args), cb)
end

---@param root string
---@param src java-tools.db.Source
function M.disconnect(root, src)
  local proc = procs[root]

  if proc and proc.connected[src.id] then
    proc.connected[src.id] = nil
    proc.connects[src.id] = nil
    M.send(root, { op = 'disconnect', conn = src.id }, function() end)
  end
end

---Stops the helper of a project, closing its connections.
---@param root string
function M.stop(root)
  local proc = procs[root]
  procs[root] = nil

  if proc and proc.sys then
    pcall(function()
      proc.sys:write(nil)
    end)

    vim.defer_fn(function()
      pcall(function()
        proc.sys:kill(15)
      end)
    end, 2000)
  end
end

---Stderr of the helper, for troubleshooting.
---@param root string
---@return string[]
function M.log(root)
  return procs[root] and procs[root].log or {}
end

-- Leaving Neovim closes stdin, and the helper closes its connections.
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = vim.api.nvim_create_augroup('java-tools.database.jdbc', { clear = true }),
  callback = function()
    for root in pairs(procs) do
      M.stop(root)
    end
  end,
})

return M
