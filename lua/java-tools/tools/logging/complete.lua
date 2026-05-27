---@mod java-tools.tools.logging.complete logback and log4j2 completion
---
---@brief [[
---Completion and hover in logback.xml, logback-spring.xml and log4j2*.xml. A static
---table and a short scan back from the cursor decide what fits: child elements of
---the open tag, appender, encoder, policy and filter classes, levels, logger names
---from the project's packages, and pattern conversion words with a line of doc each.
---@brief ]]

local M = {}

local KIND = vim.lsp.protocol.CompletionItemKind

---Children each logback element accepts.
M.LOGBACK_CHILDREN = {
  [''] = { 'configuration' },
  configuration = {
    'appender',
    'logger',
    'root',
    'springProfile',
    'springProperty',
    'include',
    'property',
    'contextName',
    'timestamp',
    'conversionRule',
    'statusListener',
    'shutdownHook',
    'contextListener',
    'variable',
    'define',
    'import',
  },
  springProfile = { 'appender', 'logger', 'root', 'property', 'springProfile', 'include' },
  appender = {
    'encoder',
    'layout',
    'file',
    'append',
    'immediateFlush',
    'rollingPolicy',
    'triggeringPolicy',
    'filter',
    'target',
    'withJansi',
    'appender-ref',
    'queueSize',
    'discardingThreshold',
    'neverBlock',
    'prudent',
  },
  encoder = { 'pattern', 'charset', 'outputPatternAsHeader', 'layout', 'includeContext', 'providers', 'customFields' },
  layout = { 'pattern' },
  rollingPolicy = {
    'fileNamePattern',
    'maxHistory',
    'maxFileSize',
    'totalSizeCap',
    'cleanHistoryOnStart',
    'minIndex',
    'maxIndex',
  },
  triggeringPolicy = { 'maxFileSize' },
  filter = { 'level', 'onMatch', 'onMismatch', 'evaluator' },
  logger = { 'appender-ref', 'level' },
  root = { 'appender-ref', 'level' },
}

---Snippets for elements, where a bare tag is not enough.
M.SNIPPETS = {
  appender = '<appender name="${1:CONSOLE}" class="${2:ch.qos.logback.core.ConsoleAppender}">\n\t$0\n</appender>',
  logger = '<logger name="${1:com.example}" level="${2:DEBUG}"/>',
  root = '<root level="${1:INFO}">\n\t<appender-ref ref="${2:CONSOLE}"/>\n</root>',
  springProfile = '<springProfile name="${1:dev}">\n\t$0\n</springProfile>',
  springProperty = '<springProperty scope="context" name="${1:appName}" source="${2:spring.application.name}"/>',
  include = '<include resource="${1:org/springframework/boot/logging/logback/defaults.xml}"/>',
  property = '<property name="${1:LOG_FILE}" value="${2:logs/app.log}"/>',
  ['appender-ref'] = '<appender-ref ref="${1:CONSOLE}"/>',
  encoder = '<encoder>\n\t<pattern>${1:%d{yyyy-MM-dd HH:mm:ss.SSS} %-5level [%thread] %logger{36} - %msg%n}</pattern>\n</encoder>',
  rollingPolicy = '<rollingPolicy class="${1:ch.qos.logback.core.rolling.SizeAndTimeBasedRollingPolicy}">\n\t<fileNamePattern>${2:logs/app.%d{yyyy-MM-dd}.%i.log.gz}</fileNamePattern>\n\t<maxFileSize>${3:10MB}</maxFileSize>\n\t<maxHistory>${4:30}</maxHistory>\n\t<totalSizeCap>${5:1GB}</totalSizeCap>\n</rollingPolicy>',
  filter = '<filter class="${1:ch.qos.logback.classic.filter.ThresholdFilter}">\n\t<level>${2:INFO}</level>\n</filter>',
}

