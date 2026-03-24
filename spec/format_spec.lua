-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local impl = require('java-tools.tools.format.impl')

local P = 'org.eclipse.jdt.core.formatter.'

describe('format: IntelliJ code styles', function()
  local xml = [[
<component name="ProjectCodeStyleConfiguration">
  <code_scheme name="Project" version="173">
    <option name="RIGHT_MARGIN" value="100" />
    <codeStyleSettings language="JAVA">
      <option name="BLANK_LINES_AROUND_METHOD" value="2" />
      <option name="RIGHT_MARGIN" value="140" />
      <indentOptions>
        <option name="INDENT_SIZE" value="2" />
        <option name="CONTINUATION_INDENT_SIZE" value="4" />
        <option name="USE_TAB_CHARACTER" value="true" />
      </indentOptions>
    </codeStyleSettings>
  </code_scheme>
</component>]]

  it('maps indentation, tabs, line length and blank lines', function()
    local s = impl.intellij_to_eclipse(xml)
    assert.equal('2', s[P .. 'indentation.size'])
    assert.equal('2', s[P .. 'tabulation.size'])
    assert.equal('tab', s[P .. 'tabulation.char'])
    assert.equal('2', s[P .. 'continuation_indentation'])
    assert.equal('2', s[P .. 'blank_lines_before_method'])
  end)

  it('prefers the Java section over the general options', function()
    assert.equal('140', impl.intellij_to_eclipse(xml)[P .. 'lineSplit'])
  end)

  it('recognizes IntelliJ files and Eclipse profiles', function()
    assert.is_true(impl.is_intellij(xml))
    local eclipse = impl.eclipse_xml('Mine', { [P .. 'lineSplit'] = '120' })
    assert.is_false(impl.is_intellij(eclipse))
    assert.equal('Mine', impl.first_profile(eclipse))
    assert.truthy(eclipse:find('<setting id="' .. P .. 'lineSplit" value="120"/>', 1, true))
  end)
end)
