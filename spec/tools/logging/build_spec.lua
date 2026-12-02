local L = require('spec.support.logging')
local build = require('java-tools.tools.logging.build')
local fixture = require('spec.support.fixture')

---Lines of a Gradle fixture, as a buffer has them.
---@param text string
---@return string[]
local function buffer(text)
  local lines = vim.split(text, '\n', { plain = true })

  table.remove(lines)

  return lines
end

---A Gradle fixture after edits, with its final line break.
---@param text string
---@param edits java-tools.pom.Edit[]
---@return string
local function gradle_edited(text, edits)
  return L.edited((text:gsub('\n$', '')), edits) .. '\n'
end

describe('the Maven edits of the logging setup', function()
  local pom = fixture.raw('logging/build-maven/pom.xml')

  it('does not add a dependency that is there', function()
    local added = L.edited(pom, (build.maven_edits(pom, { add = { vim.deepcopy(build.DISRUPTOR) } })))
    local edits, skipped = build.maven_edits(added, { add = { vim.deepcopy(build.DISRUPTOR) } })

    assert.same({}, edits)
    assert.equal(1, #skipped)
    assert.truthy(skipped[1]:find('disruptor', 1, true))
  end)

  it('removes nothing that is not there', function()
    assert.same({}, (build.maven_edits(pom, { remove = { build.DISRUPTOR } })))
  end)

  it('adds the Disruptor, which no Boot release manages, with its version', function()
    local edits = build.maven_edits(pom, { add = { vim.deepcopy(build.DISRUPTOR) } })

    assert.equal(fixture.raw('logging/build-maven/pom.xml.disruptor.expected'), L.edited(pom, edits))
  end)

  it('removes the Disruptor again and leaves the pom as it was', function()
    local added = L.edited(pom, (build.maven_edits(pom, { add = { vim.deepcopy(build.DISRUPTOR) } })))

    assert.equal(pom, L.edited(added, (build.maven_edits(added, { remove = { build.DISRUPTOR } }))))
  end)

  it('swaps the starter: the log4j2 one in, the logging one out of every other starter', function()
    local ops = { add = { vim.deepcopy(build.LOG4J2_STARTER) }, swap_logging = true }
    local out = L.edited(pom, (build.maven_edits(pom, ops)))

    assert.equal(fixture.raw('logging/build-maven/pom.xml.log4j2.expected'), out)
    assert.equal(3, select(2, out:gsub('<artifactId>spring%-boot%-starter%-logging</artifactId>', '')))
  end)

  it('puts the exclusion in an exclusions block that exists', function()
    local out = L.edited(pom, (build.maven_edits(pom, { swap_logging = true })))

    assert.equal(1, select(2, out:gsub('<exclusions>%s*<exclusion>%s*<groupId>org.hibernate', '')))
    assert.equal(3, select(2, out:gsub('<exclusions>', '')))
  end)

  it('swaps the starter once', function()
    local ops = { add = { vim.deepcopy(build.LOG4J2_STARTER) }, swap_logging = true }
    local once = L.edited(pom, (build.maven_edits(pom, ops)))
    local edits, skipped = build.maven_edits(once, ops)

    assert.same({}, edits)
    assert.equal(1, #skipped)
  end)
end)

describe('the Gradle edits of the logging setup', function()
  for _, case in ipairs {
    { 'Groovy', 'logging/build-gradle/build.gradle', false },
    { 'Kotlin', 'logging/build-kotlin/build.gradle.kts', true },
  } do
    local name, path, kotlin = case[1], case[2], case[3]
    local script = fixture.raw(path)

    describe('of a ' .. name .. ' script', function()
      it('adds the Disruptor at runtime, with its version', function()
        local edits = build.gradle_edits(buffer(script), kotlin, { add = { vim.deepcopy(build.DISRUPTOR) } })

        assert.equal(fixture.raw(path .. '.disruptor.expected'), gradle_edited(script, edits))
      end)

      it('does not add it twice, and removes it to give the script back', function()
        local ops = { add = { vim.deepcopy(build.DISRUPTOR) } }
        local added = gradle_edited(script, (build.gradle_edits(buffer(script), kotlin, ops)))
        local edits, skipped = build.gradle_edits(buffer(added), kotlin, ops)

        assert.same({}, edits)
        assert.equal(1, #skipped)
        local removal = build.gradle_edits(buffer(added), kotlin, { remove = { build.DISRUPTOR } })

        assert.equal(script, gradle_edited(added, removal))
      end)

      it('swaps the starter with one exclusion for every configuration', function()
        local ops = { add = { vim.deepcopy(build.LOG4J2_STARTER) }, swap_logging = true }
        local out = gradle_edited(script, (build.gradle_edits(buffer(script), kotlin, ops)))

        assert.equal(fixture.raw(path .. '.log4j2.expected'), out)
        assert.same({}, (build.gradle_edits(buffer(out), kotlin, ops)))
      end)
    end)
  end
end)