---Classes by the element whose `class` attribute takes them.
M.CLASSES = {
  appender = {
    { 'ch.qos.logback.core.ConsoleAppender', 'Writes to System.out or System.err.' },
    { 'ch.qos.logback.core.FileAppender', 'Writes to one file.' },
    { 'ch.qos.logback.core.rolling.RollingFileAppender', 'Writes to a file and rolls it over by time or size.' },
    { 'ch.qos.logback.classic.AsyncAppender', 'Queues events and hands them to another appender on a worker thread.' },
    { 'ch.qos.logback.classic.net.SyslogAppender', 'Sends events to a syslog daemon.' },
    { 'ch.qos.logback.classic.net.SMTPAppender', 'Emails a buffer of events when an error happens.' },
    { 'ch.qos.logback.classic.db.DBAppender', 'Inserts events into database tables.' },
    { 'ch.qos.logback.classic.sift.SiftingAppender', 'Routes events to child appenders by an MDC key.' },
    { 'ch.qos.logback.core.read.ListAppender', 'Keeps events in a list, for tests.' },
    {
      'net.logstash.logback.appender.LogstashTcpSocketAppender',
      'logstash-logback-encoder: sends JSON events over TCP.',
    },
    {
      'io.opentelemetry.instrumentation.logback.appender.v1_0.OpenTelemetryAppender',
      'Sends events to OpenTelemetry logs.',
    },
  },
  encoder = {
    { 'ch.qos.logback.classic.encoder.PatternLayoutEncoder', 'Formats events with a <pattern>. The default.' },
    { 'ch.qos.logback.classic.encoder.JsonEncoder', 'Writes each event as a JSON object (logback 1.3.8+).' },
    { 'net.logstash.logback.encoder.LogstashEncoder', 'logstash-logback-encoder: Logstash JSON.' },
    {
      'net.logstash.logback.encoder.LoggingEventCompositeJsonEncoder',
      'logstash-logback-encoder: JSON built from providers.',
    },
    {
      'org.springframework.boot.logging.logback.StructuredLogEncoder',
      'Spring Boot structured logging (ecs, gelf, logstash).',
    },
  },
  layout = {
    { 'ch.qos.logback.classic.PatternLayout', 'Formats events with a pattern.' },
    { 'ch.qos.logback.classic.html.HTMLLayout', 'Formats events as an HTML table.' },
  },
  rollingPolicy = {
    {
      'ch.qos.logback.core.rolling.SizeAndTimeBasedRollingPolicy',
      'Rolls by date, and by size within a day. Needs %d and %i.',
    },
    { 'ch.qos.logback.core.rolling.TimeBasedRollingPolicy', 'Rolls by date in fileNamePattern.' },
    { 'ch.qos.logback.core.rolling.FixedWindowRollingPolicy', 'Renames files within an index window.' },
  },
  triggeringPolicy = {
    { 'ch.qos.logback.core.rolling.SizeBasedTriggeringPolicy', 'Rolls when the file reaches maxFileSize.' },
  },
  filter = {
    { 'ch.qos.logback.classic.filter.ThresholdFilter', 'Drops events below <level>.' },
    { 'ch.qos.logback.classic.filter.LevelFilter', 'Matches events of exactly <level>, then onMatch/onMismatch.' },
    { 'ch.qos.logback.core.filter.EvaluatorFilter', 'Matches events with an evaluator expression.' },
  },
}

M.LEVELS = { 'TRACE', 'DEBUG', 'INFO', 'WARN', 'ERROR', 'OFF', 'ALL' }
M.ON_MATCH = { 'ACCEPT', 'DENY', 'NEUTRAL' }

