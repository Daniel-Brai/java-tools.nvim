local util = require('java-tools.core.util')
local fixture = require('spec.support.fixture')

local function tmpdir()
  local dir = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(dir, 'p')
  return dir
end

local function wait_for(cond)
  assert.is_true(vim.wait(5000, cond, 10), 'timed out')
end

describe('secrets stay out of process arguments', function()
  describe('flyway', function()
    local goals = require('java-tools.tools.flyway.goals')

    local function project()
      local root = vim.fn.resolve(vim.fn.tempname())
      vim.fn.mkdir(root .. '/src/main/resources', 'p')
      vim.fn.writefile({ '<project><artifactId>x</artifactId></project>' }, root .. '/pom.xml')
      vim.fn.writefile({
        'spring.datasource.url=jdbc:postgresql://db/app',
        'spring.datasource.username=admin',
        'spring.datasource.password=hunter2',
      }, root .. '/src/main/resources/application.properties')
      return root
    end

    it('builds a Maven command without the url, user or password', function()
      local cmd = goals.command(project(), { build = 'maven', cmd = { 'mvn' } }, { 'migrate' })

      assert.same({ 'mvn', 'flyway:migrate' }, cmd)
    end)

    it('builds a Gradle command without them either', function()
      local cmd = table.concat(goals.command(project(), { build = 'gradle', cmd = { 'gradle' } }, { 'info' }), ' ')

      assert.is_nil(cmd:find('hunter2', 1, true))
      assert.is_nil(cmd:find('flyway.password', 1, true))
      assert.is_nil(cmd:find('flyway.user', 1, true))
    end)

    it('hands them over in the environment Flyway reads', function()
      assert.same({
        FLYWAY_URL = 'jdbc:postgresql://db/app',
        FLYWAY_USER = 'admin',
        FLYWAY_PASSWORD = 'hunter2',
      }, goals.env(project()))
    end)
  end)

  describe('term', function()
    local term = require('java-tools.core.term')

    it('runs a background command with extra environment variables', function()
      local out
      term.background({ 'sh', '-c', 'printf %s "$FLYWAY_PASSWORD"' }, tmpdir(), function(_, stdout)
        out = stdout
      end, nil, { FLYWAY_PASSWORD = 's3cret' })

      wait_for(function()
        return out
      end)

      assert.equals('s3cret', out)
    end)

    it('keeps only the program of a run and names only it when the start fails', function()
      local jobstart, errors = vim.fn.jobstart, {}
      local error_fn = util.error
      util.error = function(msg)
        table.insert(errors, msg)
      end
      local started = -1
      vim.fn.jobstart = function()
        return started
      end

      local cwd = tmpdir()
      term.run({ 'mvn', '-Dpassword=hunter2' }, { cwd = cwd, title = 'x' })

      started = 7
      term.run({ 'mvn', '-Dpassword=hunter2' }, { cwd = cwd, title = 'x' })

      vim.fn.jobstart, util.error = nil, error_fn
      vim.cmd('silent! %bwipeout!')

      assert.truthy(#errors > 0)

      for _, msg in ipairs(errors) do
        assert.equals('Could not start mvn', msg)
      end

      assert.equals('mvn', term.runs[cwd].program)
      assert.is_nil(term.runs[cwd].cmd)
      assert.is_nil(vim.inspect(term.runs):find('hunter2', 1, true))
      assert.is_not_nil(jobstart)
    end)
  end)

  describe('actuator', function()
    local client = require('java-tools.tools.spring.actuator.client')
    local config = require('java-tools.config.internal')

    it('writes the credentials as a curl config with quotes and backslashes escaped', function()
      config.tool('actuator').user = 'me'
      config.tool('actuator').password = 'pa"ss\\word\n'

      assert.equals('user = "me:pa\\"ss\\\\word\\n"\n', client.auth_config())

      config.tool('actuator').user = nil
      config.tool('actuator').password = nil

      assert.is_nil(client.auth_config())
    end)

    it('sends them to curl on stdin, never as an argument', function()
      config.tool('actuator').user = 'me'
      config.tool('actuator').password = 'topsecret'

      local seen
      local real = vim.system
      vim.system = function(cmd, opts)
        seen = { cmd = cmd, stdin = opts.stdin }
        return {
          is_closing = function()
            return true
          end,
        }
      end

      client.get_many(8080, { '/health' }, function() end)
      vim.system = real
      config.tool('actuator').user = nil
      config.tool('actuator').password = nil

      assert.is_nil(table.concat(seen.cmd, ' '):find('topsecret', 1, true))
      assert.is_nil(table.concat(seen.cmd, ' '):find('-u', 1, true))
      assert.truthy(table.concat(seen.cmd, ' '):find('-K -', 1, true))
      assert.equals('user = "me:topsecret"\n', seen.stdin)
    end)
  end)
end)

describe('jdk install through SDKMAN', function()
  local impl = require('java-tools.tools.jdk.impl')

  it('offers only plain identifiers and passes the chosen one as an argument, not in the script', function()
    local listing = fixture.text('hardening/sdkman-list.txt')
    local calls, offered = {}, nil
    local real_system, real_select, has = vim.system, vim.ui.select, impl.has_sdkman

    impl.has_sdkman = function()
      return true
    end
    vim.system = function(cmd, _, cb)
      table.insert(calls, cmd)
      cb { code = 0, stdout = #calls == 1 and listing or '', stderr = '' }
      return {
        is_closing = function()
          return true
        end,
      }
    end
    vim.ui.select = function(items, _, on_choice)
      offered = items
      on_choice(items[1])
    end

    impl.install(21, function() end)
    vim.wait(500, function()
      return #calls >= 2
    end)

    vim.system, vim.ui.select, impl.has_sdkman = real_system, real_select, has

    assert.equals(1, #offered)
    assert.equals('21.0.5-tem', offered[1].id)

    local install = calls[2]
    assert.equals('21.0.5-tem', install[#install])
    assert.equals('install', install[#install - 2])
    assert.is_nil(install[3]:find('21.0.5', 1, true))
  end)
end)

describe('temurin', function()
  local temurin = require('java-tools.tools.jdk.temurin')

  it('takes the archive link and both checksums from the asset listing', function()
    local pick = temurin.pick(vim.json.encode {
      {
        binary = {
          package = {
            link = 'https://github.com/x.tar.gz',
            checksum = 'abc',
            checksum_link = 'https://github.com/x.sha256.txt',
          },
        },
      },
    })

    assert.equals('https://github.com/x.tar.gz', pick.link)
    assert.same({
      { algo = 'sha256', value = 'abc' },
      { algo = 'sha256', url = 'https://github.com/x.sha256.txt' },
    }, pick.sums)
    assert.is_nil(temurin.pick('[]'))
    assert.is_nil(temurin.pick('not json'))
  end)

  it('asks for the major it was given', function()
    assert.truthy(temurin.assets_url(21):find('/latest/21/hotspot', 1, true))
  end)
end)

describe('xml', function()
  local schemas = require('java-tools.tools.xml.schemas')

  it('maps the known schemas, https and http spellings, to local files', function()
    local text = schemas.catalog_text(schemas.KNOWN, '/cache')

    local entry = 'systemId="https://maven.apache.org/xsd/maven-4.0.0.xsd" uri="file:///cache/maven-4.0.0.xsd"'

    assert.truthy(text:find(entry, 1, true))
    assert.truthy(text:find('systemId="http://maven.apache.org/xsd/maven-4.0.0.xsd"', 1, true))
    assert.truthy(text:find('persistence_3_0.xsd', 1, true))
  end)

  it('starts LemMinX with downloads of external resources off and the catalog on', function()
    local install = require('java-tools.core.install')
    local runtimes = require('java-tools.core.runtimes')
    local real = {
      with = install.with,
      java = runtimes.server_java,
      ensure = schemas.ensure,
      config = vim.lsp.config,
      enable = vim.lsp.enable,
    }
    local captured

    install.with = function(_, cb)
      cb('/lemminx')
    end
    runtimes.server_java = function()
      return 'java'
    end
    schemas.ensure = function(cb)
      cb('/cache/catalog.xml')
    end
    vim.lsp.config = function(_, cfg)
      captured = cfg
    end
    vim.lsp.enable = function() end

    local root = tmpdir()
    util.write_file(root .. '/pom.xml', '<project/>')
    vim.cmd.edit(root .. '/pom.xml')
    require('java-tools.tools.xml').setup()
    vim.bo.filetype = 'xml'

    install.with, runtimes.server_java, schemas.ensure = real.with, real.java, real.ensure
    vim.lsp.config, vim.lsp.enable = real.config, real.enable
    vim.cmd('silent! %bwipeout!')

    local xml = captured.init_options.settings.xml
    assert.is_false(xml.downloadExternalResources.enabled)
    assert.same({ '/cache/catalog.xml' }, xml.catalogs)
    assert.equals(3, #xml.fileAssociations)
  end)
end)

describe('test runner socket', function()
  local jvm = require('java-tools.tools.test.runner.jvm')

  local function connect(port, data)
    local sock = assert(vim.uv.new_tcp())
    local result = {}

    sock:connect('127.0.0.1', port, function(err)
      result.err = err
      result.done = true

      if not err and data then
        sock:write(data)
      end
    end)

    return sock, result
  end

  it('takes the first connection and refuses every later one', function()
    local run = { output = {}, opts = {}, root = tmpdir() }
    local port = jvm.listen(run)

    local first, r1 = connect(port, fixture.raw('test/protocol-never-ended.txt'))
    wait_for(function()
      return r1.done and next(run.parser.results) ~= nil
    end)

    local second, r2 = connect(port, fixture.raw('hardening/protocol-fake.txt'))
    wait_for(function()
      return r2.done
    end)

    first:close()
    second:close()

    assert.is_nil(r1.err)
    assert.truthy(r2.err)
    assert.is_nil(run.parser.results['3'])
  end)

  it('keeps a bounded number of output lines, each cut short', function()
    local output = require('java-tools.tools.test.output')
    local run = { output = {} }

    output.append(run, ('x'):rep(output.MAX_WIDTH + 50) .. '\n')
    assert.equals(output.MAX_WIDTH, #run.output[1])

    for _ = 1, output.MAX_LINES + 100 do
      output.append(run, 'line')
    end

    assert.equals(output.MAX_LINES + 1, #run.output)
    assert.equals('... more output was dropped', run.output[#run.output])
  end)

  it('drops a line that never ends instead of buffering it', function()
    local protocol = require('java-tools.tools.test.protocol')
    local p = protocol.new()

    p:feed(('a'):rep(protocol.MAX_LINE + 10))
    p:feed(fixture.raw('test/protocol-never-ended.txt'))

    assert.is_not_nil(p.results['2'])
  end)
end)
