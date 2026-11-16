local command = require('java-tools.tools.run.source.command')
local fixture = require('spec.support.fixture')
local runtimes = require('java-tools.core.runtimes')
local source = require('java-tools.tools.run.source')
local support = require('spec.support.stub')

local homes = vim.fn.tempname()

---A JDK that is not installed, in a folder that exists so paths resolve.
local function jdk(major)
  local home = vim.fs.joinpath(homes, tostring(major))
  vim.fn.mkdir(home, 'p')
  home = vim.uv.fs_realpath(home) --[[@as string]]

  return { path = home, version = major .. '.0.1', major = major, java = home .. '/bin/java' }
end

---Runs `fn` with these JDKs installed and `java` starting `default`.
local function with_jdks(majors, default, fn)
  local list = {}

  for _, m in ipairs(majors) do
    table.insert(list, jdk(m))
  end

  table.sort(list, function(a, b)
    return a.major > b.major
  end)

  local restore = support.stub(runtimes, {
    find = function()
      return list
    end,
  })
  local restore_default = support.stub(source, {
    default_jdk = function()
      return default and jdk(default)
    end,
  })

  local ok, err = pcall(fn)
  restore()
  restore_default()
  assert(ok, err)
end

---A run configuration for a fixture file, copied to a temp folder.
local function config(case, name, extra)
  local dir = fixture.project('run/source/' .. case)

  return vim.tbl_extend('force', { name = name, type = 'source', main = dir .. '/' .. name .. '.java' }, extra or {})
end

---The plan of a fixture file with the JDKs installed, or its reason.
local function plan_of(case, name, majors, default, extra)
  local plan, err

  with_jdks(majors, default, function()
    plan, err = source.plan(config(case, name, extra))
  end)

  return plan, err
end

describe('running a source file that cannot run', function()
  it('names the Java a compact file needs and why', function()
    local plan, err = plan_of('compact', 'Hello', { 11, 17 }, 17)

    assert.is_nil(plan)
    assert.equal(
      'Hello.java uses compact source files and instance main methods and IO.println, which Java 25 imports'
        .. ' and needs Java 25 or newer. The newest JDK found is Java 17.',
      err
    )
  end)

  it('offers the preview versions when a feature has them', function()
    local _, err = plan_of('compact-system', 'Main', { 17 }, 17)

    assert.equal(
      'Main.java uses compact source files and instance main methods and needs Java 21 to 24 with'
        .. ' --enable-preview, or Java 25 or newer. The newest JDK found is Java 17.',
      err
    )
  end)

  it('has no preview of module imports on Java 21', function()
    local _, err = plan_of('modules', 'Mod', { 21 }, 21)

    assert.equal(
      'Mod.java uses module imports (import module) and needs Java 23 to 24 with --enable-preview,'
        .. ' or Java 25 or newer. The newest JDK found is Java 21.',
      err
    )
  end)

  it('says so when there is no JDK at all', function()
    local _, err = plan_of('classic', 'Plain', {}, nil)

    assert.equal('No JDK found. Install one, or set JAVA_HOME.', err)
  end)

  it('has no plan for a file without a main', function()
    local plan, err = plan_of('no-main', 'Helper', { 25 }, 25)

    assert.is_nil(plan)
    assert.equal('Helper.java has no main method. Add `void main()` or `public static void main(String[] args)`.', err)
  end)

  it('explains a run configuration whose JDK is too old', function()
    local plan, err
    local old = jdk(17).path

    with_jdks({ 17, 25 }, 25, function()
      plan, err = source.plan(config('compact', 'Hello', { jdk = old }))
    end)

    assert.is_nil(plan)
    assert.is_truthy(err:find('needs Java 25 or newer. The JDK of this run configuration is Java 17.', 1, true))
  end)

  it('names a run configuration JDK that is not installed', function()
    local _, err = plan_of('classic', 'Plain', { 25 }, 25, { jdk = '/nowhere/jdk' })

    assert.equal('No JDK found at /nowhere/jdk', err)
  end)

  it('cannot read a file that is gone', function()
    local plan, err = source.plan { name = 'Gone', type = 'source', main = '/nowhere/Gone.java' }

    assert.is_nil(plan)
    assert.equal('Cannot read /nowhere/Gone.java', err)
  end)
end)

