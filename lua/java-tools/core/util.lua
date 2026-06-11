---@mod java-tools.util shared helpers
---
---@brief [[
---Notifications, paths, files, buffers and positions that every tool uses.
---@brief ]]

local M = {}

M.is_win = vim.fn.has('win32') == 1
M.sep = M.is_win and ';' or ':'

---@param msg string
---@param level? integer
function M.notify(msg, level)
  level = level or vim.log.levels.INFO

  vim.schedule(function()
    -- A prompt that just closed still holds the command line. Without a redraw the
    -- message lands under it and Neovim stops on "Press ENTER". Info messages stay one line.
    if level < vim.log.levels.WARN and not msg:find('\n') then
      vim.cmd.redraw()
    end

    vim.notify(msg, level, { title = 'Java' })
  end)
end

---@param msg string
function M.warn(msg)
  M.notify(msg, vim.log.levels.WARN)
end

---@param msg string
function M.error(msg)
  M.notify(msg, vim.log.levels.ERROR)
end

---@param path string
---@return boolean
function M.exists(path)
  return vim.uv.fs_stat(path) ~= nil
end

---@param path string
---@return boolean
function M.is_dir(path)
  local stat = vim.uv.fs_stat(path)
  return stat ~= nil and stat.type == 'directory'
end

---@param path string
---@return string|nil
function M.read_file(path)
  local fd = io.open(path, 'rb')

  if not fd then
    return nil
  end

  local data = fd:read('*a')
  fd:close()

  return data
end

---@param path string
---@param data string
---@return boolean ok
function M.write_file(path, data)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local fd = io.open(path, 'wb')

  if not fd then
    return false
  end

  fd:write(data)
  fd:close()

  return true
end

---@param path string
---@return number|nil
function M.mtime(path)
  local stat = vim.uv.fs_stat(path)
  return stat and stat.mtime.sec + stat.mtime.nsec / 1e9
end

---Text of a file, from its buffer when one is loaded so unsaved edits count.
---@param path string
---@return string|nil
function M.file_text(path)
  local buf = vim.fn.bufnr(path)

  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  end

  return M.read_file(path)
end

---@param buf integer
---@return string
function M.buf_text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
end

---Every file under `dir` whose name matches the Lua pattern, skipping build output and VCS folders.
---@param dir string
---@param pattern string
---@param skip? table<string, boolean>
---@return string[]
function M.find_files(dir, pattern, skip)
  skip = skip or { ['.git'] = true, target = true, build = true, node_modules = true, ['.gradle'] = true, out = true }
  local found = {}

  for name, kind in
    vim.fs.dir(dir, {
      depth = 30,
      skip = function(d)
        return not skip[vim.fs.basename(d)]
      end,
    })
  do
    if kind == 'file' and vim.fs.basename(name):match(pattern) then
      table.insert(found, vim.fs.joinpath(dir, name))
    end
  end

  table.sort(found)

  return found
end

---@param buf? integer
---@return string
function M.buf_path(buf)
  return vim.api.nvim_buf_get_name(buf or 0)
end

---Windows that show `buf`, in every tab.
---@param buf integer
---@return integer[]
function M.wins_of(buf)
  local wins = {}

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_buf(win) == buf then
      table.insert(wins, win)
    end
  end

  return wins
end

---Opens `path` and puts the cursor on a 0-based row and byte column.
---@param path string
---@param row? integer
---@param col? integer
function M.jump(path, row, col)
  if vim.api.nvim_buf_get_name(0) ~= path then
    vim.cmd.edit(vim.fn.fnameescape(path))
  end

  if row then
    local count = vim.api.nvim_buf_line_count(0)
    pcall(vim.api.nvim_win_set_cursor, 0, { math.min(row + 1, count), col or 0 })
    vim.cmd('normal! zvzz')
  end
end

