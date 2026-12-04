local form = require('java-tools.tools.spring.initializr.form')
local runtimes = require('java-tools.core.runtimes')
local support = require('spec.support.stub')

describe('Initializr Java default', function()
  local restore

  ---@param majors integer[] Installed JDKs.
  local function installed(majors)
    restore = support.stub(runtimes, {
      jdk = function(major)
        return vim.list_contains(majors, major) and { major = major } or nil
      end,
    })
  end

  local META = { javaVersion = { default = '17', values = { { id = '17' }, { id = '21' }, { id = '25' } } } }

  after_each(function()
    restore()
  end)

  it('has none when no offered version is installed', function()
    installed { 11 }
    assert.is_nil(form.java_default(META))
  end)

  it('picks the newest offered version installed, even with a newer JDK Initializr does not offer', function()
    installed { 21, 25, 26, 27, 28 }
    assert.equal('25', form.java_default(META))
  end)

  it('picks an older offered version when that is the only one installed', function()
    installed { 17 }
    assert.equal('17', form.java_default(META))
  end)
end)
