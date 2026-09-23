---@mod java-tools.tools.database.sources finding datasources
---
---@brief [[
---Finds the databases a project talks to, the way Spring Boot would:
---
---  Spring config  spring.datasource.*, spring.r2dbc.*, spring.data.redis.* and the
---                 legacy spring.redis.*, for the default profile and each profile
---                 that has its own file or document
---  Compose        postgres, mysql, mariadb, sqlserver, oracle and redis services of
---                 compose.yaml, as spring-boot-docker-compose connects to them
---  Saved          connections added with `:Java database add`, kept per project
---
---Passwords of saved connections are only written when you ask for it. Otherwise
---they are asked once per session.
---
---A project's files are not trusted with your environment. A placeholder like
---`${DB_PASSWORD}` is resolved from the project's own properties, its `.env` and
---compose files, and from a process environment variable only when the project names
---it in `.env` or compose, or you list it in `tools.database.env`, like
---`env = { 'DB_PASSWORD' }`. Before the first connection to a host from a project that
---is not this machine, a compose service or a saved connection, you are asked.
---@brief ]]

local compose = require('java-tools.tools.database.sources.compose')
local env = require('java-tools.tools.database.sources.env')
local props = require('java-tools.tools.database.props')
local saved = require('java-tools.tools.database.sources.saved')

local M = {}

M.compose_interpolate = compose.compose_interpolate
M.from_compose = compose.from_compose
M.parse_dotenv = compose.parse_dotenv
M.saved_file = saved.saved_file
M.saved = saved.saved
M.save = saved.save

---Where other tools add datasources, like the containers Testcontainers started. A provider has
---`discover(root)`, which returns sources, and `stamp(root)`, a string that changes when they do.
---@type table<string, { discover: fun(root: string): java-tools.db.Source[], stamp: fun(root: string): string }>
M.providers = {}

---Adds a source of datasources. Registering a name again replaces it.
---@param name string
---@param provider { discover: fun(root: string): java-tools.db.Source[], stamp: fun(root: string): string }
function M.register(name, provider)
  M.providers[name] = provider
end

---Changes when the datasources of any provider may have changed.
---@param root string
---@return string
function M.provider_stamp(root)
  local parts = {}

  for name, provider in pairs(M.providers) do
    table.insert(parts, name .. '@' .. provider.stamp(root))
  end

  table.sort(parts)

  return table.concat(parts, '|')
end

---Passwords typed or entered this session, by source id. Never written to disk.
---@type table<string, string>
M.session_passwords = {}

---@class java-tools.db.Source
---@field id string Stable id, unique in the project.
---@field name string
---@field kind 'jdbc'|'redis'
---@field url? string JDBC URL.
---@field user? string
---@field password? string
---@field driver? string Driver class.
---@field host? string Redis host.
---@field port? integer Redis port.
---@field db? integer Redis database.
---@field origin string Where it came from.
---@field note? string Something to tell the user, like in-memory H2.
---@field h2? { db: string, console: boolean, console_path: string, port: integer } In-memory H2 and its console.
---@field resources? string The resources folder whose properties declare it.
---@field saved? boolean
---@field save_password? boolean

---JDBC URL prefix to driver class and Maven coordinates.
M.DRIVERS = {
  { prefix = 'jdbc:h2:', class = 'org.h2.Driver', artifacts = { 'com.h2database:h2' }, name = 'H2' },
  {
    prefix = 'jdbc:postgresql:',
    class = 'org.postgresql.Driver',
    artifacts = { 'org.postgresql:postgresql' },
    name = 'PostgreSQL',
  },
  {
    prefix = 'jdbc:mysql:',
    class = 'com.mysql.cj.jdbc.Driver',
    artifacts = { 'com.mysql:mysql-connector-j', 'mysql:mysql-connector-java' },
    name = 'MySQL',
  },
  {
    prefix = 'jdbc:mariadb:',
    class = 'org.mariadb.jdbc.Driver',
    artifacts = { 'org.mariadb.jdbc:mariadb-java-client' },
    name = 'MariaDB',
  },
  {
    prefix = 'jdbc:sqlserver:',
    class = 'com.microsoft.sqlserver.jdbc.SQLServerDriver',
    artifacts = { 'com.microsoft.sqlserver:mssql-jdbc' },
    name = 'SQL Server',
  },
  {
    prefix = 'jdbc:oracle:',
    class = 'oracle.jdbc.OracleDriver',
    artifacts = {
      'com.oracle.database.jdbc:ojdbc11',
      'com.oracle.database.jdbc:ojdbc17',
      'com.oracle.database.jdbc:ojdbc8',
    },
    name = 'Oracle',
  },
  { prefix = 'jdbc:sqlite:', class = 'org.sqlite.JDBC', artifacts = { 'org.xerial:sqlite-jdbc' }, name = 'SQLite' },
  {
    prefix = 'jdbc:hsqldb:',
    class = 'org.hsqldb.jdbc.JDBCDriver',
    artifacts = { 'org.hsqldb:hsqldb' },
    name = 'HSQLDB',
  },
  {
    prefix = 'jdbc:derby:',
    class = 'org.apache.derby.jdbc.EmbeddedDriver',
    artifacts = { 'org.apache.derby:derby', 'org.apache.derby:derbytools', 'org.apache.derby:derbyshared' },
    name = 'Derby',
  },
}

