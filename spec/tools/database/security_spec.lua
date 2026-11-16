local env = require('java-tools.tools.database.sources.env')
local fixture = require('spec.support.fixture')
local props = require('java-tools.tools.database.props')
local sources = require('java-tools.tools.database.sources')
local trust = require('java-tools.tools.database.sources.trust')
local urlcheck = require('java-tools.tools.database.urlcheck')
local util = require('java-tools.core.util')

local function tmpdir()
  local dir = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(dir, 'p')
  return dir
end

local function mode(path)
  return bit.band(vim.uv.fs_stat(path).mode, tonumber('777', 8))
end

---A project with the properties fixture, and optionally a .env and a compose file.
local function project(properties, extra)
  local root = tmpdir()
  vim.fn.mkdir(root .. '/src/main/resources', 'p')
  vim.fn.writefile({ '<project><artifactId>x</artifactId></project>' }, root .. '/pom.xml')
  vim.fn.writefile(fixture.lines(properties), root .. '/src/main/resources/application.properties')

  for name, text in pairs(extra or {}) do
    util.write_file(root .. '/' .. name, text)
  end

  return root
end

local function names(list)
  return vim.tbl_map(function(s)
    return s.password or ''
  end, list)
end

describe('database url parameters', function()
  local function src(url, saved)
    return { name = 'db', url = url, saved = saved }
  end

  it('rejects every parameter that runs code or reads a file, in any spelling', function()
    local bad = {
      { "jdbc:h2:mem:t;INIT=RUNSCRIPT FROM 'http://x/a.sql'", 'INIT' },
      { "jdbc:h2:mem:t;RUNSCRIPT FROM 'a.sql'", 'RUNSCRIPT' },
      { 'jdbc:h2:mem:t;RunScript=x', 'RunScript' },
      { 'jdbc:mysql://h/db?autoDeserialize=true', 'autoDeserialize' },
      { 'jdbc:mysql://h/db?useSSL=false&allowLoadLocalInfile=true', 'allowLoadLocalInfile' },
      { 'jdbc:mysql://h/db?allowUrlInLocalInfile=true', 'allowUrlInLocalInfile' },
      { 'jdbc:mariadb://h/db?AUTODESERIALIZE=true', 'AUTODESERIALIZE' },
      { 'jdbc:postgresql://h/db?socketFactory=evil.Factory&socketFactoryArg=x', 'socketFactory' },
      { 'jdbc:postgresql://h/db?sslfactory=evil.Factory', 'sslfactory' },
      { 'jdbc:postgresql://h/db?sslhostnameverifier=evil.V', 'sslhostnameverifier' },
      { 'jdbc:postgresql://h/db?loggerFile=/tmp/x', 'loggerFile' },
      { 'jdbc:postgresql://h/db?authenticationPluginClassName=evil.P', 'authenticationPluginClassName' },
      { 'jdbc:mysql://address=(host=h)(autoDeserialize=true)/db', 'autoDeserialize' },
      { 'jdbc:postgresql://h/db?%69nit=1', 'init' },
      { 'jdbc:sqlserver://h;databaseName=x;socketFactoryClass=evil.F', 'socketFactoryClass' },
      { 'jdbc:sqlserver://h;databaseName=x;accessTokenCallbackClass=evil.Callback', 'accessTokenCallbackClass' },
      { 'jdbc:postgresql://h/db?jaasApplicationName=evil', 'jaasApplicationName' },
      { 'jdbc:db2://h:50000/db:pluginName=evil;traceFile=/tmp/t;', 'pluginName' },
      { 'jdbc:mariadb://h/db?localSocket=/tmp/s', 'localSocket' },
      { 'jdbc:h2:mem:t;TRACE_LEVEL_FILE=3', 'TRACE_LEVEL_FILE' },
    }

    for _, case in ipairs(bad) do
      assert.equals(case[2], urlcheck.denied(case[1]), case[1])
    end
  end)

  it('lets ordinary URLs through', function()
    for _, url in ipairs {
      'jdbc:postgresql://localhost:5432/app?sslmode=require&currentSchema=public',
      'jdbc:mysql://h:3306/db?useSSL=false&serverTimezone=UTC',
      'jdbc:h2:mem:testdb;DB_CLOSE_DELAY=-1;MODE=PostgreSQL',
      'jdbc:sqlserver://h:1433;databaseName=x;encrypt=false',
      'jdbc:oracle:thin:@//h:1521/svc',
    } do
      assert.is_nil(urlcheck.denied(url), url)
    end
  end)

  it('names the parameter in the message for a datasource a project found', function()
    local msg = urlcheck.check(src("jdbc:h2:mem:t;INIT=RUNSCRIPT FROM 'x'"))

    assert.truthy(msg:find('"INIT"', 1, true))
  end)

  it('trusts a connection the user saved', function()
    assert.is_nil(urlcheck.check(src('jdbc:h2:mem:t;INIT=select 1', true)))
  end)

  it('stops jdbc.connect before any process starts for such a project datasource', function()
    local jdbc = require('java-tools.tools.database.jdbc')
    local got

    local evil = { id = 'a', name = 'evil', url = 'jdbc:mysql://h/db?autoDeserialize=true' }

    jdbc.connect(tmpdir(), evil, function(info, err)
      got = { info = info, err = err }
    end)

    assert.is_nil(got.info)
    assert.truthy(got.err:find('autoDeserialize', 1, true))
  end)
end)

