---@mod java-tools.tools.run.process running apps
---
---@brief [[
---Starts a run configuration in a terminal buffer and keeps track of it: pid, port
---(read from the startup log), status and start time. The terminal stays alive when
---its window closes, so `:Java run apps` can show it again.
---@brief ]]

local async = require('java-tools.core.async')
local configs = require('java-tools.tools.run.configs')
local jdtls = require('java-tools.core.jdtls')
local util = require('java-tools.core.util')

local M = {}

---@class java-tools.run.App
---@field id integer
---@field name string
---@field cfg java-tools.run.Config
---@field root string
---@field job integer|nil
---@field buf integer|nil
---@field pid integer|nil
---@field port integer|nil
---@field status 'starting'|'running'|'exited'|'failed'
---@field code integer|nil
---@field started number os.time
---@field cmd string[]
---@field debug boolean|nil

---@type table<integer, java-tools.run.App>
M.apps = {}
local next_id = 0

---Port patterns of the usual servers.
local PORT_PATTERNS = {
  'Tomcat started on port[s]?%(?s?%)?:?%s*(%d+)',
  'Tomcat started on port (%d+)',
  'Netty started on port (%d+)',
  'Jetty started on port[s]?%s*(%d+)',
  'Undertow started on port[s]?%s*(%d+)',
  'started on port[s]?%(?s?%)?:?%s*(%d+)',
  'Listening on .-:(%d+)',
}

---@param line string
---@return integer|nil
function M.port_in(line)
  for _, p in ipairs(PORT_PATTERNS) do
    local port = line:match(p)

    if port then
      return tonumber(port)
    end
  end
end

---@return java-tools.run.App[]
function M.list()
  local list = vim.tbl_values(M.apps)

  table.sort(list, function(a, b)
    return a.id < b.id
  end)

  return list
end

---@param name string
---@return java-tools.run.App|nil
function M.find(name)
  for _, app in pairs(M.apps) do
    if app.name == name and (app.status == 'running' or app.status == 'starting') then
      return app
    end
  end
end

---The JDK java of a config.
---@param cfg java-tools.run.Config
---@param root string
---@return string
local function java_of(cfg, root)
  if cfg.jdk and cfg.jdk ~= '' then
    return vim.fs.joinpath(cfg.jdk, 'bin', 'java')
  end

  local runtimes = require('java-tools.core.runtimes')
  local wanted = tonumber((require('java-tools.core.project').get(root).java_version or ''):match('^(%d+)'))
  local jdk = wanted and runtimes.jdk(wanted)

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

---Program arguments of a config, with the active profiles.
---@param cfg java-tools.run.Config
---@return string[]
local function program_args(cfg)
  local args = configs.words(cfg.args)

  if cfg.profiles and cfg.profiles ~= '' then
    table.insert(args, '--spring.profiles.active=' .. cfg.profiles)
  end

  return args
end

---The command that runs a config through the build tool.
---@param cfg java-tools.run.Config
---@param root string
---@return string[]|nil
function M.build_command(cfg, root)
  local project = require('java-tools.core.project')
  local p = project.get(root)
  local exe = project.build_cmd(root)

  if not exe then
    return nil
  end

  local cmd = { exe }

  if p.build == 'maven' then
    table.insert(cmd, 'spring-boot:run')

    if cfg.profiles and cfg.profiles ~= '' then
      table.insert(cmd, '-Dspring-boot.run.profiles=' .. cfg.profiles)
    end

    if cfg.vm_options and cfg.vm_options ~= '' then
      table.insert(cmd, '-Dspring-boot.run.jvmArguments=' .. cfg.vm_options)
    end

    if cfg.args and cfg.args ~= '' then
      table.insert(cmd, '-Dspring-boot.run.arguments=' .. cfg.args)
    end
  else
    table.insert(cmd, 'bootRun')
    table.insert(cmd, '--console=plain')
    local args = program_args(cfg)

    if #args > 0 then
      table.insert(cmd, '--args=' .. table.concat(args, ' '))
    end
  end

  return cmd
end

