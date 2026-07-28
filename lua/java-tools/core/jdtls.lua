---@mod java-tools.jdtls the jdtls client
---
---@brief [[
---Registers jdtls with |vim.lsp.config()| as `jdtls` and starts it for Java buffers.
---
---Each project root gets its own jdtls with its own workspace data in
---`jdtls.workspace_dir`. The root is the top of a Maven or Gradle build, so every
---module of a multi-module build shares one server.
---
---Tools add jdtls extension bundles and settings. The Lombok agent loads when
---`jdtls.lombok` is on. The JDKs found by |java-tools.runtimes| become
---`java.configuration.runtimes`, so each project builds with the Java it asks for.
---
---Fields this plugin does not set, like `on_attach`, can come from
---`vim.lsp.config('jdtls', ...)`.
---@brief ]]

local config = require('java-tools.config.internal')
local util = require('java-tools.core.util')

local M = {}

M.NAME = 'jdtls'

---@param buf? integer
---@return vim.lsp.Client|nil
function M.client(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local client = vim.lsp.get_clients({ bufnr = buf, name = M.NAME })[1]

  if client then
    return client
  end

  -- From a non-Java buffer (pom.xml, a template, a panel), use the jdtls of the same project.
  local path = vim.api.nvim_buf_get_name(buf)
  local root = path ~= '' and M.root(path) or vim.fn.getcwd()

  for _, c in ipairs(vim.lsp.get_clients { name = M.NAME }) do
    if c.root_dir == root then
      return c
    end
  end

  return vim.lsp.get_clients({ name = M.NAME })[1]
end

---A buffer jdtls is attached to, for requests that need one.
---@param client vim.lsp.Client
---@return integer|nil
function M.client_buf(client)
  local cur = vim.api.nvim_get_current_buf()

  if client.attached_buffers[cur] then
    return cur
  end

  return next(client.attached_buffers)
end

local TOP_MARKERS = { 'mvnw', 'gradlew', 'settings.gradle', 'settings.gradle.kts' }
local BUILD_FILES = { 'pom.xml', 'build.gradle', 'build.gradle.kts' }

---The project root for a file: the top of its build, so modules share one server.
---@param path string
---@return string
function M.root(path)
  local dir = vim.fs.dirname(path)

  -- A wrapper or settings file marks the top of a build.
  local top = vim.fs.root(dir, TOP_MARKERS)

  if top then
    -- A wrapper inside a module still belongs to the parent build when the parent lists it.
    local parent = vim.fs.root(vim.fs.dirname(top), TOP_MARKERS)

    if parent and util.exists(vim.fs.joinpath(parent, 'settings.gradle')) then
      return parent
    end

    return top
  end

  -- Without one, walk up through consecutive folders that have a build file.
  local nearest = vim.fs.root(dir, BUILD_FILES)

  if nearest then
    local root = nearest

    while true do
      local up = vim.fs.dirname(root)

      if up == root then
        break
      end

      local has = false

      for _, f in ipairs(BUILD_FILES) do
        if util.exists(vim.fs.joinpath(up, f)) then
          has = true
        end
      end

      if not has then
        break
      end

      root = up
    end

    return root
  end

  return vim.fs.root(dir, config.jdtls.root_markers) or dir
end

---Where jdtls keeps the data of a project.
---@param root string
---@return string
function M.workspace(root)
  local name = vim.fs.basename(root):gsub('[^%w._-]', '_')
  local hash = vim.fn.sha256(root):sub(1, 8)

  return vim.fs.joinpath(config.jdtls.workspace_dir, name .. '-' .. hash)
end

---Arguments that start jdtls, or nil and why it can't start.
---@param root string
---@return string[]|nil cmd, string|nil err
function M.cmd(root)
  local install = require('java-tools.core.install')
  local java, err = require('java-tools.core.runtimes').server_java()

  if not java then
    return nil, err
  end

  local home = install.path('jdtls')

  if not home then
    return nil, 'jdtls is not installed. Run :Java install'
  end

  local launcher = vim.fn.glob(vim.fs.joinpath(home, 'plugins', 'org.eclipse.equinox.launcher_*.jar'), true, true)[1]
  local os_name = util.is_win and 'win' or (vim.fn.has('mac') == 1 and 'mac' or 'linux')

  if vim.fn.has('mac') == 1 and vim.uv.os_uname().machine == 'arm64' then
    os_name = 'mac_arm'
  elseif os_name == 'linux' and vim.uv.os_uname().machine == 'aarch64' then
    os_name = 'linux_arm'
  end

  local shared = vim.fs.joinpath(home, 'config_' .. os_name)
  local own =
    vim.fs.joinpath(vim.fn.stdpath('cache') --[[@as string]], 'java-tools', 'jdtls-config', install.wanted('jdtls'))
  vim.fn.mkdir(own, 'p')

  local cmd = {
    java,
    '-Declipse.application=org.eclipse.jdt.ls.core.id1',
    '-Dosgi.bundles.defaultStartLevel=4',
    '-Declipse.product=org.eclipse.jdt.ls.core.product',
    '-Dosgi.checkConfiguration=true',
    '-Dosgi.sharedConfiguration.area=' .. shared,
    '-Dosgi.sharedConfiguration.area.readOnly=true',
    '-Dosgi.configuration.cascaded=true',
    '-Dlog.level=ALL',
    '-Xms1g',
    -- The JVM keeps loaded classes in this archive and maps it on the next start.
    '-XX:+AutoCreateSharedArchive',
    '-XX:SharedArchiveFile=' .. vim.fs.joinpath(own, 'jdtls.jsa'),
    '-XX:+UseParallelGC',
    '-XX:GCTimeRatio=4',
    '-XX:AdaptiveSizePolicyWeight=90',
    '-Dsun.zip.disableMemoryMapping=true',
    '--add-modules=ALL-SYSTEM',
    '--add-opens',
    'java.base/java.util=ALL-UNNAMED',
    '--add-opens',
    'java.base/java.lang=ALL-UNNAMED',
  }

  if config.jdtls.lombok then
    local lombok = install.path('lombok')

    if lombok then
      -- The class archive refuses to be written while an agent runs, unless allowed.
      vim.list_extend(cmd, {
        '-XX:+UnlockDiagnosticVMOptions',
        '-XX:+AllowArchivingWithJavaAgent',
        '-javaagent:' .. vim.fs.joinpath(lombok, 'lombok.jar'),
      })
    end
  end

  vim.list_extend(cmd, config.jdtls.jvm_args)
  vim.list_extend(cmd, { '-jar', launcher, '-configuration', own, '-data', M.workspace(root) })

  return cmd
end

---The `java` settings jdtls gets: our defaults, then each tool's, then the user's.
---@param root string
---@return table
function M.settings(root)
  local java = {
    home = nil,
    configuration = {
      updateBuildConfiguration = 'automatic',
      runtimes = require('java-tools.core.runtimes').runtimes(),
    },
    autobuild = { enabled = true },
    maxConcurrentBuilds = math.max(1, math.min(4, #vim.uv.cpu_info())),
    import = {
      maven = { enabled = true, offline = { enabled = false } },
      gradle = { enabled = true, wrapper = { enabled = true }, annotationProcessing = { enabled = true } },
      exclusions = { '**/node_modules/**', '**/.metadata/**', '**/archetype-resources/**', '**/META-INF/maven/**' },
      generatesMetadataFilesAtProjectRoot = false,
    },
    maven = { downloadSources = true, updateSnapshots = false },
    eclipse = { downloadSources = true },
    references = { includeDecompiledSources = true, includeAccessors = true },
    referencesCodeLens = { enabled = true },
    implementationsCodeLens = { enabled = 'all' },
    signatureHelp = { enabled = true, description = { enabled = true } },
    contentProvider = { preferred = 'fernflower' },
    inlayHints = { parameterNames = { enabled = 'literals' }, parameterTypes = { enabled = false } },
    symbols = { includeSourceMethodDeclarations = true },
    format = { enabled = true, onType = { enabled = true }, insertSpaces = true, tabSize = 4 },
    saveActions = { organizeImports = false },
    cleanup = { actionsOnSave = {} },
    completion = {
      enabled = true,
      guessMethodArguments = 'insertBestGuessedArguments',
      postfix = { enabled = true },
      chain = { enabled = true },
      matchCase = 'off',
      lazyResolveTextEdit = { enabled = true },
      maxResults = 0,
      favoriteStaticMembers = {
        'org.junit.jupiter.api.Assertions.*',
        'org.junit.jupiter.api.Assumptions.*',
        'org.junit.jupiter.api.DynamicContainer.*',
        'org.junit.jupiter.api.DynamicTest.*',
        'org.assertj.core.api.Assertions.*',
        'org.mockito.Mockito.*',
        'org.mockito.ArgumentMatchers.*',
        'org.mockito.Answers.*',
        'org.hamcrest.Matchers.*',
        'org.hamcrest.MatcherAssert.*',
        'org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*',
        'org.springframework.test.web.servlet.result.MockMvcResultMatchers.*',
        'org.springframework.test.web.servlet.result.MockMvcResultHandlers.*',
        'java.util.Objects.requireNonNull',
        'java.util.Objects.requireNonNullElse',
        'java.util.stream.Collectors.*',
      },
      filteredTypes = { 'com.sun.*', 'io.micrometer.shaded.*', 'java.awt.*', 'jdk.*', 'sun.*', 'org.graalvm.*' },
      importOrder = { '#', 'java', 'javax', 'jakarta', 'org', 'com', '' },
    },
    sources = { organizeImports = { starThreshold = 99, staticStarThreshold = 99 } },
    codeGeneration = {
      toString = { template = '${object.className}{${member.name()}=${member.value}, ${otherMembers}}' },
      hashCodeEquals = { useJava7Objects = true, useInstanceof = true },
      useBlocks = true,
      generateComments = false,
      insertionLocation = 'afterCursor',
      addFinalForNewDeclaration = 'none',
    },
    edit = { validateAllOpenBuffersOnChanges = true, smartSemicolonDetection = { enabled = true } },
    errors = { incompleteClasspath = { severity = 'warning' } },
    project = { referencedLibraries = { 'lib/**/*.jar' } },
    server = { launchMode = 'Standard' },
    jdt = { ls = { lombokSupport = { enabled = config.jdtls.lombok }, protobufSupport = { enabled = true } } },
    telemetry = { enabled = false },
  }

  -- A project with both a pom.xml and a Gradle build (spring-petclinic has both) gets
  -- one import, not two that fight. The build with a wrapper wins, Maven on a tie.
  -- `jdtls.build` in the config picks it by hand.
  local both = util.exists(vim.fs.joinpath(root, 'pom.xml'))
    and (util.exists(vim.fs.joinpath(root, 'build.gradle')) or util.exists(vim.fs.joinpath(root, 'build.gradle.kts')))

  if both then
    local build = config.jdtls.build

    if not build then
      local mvnw = util.exists(vim.fs.joinpath(root, 'mvnw'))
      local gradlew = util.exists(vim.fs.joinpath(root, 'gradlew'))
      build = (gradlew and not mvnw) and 'gradle' or 'maven'
    end

    java.import.maven.enabled = build == 'maven'
    java.import.gradle.enabled = build == 'gradle'
  end

  require('java-tools.core.tools').each('settings', function(_, fn)
    fn(java, root)
  end)

  java = vim.tbl_deep_extend('force', java, config.jdtls.settings.java or config.jdtls.settings)

  return java
end

---Jars every tool wants jdtls to load.
---@return string[]
function M.bundles()
  local jars = {}
  local seen = {}

  -- A jar jdtls already ships (the test runner brings org.objectweb.asm) makes jdtls try
  -- to refresh its own core bundle, and then it drops every extension. Skip those.
  local home = require('java-tools.core.install').path('jdtls')
  local shipped = {}

  if home then
    for name in vim.fs.dir(vim.fs.joinpath(home, 'plugins')) do
      shipped[name] = true
    end
  end

  require('java-tools.core.tools').each('bundles', function(_, fn)
    for _, jar in ipairs(fn() or {}) do
      if not seen[jar] and not shipped[vim.fs.basename(jar)] then
        seen[jar] = true
        table.insert(jars, jar)
      end
    end
  end)

  return jars
end

M.extended_capabilities = {
  classFileContentsSupport = true,
  generateToStringPromptSupport = true,
  hashCodeEqualsPromptSupport = true,
  advancedExtractRefactoringSupport = true,
  advancedOrganizeImportsSupport = true,
  generateConstructorsPromptSupport = true,
  generateDelegateMethodsPromptSupport = true,
  moveRefactoringSupport = true,
  overrideMethodsPromptSupport = true,
  executeClientCommandSupport = true,
  actionableRuntimeNotificationSupport = true,
  -- Standard $/progress instead of jdtls' own report, so fidget and status lines show it.
  progressReportProvider = false,
  shouldLanguageServerExitOnShutdown = true,
  advancedGenerateAccessorsSupport = true,
  advancedUpgradeGradleSupport = true,
  advancedIntroduceParameterRefactoringSupport = true,
  resolveAdditionalTextEditsSupport = true,
  clientHoverProvider = true,
  clientDocumentSymbolProvider = true,
  gradleChecksumWrapperPromptSupport = true,
  extractInterfaceSupport = true,
  inferSelectionSupport = {
    'extractMethod',
    'extractVariable',
    'extractConstant',
    'extractVariableAllOccurrence',
    'extractField',
    'extractInterface',
  },
}

---Status of each jdtls, by root, for the status line.
---@type table<string, string>
M.status = {}

local function set_status(client, text)
  if client and client.root_dir then
    M.status[client.root_dir] = text
    vim.schedule(function()
      vim.cmd.redrawstatus { bang = true }
    end)
  end
end

---Full progress messages, newest last, for `:Java progress`.
---@type string[]
M.progress_log = {}

---@param text string
function M.remember(text)
  table.insert(M.progress_log, os.date('%H:%M:%S ') .. text)

  if #M.progress_log > 500 then
    table.remove(M.progress_log, 1)
  end
end

---Replaces URLs and long paths in a message with their last part.
---`https://repo.maven.apache.org/.../json-path-3.0.0.pom` becomes `json-path-3.0.0.pom`.
---@param text string
---@return string
function M.shorten(text)
  text = text:gsub('%a[%w+.-]*://[^%s%)]+', function(url)
    return url:match('([^/]+)/?$') or url
  end)
  text = text:gsub('/[^%s%)]*/([^/%s%)]+)', '%1')

  return text
end

---@type table<string, lsp.Handler>
local handlers = {
  ['language/status'] = function(_, result, ctx)
    local client = vim.lsp.get_client_by_id(ctx.client_id)

    if result.type == 'ServiceReady' then
      set_status(client, 'ready')
      vim.api.nvim_exec_autocmds('User', { pattern = 'JavaToolsReady', data = { client_id = ctx.client_id } })
    elseif result.type == 'Started' then
      if M.status[client and client.root_dir or ''] ~= 'ready' then
        set_status(client, 'ready')
        vim.api.nvim_exec_autocmds('User', { pattern = 'JavaToolsReady', data = { client_id = ctx.client_id } })
      end
    elseif result.type == 'Error' then
      set_status(client, 'error')
      util.error('jdtls: ' .. tostring(result.message))
    elseif result.type == 'Starting' then
      set_status(client, 'starting')
    end
  end,

  -- jdtls puts whole download URLs and file paths in its progress. fidget and status
  -- lines get the file name only, and `:Java progress` shows the full text.
  ['$/progress'] = function(err, result, ctx)
    local value = result and result.value

    if type(value) == 'table' then
      for _, field in ipairs { 'title', 'message' } do
        if type(value[field]) == 'string' then
          local full = value[field]
          value[field] = M.shorten(full)

          if field == 'message' and full ~= value[field] then
            M.remember(full)
          end
        end
      end
    end

    return vim.lsp.handlers['$/progress'](err, result, ctx)
  end,

  ['language/actionableNotification'] = function(_, result)
    local cmds = result.commands or {}

    if #cmds == 0 then
      util.notify(result.message, result.severity == 1 and vim.log.levels.ERROR or vim.log.levels.INFO)
      return
    end

    vim.schedule(function()
      vim.ui.select(cmds, {
        prompt = result.message,
        format_item = function(c)
          return c.title
        end,
      }, function(c)
        if c then
          local client = M.client()

          if client then
            client:exec_cmd(c)
          end
        end
      end)
    end)
  end,

  ['language/eventNotification'] = function(_, result)
    vim.api.nvim_exec_autocmds('User', { pattern = 'JavaToolsEvent', data = result })
  end,

  ['workspace/executeClientCommand'] = function(_, params, ctx)
    local client = vim.lsp.get_client_by_id(ctx.client_id)
    local fn = (client and client.commands or {})[params.command] or vim.lsp.commands[params.command]

    if not fn then
      return vim.lsp.rpc_response_error(
        vim.lsp.protocol.ErrorCodes.MethodNotFound,
        'Command ' .. params.command .. ' not supported on client'
      )
    end

    local ok, result = pcall(fn, params.arguments, ctx)

    if not ok then
      return vim.lsp.rpc_response_error(vim.lsp.protocol.ErrorCodes.InternalError, tostring(result))
    end

    return result == nil and vim.NIL or result
  end,
}

---Client capabilities, with what completion plugins add.
---@return lsp.ClientCapabilities
function M.capabilities()
  local caps = vim.lsp.protocol.make_client_capabilities()

  local ok, cmp = pcall(require, 'cmp_nvim_lsp')

  if ok then
    caps = vim.tbl_deep_extend('force', caps, cmp.default_capabilities())
  end

  local ok2, blink = pcall(require, 'blink.cmp')

  if ok2 and blink.get_lsp_capabilities then
    caps = blink.get_lsp_capabilities(caps)
  end

  caps.workspace = caps.workspace or {}
  caps.workspace.executeCommand = { dynamicRegistration = false }
  caps.textDocument.completion.completionItem.snippetSupport = true

  return caps
end

local failed = {} ---@type table<string, boolean>

---Registers the `jdtls` config and enables it for Java buffers.
function M.enable()
  if M.enabled then
    return
  end

  M.enabled = true
  M.watch_saves()

  -- jdtls asks the client which extra bundles to reload. Ours are fixed at start.
  vim.lsp.commands['_java.reloadBundles.command'] = function()
    return {}
  end

  local all_handlers = vim.deepcopy(handlers)

  require('java-tools.core.tools').each('handlers', function(_, hs)
    for method, h in pairs(hs) do
      all_handlers[method] = h
    end
  end)

  ---@type vim.lsp.Config
  local ours = {
    filetypes = { 'java' },
    root_dir = function(buf, on_dir)
      local path = vim.api.nvim_buf_get_name(buf)

      if path == '' or path:match('^jdt://') then
        -- Decompiled classes attach to the client of the buffer they came from, see the decompile tool.
        return
      end

      on_dir(M.root(path))
    end,
    cmd = function(dispatchers, cfg)
      local cmd, err = M.cmd(cfg.root_dir)

      if not cmd then
        if not failed[err] then
          failed[err] = true
          util.error(err --[[@as string]])
        end

        error(err)
      end

      return vim.lsp.rpc.start(cmd, dispatchers, { cwd = cfg.root_dir })
    end,
    capabilities = M.capabilities(),
    handlers = all_handlers,
    before_init = function(params, cfg)
      local settings = { java = M.settings(cfg.root_dir) }
      cfg.settings = settings
      params.initializationOptions = {
        bundles = M.bundles(),
        workspaceFolders = { vim.uri_from_fname(cfg.root_dir) },
        settings = settings,
        extendedClientCapabilities = M.extended_capabilities,
      }
    end,
    on_init = function(client)
      set_status(client, 'starting')

      -- before_init fills config.settings after the client copied it, so copy it again:
      -- jdtls asks for settings through workspace/configuration too.
      client.settings = client.config.settings
      client:notify('workspace/didChangeConfiguration', { settings = client.settings })
    end,
    on_attach = function(client, buf)
      require('java-tools.core.tools').each('on_attach', function(_, fn)
        fn(client, buf)
      end)
    end,
    on_exit = vim.schedule_wrap(function(_, _, client_id)
      for root, _ in pairs(M.status) do
        local alive = false

        for _, c in ipairs(vim.lsp.get_clients { name = M.NAME }) do
          if c.root_dir == root and c.id ~= client_id then
            alive = true
          end
        end

        if not alive then
          M.status[root] = nil
        end
      end

      vim.cmd.redrawstatus { bang = true }
    end),
  }

  local others = vim.lsp.config[M.NAME] or {}
  vim.lsp.config(M.NAME, vim.tbl_deep_extend('force', others, ours))
  vim.lsp.enable(M.NAME)
end

function M.stop()
  for _, c in ipairs(vim.lsp.get_clients { name = M.NAME }) do
    c:stop()
  end
end

---Restarts every jdtls. `clean` also wipes their workspace data, which fixes most stuck imports.
---@param clean? boolean
function M.restart(clean)
  local clients = vim.lsp.get_clients { name = M.NAME }
  local bufs = {}

  for _, c in ipairs(clients) do
    for b in pairs(c.attached_buffers) do
      table.insert(bufs, b)
    end

    if clean and c.root_dir then
      vim.fn.delete(M.workspace(c.root_dir), 'rf')
    end

    c:stop(true)
  end

  if clean and #clients == 0 then
    local root = M.root(vim.api.nvim_buf_get_name(0))
    vim.fn.delete(M.workspace(root), 'rf')
  end

  failed = {}

  vim.defer_fn(function()
    for _, b in ipairs(bufs) do
      if vim.api.nvim_buf_is_valid(b) then
        vim.api.nvim_exec_autocmds('FileType', { buffer = b, modeline = false })
      end
    end

    if #bufs == 0 and vim.bo.filetype == 'java' then
      vim.api.nvim_exec_autocmds('FileType', { buffer = 0, modeline = false })
    end
  end, 1000)
end

---Sends a request to the jdtls of `buf` and calls back with the result.
---@param method string
---@param params any
---@param cb fun(err: lsp.ResponseError|nil, result: any, client: vim.lsp.Client)
---@param buf? integer
function M.request(method, params, cb, buf)
  local client = M.client(buf)

  if not client then
    util.warn('jdtls is not running for this project')
    return
  end

  ---@diagnostic disable-next-line: param-type-mismatch
  client:request(method, params, function(err, result)
    cb(err, result, client)
  end, M.client_buf(client))
end

---Runs a jdtls command.
---@param command string
---@param arguments? any[]
---@param cb? fun(err: lsp.ResponseError|nil, result: any)
---@param buf? integer
function M.execute(command, arguments, cb, buf)
  M.request('workspace/executeCommand', { command = command, arguments = arguments }, function(err, result)
    if cb then
      cb(err, result)
    elseif err then
      util.error(command .. ': ' .. (err.message or vim.inspect(err)))
    end
  end, buf)
end

---Tells jdtls about saved files it isn't attached to, like migrations and
---application.properties, so they reach target/classes before the next run.
---
---Neovim's own file watching would start one inotify process per pattern jdtls asks
---for, which can hit the system's inotify limit. One notification per save can't.
function M.watch_saves()
  local existed = {} ---@type table<integer, boolean>
  local group = vim.api.nvim_create_augroup('java-tools.jdtls.saves', { clear = true })

  vim.api.nvim_create_autocmd('BufWritePre', {
    group = group,
    callback = function(args)
      existed[args.buf] = util.exists(vim.api.nvim_buf_get_name(args.buf))
    end,
  })

  vim.api.nvim_create_autocmd('BufWritePost', {
    group = group,
    callback = function(args)
      local path = vim.api.nvim_buf_get_name(args.buf)

      if path == '' or vim.lsp.get_clients({ bufnr = args.buf, name = M.NAME })[1] then
        return
      end

      for _, c in ipairs(vim.lsp.get_clients { name = M.NAME }) do
        if c.root_dir and vim.startswith(path, c.root_dir .. '/') then
          -- 1 is Created, 2 is Changed.
          local change = { uri = vim.uri_from_fname(path), type = existed[args.buf] and 2 or 1 }
          c:notify('workspace/didChangeWatchedFiles', { changes = { change } })
        end
      end

      existed[args.buf] = nil
    end,
  })
end

---Builds the workspace incrementally, so a launch uses current classes and resources.
---Must run inside |java-tools.async| `run`.
---@param client vim.lsp.Client
---@return boolean ok false only when the build failed outright
function M.build(client)
  local async = require('java-tools.core.async')
  local err, status = async.request(client, 'java/buildWorkspace', false, M.client_buf(client))

  if err then
    util.warn('Build failed: ' .. (err.message or ''))
    return true
  end

  -- 0 is FAILED. 2 means compile errors elsewhere, which shouldn't stop a launch.
  if status == 0 then
    util.error('The build failed. Fix the errors first.')
    return false
  end

  return true
end

---Applies a workspace edit from jdtls.
---@param edit lsp.WorkspaceEdit
function M.apply_edit(edit)
  if edit then
    vim.lsp.util.apply_workspace_edit(edit, 'utf-16')
  end
end

---Pushes changed settings to every running jdtls.
function M.push_settings()
  for _, c in ipairs(vim.lsp.get_clients { name = M.NAME }) do
    local settings = { java = M.settings(c.root_dir) }
    c.settings = settings
    c:notify('workspace/didChangeConfiguration', { settings = settings })
  end
end

return M
