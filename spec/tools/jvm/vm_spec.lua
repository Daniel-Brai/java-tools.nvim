local configs = require('java-tools.tools.run.configs')
local jvms = require('java-tools.core.jvms')
local pick = require('java-tools.tools.run.actions.pick')
local stub = require('spec.support.stub')
local util = require('java-tools.core.util')
local vm = require('java-tools.tools.jvm.vm')

describe('run configuration presets', function()
  local restore, saved, messages, cfg

  local function setup_with(vm_options, major)
    cfg = { name = 'shop', type = 'application', vm_options = vm_options }
    messages, saved = {}, nil

    local function say(msg)
      table.insert(messages, msg)
    end

    local undo = {
      stub.stub(pick, {
        root = function()
          return '/work/shop'
        end,
      }),
      stub.stub(configs, {
        load = function()
          return { configs = { cfg } }
        end,
        put = function(_, c)
          saved = vim.deepcopy(c)
        end,
      }),
      stub.stub(jvms, {
        major = function()
          return major
        end,
      }),
      stub.stub(util, { notify = say, warn = say }),
    }

    restore = function()
      for _, f in ipairs(undo) do
        f()
      end
    end
  end

  after_each(function()
    restore()
  end)

  it('leaves a configuration with GC logging alone', function()
    setup_with('-Xlog:gc:stdout', 17)
    vm.gc_log {}

    assert.is_nil(saved)
    assert.is_truthy(messages[1]:find('already logs GC', 1, true))
  end)

  it('saves nothing when the options have no stale flags', function()
    setup_with('-Xmx1g', 17)
    vm.lint {}

    assert.is_nil(saved)
    assert.equal('The VM options of shop look fine on Java 17.', messages[1])
  end)

  it('adds the out of memory options and takes them off again', function()
    setup_with('-Xmx1g', 17)
    vm.oom {}

    assert.equal(
      '-Xmx1g -XX:+HeapDumpOnOutOfMemoryError -XX:HeapDumpPath=/work/shop/.java-tools/dumps '
        .. '-XX:+ExitOnOutOfMemoryError',
      saved.vm_options
    )

    cfg.vm_options = saved.vm_options
    vm.oom {}

    assert.equal('-Xmx1g', saved.vm_options)
  end)

  it('leaves vm_options unset when the toggle empties them', function()
    setup_with(nil, 17)
    vm.oom {}
    cfg.vm_options = saved.vm_options
    vm.oom {}

    assert.is_nil(saved.vm_options)
  end)

  it('writes the GC log flags of the Java the configuration starts with', function()
    setup_with('-Xmx1g', 8)
    vm.gc_log {}

    assert.equal(
      '-Xmx1g -XX:+PrintGCDetails -XX:+PrintGCDateStamps -Xloggc:/work/shop/.java-tools/gc.log',
      saved.vm_options
    )

    restore()
    setup_with('-Xmx1g', 21)
    vm.gc_log {}

    assert.is_truthy(saved.vm_options:find('-Xlog:gc*:file=/work/shop/.java-tools/gc.log', 1, true))
  end)
end)

describe('lint choice', function()
  local async = require('java-tools.core.async')
  local restore, saved, choice, offered

  before_each(function()
    saved, offered = nil, nil
    local cfg =
      { name = 'shop', type = 'application', vm_options = '-Xmx1g -XX:+UseConcMarkSweepGC -XX:MaxPermSize=1m' }

    local undo = {
      stub.stub(pick, {
        root = function()
          return '/work/shop'
        end,
      }),
      stub.stub(configs, {
        load = function()
          return { configs = { cfg } }
        end,
        put = function(_, c)
          saved = vim.deepcopy(c)
        end,
      }),
      stub.stub(jvms, {
        major = function()
          return 17
        end,
      }),
      stub.stub(util, { notify = function() end }),
      stub.stub(async, {
        select = function(items)
          offered = items
          return choice
        end,
      }),
    }

    restore = function()
      for _, f in ipairs(undo) do
        f()
      end
    end
  end)

  after_each(function()
    restore()
  end)

  it('changes nothing on Leave', function()
    choice = 'Leave'
    vm.lint {}

    assert.same({ 'Replace', 'Remove', 'Leave' }, offered)
    assert.is_nil(saved)
  end)

  it('changes nothing when the choice is closed', function()
    choice = nil
    vm.lint {}

    assert.is_nil(saved)
  end)

  it('replaces what has a replacement and removes the rest', function()
    choice = 'Replace'
    vm.lint {}

    assert.equal('-Xmx1g -XX:+UseG1GC', saved.vm_options)
  end)

  it('removes every stale flag on Remove', function()
    choice = 'Remove'
    vm.lint {}

    assert.equal('-Xmx1g', saved.vm_options)
  end)
end)