---Pattern conversion words with a line of doc. Logback first, Spring Boot after.
M.CONVERSIONS = {
  {
    'd',
    'Date of the event. %d{yyyy-MM-dd HH:mm:ss.SSS}, %d{ISO8601}, %d{HH:mm:ss}',
    '%d{${1:yyyy-MM-dd HH:mm:ss.SSS}}',
  },
  { 'date', 'Same as %d.', '%date{${1:ISO8601}}' },
  { 'thread', 'Name of the thread that logged.', '%thread' },
  { 't', 'Same as %thread.', '%t' },
  { 'level', 'Level of the event. Pad it with %-5level.', '%-5level' },
  { 'p', 'Same as %level.', '%-5p' },
  { 'le', 'Same as %level.', '%-5le' },
  { 'logger', 'Logger name. %logger{36} shortens package names to fit 36 characters.', '%logger{${1:36}}' },
  { 'c', 'Same as %logger.', '%c{${1:36}}' },
  { 'lo', 'Same as %logger.', '%lo{${1:36}}' },
  { 'msg', 'The message.', '%msg' },
  { 'm', 'Same as %msg.', '%m' },
  { 'message', 'Same as %msg.', '%message' },
  { 'n', 'Line separator of the platform.', '%n' },
  { 'X', 'MDC value. %X{traceId}, or %X for every key.', '%X{${1:traceId}}' },
  { 'mdc', 'Same as %X.', '%mdc{${1:key}}' },
  { 'ex', 'Stack trace of the exception. %ex{short}, %ex{full}, %ex{5}.', '%ex' },
  { 'exception', 'Same as %ex.', '%exception' },
  { 'xEx', 'Stack trace with packaging data (jar and version of each frame).', '%xEx' },
  { 'rEx', 'Stack trace with the root cause first.', '%rEx' },
  { 'nopex', 'No stack trace, and stops logback adding one.', '%nopex' },
  { 'C', 'Class of the caller. Slow: it builds a stack trace.', '%C{${1:1}}' },
  { 'class', 'Same as %C.', '%class' },
  { 'M', 'Method of the caller. Slow.', '%M' },
  { 'method', 'Same as %M.', '%method' },
  { 'L', 'Line number of the caller. Slow.', '%L' },
  { 'line', 'Same as %L.', '%line' },
  { 'F', 'File of the caller. Slow.', '%F' },
  { 'caller', 'Caller location as a stack frame. %caller{1}.', '%caller{${1:1}}' },
  { 'r', 'Milliseconds since the app started.', '%r' },
  { 'relative', 'Same as %r.', '%relative' },
  { 'contextName', 'Name of the logger context.', '%contextName' },
  { 'cn', 'Same as %contextName.', '%cn' },
  { 'marker', 'Marker of the event.', '%marker' },
  { 'property', 'Value of a context property or system property. %property{key}', '%property{${1:key}}' },
  {
    'replace',
    'Replaces text in a sub-pattern. %replace(%msg){"\\s", " "}',
    "%replace(${1:%msg}){'${2:regex}', '${3:with}'}",
  },
  { 'highlight', 'Colors the sub-pattern by level: red for ERROR, blue for INFO...', '%highlight(${1:%-5level})' },
  { 'red', 'Red text.', '%red(${1:text})' },
  { 'green', 'Green text.', '%green(${1:text})' },
  { 'yellow', 'Yellow text.', '%yellow(${1:text})' },
  { 'blue', 'Blue text.', '%blue(${1:text})' },
  { 'magenta', 'Magenta text.', '%magenta(${1:text})' },
  { 'cyan', 'Cyan text.', '%cyan(${1:text})' },
  { 'white', 'White text.', '%white(${1:text})' },
  { 'gray', 'Gray text.', '%gray(${1:text})' },
  { 'boldRed', 'Bold red text. Also boldGreen, boldYellow, boldBlue...', '%boldRed(${1:text})' },
  { 'clr', 'Spring Boot: color by level, or %clr(text){faint|red|green|yellow|blue|magenta|cyan}.', '%clr(${1:%5p})' },
  { 'wEx', 'Spring Boot: stack trace with extra blank lines around it.', '%wEx' },
  { 'wex', 'Spring Boot: same as %wEx.', '%wex' },
  { 'applicationName', 'Spring Boot: spring.application.name in brackets.', '%applicationName' },
  { 'correlationId', 'Spring Boot 3.2+: trace and span ids when tracing is on.', '%correlationId' },
  { 'prefix', 'Prefixes each part with its name: %prefix(%d %level).', '%prefix(${1:%d %level})' },
}

local CONVERSION_DOC = {}

