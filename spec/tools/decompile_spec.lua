local decompile = require('java-tools.tools.decompile')
local fixture = require('spec.support.fixture')

---A scratch buffer with a name and some lines.
---@param name string
---@param lines? string[]
---@return integer
local function buffer(name, lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines or {})

  return buf
end

describe('decompile: the class javap is asked about', function()
  it('is the qualified name of a class of a jar', function()
    local buf = buffer('jdt://contents/lib.jar/com.example/com/example/Greeter.class?=proj/lib.jar')

    assert.equals('com.example.com.example.Greeter', decompile.class_name(buf))
  end)

  it('is the package and file name of a source file', function()
    local buf = buffer('/tmp/project/Greeter.java', fixture.lines('decompile/Greeter.java'))

    assert.equals('com.example.hello.Greeter', decompile.class_name(buf))
  end)

  it('is nothing when the name would be read as a javap option', function()
    local agent = buffer('jdt://contents/lib.jar/-J-javaagent:/tmp/x.jar/Greeter.class?=proj/lib.jar')
    local flag = buffer('jdt://contents/lib.jar/com/-verbose/Greeter.class?=proj/lib.jar')
    local leading = buffer('jdt://contents/lib.jar/-Xshare:off.Greeter.class?=proj/lib.jar')

    assert.is_nil(decompile.class_name(agent))
    assert.is_nil(decompile.class_name(flag))
    assert.is_nil(decompile.class_name(leading))
  end)

  it('is nothing for a source file named like an option', function()
    local buf = buffer('/tmp/project/-J-javaagent:x.java', {})

    assert.is_nil(decompile.class_name(buf))
  end)
end)
