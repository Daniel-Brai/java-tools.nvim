---@mod java-tools.tools.database.console the SQL console
---
---@brief [[
---One console per datasource: a real .sql file in stdpath('state'), so what you
---write there stays across sessions. Results show in a grid below it.
---
---Keys in a console:
---  <CR>          run the statement under the cursor
---  <CR> (visual) run the selection, statement by statement
---  <C-c>         cancel the running query
---  <prefix>qh    pick from the history of this datasource
---
---Statements run one after the other, and the last result set shows. A failing
---statement stops the rest. After CREATE, ALTER or DROP the completion catalog reloads.
---@brief ]]

local catalog = require('java-tools.tools.database.catalog')
local jdbc = require('java-tools.tools.database.jdbc')
local results = require('java-tools.tools.database.results')
local sql = require('java-tools.tools.database.sql')
local state = require('java-tools.tools.database.state')
local util = require('java-tools.core.util')

local M = {}

local function config()
  return require('java-tools.config.internal').tool('database')
end

---@param root string
---@return string
local function dir(root, kind)
  local d =
    vim.fs.joinpath(vim.fn.stdpath('state') --[[@as string]], 'java-tools', 'db', kind, vim.fn.sha256(root):sub(1, 16))
  vim.fn.mkdir(d, 'p')
  return d
end

---File mapping console folders back to project roots.
---@return string
local function index_file()
  return vim.fs.joinpath(vim.fn.stdpath('state') --[[@as string]], 'java-tools', 'db', 'consoles', 'roots.json')
end

---Remembers which project a console folder belongs to.
---@param root string
local function remember_root(root)
  local data = util.json(util.read_file(index_file())) or {}
  local key = vim.fn.sha256(root):sub(1, 16)

  if data[key] ~= root then
    data[key] = root
    util.write_file(index_file(), vim.json.encode(data))
  end
end

---Starts the in-process server so the console gets table and column completion.
---Consoles live outside the project, so nothing else would start it for them.
local function enable_server(buf)
  require('java-tools.core.server').enable()

  -- A console opened before the server was enabled missed its FileType event.
  if buf and vim.api.nvim_buf_is_valid(buf) and #vim.lsp.get_clients { bufnr = buf, name = 'java-tools' } == 0 then
    vim.schedule(function()
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_exec_autocmds('FileType', { buffer = buf, modeline = false, group = 'nvim.lsp.enable' })
      end
    end)
  end
end

---Sets up a console buffer opened from disk, in a later session for example.
---@param buf integer
function M.attach(buf)
  if vim.b[buf].java_tools_db then
    return
  end

  local path = vim.api.nvim_buf_get_name(buf)
  local key, id = path:match('/consoles/(%x+)/[^/]*%-(%w+)%.sql$')
  local root = key and (util.json(util.read_file(index_file())) or {})[key]

  if root and state.find(root, id) then
    vim.b[buf].java_tools_db = { root = root, id = id }
    M.keymaps(buf)
    enable_server(buf)
  end
end

---@param root string
---@param src java-tools.db.Source
---@return string
function M.file(root, src)
  local name = src.name:gsub('[^%w._-]+', '_'):gsub('^_+', ''):gsub('_+$', ''):sub(1, 60)
  return vim.fs.joinpath(dir(root, 'consoles'), name .. '-' .. src.id .. '.sql')
end

---Connects, telling the user what happens, and loads the completion catalog.
---@param root string
---@param src java-tools.db.Source
---@param cb fun(ok: boolean)
function M.connect(root, src, cb)
  if jdbc.connected(root, src.id) then
    return cb(true)
  end

  local progress = require('java-tools.core.progress')
  local token = progress.begin('Connecting to ' .. src.name)

  jdbc.connect(root, src, function(info, err)
    if not info then
      progress.finish(token, 'Could not connect to ' .. src.name, true)
      util.error(('Could not connect to %s: %s'):format(src.name, err))

      if src.note then
        util.notify(src.note)
      end

      return cb(false)
    end

    progress.finish(token, ('Connected to %s (%s %s)'):format(src.name, info.product, info.version))

    if src.note then
      util.notify(src.note)
    end

    catalog.load(root, src)
    cb(true)
  end)
end

---Opens the console of a datasource.
---@param root string
---@param src java-tools.db.Source
function M.open(root, src)
  local file = M.file(root, src)
  remember_root(root)

  if not util.exists(file) then
    util.write_file(
      file,
      ('-- %s\n-- %s\n-- <CR> runs the statement under the cursor, ? in the results lists keys.\n\n'):format(
        src.name,
        src.url or ''
      )
    )
  end

  local existing = vim.fn.bufnr(file)
  local wins = existing ~= -1 and util.wins_of(existing) or {}

  if #wins > 0 then
    vim.api.nvim_set_current_win(wins[1])
  else
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
  end

  local buf = vim.api.nvim_get_current_buf()
  vim.b[buf].java_tools_db = { root = root, id = src.id }
  M.keymaps(buf)
  enable_server(buf)

  M.connect(root, src, function() end)
end

