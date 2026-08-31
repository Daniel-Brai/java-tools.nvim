local fixture = require('spec.support.fixture')
local imports = require('java-tools.java.imports')

---Applies LSP text edits to lines, bottom first.
---@param lines string[]
---@param edits lsp.TextEdit[]
---@return string
local function apply(lines, edits)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.lsp.util.apply_text_edits(edits, buf, 'utf-16')
  local out = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  vim.api.nvim_buf_delete(buf, { force = true })

  return out
end

---Adds `names` to the fixture and compares with its `.expected` sibling, as text and as edits.
---@param case string
---@param names string[]
---@param opts? table
---@param expected_case? string The `.expected` file to compare with, when it is not the one of `case`.
local function check(case, names, opts, expected_case)
  local text = fixture.text('java/imports/' .. case .. '.java')
  local expected = fixture.text('java/imports/' .. (expected_case or case) .. '.expected')

  local lines = vim.split(text, '\n', { plain = true })

  assert.equal(expected, imports.add(text, names, opts))
  assert.equal(expected, apply(lines, imports.edits(lines, names, opts)))
end

describe('java.imports add', function()
  it('adds nothing for java.lang, the own package or what is imported', function()
    local text = fixture.text('java/imports/unchanged.java')
    local names = {
      'java.lang.String',
      'com.acme.shop.Money',
      'java.util.Optional',
      'org.acme.Test',
      'static org.acme.Util.helper',
    }

    assert.equal(text, imports.add(text, names))
    assert.same({}, imports.edits(vim.split(text, '\n', { plain = true }), names))
  end)

  it('treats a static import and a normal one of the same name as different', function()
    check('plain_and_static', { 'static org.acme.Util' })
  end)

  it('does not count a package of java.lang as java.lang', function()
    check('package_only', { 'java.lang.annotation.Retention', 'java.lang.reflect.Method' })
  end)

  it('writes a file with neither package nor imports', function()
    check('bare_class', { 'java.util.List' })
  end)

  it('puts the first imports between the package and the type, whatever blank lines were there', function()
    check('package_tight', { 'com.acme.Money' })
    check('package_spread', { 'com.acme.Money' })
  end)

  it('keeps a license comment on top of a file without a package', function()
    check('license', { 'java.util.List' })
  end)

  it('sets static imports apart, ahead of the others', function()
    check('only_static', { 'java.util.List', 'static org.junit.Assert.assertEquals' })
  end)

  it('rebuilds an import section that already has the layout', function()
    check('canonical', { 'com.acme.core.Money', 'java.util.Map', 'static org.junit.Assert.fail', 'java.util.List' })
    check('single_group', { 'com.acme.core.Money', 'java.util.Map' })
  end)

  it('keeps the layout of a file that has its own', function()
    check('flat', { 'java.util.Map' })
    check('mixed_flat', { 'java.util.Map' })
  end)

  it('starts a group for a kind the file has no group for', function()
    check('own_layout_new_group', { 'java.util.List' })
  end)

  it('keeps the blank line before the type when a group goes last', function()
    check('group_last', { 'com.acme.Money' })
  end)

  it('follows the import order it is given', function()
    local names = { 'java.util.List', 'org.acme.Y', 'static org.acme.Z.z' }

    check('package_only', names, { order = { '', 'java', '#' } }, 'package_only_order')
  end)

  it('puts what no entry of the order takes after the others', function()
    check('bare_class', { 'com.acme.Money', 'java.util.List' }, { order = { 'java' } }, 'bare_class_java_first')
  end)

  it('follows the import order of the project', function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. '/.idea/codeStyles', 'p')
    vim.fn.writefile(fixture.lines('format/idea-imports.xml'), root .. '/.idea/codeStyles/Project.xml')

    local names = { 'org.acme.Y', 'java.util.List', 'static org.acme.Z.z' }

    check('bare_class', names, { root = root }, 'bare_class_project_order')
  end)

  it('uses the order of jdtls without a project order', function()
    assert.same({ '#', 'java', 'javax', 'jakarta', 'org', 'com', '' }, imports.DEFAULT_ORDER)
  end)
end)

describe('java.imports header', function()
  it('writes nothing for no package and no imports', function()
    assert.same({}, imports.header(nil, {}))
    assert.same({}, imports.header('', { 'java.lang.String' }))
  end)

  it('writes the package and a blank line when there are no imports', function()
    assert.same({ 'package a.b;', '' }, imports.header('a.b', { 'a.b.C', 'java.lang.Object' }))
  end)

  it('writes the imports and a blank line when there is no package', function()
    assert.same({ 'import java.util.List;', '' }, imports.header(nil, { 'java.util.List' }))
  end)

  it('writes the package, the groups sorted and set apart, and a blank line', function()
    local lines = imports.header('a.b', {
      'org.springframework.stereotype.Service',
      'static org.junit.Assert.fail',
      'java.util.Map',
      'java.util.List',
      'java.util.List',
      'a.b.Same',
      'lombok.Data',
      'com.acme.Money',
    })

    assert.same({
      'package a.b;',
      '',
      'import static org.junit.Assert.fail;',
      '',
      'import java.util.List;',
      'import java.util.Map;',
      '',
      'import org.springframework.stereotype.Service;',
      '',
      'import com.acme.Money;',
      '',
      'import lombok.Data;',
      '',
    }, lines)
  end)
end)

describe('java.imports drop_unused', function()
  local DIR = 'java/imports/drop/'

  it('keeps an import the code still uses, and leaves the text alone when nothing goes', function()
    local text = fixture.text(DIR .. 'StaticImports.java')

    assert.equal(text, imports.drop_unused(text, { 'org.junit.Assert.assertTrue' }))
  end)

  it('drops only the unused one of several static imports', function()
    local out = imports.drop_unused(fixture.text(DIR .. 'StaticImports.java'), {
      'org.junit.Assert.assertEquals',
      'org.junit.Assert.assertTrue',
    })

    assert.is_nil(out:find('assertEquals', 1, true))
    assert.truthy(out:find('import static org.junit.Assert.assertTrue;', 1, true))
  end)

  it('closes the gap a dropped group leaves, so one blank line stays', function()
    local out = imports.drop_unused(fixture.raw(DIR .. 'FieldInjection.java'), {
      'org.springframework.beans.factory.annotation.Autowired',
    })

    assert.equal(fixture.raw(DIR .. 'FieldInjection.java.expected'), out)
  end)

  it('leaves no blank line on top when the only import goes', function()
    local out = imports.drop_unused(fixture.raw(DIR .. 'OnlyImport.java'), {
      'org.springframework.beans.factory.annotation.Autowired',
    })

    assert.equal(fixture.raw(DIR .. 'OnlyImport.java.expected'), out)
  end)
end)