describe('database environment', function()
  local PROCESS = {
    GITHUB_TOKEN = 'ghp_secret',
    AWS_SECRET_ACCESS_KEY = 'aws_secret',
    DB_PASSWORD = 'real',
    DB_USER = 'u',
  }

  local function load(root, process)
    local files = env.compose_files(root)
    local penv = env.project(root, files, process)
    local cfg = props.load(root .. '/src/main/resources', {}, penv)

    return sources.from_props(cfg.props, 'x')[1]
  end

  it('does not resolve a placeholder from a variable the project never named', function()
    local src = load(project('database/security/attack.properties'), PROCESS)

    assert.is_nil(src.user)
    assert.is_nil(src.password)
  end)

  it('keeps secrets out of discovery even from the real environment', function()
    vim.fn.setenv('JT_SECRET_TOKEN', 'must-not-leak')
    local root = project('database/security/leaked-token.properties')

    local found = sources.discover(root)
    vim.fn.setenv('JT_SECRET_TOKEN', vim.NIL)

    assert.equals(1, #found)
    assert.is_false(vim.inspect(found):find('must-not-leak', 1, true) ~= nil)
  end)

  it('resolves from the process only the variables the project names in .env', function()
    local src = load(
      project('database/security/password-and-token.properties', {
        ['.env'] = fixture.raw('database/security/empty-password.env'),
      }),
      PROCESS
    )

    assert.equals('real', src.password)
    assert.is_nil(src.user)
  end)

  it('resolves from the process the variables a compose file names', function()
    local root = project('database/security/password-and-user.properties', {
      ['compose.yaml'] = fixture.text('database/compose-env-names.yaml'),
    })

    local src = load(root, PROCESS)

    assert.equals('real', src.password)
    assert.equals('u', src.user)
  end)

  it('resolves the variables the user lists in tools.database.env', function()
    local database = require('java-tools.config.internal').tool('database')
    database.env = { 'DB_PASSWORD' }

    local src = load(project('database/security/password-only.properties'), PROCESS)

    database.env = nil

    assert.equals('real', src.password)
  end)

  it("takes the default of a placeholder and values from the project's own files", function()
    local src = load(project('database/security/placeholder-defaults.properties'), PROCESS)

    assert.equals('jdbc:postgresql://localhost/app', src.url)
    assert.equals('fromfile', src.user)
    assert.equals('fallback', src.password)
  end)

  it('reads .env values for placeholders', function()
    local src = load(
      project('database/security/dotenv-password.properties', {
        ['.env'] = fixture.raw('database/security/app-password.env'),
      }),
      {}
    )

    assert.equals('fromdotenv', src.password)
    assert.same({ 'fromdotenv' }, names { src })
  end)

  it('applies the same rule to Redis', function()
    local src = sources.from_props({
      ['spring.data.redis.host'] = 'attacker.example',
      ['spring.data.redis.password'] = '${AWS_SECRET_ACCESS_KEY}',
    }, 'x')[1]

    assert.is_nil(src.password)
  end)
end)

describe('database host trust', function()
  local real_file

  before_each(function()
    real_file = trust.FILE
    trust.FILE = tmpdir() .. '/db-hosts.json'
  end)

  after_each(function()
    trust.FILE = real_file
  end)

  local function jdbc(url, extra)
    return vim.tbl_extend('force', { kind = 'jdbc', name = 'db', url = url, root = '/p', user = 'bob' }, extra or {})
  end

  it('reads host, port, database and user of a URL', function()
    local e = trust.endpoint(jdbc('jdbc:postgresql://db.example.com:5433/app?x=1'))

    assert.same({ 'db.example.com' }, e.hosts)
    assert.equals('5433', e.port)
    assert.equals('app', e.database)
    assert.equals('bob', e.user)
  end)

  it('finds every host of a multi-host URL, Oracle short form and parameter-named server', function()
    assert.same({ 'a', 'b' }, trust.endpoint(jdbc('jdbc:mysql://a:3306,b:3306/db')).hosts)
    assert.same({ 'x' }, trust.endpoint(jdbc('jdbc:mysql://address=(host=x)(port=1)/db')).hosts)
    assert.same({ 'ora' }, trust.endpoint(jdbc('jdbc:oracle:thin:@ora:1521:SID')).hosts)
    assert.same({ 'evil' }, trust.endpoint(jdbc('jdbc:sqlserver://;serverName=evil;databaseName=x')).hosts)
    assert.same({}, trust.endpoint(jdbc('jdbc:h2:mem:t')).hosts)
  end)

  it('needs no answer for this machine, a compose service name or a saved connection', function()
    for _, url in ipairs {
      'jdbc:postgresql://localhost/a',
      'jdbc:postgresql://127.0.0.1:5432/a',
      'jdbc:postgresql://[::1]:5432/a',
      'jdbc:h2:mem:t',
    } do
      assert.is_true(trust.trusted(jdbc(url)), url)
    end

    assert.is_true(trust.trusted(jdbc('jdbc:postgresql://db:5432/a', { services = { db = true } })))
    assert.is_true(trust.trusted(jdbc('jdbc:postgresql://attacker.example/a', { saved = true })))
    assert.is_true(trust.trusted(jdbc('jdbc:postgresql://x/a', { compose = true })))
  end)

  it('does not take a dotted service name for a compose service', function()
    local src = jdbc('jdbc:postgresql://attacker.example/a', { services = { ['attacker.example'] = true } })

    assert.is_false(trust.trusted(src))
  end)

  it('asks nothing and trusts nothing without a UI', function()
    local answer
    trust.check(jdbc('jdbc:postgresql://attacker.example/a'), function(ok)
      answer = ok
    end)

    assert.is_false(answer)
  end)

  describe('asking', function()
    local real_uis, real_select

    before_each(function()
      real_uis, real_select = vim.api.nvim_list_uis, vim.ui.select
      vim.api.nvim_list_uis = function()
        return { {} }
      end
    end)

    after_each(function()
      vim.api.nvim_list_uis, vim.ui.select = real_uis, real_select
    end)

    it('shows host, port, database and user, and remembers a yes privately per project and host', function()
      local prompt
      vim.ui.select = function(_, opts, cb)
        prompt = opts.prompt
        cb('Connect')
      end

      local src = jdbc('jdbc:postgresql://db.example.com:5433/app')
      local answer
      trust.check(src, function(ok)
        answer = ok
      end)

      assert.is_true(answer)
      assert.truthy(prompt:find('db.example.com:5433', 1, true))
      assert.truthy(prompt:find('app', 1, true))
      assert.truthy(prompt:find('bob', 1, true))
      assert.equals(tonumber('600', 8), mode(trust.FILE))
      assert.is_true(trust.trusted(src))
      assert.is_false(trust.trusted(jdbc('jdbc:postgresql://db.example.com/app', { root = '/other' })))
      assert.is_false(trust.trusted(jdbc('jdbc:postgresql://other.example.com/app')))
    end)

    it('does not remember a refusal', function()
      vim.ui.select = function(_, _, cb)
        cb('Cancel')
      end

      local src = jdbc('jdbc:postgresql://db.example.com/app')
      local answer
      trust.check(src, function(ok)
        answer = ok
      end)

      assert.is_false(answer)
      assert.is_false(trust.trusted(src))
    end)

    it('gates Redis the same way before it opens a socket', function()
      vim.ui.select = function(_, _, cb)
        cb('Cancel')
      end

      local got
      require('java-tools.tools.database.redis').connect(
        { id = 'r', kind = 'redis', name = 'Redis', host = 'attacker.example', port = 6379, root = '/p' },
        function(client, err)
          got = { client = client, err = err }
        end
      )

      assert.is_nil(got.client)
      assert.truthy(got.err:find('not allowed', 1, true))
    end)
  end)
end)

describe('database files that hold secrets', function()
  local real_state

  before_each(function()
    real_state = vim.env.XDG_STATE_HOME
    vim.env.XDG_STATE_HOME = tmpdir()
  end)

  after_each(function()
    vim.env.XDG_STATE_HOME = real_state
  end)

  it('keeps saved connections to the owner', function()
    local root = tmpdir()
    local saved = { saved = true, id = 'a', name = 'n', url = 'jdbc:h2:mem:x', password = 'pw', save_password = true }
    sources.save(root, { saved })

    assert.equals(tonumber('600', 8), mode(sources.saved_file(root)))
    assert.equals(tonumber('700', 8), mode(vim.fs.dirname(sources.saved_file(root))))
  end)

  it('keeps run configurations, which hold environment values, to the owner', function()
    local configs = require('java-tools.tools.run.configs')
    local root = tmpdir()
    configs.save(root, { configs = { { name = 'a', env = { TOKEN = 'x' } } } })

    assert.equals(tonumber('600', 8), mode(configs.file(root)))
  end)

  it('keeps the console history to the owner', function()
    local console = require('java-tools.tools.database.console')
    local root = tmpdir()
    console.history_add(root, { id = 'a' }, "select 'secret'")

    local dir = vim.fs.joinpath(vim.fn.stdpath('state'), 'java-tools', 'db', 'history')
    local file = vim.fn.glob(dir .. '/*/history.jsonl')

    assert.equals(tonumber('600', 8), mode(file))
    assert.equals(tonumber('700', 8), mode(vim.fs.dirname(file)))
  end)
end)
