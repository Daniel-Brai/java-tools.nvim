local configs = require('java-tools.tools.run.configs')
local handlers = require('java-tools.core.jdtls.handlers')
local mains = require('java-tools.tools.run.play.mains')
local play = require('java-tools.tools.run.play')
local process = require('java-tools.tools.run.process')
local spec = require('spec.support.play')
local support = require('spec.support.stub')
local util = require('java-tools.core.util')

describe('running and debugging from the code', function()
  local said, started, restores

  ---A project with jdtls up or still importing, or none at all.
  ---@param root string
  ---@param state 'ready'|'importing'|'none'
  local function jdtls(root, state)
    restores[#restores + 1] = support.stub(process, {
      client_of = function()
        return state ~= 'none' and { root_dir = root } or nil
      end,
    })
    handlers.status[root] = state == 'ready' and 'ready' or 'starting'
  end

  local function wait_started()
    vim.wait(2000, function()
      return #started > 0
    end, 10)
  end

  before_each(function()
    said, started, restores = {}, {}, {}
    local file = vim.fn.tempname() .. '.json'

    restores[#restores + 1] = support.stub(configs, {
      file = function()
        return file
      end,
    })
    restores[#restores + 1] = support.stub(util, {
      warn = function(msg)
        said[#said + 1] = msg
      end,
      notify = function() end,
    })
    restores[#restores + 1] = support.stub(process, {
      start = function(cfg, root, opts)
        started[#started + 1] = { cfg = cfg, root = root, debug = opts and opts.debug }
      end,
    })
    restores[#restores + 1] = support.modules { dap = { session = function() end } }
  end)

  after_each(function()
    for _, restore in ipairs(restores) do
      restore()
    end
  end)

  describe('when it cannot', function()
    it('says a file has no main to run', function()
      spec.open('none/Helper.java', { java = '21' })
      play.here()

      assert.equal(1, #said)
      assert.truthy(said[1]:find('Helper.java has no main method', 1, true))
      assert.same({}, started)
    end)

    it('says what Java a main needs when the project cannot run it', function()
      spec.open('instance/Counter.java', { java = '17' })
      play.here()

      assert.truthy(said[1]:find('needs Java 25 or newer', 1, true))
      assert.same({}, started)
    end)

    it('says nvim-dap is needed when debugging without it', function()
      local ctx, root = spec.open('classic/Inventory.java', { java = '17' })
      restores[#restores + 1] = support.modules { dap = false }
      jdtls(root, 'ready')
      play.start(mains.target(ctx, mains.of(ctx)[1]), { debug = true })
      vim.wait(100)

      assert.same({ 'Debugging needs nvim-dap. Install mfussenegger/nvim-dap.' }, said)
      assert.same({}, started)
    end)

    it('waits for jdtls to have imported a build before a plain main runs', function()
      local ctx, root = spec.open('classic/Inventory.java', { java = '17' })
      jdtls(root, 'importing')
      play.start(mains.target(ctx, mains.of(ctx)[1]))
      vim.wait(200)

      assert.truthy(said[1]:find('still importing', 1, true))
      assert.same({}, started)
      assert.same({}, configs.load(root).configs)
    end)

    it('says jdtls is not running when there is none for the project', function()
      local ctx, root = spec.open('classic/Inventory.java', { java = '17' })
      jdtls(root, 'none')
      play.start(mains.target(ctx, mains.of(ctx)[1]))
      vim.wait(200)

      assert.truthy(said[1]:find('jdtls is not running', 1, true))
      assert.same({}, started)
    end)

    it('waits for jdtls before debugging, even a Spring Boot app', function()
      local ctx, root = spec.open('boot/ShelfApplication.java', { java = '21' })
      jdtls(root, 'importing')
      play.start(mains.target(ctx, mains.of(ctx)[1]), { debug = true })
      vim.wait(200)

      assert.truthy(said[1]:find('still importing', 1, true))
      assert.same({}, started)
    end)
  end)

  describe('from a main in a build', function()
    it('runs a plain main at once, in a new configuration that is saved', function()
      local ctx, root = spec.open('classic/Inventory.java', { java = '17' })
      jdtls(root, 'ready')
      play.here()
      wait_started()

      assert.same({}, said)
      assert.equal(1, #started)
      assert.is_false(started[1].debug or false)
      assert.same({
        name = 'Inventory',
        type = 'application',
        main = 'com.example.shelf.Inventory',
        build_before = true,
      }, started[1].cfg)
      assert.same({ started[1].cfg }, configs.load(root).configs)
      assert.equal(ctx.root, started[1].root)
    end)

    it('runs a Spring Boot application as a spring-boot configuration, with or without jdtls', function()
      local _, root = spec.open('boot/ShelfApplication.java', { java = '21' })
      jdtls(root, 'none')
      play.here()
      wait_started()

      assert.same({}, said)
      assert.equal('spring-boot', started[1].cfg.type)
    end)

    it('uses the configuration the user has for that main', function()
      local _, root = spec.open('classic/Inventory.java', { java = '17' })
      local mine = {
        name = 'Inventory big',
        type = 'application',
        main = 'com.example.shelf.Inventory',
        vm_options = '-Xmx2g',
      }

      jdtls(root, 'ready')
      configs.put(root, mine)
      play.here()
      wait_started()

      assert.same(mine, started[1].cfg)
      assert.equal(1, #configs.load(root).configs)
    end)

    it('names a second main of the same simple name apart', function()
      local _, root = spec.open('classic/Inventory.java', { java = '17' })

      jdtls(root, 'ready')
      configs.put(root, { name = 'Inventory', type = 'application', main = 'other.Inventory' })
      play.here()
      wait_started()

      assert.equal('Inventory 2', started[1].cfg.name)
    end)

    it('debugs the same configuration', function()
      local _, root = spec.open('classic/Inventory.java', { java = '17' })
      jdtls(root, 'ready')
      play.here { debug = true }
      wait_started()

      assert.is_true(started[1].debug)
      assert.equal('Inventory', started[1].cfg.name)
    end)

    it('runs the main the cursor is in', function()
      local _, root = spec.open('nested/Outer.java', { java = '17' })
      jdtls(root, 'ready')
      vim.api.nvim_win_set_cursor(0, { 12, 0 })
      play.here()
      wait_started()

      assert.equal('com.example.shelf.Outer$Tool', started[1].cfg.main)
      assert.equal('Tool', started[1].cfg.name)
    end)
  end)

  describe('from a file outside a build', function()
    before_each(function()
      restores[#restores + 1] = support.stub(require('java-tools.core.runtimes'), {
        find = function()
          return { { path = '/jdk25', version = '25.0.1', major = 25, java = '/jdk25/bin/java' } }
        end,
      })
    end)

    it('runs a compact file as a source file, with no jdtls', function()
      local ctx = spec.open('compact/Hello.java')
      play.here()
      wait_started()

      assert.same({}, said)
      assert.same({ name = 'Hello', type = 'source', main = ctx.path }, started[1].cfg)
    end)

    it('runs the same file again with the configuration it saved', function()
      spec.open('compact/Hello.java')
      play.here()
      wait_started()
      play.here()
      vim.wait(2000, function()
        return #started == 2
      end, 10)

      assert.same(started[1].cfg, started[2].cfg)
    end)

    it('waits for jdtls to debug it, which starts the adapter', function()
      local ctx = spec.open('compact/Hello.java')
      restores[#restores + 1] = support.stub(require('java-tools.core.jdtls'), {
        client = function()
          return nil
        end,
      })
      play.start(mains.target(ctx, mains.of(ctx)[1]), { debug = true })
      vim.wait(200)

      assert.truthy(said[1]:find('jdtls is not running', 1, true))
    end)
  end)
end)
