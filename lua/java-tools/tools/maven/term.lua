---@mod java-tools.tools.maven.term build terminal
---
---@brief [[
---Runs Maven or Gradle in a terminal split at the bottom. One terminal per project
---is reused, so repeated runs don't pile up windows. When the build ends, compiler
---errors and warnings go to the quickfix list. The Maven and Gradle tools share it.
---
---In the terminal: `q` closes the window when the build is done, `<C-c>` stops it.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---Per root: the buffer and job of the last run.
---@type table<string, { buf: integer, job: integer|nil, cmd: string[] }>
M.runs = {}

---Strips ANSI escapes.
---@param s string
---@return string
local function plain(s)
  return (s:gsub('\27%[[%d;?]*[%a]', ''):gsub('\r', ''))
end

---Quickfix items from build output: javac, Maven, Gradle and Kotlin formats.
---@param lines string[]
---@param cwd string
---@return vim.quickfix.entry[]
function M.parse(lines, cwd)
  local items = {}
  local seen = {}

  local function add(file, lnum, col, text, kind)
    if file:sub(1, 7) == 'file://' then
      file = vim.uri_to_fname(file)
    end

    if not file:match('^/') and not file:match('^%a:') then
      file = vim.fs.joinpath(cwd, file)
    end

    local key = file .. ':' .. lnum .. ':' .. (col or 0) .. text

    if not seen[key] then
      seen[key] = true
      table.insert(items, {
        filename = file,
        lnum = tonumber(lnum) or 1,
        col = tonumber(col) or 1,
        text = vim.trim(text),
        type = kind,
      })
    end
  end

  for _, raw in ipairs(lines) do
    local line = plain(raw)

    -- Maven: [ERROR] /path/File.java:[12,5] message
    local level, file, l, c, msg = line:match('^%[(%u+)%]%s+(%S+%.%a+):%[(%d+),(%d+)%]%s*(.*)$')

    if level then
      add(file, l, c, msg, level == 'ERROR' and 'E' or 'W')
    else
      -- javac and Gradle: /path/File.java:12: error: message
      file, l, level, msg = line:match('^(%S+%.java):(%d+):%s*(%a+):%s*(.*)$')

      if file then
        add(file, l, 1, msg, level == 'error' and 'E' or 'W')
      else
        -- Kotlin, also used by Gradle Kotlin DSL: e: file:///path:12:5 message
        level, file, l, c, msg = line:match('^([ew]):%s+(%S-):(%d+):(%d+)%s+(.*)$')

        if file then
          add(file, l, c, msg, level == 'e' and 'E' or 'W')
        else
          -- Groovy build script errors: Build file '/path/build.gradle' line: 12
          file, l = line:match("^Build file '([^']+)' line: (%d+)")

          if file then
            add(file, l, 1, 'build script error', 'E')
          end
        end
      end
    end
  end

  return items
end

---@param buf integer
---@return string[]
local function buf_lines(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return {}
  end

  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

---Opens or reuses the bottom window for a buffer.
---@param buf integer
---@param focus boolean
local function show(buf, focus)
  local win = util.wins_of(buf)[1]
  local prev = vim.api.nvim_get_current_win()

  if not win then
    vim.cmd('botright 14split')
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].signcolumn = 'no'
    vim.wo[win].winfixheight = true
  end

  if focus then
    vim.api.nvim_set_current_win(win)
  elseif vim.api.nvim_win_is_valid(prev) then
    vim.api.nvim_set_current_win(prev)
  end

  return win
end

---@class java-tools.term.Opts
---@field cwd string
---@field title string Shown in the buffer name and notifications.
---@field env? table<string, string>
---@field focus? boolean Move into the terminal. Default false.
---@field quickfix? boolean Fill quickfix with errors. Default true.
---@field on_exit? fun(code: integer, lines: string[])

---Runs `cmd` in the project terminal.
---@param cmd string[]
---@param opts java-tools.term.Opts
function M.run(cmd, opts)
  local key = opts.cwd
  local prev = M.runs[key]

  if prev and prev.job and vim.fn.jobwait({ prev.job }, 0)[1] == -1 then
    vim.fn.jobstop(prev.job)
  end

  local old = prev and prev.buf
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'hide'

  -- Reuse the old terminal's window.
  if old and vim.api.nvim_buf_is_valid(old) then
    for _, win in ipairs(util.wins_of(old)) do
      vim.api.nvim_win_set_buf(win, buf)
    end

    pcall(vim.api.nvim_buf_delete, old, { force = true })
  end

  local win = show(buf, true)
  local started = vim.uv.hrtime()
  local progress = require('java-tools.core.progress')
  local token = progress.begin(opts.title)

  local job = vim.fn.jobstart(cmd, {
    term = true,
    cwd = opts.cwd,
    env = opts.env,
    on_exit = function(_, code)
      vim.schedule(function()
        local secs = (vim.uv.hrtime() - started) / 1e9
        local lines = buf_lines(buf)
        local items = opts.quickfix == false and {} or M.parse(lines, opts.cwd)

        if opts.quickfix ~= false then
          vim.fn.setqflist({}, 'r', { title = opts.title, items = items })
        end

        local errors = #vim.tbl_filter(function(i)
          return i.type == 'E'
        end, items)

        local msg = ('%s %s in %.1fs'):format(opts.title, code == 0 and 'finished' or 'failed', secs)

        if errors > 0 then
          msg = msg .. (', %d error%s in quickfix'):format(errors, errors == 1 and '' or 's')
        end

        progress.finish(token, msg, code ~= 0)

        if code ~= 0 and errors > 0 then
          vim.cmd('botright copen')
        end

        if opts.on_exit then
          opts.on_exit(code, lines)
        end
      end)
    end,
  })

  if job <= 0 then
    progress.finish(token, 'Could not start ' .. cmd[1], true)
    util.error('Could not start ' .. table.concat(cmd, ' '))
    return
  end

  pcall(vim.api.nvim_buf_set_name, buf, ('java-tools://build/%s [%s]'):format(opts.title, job))
  M.runs[key] = { buf = buf, job = job, cmd = cmd }

  vim.keymap.set('n', 'q', function()
    if vim.fn.jobwait({ job }, 0)[1] == -1 then
      util.warn('The build is still running. <C-c> stops it.')
    else
      pcall(vim.api.nvim_win_close, 0, true)
    end
  end, { buffer = buf, nowait = true, desc = 'Close the build window' })

  vim.keymap.set({ 'n', 't' }, '<C-c>', function()
    vim.fn.jobstop(job)
  end, { buffer = buf, desc = 'Stop the build' })

  if not opts.focus then
    vim.cmd('normal! G')
    vim.cmd.wincmd('p')
  end

  return job, win
end

---Runs `cmd` in the background, without a window. Calls back with the output.
---@param cmd string[]
---@param cwd string
---@param cb fun(code: integer, stdout: string, stderr: string)
---@param title? string Progress title, none when nil.
function M.background(cmd, cwd, cb, title)
  local progress = require('java-tools.core.progress')
  local token = title and progress.begin(title)

  local ok, err = pcall(vim.system, cmd, { cwd = cwd, text = true }, function(res)
    vim.schedule(function()
      if token then
        progress.finish(token, title .. (res.code == 0 and ' done' or ' failed'), res.code ~= 0)
      end

      cb(res.code, res.stdout or '', res.stderr or '')
    end)
  end)

  if not ok then
    if token then
      progress.finish(token, tostring(err), true)
    end

    cb(-1, '', tostring(err))
  end
end

return M
