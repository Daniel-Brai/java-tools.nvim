---@mod java-tools.tools.spring.server the Spring Boot language server
---
---@brief [[
---Runs the Spring Boot Language Server from vscode-spring-boot as `spring-boot`, only in
---projects that depend on Spring Boot. It gives properties and YAML completion, hover
---and validation, bean and endpoint symbols, @Value and SpEL support, and Boot hints in
---Java.
---
---It learns the classpath through jdtls: jdtls loads Spring's bundle, asks the editor
---to run `vscode-spring-boot.ls.start`, and the server then registers classpath
---listeners that are forwarded to jdtls. Its questions about Java types (`sts/javaType`
---and friends) are answered by jdtls too.
---
---Fields this plugin does not set can come from `vim.lsp.config('spring-boot', ...)`.
---@brief ]]

local config = require('java-tools.config.internal')
local util = require('java-tools.core.util')

local M = {}

M.NAME = 'spring-boot'

---@return vim.lsp.Client|nil
function M.client()
  return vim.lsp.get_clients({ name = M.NAME })[1]
end

local function is_app_props(name)
  local base = vim.fs.basename(name)
  return base:match('^application.*%.properties$') ~= nil or base:match('^bootstrap.*%.properties$') ~= nil
end

local function is_app_yml(name)
  local base = vim.fs.basename(name)
  return base:match('^application.*%.ya?ml$') ~= nil or base:match('^bootstrap.*%.ya?ml$') ~= nil
end

M.is_app_props = is_app_props
M.is_app_yml = is_app_yml

---The command that starts the server, or nil.
---@return string[]|nil
local function cmd()
  local dir = require('java-tools.core.install').path('spring_boot')

  if not dir then
    return nil
  end

  local ls = vim.fs.joinpath(dir, 'extension', 'language-server')
  local jar = vim.fn.glob(vim.fs.joinpath(ls, 'spring-boot-language-server*.jar'), true, true)[1]
  local java = require('java-tools.core.runtimes').server_java()

  if not jar or not java then
    return nil
  end

  local opts = config.tool('spring')
  local log = opts.log_file or (util.is_win and 'NUL' or '/dev/null')
  local c = {
    java,
    '-XX:TieredStopAtLevel=1',
    '-XX:+AutoCreateSharedArchive',
    '-XX:SharedArchiveFile='
      .. vim.fs.joinpath(vim.fn.stdpath('cache') --[[@as string]], 'java-tools', 'spring-boot.jsa'),
    '-Xmx' .. (opts.memory or '1G'),
    '-XX:+UseZGC',
    '-Djdk.util.zip.disableZip64ExtraFieldValidation=true',
    '-Dsts.lsp.client=vscode',
    '-Dsts.log.file=' .. log,
    '-Dspring.config.location=classpath:/application.properties',
    '-Dspring.profiles.active=file-logging',
    '-Dlogging.file.name=' .. log,
    '-Dlogging.level.root=' .. (opts.log_level or 'warn'),
  }

  -- The server talks over stdio. Its embedded web server only serves an MCP endpoint
  -- for AI agents, so it stays off unless `tools.spring.mcp = true`, and then only on localhost.
  if opts.mcp then
    table.insert(c, '-Dserver.address=127.0.0.1')
  else
    vim.list_extend(c, { '-Dspring.main.web-application-type=none', '-Dspring.ai.mcp.server.enabled=false' })
  end

  vim.list_extend(c, opts.jvm_args or {})
  vim.list_extend(c, { '-jar', jar })

  return c
end

---Settings the server reads. `jpql` is off since the jpa tool checks queries against
---the entities; turn it back on with `tools.spring.jpql = true`.
---@return table
function M.settings()
  local opts = config.tool('spring')

  return vim.tbl_deep_extend('force', {
    ['boot-java'] = {
      jpql = opts.jpql == true,
      ['support-spring-xml-config'] = { on = false },
      ['scan-java-test-sources'] = { on = false },
      ['modulith-project-tracking'] = true,
      java = {
        ['beans-structure-tree'] = true,
        reconcilers = true,
        completions = { ['inject-bean'] = true },
        ['codelens-over-query-methods'] = true,
        ['codelens-web-configs-on-controller-classes'] = true,
      },
      properties = { completions = { ['elide-prefix'] = false } },
      cron = { ['inlay-hints'] = true },
      -- Off like in VS Code: the server would otherwise open an MCP port nobody asked for.
      ai = { ['mcp-server-enabled'] = opts.mcp == true },
      validation = { java = { reconcilers = true } },
    },
    ['spring-boot'] = { ls = { problem = {} } },
  }, opts.settings or {})
