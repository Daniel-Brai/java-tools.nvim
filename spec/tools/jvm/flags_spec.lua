local flags = require('java-tools.tools.jvm.flags')

local function options(findings)
  return vim.tbl_map(function(f)
    return f.option
  end, findings)
end

describe('stale flag lint', function()
  it('finds nothing in current options', function()
    assert.same({}, flags.lint('-Xmx512m -XX:+UseG1GC -Dfoo=bar', 21))
    assert.same({}, flags.lint(nil, 21))
    assert.same({}, flags.lint('', 8))
  end)

  it('keeps a flag quiet on the Java versions before it broke', function()
    assert.same({}, flags.lint('-XX:+UseConcMarkSweepGC', 11))
    assert.same({}, flags.lint('-XX:+PrintGCDetails -Xloggc:gc.log', 8))
    assert.same({}, flags.lint('-XX:MaxPermSize=256m', 7))
    assert.same({}, flags.lint('-XX:+ZGenerational', 23))
  end)

  it('does not mix PermSize with MaxPermSize or other flags', function()
    assert.same({ '-XX:PermSize=64m' }, options(flags.lint('-XX:PermSize=64m -XX:MaxMetaspaceSize=128m', 17)))
  end)

  it('calls CMS an error from Java 14, where the JVM will not start', function()
    local found = flags.lint('-XX:+UseConcMarkSweepGC', 17)

    assert.equal(1, #found)
    assert.equal('error', found[1].level)
    assert.is_truthy(found[1].message:find("won't start", 1, true))
    assert.equal('-XX:+UseG1GC', found[1].replace)
  end)

  it('warns about the old GC log flags from Java 9', function()
    local found = flags.lint('-XX:+PrintGCDetails -XX:+PrintGCTimeStamps -XX:+PrintGCDateStamps -Xloggc:/tmp/gc.log', 9)

    assert.equal(4, #found)
    assert.equal('warn', found[1].level)
    assert.equal('-Xlog:gc*:file=/tmp/gc.log', found[4].replace)
  end)

  it('says the permanent generation sizes do nothing and has no replacement', function()
    local found = flags.lint('-XX:MaxPermSize=256m -XX:PermSize=128m', 8)

    assert.same({ '-XX:MaxPermSize=256m', '-XX:PermSize=128m' }, options(found))
    assert.is_nil(found[1].replace)
  end)

  it('finds ZGenerational on and off from Java 24', function()
    assert.same(
      { '-XX:+ZGenerational', '-XX:-ZGenerational' },
      options(flags.lint('-XX:+ZGenerational -XX:-ZGenerational', 24))
    )
  end)

  it('reads quoted options', function()
    assert.same({ '-XX:+UseConcMarkSweepGC' }, options(flags.lint('-Dname="a b" -XX:+UseConcMarkSweepGC', 17)))
  end)
end)

describe('stale flag fix', function()
  it('leaves options without findings as they are', function()
    assert.equal('-Xmx512m -XX:+UseG1GC', flags.fix('-Xmx512m -XX:+UseG1GC', {}, false))
  end)

  it('replaces a flag and keeps the rest in place', function()
    local opts = '-Xmx512m -XX:+UseConcMarkSweepGC -Dfoo=bar'

    assert.equal('-Xmx512m -XX:+UseG1GC -Dfoo=bar', flags.fix(opts, flags.lint(opts, 17), false))
  end)

  it('removes flags without a replacement even when replacing', function()
    local opts = '-XX:MaxPermSize=256m -Xmx1g'

    assert.equal('-Xmx1g', flags.fix(opts, flags.lint(opts, 17), false))
  end)

  it('removes every found flag when asked to remove', function()
    local opts = '-XX:+UseConcMarkSweepGC -XX:+PrintGCDetails -Xmx1g'

    assert.equal('-Xmx1g', flags.fix(opts, flags.lint(opts, 17), true))
  end)

  it('writes one -Xlog for the whole family of old GC flags', function()
    local opts = '-XX:+PrintGCDetails -XX:+PrintGCDateStamps -XX:+PrintGCTimeStamps'

    assert.equal('-Xlog:gc*', flags.fix(opts, flags.lint(opts, 17), false))
  end)

  it('keeps the log file of -Xloggc and drops the bare -Xlog beside it', function()
    local opts = '-XX:+PrintGCDetails -Xloggc:/tmp/gc.log'

    assert.equal('-Xlog:gc*:file=/tmp/gc.log', flags.fix(opts, flags.lint(opts, 17), false))
  end)

  it('quotes an option with a space when it joins them again', function()
    local opts = '-Dname="a b" -XX:MaxPermSize=1m'

    assert.equal('"-Dname=a b"', flags.fix(opts, flags.lint(opts, 17), false))
  end)
end)