---Resolves the java command of a config through jdtls. Must run inside async.run.
---@param cfg java-tools.run.Config
---@param root string
---@param client vim.lsp.Client
---@return string[]|nil cmd, string|nil argfile
function M.java_command(cfg, root, client)
  local buf = jdtls.client_buf(client)
  local main, project = cfg.main, cfg.project

  if not project or project == '' then
    local err, mains = async.command(client, 'vscode.java.resolveMainClass', {}, buf)

    if not err then
      for _, m in ipairs(mains or {}) do
        if m.mainClass == main then
          project = m.projectName
        end
      end
    end
  end

  local err, paths = async.command(client, 'vscode.java.resolveClasspath', { main, project or '' }, buf)

  if err or not paths then
    util.error('Could not resolve the classpath of ' .. tostring(main) .. ': ' .. (err and err.message or 'no answer'))
    return nil
  end

  local cp = vim.tbl_filter(function(p)
    return vim.uv.fs_stat(p) ~= nil
  end, paths[2] or {})
  local mp = paths[1] or {}

  local lines = {}

  if #cp > 0 then
    vim.list_extend(lines, { '-cp', '"' .. table.concat(cp, util.sep) .. '"' })
  end

  if #mp > 0 then
    vim.list_extend(lines, { '--module-path', '"' .. table.concat(mp, util.sep) .. '"' })
  end

  local file = vim.fn.tempname() .. '.argfile'
  util.write_file(file, table.concat(lines, '\n'))

  local cmd = { java_of(cfg, root) }
  vim.list_extend(cmd, configs.words(cfg.vm_options))
  table.insert(cmd, '@' .. file)
  table.insert(cmd, main)
  vim.list_extend(cmd, program_args(cfg))

  return cmd, file
end

---@param app java-tools.run.App
local function on_line(app, line)
  if not app.port then
    local port = M.port_in(line)

    if port then
      app.port = port
      app.status = 'running'
      require('java-tools.tools.run.panel').render()
    end
  end

  if app.status == 'starting' and line:find('Started %S+ in [%d.]+ seconds') then
    app.status = 'running'
    require('java-tools.tools.run.panel').render()
  end
end

---Starts an app in a hidden terminal buffer.
---@param app java-tools.run.App
---@param env table<string, string>
---@param cwd string
---@param argfile string|nil
local function spawn(app, env, cwd, argfile)
  local buf = vim.api.nvim_create_buf(false, false)
  vim.bo[buf].bufhidden = 'hide'
  app.buf = buf

  local partial = ''

  local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
    app.job = vim.fn.jobstart(app.cmd, {
      term = true,
      cwd = cwd,
      -- jobstart rejects an empty env table.
      env = next(env) and env or nil,
      on_stdout = function(_, data)
        if not data then
          return
        end

        data[1] = partial .. data[1]
        partial = data[#data]

        for i = 1, #data - 1 do
          on_line(app, (data[i]:gsub('\27%[[%d;]*m', '')))
        end
      end,
      on_exit = function(_, code)
        app.code = code
        -- A stop ends with SIGTERM (143) or the terminal's SIGHUP (129); that is not a failure.
        app.status = (code == 0 or app.stopping or code == 143 or code == 130) and 'exited' or 'failed'

        if argfile then
          os.remove(argfile)
        end

        vim.schedule(function()
          require('java-tools.tools.run.panel').render()

          if app.status == 'failed' and not app.stopping then
            util.warn(('%s exited with %d. :Java run log shows why.'):format(app.name, code))
          end
        end)
      end,
    })
  end)

  if not ok then
    app.job = 0
    util.error('Could not start ' .. app.name .. ': ' .. tostring(err))
  end

  if (app.job or 0) <= 0 then
    app.status = 'failed'
    util.error('Could not start ' .. app.name)
    return
  end

  app.pid = vim.fn.jobpid(app.job)
  pcall(vim.api.nvim_buf_set_name, buf, ('java-tools://run/%d/%s'):format(app.id, app.name))
end

---Shows the log terminal of an app in a split.
---@param app java-tools.run.App
function M.show(app)
  if not app.buf or not vim.api.nvim_buf_is_valid(app.buf) then
    util.warn('No log for ' .. app.name)
    return
  end

  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_buf(w) == app.buf then
      vim.api.nvim_set_current_win(w)
      return
    end
  end

  vim.cmd('botright split')
  vim.api.nvim_win_set_buf(0, app.buf)
  vim.api.nvim_win_set_height(0, math.max(10, math.floor(vim.o.lines * 0.3)))
  vim.cmd('normal! G')
  vim.cmd('wincmd p')
end

---Builds the workspace first when the config asks for it. Must run inside async.run.
---@param client vim.lsp.Client
---@return boolean ok
local function build_first(client)
  local err, status = async.request(client, 'java/buildWorkspace', false, jdtls.client_buf(client))

  -- 1 is SUCCEED; 2 (with errors) still runs, like IntelliJ asking is too slow here.
  if err then
    util.warn('Build failed: ' .. (err.message or ''))
    return true
  end

  if status == 0 then
    util.error('The build failed. Fix the errors or turn off "build before launch".')
    return false
  end

  return true
end