end

---Whether an LSP position sits inside a JPQL or SQL string the jpa tool knows about.
---@param params { textDocument: { uri: string }, position: lsp.Position }
---@return boolean
local function in_query(params)
  local ok, buf = pcall(vim.uri_to_bufnr, params.textDocument.uri)

  if not ok or not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].filetype ~= 'java' then
    return false
  end

  local queries = require('java-tools.tools.jpa.queries')
  local _, starts = queries.of_buffer(buf)
  local row = params.position.line
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ''
  local col_ok, col = pcall(vim.str_byteindex, line, 'utf-16', params.position.character, false)

  return queries.at(buf, (starts[row + 1] or 1) + (col_ok and col or params.position.character)) ~= nil
end

---Keeps the server out of completion inside JPQL and SQL strings. It offers repository
---method names there (findBy, countBy, ...), which push the entity's attributes down.
---@param client vim.lsp.Client
function M.skip_queries(client)
  local request = client.request

  ---@diagnostic disable-next-line: duplicate-set-field
  client.request = function(self, method, params, handler, bufnr)
    if method == 'textDocument/completion' and handler and params and params.position then
      local ok, inside = pcall(in_query, params)

      if ok and inside then
        handler(nil, { isIncomplete = false, items = {} }, { method = method, client_id = self.id, bufnr = bufnr })
        return true, nil
      end
    end

    return request(self, method, params, handler, bufnr)
  end
end

---Runs a jdtls command and waits a bounded time for it, since the server asked and
---needs an answer. The command itself keeps running when the wait gives up.
---@param command string
---@param args any
---@param timeout integer
---@return any
local function jdtls_sync(command, args, timeout)
  local client = require('java-tools.core.jdtls').client()

  if not client then
    return vim.NIL
  end

  local done, result = false, nil

  ---@diagnostic disable-next-line: param-type-mismatch
  client:request('workspace/executeCommand', { command = command, arguments = args }, function(err, res)
    done = true
    result = not err and res or nil
  end)

  vim.wait(timeout, function()
    return done
  end, 5)

  return result == nil and vim.NIL or result
end

---Runs a command on the Spring Boot server.
---@param command string
---@param args any[]
---@param cb? fun(err: any, result: any)
function M.execute(command, args, cb)
  local client = M.client()

  if client then
    ---@diagnostic disable-next-line: param-type-mismatch
    client:request('workspace/executeCommand', { command = command, arguments = args }, cb or function() end)
  elseif cb then
    cb { message = 'Spring Boot server is not running' }
  end
end

local JAVA_DATA = {
  ['sts/javaType'] = 'sts.java.type',
  ['sts/javadocHoverLink'] = 'sts.java.javadocHoverLink',
  ['sts/javaLocation'] = 'sts.java.location',
  ['sts/javadoc'] = 'sts.java.javadoc',
  ['sts/javaSearchTypes'] = 'sts.java.search.types',
  ['sts/javaSearchPackages'] = 'sts.java.search.packages',
  ['sts/javaSubTypes'] = 'sts.java.hierarchy.subtypes',
  ['sts/javaSuperTypes'] = 'sts.java.hierarchy.supertypes',
  ['sts/javaCodeComplete'] = 'sts.java.code.completions',
  ['sts/project/gav'] = 'sts.project.gav',
}

-- How long the classpath listener waits for jdtls. The server gives up after 10 s.
local LISTENER_TIMEOUT = 8000

---@type table<string, lsp.Handler>
local handlers = {
  ['sts/highlight'] = function()
    return vim.NIL
  end,
  ['sts/moveCursor'] = function(_, result)
    if result and result.uri and result.position then
      local buf = vim.uri_to_bufnr(result.uri)

      for _, win in ipairs(util.wins_of(buf)) do
        pcall(vim.api.nvim_win_set_cursor, win, { result.position.line + 1, result.position.character })
      end
    end

    return { applied = true }
  end,
  ['sts/progress'] = function()
    return vim.NIL
  end,
  ['sts/liveprocess/connected'] = function()
    return vim.NIL
  end,
  ['sts/addClasspathListener'] = function(_, result)
    local id = result.callbackCommandId

    -- jdtls calls this command with each classpath change; it goes on to our server.
    vim.lsp.commands[id] = function(args)
      M.execute(id, args)
      M.settle()
      return vim.NIL
    end

    return jdtls_sync('sts.java.addClasspathListener', { id }, LISTENER_TIMEOUT)
  end,
  ['sts/removeClasspathListener'] = function(_, result)
    local id = result.callbackCommandId
    vim.lsp.commands[id] = nil
    return jdtls_sync('sts.java.removeClasspathListener', { id }, LISTENER_TIMEOUT)
  end,
  ['workspace/executeClientCommand'] = function(_, params, ctx)
    local fn = vim.lsp.commands[params.command]

    if not fn then
      return vim.lsp.rpc_response_error(
        vim.lsp.protocol.ErrorCodes.MethodNotFound,
        'Unknown command ' .. params.command
      )
    end

    local ok, res = pcall(fn, params.arguments, ctx)
    return ok and (res == nil and vim.NIL or res)
      or vim.lsp.rpc_response_error(vim.lsp.protocol.ErrorCodes.InternalError, tostring(res))
  end,
}

