local fixture = require('spec.support.fixture')
local jvms = require('java-tools.core.jvms')

describe('jvm listing', function()
  local listing = fixture.text('jvm/jcmd-list.txt')

  it('has nothing to list for no output', function()
    assert.same({}, jvms.parse('', {}))
  end)

  it('leaves javac, jfr and jcmd out and keeps the source launcher', function()
    local list = jvms.parse(fixture.text('jvm/jcmd-list-tools.txt'), {})

    assert.same(
      { 4242, 6003 },
      vim.tbl_map(function(j)
        return j.pid
      end, list)
    )
  end)

  it('leaves jcmd itself out', function()
    local list = jvms.parse(listing, {})

    assert.same(
      { 4242, 5150 },
      vim.tbl_map(function(j)
        return j.pid
      end, list)
    )
  end)

  it('puts the JVMs of running apps first and names the app', function()
    local list = jvms.parse(listing, { { name = 'shop', family = { [5150] = true } } })

    assert.equal(5150, list[1].pid)
    assert.equal('shop', list[1].app)
    assert.is_truthy(list[1].label:find('(run: shop)', 1, true))
    assert.is_nil(list[2].app)
  end)
end)
