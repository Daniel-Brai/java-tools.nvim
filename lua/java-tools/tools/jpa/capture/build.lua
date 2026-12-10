---@mod java-tools.tools.jpa.capture.build the helper loaded into the application
---
---@brief [[
---Compiles the Java side of the capture once into stdpath('cache'), for Java 11, so it
---loads into any application Hibernate 6 or 7 runs in, and Hibernate 5 on Java 11 or newer.
---A change to the sources gets a new folder.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

local DIR = vim.fs.dirname(debug.getinfo(1, 'S').source:sub(2))

M.SOURCES = {
  'JavaToolsCapture.java',
  'CaptureJdbc.java',
  'CaptureRecord.java',
  'CaptureSink.java',
  'CaptureValues.java',
  'CaptureJson.java',
}

---The folder of compiled classes, compiling them first when needed.
---@param cb fun(dir: string|nil, err: string|nil)
function M.classes(cb)
  local paths, texts = {}, {}

  for i, name in ipairs(M.SOURCES) do
    paths[i] = vim.fs.joinpath(DIR, name)
    texts[i] = util.read_file(paths[i])

    if not texts[i] then
      return cb(nil, name .. ' is missing from the plugin')
    end
  end

  local out = vim.fs.joinpath(
    vim.fn.stdpath('cache') --[[@as string]],
    'java-tools',
    'capture',
    'helper-' .. vim.fn.sha256(table.concat(texts, '\0')):sub(1, 12)
  )

  if util.exists(vim.fs.joinpath(out, 'JavaToolsCapture.class')) then
    return cb(out)
  end

  local java = require('java-tools.core.runtimes').server_java()
  local javac = java and vim.fs.joinpath(vim.fs.dirname(java), util.is_win and 'javac.exe' or 'javac')

  if not javac or vim.fn.executable(javac) ~= 1 then
    return cb(nil, 'The capture needs javac, from a JDK 21 or newer')
  end

  -- Compiled into a fresh folder and renamed, so a half-written folder is never used.
  local tmp = out .. '.tmp' .. vim.uv.os_getpid()
  vim.fn.mkdir(tmp, 'p')

  local cmd = { javac, '--release', '11', '-nowarn', '-proc:none', '-d', tmp }
  vim.system(vim.list_extend(cmd, paths), { text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        vim.fn.delete(tmp, 'rf')
        return cb(nil, 'Could not compile the capture helper: ' .. (res.stderr or ''))
      end

      if not vim.uv.fs_rename(tmp, out) then
        vim.fn.delete(tmp, 'rf')
      end

      cb(out)
    end)
  end)
end

return M
