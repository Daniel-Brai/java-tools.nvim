local mains = require('java-tools.tools.run.play.mains')
local play = require('spec.support.play')
local runtimes = require('java-tools.core.runtimes')
local support = require('spec.support.stub')

---The shape of a main, to compare in one line.
local function shape(m)
  local modern, blocked = m.modern and ' modern' or '', m.blocked and ' blocked' or ''

  return ('%s %s %d%s%s'):format(m.kind, m.class, m.row + 1, modern, blocked)
end

describe('the entry points of a file', function()
  describe('that cannot run', function()
    it('finds no main in a class without one', function()
      local ctx = play.open('none/Helper.java', { java = '21' })

      assert.same({}, mains.of(ctx))
    end)

    it('finds nothing in a file that is not Java', function()
      local ctx = play.open('classic/Inventory.java', { java = '21' })
      ctx.filetype = 'xml'

      assert.same({}, mains.of(ctx))
    end)

    it('finds nothing in a buffer without a file', function()
      local ctx = play.open('classic/Inventory.java', { java = '21' })
      ctx.path = ''

      assert.same({}, mains.of(ctx))
    end)

    it('blocks an instance main when the project builds with Java 17', function()
      local ctx = play.open('instance/Counter.java', { java = '17' })

      assert.same({ 'main com.example.shelf.Counter 7 modern blocked' }, vim.tbl_map(shape, mains.of(ctx)))
      assert.is_nil(mains.at(mains.of(ctx), 0))
    end)

    it('blocks an instance main on Java 21 without --enable-preview', function()
      local ctx = play.open('instance/Counter.java', { java = '21' })

      assert.is_true(mains.of(ctx)[1].blocked)
    end)

    it('says which Java a blocked main needs', function()
      local _, root = play.open('instance/Counter.java', { java = '17' })

      assert.truthy(mains.blocked_reason(root):find('Java 25', 1, true))
      assert.truthy(mains.blocked_reason(root):find('this project uses Java 17', 1, true))
    end)

    it('skips a method named main that takes other arguments', function()
      local ctx = play.open('none/Helper.java')

      assert.same({}, mains.of(ctx))
    end)
  end)

  describe('of a class in a build', function()
    it('puts a classic main on the line of the method', function()
      local ctx = play.open('classic/Inventory.java', { java = '17' })

      assert.same({ 'main com.example.shelf.Inventory 7' }, vim.tbl_map(shape, mains.of(ctx)))
    end)

    it('puts a Spring Boot application on its class line, not on the main', function()
      local ctx = play.open('boot/ShelfApplication.java', { java = '21' })
      local found = mains.of(ctx)

      assert.same({ 'boot com.example.shelf.ShelfApplication 7' }, vim.tbl_map(shape, found))
      assert.equal('ShelfApplication', found[1].name)
    end)

    it('runs an instance main on Java 25', function()
      local ctx = play.open('instance/Counter.java', { java = '25' })

      assert.same({ 'main com.example.shelf.Counter 7 modern' }, vim.tbl_map(shape, mains.of(ctx)))
    end)

    it('runs an instance main on Java 21 to 24 when the build enables preview', function()
      for _, java in ipairs { '21', '24' } do
        local ctx = play.open('instance/Counter.java', { java = java, preview = true })

        assert.is_nil(mains.of(ctx)[1].blocked, java)
      end
    end)

    it('finds the main of a static nested class with its binary name', function()
      local ctx = play.open('nested/Outer.java', { java = '17' })

      assert.same({
        'main com.example.shelf.Outer 5',
        'main com.example.shelf.Outer$Tool 11',
      }, vim.tbl_map(shape, mains.of(ctx)))
    end)

    it('picks the main the cursor is in, else the last one above it, else the first', function()
      local ctx = play.open('nested/Outer.java', { java = '17' })
      local found = mains.of(ctx)

      assert.equal('com.example.shelf.Outer$Tool', mains.at(found, 13).class)
      assert.equal('com.example.shelf.Outer', mains.at(found, 7).class)
      assert.equal('com.example.shelf.Outer', mains.at(found, 0).class)
    end)
  end)

  describe('outside a build', function()
    local restore

    before_each(function()
      restore = support.stub(runtimes, {
        find = function()
          return { { path = '/jdk25', version = '25.0.1', major = 25, java = '/jdk25/bin/java' } }
        end,
      })
    end)

    after_each(function()
      restore()
    end)

    it('puts the lens on the main of a compact source file', function()
      local ctx = play.open('compact/Hello.java')
      local found = mains.of(ctx)

      assert.same({ 'main Hello 6 modern' }, vim.tbl_map(shape, found))
      assert.is_true(found[1].compact)
    end)

    it('blocks a compact file when no installed JDK can run it', function()
      restore()
      restore = support.stub(runtimes, {
        find = function()
          return { { path = '/jdk17', version = '17.0.1', major = 17, java = '/jdk17/bin/java' } }
        end,
      })

      assert.is_true(mains.of(play.open('compact/Hello.java'))[1].blocked)
    end)

    it('runs a classic main with any JDK', function()
      local ctx = play.open('classic/Inventory.java')

      assert.same({ 'main com.example.shelf.Inventory 7' }, vim.tbl_map(shape, mains.of(ctx)))
    end)

    it('shows only the class the source launcher starts', function()
      local ctx = play.open('siblings/Extra.java')

      assert.same({ 'main com.example.shelf.Extra 5' }, vim.tbl_map(shape, mains.of(ctx)))
    end)
  end)
end)