---Short name of a JDBC URL: host and database, or the file name of a file database.
---@param url string
---@return string
function M.short_name(url)
  local rest = url:match('^jdbc:[^:]+:(.*)$') or url
  rest = rest:gsub('^thin:@', ''):gsub('^file:', ''):gsub('^tcp:', '')
  local hostpart = rest:match('^//([^?;]+)')

  if hostpart then
    return hostpart
  end

  rest = rest:gsub('[?;].*$', '')

  -- A path: keep the file name.
  if rest:find('/', 1, true) then
    return vim.fs.basename(rest)
  end

  return rest
end

---@param url string
---@return table|nil
function M.driver_for(url)
  for _, d in ipairs(M.DRIVERS) do
    if vim.startswith(url, d.prefix) then
      return d
    end
  end
end

---`r2dbc:postgresql://h:5432/db?x` to `jdbc:postgresql://h:5432/db?x`.
---@param url string
---@return string|nil
function M.r2dbc_to_jdbc(url)
  local driver, rest = url:match('^r2dbc:([%w]+):(.*)$')

  if not driver then
    return nil
  end

  if driver == 'pool' then
    return M.r2dbc_to_jdbc('r2dbc:' .. rest)
  end

  if driver == 'mssql' then
    driver = 'sqlserver'
  end

  return 'jdbc:' .. driver .. ':' .. rest
end

---Parses `redis://user:pass@host:port/db` and `rediss://`.
---@param url string
---@return { host: string, port: integer, password?: string, user?: string, db?: integer }|nil
function M.parse_redis_url(url)
  local rest = url:match('^rediss?://(.*)$')

  if not rest then
    return nil
  end

  local hostport, db = rest:match('^([^/]*)/?(%d*)')
  local auth

  -- Credentials end at the last @ before the path.
  local at = hostport:match('^.*()@')

  if at then
    auth = hostport:sub(1, at - 1)
    hostport = hostport:sub(at + 1)
  end

  local user, password

  if auth and auth ~= '' then
    local u, p = auth:match('^([^:]*):(.*)$')

    if u then
      user, password = u ~= '' and u or nil, p
    else
      password = auth
    end
  end

  local host, port = hostport:match('^(.-):(%d+)$')

  return {
    host = host or hostport,
    port = tonumber(port) or 6379,
    user = user,
    password = password,
    db = tonumber(db),
  }
end

---A credential, or nil while it is still a `${NAME}` placeholder nothing defined. It is never
---sent as the literal text.
---@param value string|nil
---@return string|nil
local function resolved(value)
  return value and not value:find('${', 1, true) and value or nil
end

