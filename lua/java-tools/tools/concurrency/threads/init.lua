---@mod java-tools.tools.concurrency.threads live thread dumps
---
---@brief [[
---Dumps the threads of a running JVM with `jcmd <pid> Thread.dump_to_file -format=json`,
---which, unlike `jstack`, includes virtual threads and the containers and structured
---concurrency scopes they belong to, and shows them grouped, with stacks that fold.
---
---The JVM is the app of the run tool when one is running, else a pick among the JVMs
---`jcmd -l` lists. `jcmd` comes from the project's JDK.
---@brief ]]

local exec = require('java-tools.core.exec')
local util = require('java-tools.core.util')

local M = {}

---@class java-tools.concurrency.Jvm
---@field pid integer
---@field label string
---@field app? string Name of the run tool app it belongs to.

---The jcmd of the JDK the project runs on, or the one on the PATH.
---@param root string
---@return string
function M.jcmd(root)
  local runtimes = require('java-tools.core.runtimes')
  local wanted = require('java-tools.core.version').java(require('java-tools.core.project').get(root).java_version)
  local jdk = wanted and runtimes.jdk(wanted) or runtimes.jdk()
  local candidate = jdk and vim.fs.joinpath(vim.fs.dirname(jdk.java), 'jcmd')

  return candidate and vim.fn.executable(candidate) == 1 and candidate or 'jcmd'
end

---Every pid under `pid` in the process tree, `pid` included.
---@param ps string Output of `ps -e -o pid=,ppid=`.
---@param pid integer
---@return table<integer, boolean>
local function family(ps, pid)
  local out = { [pid] = true }
  local parent_of = {}

  for child, parent in ps:gmatch('(%d+)%s+(%d+)') do
    parent_of[tonumber(child)] = tonumber(parent)
  end

  local changed = true

  while changed do
    changed = false

    for child, parent in pairs(parent_of) do
      if out[parent] and not out[child] then
        out[child], changed = true, true
      end
    end
  end

  return out
end

---The JVMs of a `jcmd -l` listing, the ones that belong to running apps first.
---@param listing string
---@param apps { name: string, family: table<integer, boolean> }[]
---@return java-tools.concurrency.Jvm[]
local function parse_jvms(listing, apps)
  local own, others = {}, {}

  for pid, main in listing:gmatch('(%d+)%s+([^\n]*)') do
    pid = tonumber(pid)

    if not main:find('sun.tools.jcmd.JCmd', 1, true) then
      local jvm = { pid = pid, label = ('%d  %s'):format(pid, main ~= '' and main or 'JVM') }

      for _, app in ipairs(apps) do
        if app.family[pid] then
          jvm.app = app.name
          jvm.label = jvm.label .. ('  (run: %s)'):format(app.name)
        end
      end

      table.insert(jvm.app and own or others, jvm)
    end
  end

  return vim.list_extend(own, others)
end

---The JVMs `jcmd -l` lists, the ones that belong to running apps first. Both commands
---run without blocking, since `jcmd -l` takes a few hundred milliseconds.
---@param root string
---@param cb fun(jvms: java-tools.concurrency.Jvm[])
function M.jvms(root, cb)
  local running = vim.tbl_filter(function(app)
    return app.pid and (app.status == 'running' or app.status == 'starting')
  end, require('java-tools.tools.run.process').list())

  exec.run({ M.jcmd(root), '-l' }, nil, function(listing)
    if #running == 0 then
      return cb(parse_jvms(listing or '', {}))
    end

    exec.run({ 'ps', '-e', '-o', 'pid=,ppid=' }, nil, function(ps)
      local apps = vim.tbl_map(function(app)
        return { name = app.name, family = family(ps or '', app.pid) }
      end, running)

      cb(parse_jvms(listing or '', apps))
    end)
  end)
end

---Dumps the threads of `pid` and calls back with the decoded `threadDump`.
---@param root string
---@param pid integer
---@param cb fun(dump: table|nil, err: string|nil)
function M.dump(root, pid, cb)
  local file = vim.fn.tempname() .. '.json'

  require('java-tools.core.children').system(
    { M.jcmd(root), tostring(pid), 'Thread.dump_to_file', '-format=json', file },
    { text = true },
    function(res)
      vim.schedule(function()
        local text = res.code == 0 and util.read_file(file)
        os.remove(file)

        if not text then
          return cb(nil, (res.stderr ~= '' and res.stderr or res.stdout or 'jcmd failed'):sub(1, 400))
        end

        local ok, decoded = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })

        if not ok or type(decoded) ~= 'table' or not decoded.threadDump then
          return cb(
            nil,
            'jcmd did not write a JSON thread dump. Thread.dump_to_file -format=json needs Java 21 or later.'
          )
        end

        cb(decoded.threadDump)
      end)
    end
  )
end

local NAME = 'java-tools://threads'

---Shows a dump in a split, or a float.
---@param dump table
---@param opts { float?: boolean, refresh: fun() }
function M.show(dump, opts)
  local render = require('java-tools.tools.concurrency.threads.render')
  local lines = render.lines(dump)
  local buf

  if opts.float then
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].bufhidden = 'wipe'
    local width, height = math.floor(vim.o.columns * 0.8), math.floor(vim.o.lines * 0.8)
    vim.api.nvim_open_win(buf, true, {
      relative = 'editor',
      width = width,
      height = height,
      row = math.floor((vim.o.lines - height) / 2),
      col = math.floor((vim.o.columns - width) / 2),
      style = 'minimal',
      border = 'rounded',
      title = ' Threads ',
    })
    vim.keymap.set('n', 'q', '<cmd>close<cr>', { buffer = buf, nowait = true, desc = 'Close' })
  else
    buf = util.scratch(NAME, lines)
  end

  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = 'java-tools-threads'
  vim.keymap.set('n', 'r', opts.refresh, { buffer = buf, nowait = true, desc = 'Dump the threads again' })

  vim.wo.foldmethod = 'expr'
  vim.wo.foldexpr = "v:lua.require'java-tools.tools.concurrency.threads.render'.foldexpr(v:lnum)"
  vim.wo.foldtext = "v:lua.require'java-tools.tools.concurrency.threads.render'.foldtext()"
  vim.wo.foldlevel = 0
end

return M
