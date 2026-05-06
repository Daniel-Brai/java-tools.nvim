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
---@brief ]]

local props = require('java-tools.tools.database.props')

local M = {}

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
      user = p['spring.datasource.username'] or p['spring.r2dbc.username'],
      password = p['spring.datasource.password'] or p['spring.r2dbc.password'],
      driver = p['spring.datasource.driver-class-name'] or p['spring.datasource.driverClassName'],
      origin = label,
    }

    if url:match('^jdbc:h2:mem:') then
      src.note = 'In-memory H2 lives inside the running app. Connect to the app through H2 TCP '
        .. '(jdbc:h2:tcp://localhost:9092/mem:NAME) when it starts an H2 server, or use a file database.'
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
      user = r.user or p['spring.data.redis.username'] or p['spring.redis.username'],
      password = r.password or p['spring.data.redis.password'] or p['spring.redis.password'],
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

---Host port of a compose `ports` entry for a container port.
---@param service table<string, string> flattened service keys
---@param container integer
---@return integer|nil
local function host_port(service, container)
  for i = 0, 20 do
    local short = service['ports[' .. i .. ']']
    local target = tonumber(service['ports[' .. i .. '].target'])

    if short then
      -- "3306", "5433:5432", "127.0.0.1:5433:5432", "5432/tcp"
      local parts = vim.split((short:gsub('/%a+$', '')), ':', { plain = true })

      if tonumber(parts[#parts]) == container then
        return #parts >= 2 and tonumber(parts[#parts - 1]) or nil
      end
    elseif target == container then
      return tonumber(service['ports[' .. i .. '].published'])
    elseif not short and not target then
      break
    end
  end
end

---Environment of a compose service, map or list form.
---@param service table<string, string>
---@param resolve fun(s: string): string
---@return table<string, string>
local function service_env(service, resolve)
  local env = {}

  for k, v in pairs(service) do
    local name = k:match('^environment%.(.+)$')

    if name then
      env[name] = resolve(v)
    end

    if k:match('^environment%[%d+%]$') then
      local ek, ev = v:match('^([^=]+)=(.*)$')

      if ek then
        env[ek] = resolve(ev)
      end
    end
  end

  return env
end

---Resolves compose `${VAR}`, `${VAR:-default}` and `${VAR-default}`.
---@param s string
---@param env table<string, string>
---@return string
function M.compose_interpolate(s, env)
  return (
    s:gsub('%$%{([%w_]+)(:?%-?)([^}]*)%}', function(name, op, default)
      local v = env[name]

      if op == ':-' then
        return (v and v ~= '') and v or default
      elseif op == '-' then
        return v or default
      end

      return v or ''
    end):gsub('%$([%w_]+)', function(name)
      return env[name] or ''
    end)
  )
end

local IMAGES = {
  {
    match = 'postgres',
    port = 5432,
    make = function(env, port)
      local user = env.POSTGRES_USER or 'postgres'
      return {
        url = ('jdbc:postgresql://localhost:%d/%s'):format(port, env.POSTGRES_DB or user),
        user = user,
        password = env.POSTGRES_PASSWORD,
      }
    end,
  },
  {
    match = 'mariadb',
    port = 3306,
    make = function(env, port)
      local user = env.MARIADB_USER or env.MYSQL_USER
      return {
        url = ('jdbc:mariadb://localhost:%d/%s'):format(port, env.MARIADB_DATABASE or env.MYSQL_DATABASE or ''),
        user = user or 'root',
        password = user and (env.MARIADB_PASSWORD or env.MYSQL_PASSWORD)
          or env.MARIADB_ROOT_PASSWORD
          or env.MYSQL_ROOT_PASSWORD,
      }
    end,
  },
  {
    match = 'mysql',
    port = 3306,
    make = function(env, port)
      local user = env.MYSQL_USER
      return {
        url = ('jdbc:mysql://localhost:%d/%s'):format(port, env.MYSQL_DATABASE or ''),
        user = user or 'root',
        password = user and env.MYSQL_PASSWORD or env.MYSQL_ROOT_PASSWORD,
      }
    end,
  },
  {
    match = 'mssql',
    port = 1433,
    make = function(env, port)
      return {
        url = ('jdbc:sqlserver://localhost:%d;encrypt=false;trustServerCertificate=true'):format(port),
        user = 'sa',
        password = env.MSSQL_SA_PASSWORD or env.SA_PASSWORD,
      }
    end,
  },
  {
    match = 'oracle',
    port = 1521,
    make = function(env, port)
      local db = env.ORACLE_DATABASE or 'FREEPDB1'
      return {
        url = ('jdbc:oracle:thin:@localhost:%d/%s'):format(port, db),
        user = env.APP_USER or 'system',
        password = env.APP_USER and env.APP_USER_PASSWORD or env.ORACLE_PASSWORD,
      }
    end,
  },
  { match = 'redis', port = 6379, redis = true },
  { match = 'valkey', port = 6379, redis = true },
}

---Datasources of a parsed compose file.
---@param doc table<string, string> flattened compose.yaml
---@param env table<string, string> environment plus .env
---@param label string
---@return java-tools.db.Source[]
function M.from_compose(doc, env, label)
  local services = {}

  for k in pairs(doc) do
    local name = k:match('^services%.([^.%[]+)')

    if name then
      services[name] = true
    end
  end

  local out = {}
  local names = vim.tbl_keys(services)
  table.sort(names)

  local function resolve(s)
    return M.compose_interpolate(s, env)
  end

  for _, name in ipairs(names) do
    local svc = {}
    local prefix = 'services.' .. name .. '.'

    for k, v in pairs(doc) do
      if vim.startswith(k, prefix) then
        svc[k:sub(#prefix + 1)] = v
      end
    end

    local image = resolve(svc.image or ''):lower()
    -- The image name, without registry and tag.
    local base = image:gsub(':[^/]*$', ''):match('([^/]+)$') or image

    for _, kind in ipairs(IMAGES) do
      if base:find(kind.match, 1, true) or (kind.match == 'mssql' and image:find('mssql', 1, true)) then
        local port = host_port(svc, kind.port)
        local senv = service_env(svc, resolve)
        local src

        if kind.redis then
          src = {
            kind = 'redis',
            host = 'localhost',
            port = port or kind.port,
            password = senv.REDIS_PASSWORD,
            db = 0,
          }
          src.name = ('Redis compose:%s'):format(name)
        else
          src = kind.make(senv, port or kind.port)
          src.kind = 'jdbc'
          local d = M.driver_for(src.url)
          src.name = ('%s compose:%s'):format(d and d.name or 'JDBC', name)
        end

        src.origin = label .. ' service ' .. name

        if not port then
          src.note = ('%s publishes no fixed host port for %d, so %d is a guess'):format(name, kind.port, kind.port)
        end

        table.insert(out, src)
        break
      end
    end
  end

  return out
end

---Reads KEY=VALUE lines of a .env file.
---@param text string|nil
---@return table<string, string>
function M.parse_dotenv(text)
  local env = {}

  for line in (text or ''):gmatch('[^\r\n]+') do
    local k, v = line:match('^%s*export%s+([%w_.]+)%s*=%s*(.*)$')

    if not k then
      k, v = line:match('^%s*([%w_.]+)%s*=%s*(.*)$')
    end

    if k and not line:match('^%s*#') then
      env[k] = v:gsub('^"(.*)"$', '%1'):gsub("^'(.*)'$", '%1')
    end
  end

  return env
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

---File with saved connections of a project.
---@param root string
---@return string
function M.saved_file(root)
  return vim.fs.joinpath(
    vim.fn.stdpath('state') --[[@as string]],
    'java-tools',
    'db',
    vim.fn.sha256(root):sub(1, 16) .. '.json'
  )
end

---@param root string
---@return java-tools.db.Source[]
function M.saved(root)
  local util = require('java-tools.core.util')
  local data = util.json(util.read_file(M.saved_file(root))) or {}

  for _, s in ipairs(data) do
    s.saved = true
    s.origin = 'saved'
  end

  return data
end

---Saves the user's connections. Passwords stay out unless the connection opted in.
---@param root string
---@param list java-tools.db.Source[]
function M.save(root, list)
  local out = {}

  for _, s in ipairs(list) do
    if s.saved then
      local copy = vim.deepcopy(s)
      copy.saved = nil
      copy.origin = nil

      if not copy.save_password then
        copy.password = nil
      end

      table.insert(out, copy)
    end
  end

  require('java-tools.core.util').write_file(M.saved_file(root), vim.json.encode(out))
end

---Every datasource of a project, deduplicated by where it points.
---@param root string
---@return java-tools.db.Source[]
function M.discover(root)
  local util = require('java-tools.core.util')
  local project = require('java-tools.core.project')
  local env = vim.fn.environ()
  local dotenv = M.parse_dotenv(util.read_file(vim.fs.joinpath(root, '.env')))
  local list = {}
  local seen = {}

  local function add(src)
    local key = src.kind == 'redis' and ('redis://' .. src.host .. ':' .. src.port .. '/' .. (src.db or 0))
      or (src.url .. '|' .. (src.user or ''))

    if not seen[key] then
      seen[key] = true
      src.id = src.id or vim.fn.sha256(key):sub(1, 10)
      table.insert(list, src)
    end
  end

  for _, s in ipairs(M.saved(root)) do
    add(s)
  end

  local res_dirs = project.source_dirs(root, 'resources')

  for _, dir in ipairs(res_dirs) do
    local rel = dir:sub(#root + 2)
    local cfg = props.load(dir, nil, env)

    for _, s in
      ipairs(
        M.from_props(cfg.props, rel .. (#cfg.profiles > 0 and (' (' .. table.concat(cfg.profiles, ',') .. ')') or ''))
      )
    do
      add(s)
    end

    for _, p in ipairs(M.profiles(dir)) do
      local pcfg = props.load(dir, { p }, env)

      for _, s in ipairs(M.from_props(pcfg.props, rel .. ' (' .. p .. ')')) do
        add(s)
      end
    end
  end

  local cenv = vim.tbl_extend('force', dotenv, env)

  for _, name in ipairs { 'compose.yaml', 'compose.yml', 'docker-compose.yaml', 'docker-compose.yml' } do
    local text = util.read_file(vim.fs.joinpath(root, name))

    if text then
      for _, doc in ipairs(props.parse_yaml(text)) do
        for _, s in ipairs(M.from_compose(doc, cenv, name)) do
          add(s)
        end
      end
    end
  end

  return list
end

return M
