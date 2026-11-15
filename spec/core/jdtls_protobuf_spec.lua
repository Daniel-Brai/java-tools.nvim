local check = require('java-tools.config.check')
local config = require('java-tools.config.internal')
local fixture = require('spec.support.fixture')
local handlers = require('java-tools.core.jdtls.handlers')

describe('jdtls offer to generate Java from proto files', function()
  local request
  local get_client_by_id = vim.lsp.get_client_by_id
  local default = vim.lsp.handlers['window/showMessageRequest']
  local asked, ran, saved

  local function answer()
    return handlers.handlers['window/showMessageRequest'](nil, request, { client_id = 3 })
  end

  before_each(function()
    asked, ran, saved = 0, {}, config.jdtls.protobuf
    request = vim.json.decode(fixture.text('core/protobuf-request.json'))
    vim.lsp.handlers['window/showMessageRequest'] = function()
      asked = asked + 1

      return vim.NIL
    end
    vim.lsp.get_client_by_id = function()
      return {
        exec_cmd = function(_, cmd)
          table.insert(ran, cmd.command)
        end,
      }
    end
  end)

  after_each(function()
    config.jdtls.protobuf = saved
    vim.lsp.handlers['window/showMessageRequest'] = default
    vim.lsp.get_client_by_id = get_client_by_id
  end)

  it('asks the user by default', function()
    assert.equal('ask', config.jdtls.protobuf)
    assert.equal(vim.NIL, answer())
    assert.equal(1, asked)
    assert.same({}, ran)
  end)

  it('takes the offer when the config says generate', function()
    config.jdtls.protobuf = 'generate'

    assert.equal('Generate', answer().title)
    assert.same({ 'java.protobuf.generateSources' }, ran)
    assert.equal(0, asked)
  end)

  it('leaves other questions to the default prompt', function()
    config.jdtls.protobuf = 'generate'
    request = { message = 'Reload?', actions = { { title = 'Yes', command = 'java.reload' } } }

    assert.equal(vim.NIL, answer())
    assert.equal(1, asked)
    assert.same({}, ran)
  end)

  it('turns the jdtls protobuf support off when the config says skip', function()
    local function enabled()
      return require('java-tools.core.jdtls.settings').settings(vim.fn.tempname()).jdt.ls.protobufSupport.enabled
    end

    config.jdtls.protobuf = 'skip'
    assert.is_false(enabled())

    config.jdtls.protobuf = 'ask'
    assert.is_true(enabled())
  end)

  it('rejects an unknown protobuf answer', function()
    local cfg = vim.deepcopy(config)
    cfg.jdtls.protobuf = 'sometimes'

    assert.truthy(check.validate(cfg):find('jdtls.protobuf'))
  end)
end)