for _, c in ipairs(M.CONVERSIONS) do
  CONVERSION_DOC[c[1]] = c[2]
end

local CLASS_DOC = {}

for _, list in pairs(M.CLASSES) do
  for _, c in ipairs(list) do
    CLASS_DOC[c[1]] = c[2]
  end
end

---Whether a file name is a logging config.
---@param path string
---@return 'logback'|'log4j2'|nil
function M.kind(path)
  local name = vim.fs.basename(path)

  if name:match('^logback.*%.xml$') then
    return 'logback'
  elseif name:match('^log4j2.*%.xml$') then
    return 'log4j2'
  end
end

---The stack of open elements before the end of `text`.
---@param text string
---@return string[]
function M.open_elements(text)
  local stack = {}
  -- Drop comments and CDATA so tags inside them don't count.
  text = text:gsub('<!%-%-.-%-%->', ''):gsub('<!%[CDATA%[.-%]%]>', '')

  for slash, name, rest in text:gmatch('<(/?)([%w:_%-]+)([^<>]*)>') do
    if slash == '/' then
      for i = #stack, 1, -1 do
        if stack[i] == name then
          for _ = i, #stack do
            table.remove(stack)
          end

          break
        end
      end
    elseif not rest:match('/%s*$') then
      table.insert(stack, name)
    end
  end

  return stack
end