---Runs statements of a console, one after the other.
---@param buf integer
---@param text string
function M.run_text(buf, text)
  local db = vim.b[buf].java_tools_db

  if not db then
    util.warn('Not a database console. Open one with :Java database console')
    return
  end

  local src = state.find(db.root, db.id)

  if not src then
    util.error('The datasource of this console is gone')
    return
  end

  local stmts = sql.split(text)

  if #stmts == 0 then
    return
  end

  local st = results.for_console(buf, db.root, src)

  M.connect(db.root, src, function(ok)
    if not ok then
      return
    end

    local i = 0
    local total_ms = 0
    local ddl = false
    -- Rows changed by the statements before the last, so a batch reports its total.
    local earlier = 0

    local function step()
      i = i + 1
      local s = stmts[i]
      M.history_add(db.root, src, s.text)

      if
        s.text:match('^%s*[Cc][Rr][Ee][Aa][Tt][Ee]')
        or s.text:match('^%s*[Aa][Ll][Tt][Ee][Rr]')
        or s.text:match('^%s*[Dd][Rr][Oo][Pp]')
      then
        ddl = true
      end

      local id = jdbc.query(db.root, src, s.text, st.max, function(res)
        total_ms = total_ms + (res.ms or 0)

        if not res.ok or i == #stmts then
          if res.ok and #stmts > 1 then
            res.ms = total_ms

            if earlier > 0 then
              table.insert(res.results, 1, { count = earlier })
            end
          end

          if not res.ok and #stmts > 1 then
            res.error = ('Statement %d of %d failed:\n%s\n\n%s'):format(i, #stmts, res.error, s.text)
          end

          results.show(st, s.text, res)

          if ddl and res.ok then
            catalog.refresh(db.root, src)
          end

          return
        end

        for _, r in ipairs(res.results or {}) do
          if type(r.count) == 'number' and r.count > 0 then
            earlier = earlier + r.count
          end
        end

        step()
      end)

      results.running(st, s.text, id)
    end

    st.rerun = function()
      M.run_text(buf, text)
    end

    step()
  end)
end

---Runs the statement under the cursor.
---@param buf? integer
function M.run_current(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local s = sql.at(lines, row)

  if s then
    -- Flash what runs.
    local ns = vim.api.nvim_create_namespace('java-tools.database.flash')
    vim.api.nvim_buf_set_extmark(buf, ns, s.srow, 0, {
      end_row = s.erow,
      end_col = #(lines[s.erow + 1] or ''),
      hl_group = 'Visual',
    })
    vim.defer_fn(function()
      pcall(vim.api.nvim_buf_clear_namespace, buf, ns, 0, -1)
    end, 200)

    M.run_text(buf, s.text)
  end
end

---Runs the lines of a range.
---@param buf integer
---@param line1 integer
---@param line2 integer
function M.run_range(buf, line1, line2)
  local lines = vim.api.nvim_buf_get_lines(buf, line1 - 1, line2, false)
  M.run_text(buf, table.concat(lines, '\n'))
end

---Cancels the running query of a console.
---@param buf integer
function M.cancel(buf)
  local key = vim.b[buf].java_tools_db_results
  local st = key and results.get(key) or results.get(buf)

  if st and st.running then
    st.cancelled = true
    jdbc.cancel(st.root, st.running)
    util.notify('Cancelling…')
  end
end

---@param buf integer
function M.keymaps(buf)
  if vim.b[buf].java_tools_db_keys then
    return
  end

  vim.b[buf].java_tools_db_keys = true

  vim.keymap.set('n', '<CR>', function()
    M.run_current(buf)
  end, { buffer = buf, desc = 'Run the statement under the cursor' })
  vim.keymap.set('x', '<CR>', function()
    local l1, l2 = vim.fn.line('v'), vim.fn.line('.')
    vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
    M.run_range(buf, math.min(l1, l2), math.max(l1, l2))
  end, { buffer = buf, desc = 'Run the selection' })
  vim.keymap.set('n', '<C-c>', function()
    M.cancel(buf)
  end, { buffer = buf, desc = 'Cancel the running query' })

  -- The tool keys for sql buffers (run, cancel, history, ...) under the prefix.
  pcall(function()
    require('java-tools.core.commands').set_keys(buf)
  end)
end

---History file of a project.
---@param root string
---@return string
local function history_file(root)
  return vim.fs.joinpath(dir(root, 'history'), 'history.jsonl')
end

---@param root string
---@param src java-tools.db.Source
---@param text string
function M.history_add(root, src, text)
  local fd = io.open(history_file(root), 'a')

  if fd then
    fd:write(vim.json.encode { t = os.time(), id = src.id, sql = text } .. '\n')
    fd:close()
  end
end

---Picks an earlier statement of this console's datasource and puts it at the cursor.
---@param buf integer
function M.history(buf)
  local db = vim.b[buf].java_tools_db

  if not db then
    util.warn('Open a console first')
    return
  end

  local items = {}
  local seen = {}
  local lines = vim.fn.readfile(history_file(db.root), '', -(config().history or 1000))

  for i = #lines, 1, -1 do
    local e = util.json(lines[i])

    if e and e.id == db.id and not seen[e.sql] then
      seen[e.sql] = true
      table.insert(items, e)
    end
  end

  vim.ui.select(items, {
    prompt = 'History',
    format_item = function(e)
      return os.date('%m-%d %H:%M  ', e.t) .. e.sql:gsub('%s+', ' ')
    end,
  }, function(e)
    if not e then
      return
    end

    local row = vim.api.nvim_win_get_cursor(0)[1]
    local new = vim.split(e.sql .. ';', '\n', { plain = true })
    table.insert(new, 1, '')
    vim.api.nvim_buf_set_lines(buf, row, row, false, new)
    vim.api.nvim_win_set_cursor(0, { row + 2, 0 })
  end)
end

return M
