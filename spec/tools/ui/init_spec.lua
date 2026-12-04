local decor = require('java-tools.core.decor')
local ui = require('java-tools.tools.ui')

describe('the ui tool', function()
  before_each(function()
    decor.state = { lenses = true, inlay_hints = true, inline_hints = true }
  end)

  after_each(function()
    decor.state = { lenses = true, inlay_hints = true, inline_hints = true }
  end)

  it('has a key for each action that switches a kind, under the v group', function()
    local by = {}

    for _, key in ipairs(ui.keys) do
      by[key[2]] = key[1]
      assert.equal('v', key[1]:sub(1, 1))
      assert.is_truthy(ui.actions[key[2]])
    end

    assert.same({ toggle = 'vv', lenses = 'vl', hints = 'vh', inline = 'vi' }, by)
    assert.is_truthy(require('java-tools.core.commands.keys').GROUPS.v)
  end)

  it('toggles everything off, then on', function()
    ui.actions.toggle.impl({}, {})
    assert.same({ lenses = false, inlay_hints = false, inline_hints = false }, decor.state)

    ui.actions.toggle.impl({}, {})
    assert.same({ lenses = true, inlay_hints = true, inline_hints = true }, decor.state)
  end)

  it('switches everything with on and off', function()
    ui.actions.off.impl({}, {})
    assert.is_false(decor.is('lenses'))

    ui.actions.on.impl({}, {})
    assert.is_true(decor.is('lenses'))
  end)

  it('switches one kind, toggling or by argument', function()
    ui.actions.lenses.impl({}, {})
    assert.same({ lenses = false, inlay_hints = true, inline_hints = true }, decor.state)

    ui.actions.lenses.impl({ 'on' }, {})
    assert.is_true(decor.is('lenses'))

    ui.actions.hints.impl({ 'off' }, {})
    ui.actions.inline.impl({}, {})
    assert.same({ lenses = true, inlay_hints = false, inline_hints = false }, decor.state)
  end)
end)
