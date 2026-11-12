local features = require('java-tools.tools.run.source.features')
local fixture = require('spec.support.fixture')
local versions = require('java-tools.tools.run.source.versions')

---What a fixture file needs.
local function read(case, name)
  local dir = fixture.project('run/source/' .. case)
  local f = assert(features.read(dir .. '/' .. name .. '.java'))

  return f, dir
end

describe('what a source file needs', function()
  it('cannot read a missing file', function()
    local f, err = features.read('/nowhere/Gone.java')

    assert.is_nil(f)
    assert.equal('Cannot read /nowhere/Gone.java', err)
  end)

  it('finds no main in a class without one', function()
    local f = read('no-main', 'Helper')

    assert.is_nil(f.main)
    assert.is_false(f.compact)
  end)

  it('reads a classic main', function()
    local f = read('classic', 'Plain')

    assert.equal('classic', f.main)
    assert.equal('Plain', f.class)
    assert.is_false(f.compact)
    assert.same({}, versions.used(f))
  end)

  it('reads a compact file with methods and fields outside a class', function()
    local f = read('compact', 'Hello')

    assert.is_true(f.compact)
    assert.equal('modern', f.main)
    assert.is_true(f.io)
    assert.same({ 'modern', 'io' }, versions.used(f))
  end)

  it('reads a field outside a class as a compact file', function()
    local f = read('compact-system', 'Main')

    assert.is_true(f.compact)
    assert.is_false(f.io)
  end)

  it('reads an instance main', function()
    local f = read('instance', 'Inst')

    assert.is_false(f.compact)
    assert.equal('modern', f.main)
    assert.same({ 'modern' }, versions.used(f))
  end)

  it('reads module imports', function()
    local f = read('modules', 'Mod')

    assert.is_true(f.modules)
    assert.equal('classic', f.main)
    assert.same({ 'modules' }, versions.used(f))
  end)

  it('collects the sibling files it uses, through other files too, and no others', function()
    local f, dir = read('multi', 'Main')

    assert.same({ dir .. '/Greeter.java', dir .. '/Punctuation.java' }, f.siblings)
  end)

  it('counts only type names that match a file', function()
    local f = read('classic', 'Plain')

    assert.same({}, f.siblings)
  end)

  it('takes the siblings of a compact file', function()
    local f, dir = read('compact-siblings', 'Main')

    assert.same({ dir .. '/Greeter.java' }, f.siblings)
  end)
end)

describe('what each Java version can run', function()
  local modern, modules, io = { 'modern' }, { 'modules' }, { 'io' }

  it('runs compact files as a preview from Java 21 to 24 and for real from 25', function()
    assert.same({ false, false }, { versions.fits(modern, 17) })
    assert.same({ true, true }, { versions.fits(modern, 21) })
    assert.same({ true, true }, { versions.fits(modern, 24) })
    assert.same({ true, false }, { versions.fits(modern, 25) })
    assert.same({ true, false }, { versions.fits(modern, 27) })
  end)

  it('runs module imports as a preview on 23 and 24 only, and for real from 25', function()
    assert.same({ false, false }, { versions.fits(modules, 22) })
    assert.same({ true, true }, { versions.fits(modules, 23) })
    assert.same({ true, false }, { versions.fits(modules, 25) })
  end)

  it('has IO.println from Java 25 only', function()
    assert.same({ false, false }, { versions.fits(io, 24) })
    assert.same({ true, false }, { versions.fits(io, 25) })
  end)

  it('needs a preview as soon as one feature is one', function()
    assert.same({ true, true }, { versions.fits({ 'modern', 'modules' }, 24) })
    assert.same({ false, false }, { versions.fits({ 'modern', 'modules' }, 21) })
    assert.same({ true, false }, { versions.fits({}, 8) })
  end)

  it('compiles the sibling files itself from Java 22', function()
    local f = { siblings = { 'Other.java' }, first = true }

    assert.is_false(versions.launches(f, 10))
    assert.is_false(versions.launches(f, 21))
    assert.is_true(versions.launches(f, 22))
    assert.is_true(versions.launches({ siblings = {}, first = true }, 11))
  end)

  it('compiles when an older launcher would pick another class than the main one', function()
    local f = { siblings = {}, first = false }

    assert.is_false(versions.launches(f, 21))
    assert.is_true(versions.launches(f, 22))
  end)
end)