---Datasources in one resolved set of Spring properties.
---@param p table<string, string>
---@param label string
---@return java-tools.db.Source[]
function M.from_props(p, label)
  local out = {}
  local url = p['spring.datasource.url'] or p['spring.datasource.jdbc-url'] or p['spring.datasource.hikari.jdbc-url']

  if not url and p['spring.r2dbc.url'] then
    url = M.r2dbc_to_jdbc(p['spring.r2dbc.url'])
  end

  if url and not url:find('${', 1, true) then
    local src = {
      kind = 'jdbc',
      url = url,
      user = resolved(p['spring.datasource.username'] or p['spring.r2dbc.username']),
      password = resolved(p['spring.datasource.password'] or p['spring.r2dbc.password']),
      driver = p['spring.datasource.driver-class-name'] or p['spring.datasource.driverClassName'],
      origin = label,
    }

    if url:match('^jdbc:h2:mem:') then
      src.note = 'In-memory H2 lives inside the running app. `:Java database h2` makes the app '
        .. 'serve it over TCP for the dev profile, or opens its H2 console.'
      src.h2 = {
        db = url:match('^jdbc:h2:mem:([^;]*)'),
        console = p['spring.h2.console.enabled'] == 'true',
        console_path = p['spring.h2.console.path'] or '/h2-console',
        port = tonumber(p['server.port']) or 8080,
      }
    end

    local d = M.driver_for(url)
    src.name = (d and d.name or 'JDBC') .. ' ' .. M.short_name(url)
    table.insert(out, src)
  end

  local rhost = p['spring.data.redis.host'] or p['spring.redis.host']
  local rurl = p['spring.data.redis.url'] or p['spring.redis.url']

  if rhost or rurl then
    local r = rurl and M.parse_redis_url(rurl) or {}
    table.insert(out, {
      kind = 'redis',
      host = r.host or rhost,
      port = r.port or tonumber(p['spring.data.redis.port'] or p['spring.redis.port']) or 6379,
      user = resolved(r.user or p['spring.data.redis.username'] or p['spring.redis.username']),
      password = resolved(r.password or p['spring.data.redis.password'] or p['spring.redis.password']),
      db = r.db or tonumber(p['spring.data.redis.database'] or p['spring.redis.database']) or 0,
      name = 'Redis '
        .. (r.host or rhost)
        .. ':'
        .. (r.port or p['spring.data.redis.port'] or p['spring.redis.port'] or 6379),
      origin = label,
    })
  end

  return out
end

---Profiles that have their own file or YAML document in a resources folder.
---@param dir string
---@return string[]
function M.profiles(dir)
  local found = {}

  for name in vim.fs.dir(dir) do
    local p = name:match('^application%-(.+)%.properties$') or name:match('^application%-(.+)%.ya?ml$')

    if p then
      found[p] = true
    end
  end

  for _, ext in ipairs { 'yml', 'yaml' } do
    local fd = io.open(dir .. '/application.' .. ext, 'rb')

    if fd then
      for _, doc in ipairs(props.parse_yaml(fd:read('*a'))) do
        local p = doc['spring.config.activate.on-profile'] or doc['spring.profiles']

        if p then
          for one in p:gmatch('[^,%s!]+') do
            found[one] = true
          end
        end
      end

      fd:close()
    end
  end

  local list = vim.tbl_keys(found)
  table.sort(list)

  return list
end

---Every datasource of a project, deduplicated by where it points. Placeholders in the
---project's files read the process environment only for variables the project or the
---user named, see |java-tools.tools.database.sources.env|.
---@param root string
---@return java-tools.db.Source[]
function M.discover(root)
  local project = require('java-tools.core.project')
  local files = env.compose_files(root)
  local penv = env.project(root, files)
  local list = {}
  local seen = {}
  local services = {}
  local composed = {}

  for _, f in ipairs(files) do
    for _, doc in ipairs(props.parse_yaml(f.text)) do
      services = vim.tbl_extend('force', services, compose.services(doc))

      for _, s in ipairs(M.from_compose(doc, penv, f.name)) do
        table.insert(composed, s)
      end
    end
  end

  local function add(src)
    local key = src.kind == 'redis' and ('redis://' .. src.host .. ':' .. src.port .. '/' .. (src.db or 0))
      or (src.url .. '|' .. (src.user or ''))

    if not seen[key] then
      seen[key] = true
      src.id = src.id or vim.fn.sha256(key):sub(1, 10)
      src.root = root
      src.services = services
      table.insert(list, src)
    end
  end

  for _, s in ipairs(M.saved(root)) do
    add(s)
  end

  for _, dir in ipairs(project.source_dirs(root, 'resources')) do
    local rel = dir:sub(#root + 2)
    local cfg = props.load(dir, nil, penv)

    for _, s in
      ipairs(
        M.from_props(cfg.props, rel .. (#cfg.profiles > 0 and (' (' .. table.concat(cfg.profiles, ',') .. ')') or ''))
      )
    do
      s.resources = dir
      add(s)
    end

    for _, p in ipairs(M.profiles(dir)) do
      local pcfg = props.load(dir, { p }, penv)

      for _, s in ipairs(M.from_props(pcfg.props, rel .. ' (' .. p .. ')')) do
        s.resources = dir
        add(s)
      end
    end
  end

  for _, s in ipairs(composed) do
    add(s)
  end

  for _, provider in pairs(M.providers) do
    for _, s in ipairs(provider.discover(root)) do
      add(s)
    end
  end

  return list
end

return M
