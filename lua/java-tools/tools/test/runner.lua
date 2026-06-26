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

---Test items of a file.
---@param client vim.lsp.Client
---@param uri string
---@param buf integer
---@return table[]|nil
local function find_items(client, uri, buf)
  local err, items = async.command(client, 'vscode.java.test.findTestTypesAndMethods', { uri }, buf)

  if err then
    util.error('Could not find tests: ' .. (err.message or vim.inspect(err)))
    return nil
  end

  require('java-tools.tools.test.results').remember(items or {})

  return items or {}
end

---@param range lsp.Range
---@param row integer
local function contains(range, row)
  return range and range.start.line <= row and range['end'].line >= row
end

---Flattens items into a list of methods and classes.
---@param items table[]
---@return table[] classes, table[] methods
local function flatten(items)
  local classes, methods = {}, {}

  local function walk(list)
    for _, item in ipairs(list or {}) do
      if item.testLevel == TestLevel.Class then
        table.insert(classes, item)
      elseif item.testLevel == TestLevel.Method then
        table.insert(methods, item)
      end

      walk(item.children)
    end
  end

  walk(items)

  return classes, methods
end

---Picks the items a scope runs.
---@param items table[]
---@param scope string
---@param row integer
---@return table[] picked, integer level
local function pick(items, scope, row)
  local classes, methods = flatten(items)

  if scope == 'nearest' then
    local best

    for _, m in ipairs(methods) do
      if contains(m.range, row) then
        best = m
      end
    end

    -- Cursor above a test method, on its annotations or javadoc.
    if not best then
      for _, m in ipairs(methods) do
        if m.range and m.range.start.line >= row and m.range.start.line - row <= 3 then
          best = m
          break
        end
      end
    end

    if best then
      return { best }, TestLevel.Method
    end

    scope = 'class'
  end

  if scope == 'class' then
    local best

    for _, c in ipairs(classes) do
      if contains(c.range, row) then
        best = c
      end
    end

    if best or classes[1] then
      return { best or classes[1] }, TestLevel.Class
    end
  end

  return classes, TestLevel.Class
end

---Launch arguments for items at a level, with the full test classpath.
---@param client vim.lsp.Client
---@param items table[]
---@param level integer
---@param buf integer
---@return table|nil args
local function launch_args(client, items, level, buf)
  local names = {}

  for _, item in ipairs(items) do
    table.insert(names, level == TestLevel.Method and item.jdtHandler or item.fullName)
  end

  local first = items[1] or {}
  local req = {
    projectName = first.projectName,
    testLevel = level,
    testKind = first.testKind,
    testNames = names,
  }

  if level == TestLevel.Class and #items > 1 then
    req.testHandles = vim.tbl_map(function(i)
      return i.jdtHandler
    end, items)
  end

  local err, res = async.command(client, 'vscode.java.test.junit.argument', { vim.json.encode(req) }, buf)

  if err or not res then
    util.error('Could not resolve the test launch: ' .. (err and err.message or 'no answer'))
    return nil
  end

  if res.errorMessage then
    util.error(res.errorMessage)
    return nil
  end

  local args = res.body or res
  local uri = first.uri or vim.uri_from_bufnr(buf)
  local cerr, cp = async.command(client, 'java.project.getClasspaths', { uri, vim.json.encode { scope = 'test' } }, buf)

  if not cerr and cp then
    local seen = {}
    local merged = {}

    for _, list in ipairs { args.classpath or {}, cp.classpaths or {} } do
      for _, p in ipairs(list) do
        if not seen[p] then
          seen[p] = true
          table.insert(merged, p)
        end
      end
    end

    args.classpath = merged
  end

  args.testKind = first.testKind

  return args
end

---The java executable for a project: the JDK its build asks for, or the newest one.
---@param root string
---@return string
local function java_for(root)
  local runtimes = require('java-tools.core.runtimes')
  local wanted = tonumber((require('java-tools.core.project').get(root).java_version or ''):match('^(%d+)'))
  local jdk = wanted and runtimes.jdk(wanted)

  -- A newer JDK runs code compiled for an older release.
  if not jdk and wanted then
    for _, j in ipairs(runtimes.find()) do
      if j.major >= wanted then
        jdk = j
      end
    end
  end

  jdk = jdk or runtimes.jdk()

  return jdk and jdk.java or 'java'
end

---Replaces the fake `-port` argument with ours.
---@param args string[]
---@param port integer
---@return string[]
local function with_port(args, port)
  local out = vim.deepcopy(args)

  for i = #out - 1, 1, -1 do
    if out[i] == '-port' then
      out[i + 1] = tostring(port)
      return out
    end
  end

  vim.list_extend(out, { '-port', tostring(port) })

  return out
end

