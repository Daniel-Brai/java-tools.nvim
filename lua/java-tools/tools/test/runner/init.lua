---@mod java-tools.tools.test.runner running tests
---
---@brief [[
---Finds the tests to run with jdtls, asks it for the launch arguments, then starts
---the JVM directly and reads results from the runner's socket. Debugging goes
---through nvim-dap with the same arguments.
---@brief ]]

local async = require('java-tools.core.async')
local config = require('java-tools.config.internal')
local jdtls = require('java-tools.core.jdtls')
local util = require('java-tools.core.util')
local discover = require('java-tools.tools.test.runner.discover')
local jvm = require('java-tools.tools.test.runner.jvm')

local M = {}

local TestLevel = { Project = 3, Package = 4, Class = 5, Method = 6 }

---@class java-tools.test.Run
---@field scope string
---@field items table[] Test items picked to run.
---@field root string
---@field buf integer
---@field opts table
---@field parser java-tools.test.Parser|nil
---@field output string[]
---@field process vim.SystemObj|nil
---@field server uv.uv_tcp_t|nil
---@field started number
---@field finished boolean
---@field runner 'jdtls'|'build'

---@type java-tools.test.Run|nil
M.current = nil
---@type java-tools.test.Run|nil
M.last = nil

local function opts()
  return config.tool('test')
end

---@param run java-tools.test.Run
local function finish(run)
  if run.finished then
    return
  end

  run.finished = true

  if run.server then
    pcall(function()
      run.server:close()
    end)
  end

  local results = require('java-tools.tools.test.results')
  local parser = run.parser

  if not parser then
    return
  end

  parser:close()

  local tests = parser:tests()

  for _, r in ipairs(tests) do
    results.mark(r)
  end

  results.publish(tests, run.root, opts().open_quickfix == true)

  local passed, failed, skipped = 0, 0, 0

  for _, r in ipairs(tests) do
    if r.status == 'passed' then
      passed = passed + 1
    elseif r.status == 'failed' then
      failed = failed + 1
    elseif r.status == 'skipped' then
      skipped = skipped + 1
    end
  end

  run.summary = { passed = passed, failed = failed, skipped = skipped }

  local elapsed = (vim.uv.hrtime() - run.started) / 1e9
  local msg = ('Tests: %d passed, %d failed, %d skipped (%.1fs)'):format(passed, failed, skipped, elapsed)

  if #tests == 0 then
    msg = 'No test ran. :Java test output shows what the JVM printed.'
  end

  util.notify(msg, failed > 0 and vim.log.levels.ERROR or vim.log.levels.INFO)
  require('java-tools.tools.test.panel').render()

  if run.opts.coverage then
    require('java-tools.tools.test.coverage').load(run)
  end

  vim.api.nvim_exec_autocmds('User', { pattern = 'JavaToolsTestDone', data = { summary = run.summary } })
end

---Runs tests with Maven or Gradle and reads their XML reports.
---@param run java-tools.test.Run
---@param items table[]
local function run_build(run, items)
  require('java-tools.tools.test.build').run(run, items, finish)
end

---Runs tests of a scope from the current buffer.
---@param scope 'nearest'|'class'|'file'|'package'|'all'
---@param o? { debug?: boolean, coverage?: boolean }
function M.run(scope, o)
  o = o or {}
  local buf = vim.api.nvim_get_current_buf()

  if vim.bo[buf].filetype ~= 'java' then
    util.warn('Open a Java test file first')
    return
  end

  if M.current and not M.current.finished then
    M.stop()
  end

  vim.cmd('silent! wall')

  local client = jdtls.client(buf)

  if not client then
    util.warn('jdtls is not running')
    return
  end

  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local root = client.root_dir or jdtls.root(vim.api.nvim_buf_get_name(buf))

  async.run(function()
    local picked, level

    if scope == 'package' or scope == 'all' then
      local dir = vim.fs.dirname(vim.api.nvim_buf_get_name(buf))
      local files

      if scope == 'package' then
        files = vim.fn.glob(vim.fs.joinpath(dir, '*.java'), true, true)
      else
        files = {}

        for _, d in ipairs(require('java-tools.core.project').source_dirs(root, 'test')) do
          vim.list_extend(files, util.find_files(d, '%.java$'))
        end
      end

      picked = {}

      for _, f in ipairs(files) do
        local items = discover.find_items(client, vim.uri_from_fname(f), buf) or {}
        local classes = discover.flatten(items)
        vim.list_extend(picked, classes)
      end

      level = TestLevel.Class
    else
      local items = discover.find_items(client, vim.uri_from_bufnr(buf), buf)

      if not items then
        return
      end

      picked, level = discover.pick(items, scope, row)
    end

    if #picked == 0 then
      util.warn('No tests found here')
      return
    end

    M.start({ scope = scope, items = picked, level = level, root = root, buf = buf, opts = o }, client)
  end)
end