describe('choosing the JDK of a source file', function()
  ---The plan and its commands.
  local function built(case, name, majors, default, extra)
    local cfg = config(case, name, extra)
    local plan, err

    with_jdks(majors, default, function()
      plan, err = source.plan(cfg)
    end)

    assert.is_nil(err)

    return plan, command.build(plan, cfg), cfg
  end

  it('runs a compact file on the default Java 25 with no flag', function()
    local plan, cmd, cfg = built('compact', 'Hello', { 21, 25 }, 25)

    assert.equal(25, plan.jdk.major)
    assert.is_false(plan.preview)
    assert.same({ plan.jdk.java, cfg.main }, cmd.run)
    assert.is_nil(cmd.compile)
  end)

  it('prefers a JDK without preview over the default that needs it', function()
    local plan = built('compact-system', 'Main', { 21, 26 }, 21)

    assert.equal(26, plan.jdk.major)
    assert.is_false(plan.preview)
  end)

  it('runs a compact file on Java 21 with the preview flags', function()
    local plan, cmd, cfg = built('compact-system', 'Main', { 17, 21 }, 21)

    assert.is_true(plan.preview)
    assert.same({ plan.jdk.java, '--enable-preview', '--source', '21', cfg.main }, cmd.run)
  end)

  it('uses the preview of the Java that has it, as an instance main on 21', function()
    local plan, cmd, cfg = built('instance', 'Inst', { 21 }, nil)

    assert.same({ plan.jdk.java, '--enable-preview', '--source', '21', cfg.main }, cmd.run)
  end)

  it('runs module imports as a preview on Java 24', function()
    local plan, cmd, cfg = built('modules', 'Mod', { 21, 24 }, 21)

    assert.equal(24, plan.jdk.major)
    assert.same({ plan.jdk.java, '--enable-preview', '--source', '24', cfg.main }, cmd.run)
  end)

  it('runs a classic file on the default JDK, else the lowest', function()
    assert.equal(21, (built('classic', 'Plain', { 11, 17, 21, 25 }, 21)).jdk.major)
    assert.equal(11, (built('classic', 'Plain', { 11, 17, 21, 25 }, nil)).jdk.major)
  end)

  it('lets the run configuration pick the JDK', function()
    local old = jdk(17).path
    local plan = built('classic', 'Plain', { 17, 25 }, 25, { jdk = old })

    assert.equal(17, plan.jdk.major)
  end)

  it('hands program arguments and VM options to the program', function()
    local extra = { vm_options = '-Xmx64m -Dx="a b"', args = 'one "two words"' }
    local plan, cmd, cfg = built('classic', 'Plain', { 25 }, 25, extra)

    assert.same({ plan.jdk.java, '-Xmx64m', '-Dx=a b', cfg.main, 'one', 'two words' }, cmd.run)
  end)

  it('lets the Java 22 launcher compile the sibling files itself', function()
    local _, cmd = built('multi', 'Main', { 22, 25 }, 25)

    assert.is_nil(cmd.compile)
  end)

  it('compiles the sibling files with javac on Java 17', function()
    local plan, cmd, cfg = built('multi', 'Main', { 17 }, 17)
    local dir = vim.fs.dirname(cfg.main)
    local out = command.out_dir(cfg.main)

    assert.is_false(plan.launch)
    assert.is_truthy(vim.startswith(out, vim.fn.stdpath('cache') .. '/java-tools/run/'))
    assert.same({
      plan.jdk.path .. '/bin/javac',
      '-proc:none',
      '-d',
      out,
      cfg.main,
      dir .. '/Greeter.java',
      dir .. '/Punctuation.java',
    }, cmd.compile)
    assert.same({ plan.jdk.java, '-cp', out, 'Main' }, cmd.run)
  end)

  it('compiles a compact file and its siblings on Java 21 with the preview flags', function()
    local plan, cmd, cfg = built('compact-siblings', 'Main', { 21 }, 21)
    local out = command.out_dir(cfg.main)

    assert.same({
      plan.jdk.path .. '/bin/javac',
      '-proc:none',
      '--enable-preview',
      '--release',
      '21',
      '-d',
      out,
      cfg.main,
      vim.fs.dirname(cfg.main) .. '/Greeter.java',
    }, cmd.compile)
    assert.same({ plan.jdk.java, '--enable-preview', '-cp', out, 'Main' }, cmd.run)
  end)

  it('compiles for the debugger with -g, even where the source launcher would run it', function()
    local cfg = config('compact', 'Hello', { vm_options = '-Xmx64m', args = 'a b' })
    local plan

    with_jdks({ 25 }, 25, function()
      plan = source.plan(cfg)
    end)

    local cmd = command.build(plan, cfg, true)
    local out = command.out_dir(cfg.main)

    assert.is_true(plan.launch)
    assert.same({ plan.jdk.path .. '/bin/javac', '-proc:none', '-g', '-d', out, cfg.main }, cmd.compile)
    assert.same({ plan.jdk.java, '-Xmx64m', '-cp', out, 'Hello', 'a', 'b' }, cmd.run)
    assert.same({ '-Xmx64m' }, cmd.vm)
    assert.same({ 'a', 'b' }, cmd.args)
    assert.equal('Hello', cmd.class)
    assert.equal(out, cmd.out)
  end)

  it('compiles for the debugger with the preview flags of a Java that needs them', function()
    local cfg = config('compact-system', 'Main')
    local plan

    with_jdks({ 21 }, 21, function()
      plan = source.plan(cfg)
    end)

    local cmd = command.build(plan, cfg, true)

    assert.same({
      plan.jdk.path .. '/bin/javac',
      '-proc:none',
      '--enable-preview',
      '-g',
      '--release',
      '21',
      '-d',
      command.out_dir(cfg.main),
      cfg.main,
    }, cmd.compile)
    assert.same({ '--enable-preview' }, cmd.vm)
  end)

  it('compiles even a single file on Java 8, which has no source launcher', function()
    local plan, cmd, cfg = built('classic', 'Plain', { 8 }, 8)

    assert.same({
      plan.jdk.path .. '/bin/javac',
      '-proc:none',
      '-d',
      command.out_dir(cfg.main),
      cfg.main,
    }, cmd.compile)
  end)
end)
