local actions = require('java-tools.tools.testcontainers.actions')
local config = require('java-tools.config.internal')
local declared = require('java-tools.tools.testcontainers.declared')
local docker = require('java-tools.tools.testcontainers.docker')
local fixture = require('spec.support.fixture')
local hover = require('java-tools.tools.testcontainers.hover')
local scanner = require('java-tools.java.scanner')
local support = require('spec.support.testcontainers')

local PLAIN_TEST = support.PLAIN_TEST
local SERVICE_CONNECTION = fixture.text('testcontainers/inspect/ServiceConnection.java')
local messages, project, swap = support.messages, support.project, support.swap

describe('docker run for a container', function()
  local root = '/work/my shop'

  local function container(text)
    return declared.of_text(text, scanner.scan(text)).containers[1]
  end

  local function pairs_of(argv, flag)
    local out = {}

    for i, a in ipairs(argv) do
      if a == flag then
        table.insert(out, argv[i + 1])
      end
    end

    return out
  end

  it('uses the image, port and default environment of the Postgres module', function()
    local argv = docker.run_argv(root, container(PLAIN_TEST))

    assert.equals('postgres:17', argv[#argv])
    assert.equals('jt-tc-my-shop-db', pairs_of(argv, '--name')[1])
    assert.same({ '127.0.0.1::5432' }, pairs_of(argv, '-p'))
    assert.same({ 'POSTGRES_DB=test', 'POSTGRES_PASSWORD=test', 'POSTGRES_USER=test' }, pairs_of(argv, '-e'))
    assert.truthy(vim.list_contains(pairs_of(argv, '--label'), 'java-tools.testcontainers=' .. root))
  end)

  it('takes names and passwords the test sets over the defaults', function()
    local text = swap(PLAIN_TEST, '"postgres:17")', '"postgres:17").withDatabaseName("shop").withPassword("s3")')
    local env = pairs_of(docker.run_argv(root, container(text)), '-e')

    assert.truthy(vim.list_contains(env, 'POSTGRES_DB=shop'))
    assert.truthy(vim.list_contains(env, 'POSTGRES_PASSWORD=s3'))
    assert.truthy(vim.list_contains(env, 'POSTGRES_USER=test'))
  end)

  it('publishes the ports a generic container exposes and passes its environment', function()
    local text = fixture.text('testcontainers/docker/GenericApp.java')
    local argv = docker.run_argv(root, container(text))

    assert.same({ '127.0.0.1::8080' }, pairs_of(argv, '-p'))
    assert.same({ 'MODE=dev' }, pairs_of(argv, '-e'))
  end)

  local KAFKA = fixture.text('testcontainers/docker/KafkaBroker.java')

  it('refuses Kafka when no local port is free to advertise', function()
    local new_tcp = vim.uv.new_tcp
    vim.uv.new_tcp = function() end

    local argv, why = docker.run_argv(root, container(KAFKA))
    vim.uv.new_tcp = new_tcp

    assert.is_nil(argv)
    assert.truthy(why:find('no free local port for kafka', 1, true))
  end)

  it('starts Kafka on a host port it picks and advertises, as the module does', function()
    local argv = docker.run_argv(root, container(KAFKA))
    local mapped = pairs_of(argv, '-p')[1]
    local port = mapped:match('^127%.0%.0%.1:(%d+):9092$')
    local env = {}

    for _, e in ipairs(pairs_of(argv, '-e')) do
      local k, v = e:match('^([^=]+)=(.*)$')
      env[k] = v
    end

    assert.truthy(port, mapped)
    assert.equal('PLAINTEXT://localhost:' .. port, env.KAFKA_ADVERTISED_LISTENERS)
    assert.equal('broker,controller', env.KAFKA_PROCESS_ROLES)
    assert.equal('apache/kafka:3.8.0', argv[#argv])
  end)

  it('refuses an image that docker would read as an option or as two arguments', function()
    for _, image in ipairs { '--privileged', '-v/:/host', 'postgres:17 --privileged', 'postgres;id' } do
      local argv, why = docker.run_argv(root, container(swap(PLAIN_TEST, 'postgres:17', image)))

      assert.is_nil(argv, image)
      assert.truthy(why:find('image', 1, true))
    end
  end)

  it('keeps registry, tag and digest images', function()
    for _, image in ipairs { 'localhost:5000/team/postgres:17-alpine', 'postgres@sha256:0123abcd' } do
      local argv = docker.run_argv(root, container(swap(PLAIN_TEST, 'postgres:17', image)))

      assert.equal(image, argv[#argv])
    end
  end)

  it('refuses a container whose image is a constant', function()
    local text = fixture.text('testcontainers/docker/ImageConstant.java')
    local argv, why = docker.run_argv(root, container(text))

    assert.is_nil(argv)
    assert.truthy(why:find('image', 1, true))
  end)
end)

describe('testcontainers actions without Docker', function()
  local saved_cmd

  before_each(function()
    saved_cmd = config.tool('docker').cmd
    config.tool('docker').cmd = '/nonexistent/docker'
    docker.reset()
  end)

  after_each(function()
    config.tool('docker').cmd = saved_cmd
    docker.reset()
  end)

  it('says once that Docker is not reachable and starts nothing', function()
    local root = project { ['OrderIT.java'] = PLAIN_TEST }

    vim.cmd.edit(vim.fn.fnameescape(root .. '/src/test/java/com/shop/OrderIT.java'))

    local shown = messages(function()
      actions.up {}
    end)

    assert.equals(1, #shown)
    assert.truthy(shown[1].msg:find('Docker is not reachable', 1, true))
    assert.equals(vim.log.levels.ERROR, shown[1].level)
  end)

  it('says the same for down, and for the hover', function()
    local root = project { ['OrderIT.java'] = PLAIN_TEST }

    vim.cmd.edit(vim.fn.fnameescape(root .. '/src/test/java/com/shop/OrderIT.java'))

    local shown = messages(function()
      actions.down()
    end)

    assert.equals(1, #shown)
    assert.truthy(shown[1].msg:find('Docker is not reachable', 1, true))

    local c = declared.of_text(PLAIN_TEST, scanner.scan(PLAIN_TEST)).containers[1]
    local text = hover.markdown(c, true, { ok = false, err = 'no such file' })

    assert.truthy(text:find('Docker: not reachable', 1, true))
  end)

  it('warns when there is nothing to start', function()
    local root = project { ['Plain.java'] = fixture.text('testcontainers/Plain.java') }

    vim.cmd.edit(vim.fn.fnameescape(root .. '/src/test/java/com/shop/Plain.java'))

    local shown = messages(function()
      actions.up {}
    end)

    assert.equals(1, #shown)
    assert.truthy(shown[1].msg:find('No containers declared', 1, true))
  end)
end)

describe('hover on a container', function()
  local c = declared.of_text(PLAIN_TEST, scanner.scan(PLAIN_TEST)).containers[1]

  it('shows image, ports and Docker', function()
    local text = hover.markdown(c, true, { ok = true })

    assert.truthy(text:find('`postgres:17`', 1, true))
    assert.truthy(text:find('Ports: `5432`', 1, true))
    assert.truthy(text:find('Docker: reachable', 1, true))
  end)

  it('lists what @ServiceConnection fills, or what adding it would fill', function()
    local with = declared.of_text(SERVICE_CONNECTION, scanner.scan(SERVICE_CONNECTION)).containers[1]
    local fills = hover.markdown(with, true, { ok = true })

    assert.truthy(fills:find('fills `spring.datasource.url`', 1, true))
    assert.truthy(hover.markdown(c, true, { ok = true }):find('Add `@ServiceConnection`', 1, true))
    assert.truthy(hover.markdown(c, false, { ok = true }):find('below 3.1', 1, true))
  end)

  it('finds the container under an offset, annotations included', function()
    local list = declared.of_text(PLAIN_TEST, scanner.scan(PLAIN_TEST)).containers

    assert.equals(c.name, hover.at(list, PLAIN_TEST:find('@Container', 1, true)).name)
    assert.is_nil(hover.at(list, 3))
  end)
end)