---Starts a run of resolved items. Must run inside async.run.
---@param spec { scope: string, items: table[], level: integer, root: string, buf: integer, opts: table }
---@param client vim.lsp.Client
function M.start(spec, client)
  ---@type java-tools.test.Run
  local run = vim.tbl_extend('force', spec, {
    output = {},
    started = vim.uv.hrtime(),
    finished = false,
    runner = opts().runner or 'jdtls',
  })

  M.current = run
  M.last = run

  local results = require('java-tools.tools.test.results')
  local names = {}

  for _, item in ipairs(spec.items) do
    local class, method = item.fullName:match('^(.-)#(.*)$')
    table.insert(names, class and results.key(class, method) or item.fullName)
  end

  results.reset(names)

  local label = #spec.items == 1 and spec.items[1].label or (#spec.items .. ' test classes')
  util.notify('Running ' .. label .. (spec.opts.debug and ' in the debugger' or ''))

  if run.runner == 'build' and not spec.opts.debug then
    run_build(run, spec.items)
    return
  end

  -- Tests run from target/classes, so changed sources and resources must be built first.
  if not jdtls.build(client) then
    run.finished = true
    return
  end

  local args = discover.launch_args(client, spec.items, spec.level, spec.buf)

  if not args then
    run.finished = true
    return
  end

  run.args = args

  if spec.opts.debug then
    jvm.debug(run, args, finish)
  else
    jvm.spawn(run, args, finish)
  end
end

function M.run_last()
  local last = M.last

  if not last then
    util.warn('No test has run yet')
    return
  end

  local client = jdtls.client(last.buf)

  if not client then
    util.warn('jdtls is not running')
    return
  end

  vim.cmd('silent! wall')

  async.run(function()
    M.start(
      { scope = last.scope, items = last.items, level = last.level, root = last.root, buf = last.buf, opts = last.opts },
      client
    )
  end)
end

function M.run_failed()
  local last = M.last

  if not last or not last.parser then
    util.warn('No test has run yet')
    return
  end

  local failed = {}

  for _, r in ipairs(last.parser:tests()) do
    if r.status == 'failed' then
      failed[require('java-tools.tools.test.results').key(r.class, r.method)] = true
    end
  end

  if vim.tbl_isempty(failed) then
    util.notify('No failed tests to rerun')
    return
  end

  local client = jdtls.client(last.buf)

  if not client then
    return
  end

  async.run(function()
    local results = require('java-tools.tools.test.results')
    -- Methods of the failed tests, found again from their files.
    local items = {}
    local seen_uri = {}

    for key in pairs(failed) do
      local loc = results.locations[key]

      if loc and not seen_uri[loc.uri] then
        seen_uri[loc.uri] = true
        local found = discover.find_items(client, loc.uri, last.buf) or {}
        local _, methods = discover.flatten(found)

        for _, m in ipairs(methods) do
          local class, method = m.fullName:match('^(.-)#(.*)$')

          if class and failed[results.key(class, method)] then
            table.insert(items, m)
          end
        end
      end
    end

    if #items == 0 then
      util.warn('Could not find the failed tests again')
      return
    end

    M.start(
      { scope = 'failed', items = items, level = TestLevel.Method, root = last.root, buf = last.buf, opts = {} },
      client
    )
  end)
end

---Runs one result again, from the panel.
---@param r java-tools.test.Result
---@param o? table
function M.run_result(r, o)
  local results = require('java-tools.tools.test.results')
  local loc = results.locations[results.key(r.class, r.method)]

  if not loc then
    util.warn('Do not know where ' .. r.class .. '#' .. r.method .. ' is')
    return
  end

  local buf = vim.uri_to_bufnr(loc.uri)
  vim.fn.bufload(buf)
  local client = jdtls.client(buf)

  if not client then
    return
  end

  async.run(function()
    local items = discover.find_items(client, loc.uri, buf) or {}
    local _, methods = discover.flatten(items)

    for _, m in ipairs(methods) do
      local class, method = m.fullName:match('^(.-)#(.*)$')

      if class == r.class and results.method_key(method) == results.method_key(r.method) then
        M.start({
          scope = 'nearest',
          items = { m },
          level = TestLevel.Method,
          root = client.root_dir,
          buf = buf,
          opts = o or {},
        }, client)
        return
      end
    end
  end)
end

function M.stop()
  local run = M.current

  if run and run.process and not run.finished then
    run.process:kill('sigterm')
    util.notify('Stopped the tests')
  end
end

---Output lines of a result: what the JVM printed while it ran, or the whole run.
---@param r? java-tools.test.Result
---@return string[]
function M.output_of(r)
  local run = M.last

  if not run then
    return {}
  end

  local lines = {}

  if r then
    table.insert(lines, ('%s#%s: %s'):format(r.class, r.method or '', r.status))

    if r.message then
      table.insert(lines, r.message)
    end

    if r.expected or r.actual then
      table.insert(lines, 'expected: ' .. tostring(r.expected))
      table.insert(lines, 'actual:   ' .. tostring(r.actual))
    end

    if #r.trace > 0 then
      table.insert(lines, '')
      vim.list_extend(lines, r.trace)
    end

    table.insert(lines, '')
    table.insert(lines, '--- output of the run ---')
  end

  vim.list_extend(lines, run.output)

  return lines
end

function M.show_output()
  local results = require('java-tools.tools.test.results')
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local uri = vim.uri_from_bufnr(0)
  local found

  for key, loc in pairs(results.locations) do
    if loc.uri == uri and loc.range.start.line <= row and loc.range['end'].line >= row and key:find('#') then
      found = results.state[key]
    end
  end

  util.scratch('java-tools://test-output', M.output_of(found), { filetype = 'javastacktrace' })
end

return M
