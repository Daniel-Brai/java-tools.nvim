local junit = require('java-tools.tools.test.runner.junit')
local fixture = require('spec.support.fixture')

describe('test runner junit libraries', function()
  local dir

  local function lines(name)
    return fixture.lines('test/' .. name)
  end

  local function names(classpath)
    return vim.tbl_map(function(p)
      return vim.fs.basename(p)
    end, classpath)
  end

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')

    for _, jar in ipairs(lines('extension-jars.txt')) do
      vim.fn.writefile({}, vim.fs.joinpath(dir, jar))
    end
  end)

  after_each(function()
    vim.fn.delete(dir, 'rf')
  end)

  it('reads names and versions of both jar spellings', function()
    assert.same({ 'junit-platform-engine', '1.10.2' }, { junit.parse('/x/junit-platform-engine-1.10.2.jar') })
    assert.same({ 'junit-platform-engine', '1.14.4' }, { junit.parse('/x/junit-platform-engine_1.14.4.jar') })
    assert.is_nil(junit.parse('/x/s3stream/bin/main'))
  end)

  it('puts the extension JUnit on a project with an older Platform', function()
    local out = names(junit.align(lines('classpath-junit-old.txt'), dir))

    assert.same({
      'main',
      'test',
      '.cp',
      'mockito-junit-jupiter-5.10.0.jar',
      'opentest4j-1.3.0.jar',
      'junit-platform-engine_1.14.4.jar',
      'junit-platform-commons_1.14.4.jar',
      'junit-jupiter-api_5.14.4.jar',
      'junit-jupiter-engine_5.14.4.jar',
      'junit-jupiter-params_5.14.4.jar',
    }, out)
  end)

  it('leaves a project on the same Platform alone', function()
    local cp = lines('classpath-junit-new.txt')

    assert.same(cp, junit.align(cp, dir))
  end)

  it('leaves a project without JUnit 5 alone', function()
    local cp = { '/p/bin/main', '/m/junit-4.13.2.jar', '/m/hamcrest-core-1.3.jar' }

    assert.same(cp, junit.align(cp, dir))
  end)

  it('does nothing without the extension', function()
    local cp = lines('classpath-junit-old.txt')

    assert.same(cp, junit.align(cp, nil))
  end)
end)
