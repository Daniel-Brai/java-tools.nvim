local impl = require('java-tools.tools.imports.impl')

local function candidate(pkg)
  return { package = pkg, title = "Import 'X' (" .. pkg .. ')', action = {} }
end

describe('choosing an import', function()
  it('keeps every candidate when none or several come from the JDK', function()
    local found = { candidate('org.hibernate.mapping'), candidate('com.acme') }
    assert.equal(2, #impl.prefer_jdk(found))

    found = { candidate('java.sql'), candidate('java.util') }
    assert.equal(2, #impl.prefer_jdk(found))
  end)

  it('takes the one JDK class over library classes of the same name', function()
    local picked = impl.prefer_jdk { candidate('org.hibernate.mapping'), candidate('java.util') }

    assert.equal(1, #picked)
    assert.equal('java.util', picked[1].package)
  end)
end)