---Writes the classpath into a java @argfile so huge classpaths fit any command line.
---@param args table
---@return string path
local function argfile(args)
  local lines = {}

  if args.classpath and #args.classpath > 0 then
    table.insert(lines, '-cp')
    table.insert(lines, '"' .. table.concat(args.classpath, util.sep):gsub('\\', '\\\\') .. '"')
  end

  if args.modulepath and #args.modulepath > 0 then
    table.insert(lines, '--module-path')
    table.insert(lines, '"' .. table.concat(args.modulepath, util.sep):gsub('\\', '\\\\') .. '"')
  end

  local path = vim.fn.tempname() .. '.argfile'
  util.write_file(path, table.concat(lines, '\n'))

  return path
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

---Opens the socket the test runner connects to.
---@param run java-tools.test.Run
---@return integer|nil port
local function listen(run)
  local server = vim.uv.new_tcp()

  if not server then
    return nil
  end

  server:bind('127.0.0.1', 0)
  run.server = server

  local results = require('java-tools.tools.test.results')
  local panel_render = util.debounce(50, function()
    require('java-tools.tools.test.panel').render()
  end)

  run.parser = require('java-tools.tools.test.protocol').new(function(kind, r)
    if r and (kind == 'start' or kind == 'end' or kind == 'fail') then
      r.output_from = #run.output

      vim.schedule(function()
        results.mark(r)
        panel_render()
      end)
    end
  end)

  server:listen(1, function(err)
    if err then
      return
    end

    local sock = vim.uv.new_tcp()

    if not sock then
      return
    end

    server:accept(sock)
    sock:read_start(function(_, chunk)
      if chunk then
        vim.schedule(function()
          run.parser:feed(chunk)
        end)
      else
        sock:close()
      end
    end)
  end)

  return server:getsockname().port
end

---Starts the JVM for a run.
---@param run java-tools.test.Run
---@param args table launch arguments
local function spawn(run, args)
  local port = listen(run)

  if not port then
    util.error('Could not open a socket for the test runner')
    return
  end

  local vm = vim.deepcopy(args.vmArguments or {})

  if run.opts.coverage then
    vim.list_extend(vm, require('java-tools.tools.test.coverage').vm_args(run))
  end

  local file = argfile(args)
  local cmd = { java_for(run.root) }
  vim.list_extend(cmd, vm)
  table.insert(cmd, '@' .. file)
  table.insert(cmd, args.mainClass)
  vim.list_extend(cmd, with_port(args.programArguments or {}, port))

  run.cmd = cmd

  local function collect(_, data)
    if data then
      vim.schedule(function()
        vim.list_extend(run.output, vim.split(data, '\n', { plain = true, trimempty = true }))
      end)
    end
  end

  local ok, proc = pcall(vim.system, cmd, {
    cwd = args.workingDirectory or run.root,
    text = true,
    stdout = collect,
    stderr = collect,
  }, function(res)
    os.remove(file)

    vim.schedule(function()
      run.exit_code = res.code
      -- The socket can deliver its last lines after the process exits.
      vim.defer_fn(function()
        finish(run)
      end, 150)
    end)
  end)

  if not ok then
    util.error('Could not start java: ' .. tostring(proc))
    finish(run)
    return
  end

  run.process = proc
end

---Debugs through nvim-dap with the same launch.
---@param run java-tools.test.Run
---@param args table
local function debug(run, args)
  local ok, dap = pcall(require, 'dap')

  if not ok then
    util.error('Debugging tests needs nvim-dap')
    return
  end

  local port = listen(run)

  dap.run({
    type = 'java',
    request = 'launch',
    name = 'Debug test',
    mainClass = args.mainClass,
    projectName = args.projectName,
    cwd = args.workingDirectory or run.root,
    classPaths = args.classpath,
    modulePaths = args.modulepath or {},
    vmArgs = table.concat(args.vmArguments or {}, ' '),
    args = table.concat(with_port(args.programArguments or {}, port --[[@as integer]]), ' '),
    javaExec = java_for(run.root),
    noDebug = false,
  }, {
    after = function()
      vim.defer_fn(function()
        finish(run)
      end, 150)
    end,
  })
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
        local items = find_items(client, vim.uri_from_fname(f), buf) or {}
        local classes = flatten(items)
        vim.list_extend(picked, classes)
      end

      level = TestLevel.Class
    else
      local items = find_items(client, vim.uri_from_bufnr(buf), buf)

      if not items then
        return
      end

      picked, level = pick(items, scope, row)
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

  local args = launch_args(client, spec.items, spec.level, spec.buf)

  if not args then
    run.finished = true
    return
  end

  run.args = args

  if spec.opts.debug then
    debug(run, args)
  else
    spawn(run, args)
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
        local found = find_items(client, loc.uri, last.buf) or {}
        local _, methods = flatten(found)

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
    local items = find_items(client, loc.uri, buf) or {}
    local _, methods = flatten(items)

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
