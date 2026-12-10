---@mod java-tools.tools.jpa.capture.replay running a captured statement again
---
---@brief [[
---A captured statement runs again in the SQL console of the datasource the application
---uses, with its values written in as literals of that database. It runs on a connection
---of its own, outside the transaction of the application. A statement that writes asks first.
---
---The plan of a captured statement comes the same way, from the database the application
---talks to.
---
---A statement that came from a repository method can run again as JPQL instead: the
---cursor goes to the method and the JPQL console runs it, with the captured values filled
---in when they line up with its parameters.
---@brief ]]

local dialect = require('java-tools.tools.database.dialect')
local store = require('java-tools.tools.jpa.capture.store')
local util = require('java-tools.core.util')

local M = {}

---Leaves the capture window for the window used before it, or a new one above, so a
---jump never replaces the capture.
local function leave_view()
  if vim.bo.filetype ~= 'java-tools-capture' then
    return
  end

  local prev = vim.fn.win_getid(vim.fn.winnr('#'))

  if prev ~= 0 and prev ~= vim.api.nvim_get_current_win() then
    vim.api.nvim_set_current_win(prev)
  else
    vim.cmd('aboveleft split')
  end
end

---The configured datasource the application is connected to, matched by URL.
---@param root string
---@param hello table
---@return java-tools.db.Source|nil
local function source(root, hello)
  if not hello.url then
    return nil
  end

  -- Options after ? or ; differ between the app's URL and the driver's echo of it, and the host
  -- and database never do, so those are compared whole. A short name could join two hosts.
  local function bare(url)
    return (url:gsub('[?;].*$', ''):gsub('/$', ''):lower())
  end

  local want = bare(hello.url)

  for _, src in ipairs(require('java-tools.tools.database.state').sources(root)) do
    if src.kind == 'jdbc' and src.url and bare(src.url) == want then
      return src
    end
  end
end

---The statement with its values in it, or nil after telling why.
---@param r java-tools.capture.Record
---@param hello table
---@return string|nil
local function inlined(r, hello)
  local kind = dialect.kind(hello.url, hello.product, hello.version)
  local sql, err = dialect.inline(r.sql, r.values or (r.batch and r.batch[1]) or {}, kind)

  if not sql then
    util.warn(err)
  end

  return sql
end

---@param root string
---@param hello table
---@param cb fun(src: java-tools.db.Source)
local function with_source(root, hello, cb)
  local src = source(root, hello)

  if not src then
    return util.warn(
      ('No datasource of this project points at %s. Add it with :Java database add'):format(hello.url or 'the database')
    )
  end

  cb(src)
end

---Runs a captured statement again in the SQL console.
---@param root string
---@param hello table
---@param r java-tools.capture.Record
function M.sql(root, hello, r)
  local sql = inlined(r, hello)

  if not sql then
    return
  end

  with_source(root, hello, function(src)
    if not dialect.reads(sql) then
      local answer = vim.fn.confirm(
        ('This statement may change data. Run it again on %s (%s)?'):format(src.name, src.url),
        '&Run\n&Cancel',
        2
      )

      if answer ~= 1 then
        return
      end
    end

    local console = require('java-tools.tools.database.console')
    leave_view()
    console.open(root, src)

    local buf = vim.api.nvim_get_current_buf()
    local text = sql .. ';'
    local lines = vim.split(text, '\n', { plain = true })
    local last = vim.api.nvim_buf_line_count(buf)
    vim.api.nvim_buf_set_lines(buf, last, last, false, vim.list_extend({ '' }, lines))
    vim.api.nvim_win_set_cursor(0, { last + 2, 0 })
    console.run_text(buf, text)
  end)
end

---Shows the plan of a captured statement.
---@param root string
---@param hello table
---@param r java-tools.capture.Record
---@param analyze boolean
function M.explain(root, hello, r, analyze)
  local sql = inlined(r, hello)

  if not sql then
    return
  end

  with_source(root, hello, function(src)
    require('java-tools.tools.database.console').connect(root, src, function(ok)
      if ok then
        require('java-tools.tools.database.console.plan').show(root, src, sql, { analyze = analyze })
      end
    end)
  end)
end

---The repository method a statement came from, as path and row.
---@param root string
---@param r java-tools.capture.Record
---@return string|nil path, integer|nil row 0-based
local function repository_method(root, r)
  local model = require('java-tools.java.index').model(root)

  for _, f in ipairs(store.frames(r)) do
    if f.proxy then
      for _, repo in ipairs(model.repositories) do
        for _, m in ipairs(repo.type.methods or {}) do
          if m.name == f.method then
            return repo.path, m.row
          end
        end
      end
    end
  end
end

---Opens the repository method of a statement and runs it in the JPQL console.
---@param root string
---@param r java-tools.capture.Record
function M.jpql(root, r)
  local path, row = repository_method(root, r)

  if not path or not row then
    return util.warn('This statement did not come from a repository method of the project')
  end

  leave_view()
  util.jump(path, row, 0)

  local buf = vim.api.nvim_get_current_buf()
  local t = require('java-tools.tools.jpa.console.target').at(buf, row, 0, require('java-tools.java.index').model(root))
  local values = r.values or {}

  if t and #t.params == #values then
    local params = require('java-tools.tools.jpa.console.params')
    local typed = params.recall(root, t.id)

    for i, p in ipairs(t.params) do
      typed[p.key] = values[i][1] == 'z' and 'null' or values[i][2]
    end

    params.remember(root, t.id, typed)
  end

  require('java-tools.tools.jpa.console').run(buf)
end

---Opens the place in the project a statement came from.
---@param root string
---@param r java-tools.capture.Record
function M.jump(root, r)
  local model = require('java-tools.java.index').model(root)

  for _, f in ipairs(store.frames(r)) do
    local outer = f.class:gsub('%$.*', '')
    local simple = outer:match('[^.]+$')

    for _, entry in ipairs(model.types[simple] or {}) do
      if not f.proxy and f.line > 0 and entry.type.qualified == outer then
        leave_view()
        return util.jump(entry.path, f.line - 1, 0)
      end
    end
  end

  util.warn('No frame of this statement is in the project')
end

return M