---Starts a config. Must run inside async.run.
---@param cfg java-tools.run.Config
---@param root string
---@param opts? { debug?: boolean }
function M.start(cfg, root, opts)
  opts = opts or {}

  if cfg.type == 'junit' then
    M.start_junit(cfg, root)
    return
  end

  local running = M.find(cfg.name)

  if running then
    M.stop(running)
    async.sleep(800)
  end

  configs.set_last(root, cfg.name)

  if opts.debug then
    M.debug(cfg, root)
    return
  end

  local client = jdtls.client()
  local cmd, argfile

  if cfg.runner == 'build' or not client then
    cmd = M.build_command(cfg, root)
  else
    if cfg.build_before ~= false and not build_first(client) then
      return
    end

    cmd, argfile = M.java_command(cfg, root, client)
  end

  if not cmd then
    return
  end

  next_id = next_id + 1

  ---@type java-tools.run.App
  local app = {
    id = next_id,
    name = cfg.name,
    cfg = cfg,
    root = root,
    status = 'starting',
    started = os.time(),
    cmd = cmd,
  }

  M.apps[app.id] = app

  local env = vim.tbl_extend('force', {}, cfg.env or {})

  if cfg.runner == 'build' and cfg.profiles and cfg.profiles ~= '' then
    env.SPRING_PROFILES_ACTIVE = cfg.profiles
  end

  spawn(app, env, cfg.cwd or root, argfile)
  M.show(app)
  util.notify('Started ' .. app.name)
  require('java-tools.tools.run.panel').render()
end

---Debugs a config through nvim-dap.
---@param cfg java-tools.run.Config
---@param root string
function M.debug(cfg, root)
  local ok, dap = pcall(require, 'dap')

  if not ok then
    util.error('Debugging needs nvim-dap')
    return
  end

  local tool = require('java-tools.core.tools').get('debug')

  if tool then
    require('java-tools.tools.debug.dap').register()
  end

  dap.run {
    type = 'java',
    request = 'launch',
    name = cfg.name,
    mainClass = cfg.main,
    projectName = cfg.project,
    vmArgs = cfg.vm_options,
    args = table.concat(program_args(cfg), ' '),
    env = cfg.env,
    cwd = cfg.cwd or root,
    javaExec = java_of(cfg, root),
  }
end

---Runs an IntelliJ JUnit config through the test tool.
---@param cfg java-tools.run.Config
---@param root string
function M.start_junit(cfg, root)
  if not cfg.test_class then
    util.warn('This JUnit configuration has no class. Run package tests with :Java test package.')
    return
  end

  local results = require('java-tools.tools.test.results')
  local file = results.file_of(cfg.test_class, root)

  if not file then
    util.warn('Cannot find ' .. cfg.test_class)
    return
  end

  vim.schedule(function()
    vim.cmd.edit(vim.fn.fnameescape(file))

    if cfg.test_method then
      vim.fn.search('\\<' .. cfg.test_method .. '\\s*(')
      require('java-tools.tools.test.runner').run('nearest')
    else
      require('java-tools.tools.test.runner').run('class')
    end
  end)
end

---Stops an app: SIGTERM first so Spring shuts down cleanly, SIGKILL after 5 seconds.
---@param app java-tools.run.App
function M.stop(app)
  if not app.job or app.status == 'exited' or app.status == 'failed' then
    return
  end

  app.stopping = true

  -- SIGTERM lets Spring run its shutdown hooks; the terminal's own stop is a SIGHUP.
  if app.pid then
    pcall(vim.uv.kill, app.pid, 'sigterm')
  else
    vim.fn.jobstop(app.job)
  end

  vim.defer_fn(function()
    if app.status == 'running' or app.status == 'starting' then
      vim.fn.jobstop(app.job)

      if app.pid then
        pcall(vim.uv.kill, app.pid, 'sigkill')
      end
    end
  end, 5000)
end

function M.stop_all()
  for _, app in pairs(M.apps) do
    M.stop(app)
  end
end

---Forgets apps that have exited, wiping their log buffers.
function M.prune()
  for id, app in pairs(M.apps) do
    if app.status == 'exited' or app.status == 'failed' then
      if app.buf and vim.api.nvim_buf_is_valid(app.buf) then
        pcall(vim.api.nvim_buf_delete, app.buf, { force = true })
      end

      M.apps[id] = nil
    end
  end
end

vim.api.nvim_create_autocmd('VimLeavePre', {
  group = vim.api.nvim_create_augroup('java-tools.run.exit', { clear = true }),
  callback = function()
    for _, app in pairs(M.apps) do
      if app.pid and (app.status == 'running' or app.status == 'starting') then
        pcall(vim.uv.kill, app.pid, 'sigterm')
      end
    end
  end,
})

return M
