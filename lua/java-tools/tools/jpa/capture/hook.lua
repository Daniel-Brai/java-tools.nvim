---@mod java-tools.tools.jpa.capture.hook where the capture installs itself
---
---@brief [[
---The capture needs one line of Hibernate to put a logpoint on: the line of
---`LogicalConnectionManagedImpl.acquireConnectionIfNeeded` right after it stores the JDBC
---connection it acquired. The line moves between Hibernate versions, so it is read from the
---project's own hibernate-core jar with javap: the first line whose code starts after the
---`putfield physicalConnection`. That holds from Hibernate 5.2 to 7.
---
---The debug adapter only accepts breakpoints by source file, and a library class may have no
---source. A small placeholder file with the same package and class name, and a statement on
---that line, tells the adapter which class and line are meant.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

M.CLASS = 'org.hibernate.resource.jdbc.internal.LogicalConnectionManagedImpl'

local METHOD = 'acquireConnectionIfNeeded()'

local cache = {} ---@type table<string, integer> Line by jar path, size and time.

---The line to hook in the javap output of the class, or nil and why.
---@param javap string `javap -p -c -l` of the class
---@return integer|nil line, string|nil err
function M.parse(javap)
  local inside, stored = false, nil
  local best_pc, best_line

  for line in vim.gsplit(javap, '\n', { plain = true }) do
    if not inside then
      inside = line:find(METHOD, 1, true) ~= nil and line:find('(', 1, true) ~= nil
    elseif line == '' then
      if stored then
        break
      end
    else
      local pc = line:match('^%s*(%d+): putfield.*Field physicalConnection:')

      if pc and not stored then
        stored = tonumber(pc)
      end

      local number, start = line:match('^%s*line (%d+): (%d+)$')
      start = tonumber(start)

      if stored and start and start > stored and (not best_pc or start < best_pc) then
        best_pc, best_line = start, tonumber(number)
      end
    end
  end

  if not inside then
    return nil, 'This Hibernate has no ' .. METHOD .. ' in LogicalConnectionManagedImpl'
  end

  if not best_line then
    return nil, 'This Hibernate stores its connection in a way the capture does not know'
  end

  return best_line
end

---The hibernate-core jar among the jars of a classpath.
---@param jars string[]
---@return string|nil
function M.jar(jars)
  for _, jar in ipairs(jars) do
    if vim.fs.basename(jar):find('^hibernate%-core.*%.jar$') then
      return jar
    end
  end
end

---Finds the line in a jar. Calls back on the main loop.
---@param jar string
---@param cb fun(line: integer|nil, err: string|nil)
function M.line(jar, cb)
  local stat = vim.uv.fs_stat(jar)

  if not stat then
    return cb(nil, jar .. ' is gone')
  end

  local key = ('%s|%d|%d'):format(jar, stat.size, stat.mtime.sec)

  if cache[key] then
    return cb(cache[key])
  end

  local java = require('java-tools.core.runtimes').server_java()
  local javap = java and vim.fs.joinpath(vim.fs.dirname(java), util.is_win and 'javap.exe' or 'javap')

  if not javap or vim.fn.executable(javap) ~= 1 then
    return cb(nil, 'The capture needs javap, from a JDK 21 or newer')
  end

  vim.system({ javap, '-p', '-c', '-l', '-cp', jar, M.CLASS }, { text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        return cb(nil, 'javap could not read ' .. vim.fs.basename(jar) .. ': ' .. (res.stderr or ''))
      end

      local line, err = M.parse(res.stdout)
      cache[key] = line
      cb(line, err)
    end)
  end)
end

---Writes the placeholder source of the hooked class with a statement on `line`, and returns
---its path. The file is the same for every project with that line.
---@param line integer
---@return string
function M.stub(line)
  local dir = vim.fs.joinpath(vim.fn.stdpath('cache') --[[@as string]], 'java-tools', 'capture', 'stub', tostring(line))
  local path = vim.fs.joinpath(dir, (M.CLASS:gsub('%.', '/')) .. '.java')

  if util.exists(path) then
    return path
  end

  local package = M.CLASS:match('^(.*)%.')
  local lines = { ('package %s; class LogicalConnectionManagedImpl { void hook() {'):format(package) }

  while #lines < line - 1 do
    lines[#lines + 1] = ''
  end

  vim.list_extend(lines, { 'hook();', '}', '}' })
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  util.write_file(path, table.concat(lines, '\n') .. '\n')

  return path
end

return M