for method, command in pairs(JAVA_DATA) do
  handlers[method] = function(_, result)
    return jdtls_sync(command, result, 3000)
  end
end

-- Settings again once a burst of classpath events goes quiet, so projects that arrived
-- after initialize get indexed from source. See spring-boot.nvim's classpath.lua.
local settle_gen = 0
local settle_count = 0

function M.settle()
  if settle_count >= 2 then
    return
  end

  settle_gen = settle_gen + 1
  local gen = settle_gen

  vim.defer_fn(function()
    local client = M.client()

    if gen ~= settle_gen or not client then
      return
    end

    settle_count = settle_count + 1
    client:notify('workspace/didChangeConfiguration', { settings = M.settings() })
  end, 1500)
end

local registered = false

---Registers the `spring-boot` config. It attaches to Java buffers and to the
---application properties and YAML files of Spring Boot projects.
function M.register()
  if registered then
    return
  end

  registered = true

  local ours = {
    filetypes = { 'java', 'yaml', 'jproperties' },
    cmd = function(dispatchers)
      local c = cmd()

      if not c then
        error('The Spring Boot language server is not installed. Run :Java install spring_boot')
      end

      return vim.lsp.rpc.start(c, dispatchers)
    end,
    root_dir = function(buf, on_dir)
      local path = vim.api.nvim_buf_get_name(buf)

      if path == '' or path:match('^%a+://') then
        return
      end

      local ft = vim.bo[buf].filetype

      if (ft == 'yaml' and not is_app_yml(path)) or (ft == 'jproperties' and not is_app_props(path)) then
        return
      end

      local root = require('java-tools.core.jdtls').root(path)

      if require('java-tools.core.project').get(root).uses.spring_boot then
        on_dir(root)
      end
    end,
    get_language_id = function(buf, ft)
      local path = vim.api.nvim_buf_get_name(buf)

      if ft == 'yaml' and is_app_yml(path) then
        return 'spring-boot-properties-yaml'
      elseif ft == 'jproperties' and is_app_props(path) then
        return 'spring-boot-properties'
      end

      return ft
    end,
    init_options = { enableJdtClasspath = false },
    settings = M.settings(),
    capabilities = vim.tbl_deep_extend(
      'force',
      require('java-tools.core.jdtls').capabilities(),
      { workspace = { executeCommand = { dynamicRegistration = false } } }
    ),
    before_init = function(params, cfg)
      params.initializationOptions = params.initializationOptions or {}
      params.initializationOptions.workspaceFolders = cfg.root_dir and { vim.uri_from_fname(cfg.root_dir) } or nil
    end,
    on_init = function(client)
      client:notify('workspace/didChangeConfiguration', { settings = M.settings() })
      M.skip_queries(client)
    end,
    handlers = handlers,
    -- One server for every Spring project, like VS Code.
    reuse_client = function(client, cfg)
      return client.name == cfg.name
    end,
  }

  local others = vim.lsp.config[M.NAME] or {}
  vim.lsp.config(M.NAME, vim.tbl_deep_extend('force', others, ours))
end

---Starts the server for Spring Boot projects, installing it the first time.
function M.enable()
  require('java-tools.core.install').with('spring_boot', function(path)
    if not path then
      return
    end

    M.register()

    if not vim.lsp.is_enabled(M.NAME) then
      vim.lsp.enable(M.NAME)
    end

    -- jdtls started before the bundle was there: restart it once so Spring's bundle loads.
    local tool = require('java-tools.tools.spring')

    if not tool.bundled and #vim.lsp.get_clients { name = 'jdtls' } > 0 and not M.restarted then
      M.restarted = true
      util.notify('Restarting jdtls to load the Spring Boot extension')
      require('java-tools.core.jdtls').restart()
    end
  end)
end

return M
