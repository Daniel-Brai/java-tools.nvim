-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local impl = require('java-tools.tools.format.impl')
local fixture = require('spec.support.fixture')

local P = 'org.eclipse.jdt.core.formatter.'

describe('format: .idea code styles', function()
  local xml = fixture.text('format/idea-style.xml')

  it('maps indentation, tabs, line length and blank lines', function()
    local s = impl.idea_to_eclipse(xml)
    assert.equal('2', s[P .. 'indentation.size'])
    assert.equal('2', s[P .. 'tabulation.size'])
    assert.equal('tab', s[P .. 'tabulation.char'])
    assert.equal('2', s[P .. 'continuation_indentation'])
    assert.equal('2', s[P .. 'blank_lines_before_method'])
  end)

  it('prefers the Java section over the general options', function()
    assert.equal('140', impl.idea_to_eclipse(xml)[P .. 'lineSplit'])
  end)

  it('recognizes .idea files and Eclipse profiles', function()
    assert.is_true(impl.is_idea(xml))
    local eclipse = impl.eclipse_xml('Mine', { [P .. 'lineSplit'] = '120' })
    assert.is_false(impl.is_idea(eclipse))
    assert.equal('Mine', impl.first_profile(eclipse))
    assert.truthy(eclipse:find('<setting id="' .. P .. 'lineSplit" value="120"/>', 1, true))
  end)
end)

describe('format: projects with a .idea folder', function()
  local idea = require('java-tools.tools.format.idea')

  local function project(files)
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')

    for name, text in pairs(files) do
      vim.fn.mkdir(vim.fs.dirname(root .. '/' .. name), 'p')
      vim.fn.writefile(vim.split(text, '\n'), root .. '/' .. name)
    end

    return root
  end

  it('leaves a project without .idea to Eclipse defaults and the default import order', function()
    local root = project { ['pom.xml'] = '<project/>' }
    assert.is_nil(impl.style_for(root))
    assert.is_nil(impl.imports_for(root))
  end)

  it('formats a .idea project in the built-in default style when it has no style file', function()
    local root = project { ['.idea/misc.xml'] = '<project/>' }
    local url = assert(impl.style_for(root))
    local xml = table.concat(vim.fn.readfile(vim.uri_to_fname(url)), '\n')

    assert.truthy(xml:find('<setting id="' .. P .. 'lineSplit" value="120"/>', 1, true))
    assert.truthy(xml:find('<setting id="' .. P .. 'continuation_indentation" value="2"/>', 1, true))
    assert.same({ order = { '', 'javax', 'java', '#' }, star = 5, static_star = 3 }, impl.imports_for(root))
  end)

  it('puts a project style file on top of the built-in default, imports included', function()
    local root = project {
      ['.idea/codeStyles/Project.xml'] = fixture.text('format/idea-imports.xml'),
    }
    local url = assert(impl.style_for(root))
    local xml = table.concat(vim.fn.readfile(vim.uri_to_fname(url)), '\n')

    assert.truthy(xml:find('<setting id="' .. P .. 'indentation.size" value="2"/>', 1, true))
    assert.truthy(xml:find('<setting id="' .. P .. 'lineSplit" value="120"/>', 1, true))
    local style = table.concat(vim.fn.readfile(root .. '/.idea/codeStyles/Project.xml'), '\n')

    assert.same({ order = { '#', 'java', '' }, star = 999, static_star = 3 }, idea.imports(style))
  end)
end)
