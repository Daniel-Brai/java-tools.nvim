local fixture = require('spec.support.fixture')
local jvms = require('java-tools.core.jvms')
local project = require('java-tools.core.project')
local stub = require('spec.support.stub')
local target = require('java-tools.tools.jvm.target')

describe('target JVM version', function()
  local restore, version_text

  before_each(function()
    version_text = nil
    local undo = {
      stub.stub(project, {
        root_of = function()
          return '/work/shop'
        end,
      }),
      stub.stub(jvms, {
        pick = function()
          return 4242
        end,
        jcmd = function()
          return 'jcmd'
        end,
        major = function()
          return 21
        end,
        run = function(cmd)
          if cmd[3] == 'VM.version' then
            return version_text
          end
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

  it('falls back to the project Java when VM.version fails', function()
    local t = assert(target.pick('JVM'))

    assert.equal(21, t.major)
    assert.is_nil(t.update)
  end)

  it('uses the Java of the JVM itself, not the project', function()
    version_text = fixture.text('jvm/vm-version-17.txt')
    assert.equal(17, target.pick('JVM').major)

    version_text = fixture.text('jvm/vm-version-25.txt')
    assert.equal(25, target.pick('JVM').major)
  end)

  it('reads the update of Java 8', function()
    version_text = fixture.text('jvm/vm-version-8.txt')
    local t = assert(target.pick('JVM'))

    assert.equal(8, t.major)
    assert.equal(262, t.update)
  end)
end)