---Turns an LSP position into a 0-based row and byte column.
---@param buf integer
---@param pos lsp.Position
---@param encoding? string
---@return integer row, integer col
function M.to_byte(buf, pos, encoding)
  local line = vim.api.nvim_buf_get_lines(buf, pos.line, pos.line + 1, false)[1] or ''
  local ok, col = pcall(vim.str_byteindex, line, encoding or 'utf-16', pos.character, false)

  if not ok then
    col = math.min(pos.character, #line)
  end

  return pos.line, math.min(col, #line)
end

---Turns a 0-based row and byte column of a text line into an LSP position.
---@param line string
---@param row integer
---@param col integer
---@param encoding? string
---@return lsp.Position
function M.to_lsp(line, row, col, encoding)
  col = math.min(col, #line)
  local ok, character = pcall(vim.str_utfindex, line, encoding or 'utf-16', col, false)

  return { line = row, character = ok and character or col }
end

---Byte offset in `text` to a 0-based row and column.
---@param text string
---@param offset integer 1-based byte offset
---@return integer row, integer col
function M.offset_to_pos(text, offset)
  local row = 0
  local line_start = 1
  local i = 1

  while true do
    local nl = text:find('\n', i, true)

    if not nl or nl >= offset then
      break
    end

    row = row + 1
    line_start = nl + 1
    i = nl + 1
  end

  return row, offset - line_start
end

---Lines of `text`, split on newlines.
---@param text string
---@return string[]
function M.lines(text)
  return vim.split(text, '\n', { plain = true })
end

---Snake case of a Java name the way Hibernate's default naming strategy writes it.
---`orderLine` gives `order_line` and `URLKey` gives `url_key`.
---@param name string
---@return string
function M.snake(name)
  local s = name:gsub('(%l)(%u)', '%1_%2'):gsub('(%u)(%u%l)', '%1_%2'):gsub('(%d)(%a)', '%1_%2')
  return s:lower()
end

local IRREGULAR = { person = 'people', child = 'children', man = 'men', woman = 'women', index = 'indexes' }

---English plural of a word, for table and collection names.
---`book` gives `books`, `category` gives `categories`, `address` gives `addresses`.
---@param s string
---@return string
function M.plural(s)
  local lower = s:lower()

  for word, plural in pairs(IRREGULAR) do
    if lower == word or lower:match('_' .. word .. '$') then
      return s:sub(1, #s - #word) .. plural
    end
  end

  if s:match('[^aeiouAEIOU][yY]$') then
    return s:sub(1, -2) .. 'ies'
  end

  if s:match('[sxzSXZ]$') or s:match('[cCsS][hH]$') then
    return s .. 'es'
  end

  return s .. 's'
end

---`order_line` gives `orderLine`.
---@param name string
---@return string
function M.camel(name)
  local s = name:lower():gsub('_(%w)', function(c)
    return c:upper()
  end)
  return s
end

---`order_line` gives `OrderLine`.
---@param name string
---@return string
function M.pascal(name)
  local c = M.camel(name)
  return c:sub(1, 1):upper() .. c:sub(2)
end

---@param s string
---@return string
function M.lower_first(s)
  return s:sub(1, 1):lower() .. s:sub(2)
end

---@param s string
---@return string
function M.upper_first(s)
  return s:sub(1, 1):upper() .. s:sub(2)
end

---Debounces `fn` by `ms`. Calls in the window collapse into the last one.
---@param ms integer
---@param fn function
---@return function
function M.debounce(ms, fn)
  local timer = vim.uv.new_timer()

  return function(...)
    local args = { ... }
    timer:stop()
    timer:start(ms, 0, function()
      vim.schedule(function()
        fn(unpack(args))
      end)
    end)
  end
end

---Opens a scratch buffer in a split.
---@param name string
---@param lines string[]
---@param opts? { filetype?: string, split?: string, modifiable?: boolean }
---@return integer buf
function M.scratch(name, lines, opts)
  opts = opts or {}
  vim.cmd(opts.split or 'botright new')

  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false

  local existing = vim.fn.bufnr(name)

  if existing ~= -1 and existing ~= buf then
    pcall(vim.api.nvim_buf_delete, existing, { force = true })
  end

  pcall(vim.api.nvim_buf_set_name, buf, name)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = opts.modifiable or false

  if opts.filetype then
    vim.bo[buf].filetype = opts.filetype
  end

  vim.keymap.set('n', 'q', '<cmd>close<cr>', { buffer = buf, nowait = true, desc = 'Close' })

  return buf
end

---Runs `cmd` and returns its output lines, or nil and the error.
---@param cmd string[]
---@param opts? vim.SystemOpts
---@return string|nil stdout, string|nil err
function M.system(cmd, opts)
  local ok, res = pcall(function()
    return vim.system(cmd, vim.tbl_extend('force', { text = true }, opts or {})):wait()
  end)

  if not ok then
    return nil, tostring(res)
  end

  if res.code ~= 0 then
    return nil, (res.stderr ~= '' and res.stderr or res.stdout or ''):sub(1, 2000)
  end

  return res.stdout
end

---Fetches a URL with curl. Calls back on the main loop with the body or an error.
---@param url string
---@param cb fun(body: string|nil, err: string|nil)
---@param opts? { headers?: table<string,string>, output?: string, method?: string, data?: string }
function M.http(url, cb, opts)
  opts = opts or {}
  local cmd = { 'curl', '-sSL', '--fail', '--retry', '2', '-A', 'java-tools.nvim' }

  for k, v in pairs(opts.headers or {}) do
    vim.list_extend(cmd, { '-H', k .. ': ' .. v })
  end

  if opts.method then
    vim.list_extend(cmd, { '-X', opts.method })
  end

  if opts.data then
    vim.list_extend(cmd, { '--data-binary', opts.data })
  end

  if opts.output then
    vim.list_extend(cmd, { '-o', opts.output })
  end

  table.insert(cmd, url)

  vim.system(cmd, { text = not opts.output }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        cb(nil, vim.trim(res.stderr or ('curl exited with ' .. res.code)))
      else
        cb(res.stdout or '')
      end
    end)
  end)
end

---Decodes JSON without raising.
---@param s string|nil
---@return any
function M.json(s)
  if not s or s == '' then
    return nil
  end

  local ok, v = pcall(vim.json.decode, s, { luanil = { object = true, array = true } })

  return ok and v or nil
end

---Escapes a string for a Lua pattern.
---@param s string
---@return string
function M.pesc(s)
  return (s:gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0'))
end

return M
