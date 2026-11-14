local lens = require('java-tools.tools.run.play.lens')
local play = require('spec.support.play')
local support = require('spec.support.stub')

describe('the Run and Debug lenses', function()
  it('shows nothing for a class without a main', function()
    local ctx = play.open('none/Helper.java', { java = '21' })

    assert.same({}, lens.code_lens(ctx))
  end)

  it("shows nothing over a main the project's Java cannot run", function()
    local ctx = play.open('instance/Counter.java', { java = '17' })

    assert.same({}, lens.code_lens(ctx))
  end)

  it('puts Run and Debug over a classic main, lined up with the code', function()
    local ctx = play.open('classic/Inventory.java', { java = '17' })
    local found = lens.code_lens(ctx)

    assert.same(
      { '▶ Run', 'Debug' },
      vim.tbl_map(function(l)
        return l.command.title
      end, found)
    )
    assert.same(
      { lens.RUN, lens.DEBUG },
      vim.tbl_map(function(l)
        return l.command.command
      end, found)
    )
    assert.same(
      { 6, 6 },
      vim.tbl_map(function(l)
        return l.range.start.line
      end, found)
    )
    -- Debug is a column after Run, which keeps Neovim's unstable sort from swapping them.
    assert.same(
      { 4, 5 },
      vim.tbl_map(function(l)
        return l.range.start.character
      end, found)
    )
  end)

  it('hands the same target to Run and Debug', function()
    local ctx, root = play.open('classic/Inventory.java', { java = '17' })
    local found = lens.code_lens(ctx)
    local target = found[1].command.arguments[1]

    assert.same(target, found[2].command.arguments[1])
    assert.same({
      root = root,
      path = ctx.path,
      name = 'Inventory',
      class = 'com.example.shelf.Inventory',
      kind = 'main',
      compact = false,
    }, target)
  end)

  it('puts the lens of a Spring Boot application on its class line', function()
    local found = lens.code_lens(play.open('boot/ShelfApplication.java', { java = '21' }))

    assert.same(
      { 6, 6 },
      vim.tbl_map(function(l)
        return l.range.start.line
      end, found)
    )
    assert.equal('boot', found[1].command.arguments[1].kind)
    assert.equal(0, found[1].range.start.character)
  end)

  it('puts the lens of a compact source file on its main', function()
    local found = lens.code_lens(play.open('compact/Hello.java'))

    assert.equal(5, found[1].range.start.line)
    assert.is_true(found[1].command.arguments[1].compact)
  end)

  it('gives a lens to every main of a file', function()
    local found = lens.code_lens(play.open('nested/Outer.java', { java = '17' }))

    assert.same(
      { 4, 4, 10, 10 },
      vim.tbl_map(function(l)
        return l.range.start.line
      end, found)
    )
  end)

  describe('when it is clicked', function()
    local started, restore

    before_each(function()
      started = {}
      restore = support.stub(require('java-tools.tools.run.play'), {
        start = function(t, opts)
          started[#started + 1] = { t, opts.debug }
        end,
      })
    end)

    after_each(function()
      restore()
    end)

    it('runs the target, or debugs it', function()
      lens.command(false) { { name = 'A' } }
      lens.command(true) { { name = 'B' } }

      assert.same({ { { name = 'A' }, false }, { { name = 'B' }, true } }, started)
    end)

    it('ignores arguments that are not a target', function()
      lens.command(false) {}
      lens.command(true) { 'nonsense' }

      assert.same({}, started)
    end)
  end)
end)
