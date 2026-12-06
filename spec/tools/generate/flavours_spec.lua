local fixture = require('spec.support.fixture')
local templates = require('java-tools.tools.generate.templates')

describe('generate: tests in the JUnit of the project', function()
  local function render(kind, junit4)
    return table.concat(
      templates.render('test', {
        pkg = 'com.acme.shop',
        cls = 'OrderTest',
        subject = 'Order',
        subject_kind = kind,
        junit4 = junit4,
        boot_major = 2,
      }),
      '\n'
    ) .. '\n'
  end

  for _, kind in ipairs { 'controller', 'repository', 'plain' } do
    it('writes a ' .. kind .. ' test for JUnit 5', function()
      assert.equal(fixture.raw('generate/flavours/' .. kind .. '.junit5.expected'), render(kind, false))
    end)

    it('writes a ' .. kind .. ' test for JUnit 4, public and with SpringRunner for Spring slices', function()
      local text = render(kind, true)

      assert.equal(fixture.raw('generate/flavours/' .. kind .. '.junit4.expected'), text)
      assert.falsy(text:find('jupiter', 1, true))
    end)
  end
end)