---What the cursor is on.
---@param before string Text from the start of the buffer up to the cursor.
---@return { kind: string, element?: string, attr?: string, parent?: string, prefix: string }
function M.context(before)
  -- Inside an attribute value: <tag ... attr="prefix
  local tag_open = before:match('.*()<')
  local tail = tag_open and before:sub(tag_open) or ''

  if tail ~= '' and not tail:find('>', 1, true) then
    local element = tail:match('^<([%w:_%-]+)')
    local attr, prefix = tail:match('([%w:_%-]+)%s*=%s*["\']([^"\']*)$')

    if attr then
      return { kind = 'attr', element = element, attr = attr, prefix = prefix }
    end

    local name = tail:match('^<([%w:_%-]*)$')

    if name then
      local stack = M.open_elements(before:sub(1, tag_open - 1))
      return { kind = 'element', parent = stack[#stack] or '', prefix = name }
    end

    return { kind = 'none', prefix = '' }
  end

  local stack = M.open_elements(before)
  local current = stack[#stack] or ''
  local text = before:match('>([^<>]*)$') or ''

  if current == 'pattern' or current == 'Pattern' or current == 'PatternLayout' then
    local word = text:match('%%[-%.%d]*([%w]*)$')

    if word then
      return { kind = 'conversion', prefix = word, element = current }
    end

    return { kind = 'none', prefix = '' }
  end

  if current == 'level' then
    return { kind = 'level', prefix = text:match('(%w*)$') or '' }
  end

  if current == 'onMatch' or current == 'onMismatch' then
    return { kind = 'match', prefix = text:match('(%w*)$') or '' }
  end

  return { kind = 'text', parent = current, prefix = text:match('(%S*)$') or '' }
end

---Java packages of a project, cached for a minute.
local package_cache = {} ---@type table<string, { at: number, list: string[] }>

---@param root string
---@return string[]
function M.packages(root)
  local cached = package_cache[root]

  if cached and os.time() - cached.at < 60 then
    return cached.list
  end

  local seen, list = {}, {}

  for _, dir in ipairs(require('java-tools.core.project').source_dirs(root, 'main')) do
    for name, kind in vim.fs.dir(dir, { depth = 12 }) do
      if kind == 'file' and name:match('%.java$') then
        local pkg = vim.fs.dirname(name)

        if pkg ~= '.' then
          pkg = pkg:gsub('/', '.')

          -- Every parent package is a logger name too.
          local parts = vim.split(pkg, '.', { plain = true })

          for i = 1, #parts do
            local p = table.concat(parts, '.', 1, i)

            if not seen[p] then
              seen[p] = true
              table.insert(list, p)
            end
          end
        end
      end
    end
  end

  table.sort(list)
  package_cache[root] = { at = os.time(), list = list }

  return list
end

---@param ctx java-tools.server.Ctx
---@return lsp.CompletionItem[]|nil
function M.completion(ctx)
  if not M.kind(ctx.path) then
    return nil
  end

  local before = table.concat(vim.list_slice(ctx.lines, 1, ctx.row), '\n') .. (ctx.row > 0 and '\n' or '') .. ctx.before
  local c = M.context(before)
  local items = {}

  local function add(label, kind, doc, insert, snippet)
    table.insert(items, {
      label = label,
      kind = kind,
      documentation = doc and { kind = 'markdown', value = doc } or nil,
      insertText = insert,
      insertTextFormat = snippet and 2 or 1,
      sortText = ('%04d'):format(#items),
    })
  end

  if c.kind == 'element' then
    for _, name in ipairs(M.LOGBACK_CHILDREN[c.parent] or M.LOGBACK_CHILDREN.configuration) do
      local snip = M.SNIPPETS[name]
      -- The `<` is already typed, so the snippet starts after it.
      add(name, KIND.Property, nil, snip and snip:sub(2) or nil, snip ~= nil)
    end
  elseif c.kind == 'attr' and c.attr == 'class' then
    for _, cls in ipairs(M.CLASSES[c.element] or {}) do
      add(cls[1], KIND.Class, cls[2])
    end
  elseif c.kind == 'attr' and c.attr == 'level' or c.kind == 'level' then
    for _, l in ipairs(M.LEVELS) do
      add(l, KIND.EnumMember)
    end
  elseif c.kind == 'match' then
    for _, l in ipairs(M.ON_MATCH) do
      add(l, KIND.EnumMember)
    end
  elseif c.kind == 'attr' and c.attr == 'name' and c.element == 'logger' then
    for _, p in ipairs(M.packages(ctx.root)) do
      add(p, KIND.Module)
    end

    for _, p in ipairs {
      'org.springframework',
      'org.springframework.web',
      'org.springframework.security',
      'org.hibernate.SQL',
      'org.hibernate.orm.jdbc.bind',
      'com.zaxxer.hikari',
      'org.flywaydb',
    } do
      add(p, KIND.Module)
    end
  elseif c.kind == 'attr' and c.attr == 'ref' then
    for name in ctx.text:gmatch('<appender%s+name="([^"]+)"') do
      add(name, KIND.Reference)
    end
  elseif c.kind == 'attr' and c.attr == 'resource' and c.element == 'include' then
    for _, r in ipairs {
      'org/springframework/boot/logging/logback/defaults.xml',
      'org/springframework/boot/logging/logback/console-appender.xml',
      'org/springframework/boot/logging/logback/file-appender.xml',
      'org/springframework/boot/logging/logback/base.xml',
      'org/springframework/boot/logging/logback/structured-console-appender.xml',
    } do
      add(r, KIND.File)
    end
  elseif c.kind == 'conversion' then
    for _, conv in ipairs(M.CONVERSIONS) do
      -- The `%` and any width are already typed; insert the rest.
      local body = conv[3]:gsub('^%%%-?%d*', '')
      add(conv[1], KIND.Function, conv[2], body, body:find('%$') ~= nil)
    end
  end

  return items
end

---@param ctx java-tools.server.Ctx
---@return string|nil
function M.hover(ctx)
  if not M.kind(ctx.path) then
    return nil
  end

  local line, col = ctx.line, ctx.col + 1

  -- A dotted class name under the cursor.
  for s, word, e in line:gmatch('()([%w_.$]+)()') do
    if s <= col and col < e and CLASS_DOC[word] then
      return ('`%s`\n\n%s'):format(word, CLASS_DOC[word])
    end
  end

  -- A conversion word: %word or %-5word.
  for s, word, e in line:gmatch('()%%[-%.%d]*([%a]+)()') do
    if s <= col and col < e and CONVERSION_DOC[word] then
      return ('`%%%s`\n\n%s'):format(word, CONVERSION_DOC[word])
    end
  end
end

return M
