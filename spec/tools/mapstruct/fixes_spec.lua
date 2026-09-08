local fixture = require('spec.support.fixture')
local provider = require('java-tools.tools.mapstruct.provider')
local support = require('spec.support.mapstruct')

local actions, diagnostics, messages = support.actions, support.diagnostics, support.messages
local apply, open, project = support.apply, support.open, support.project
local titled, with_mapper = support.titled, support.with_mapper

---The text a fix of a mapper case has to give, the `.expected` file beside the mapper.
---@param case string
---@return string
local function expected(case)
  return fixture.text('mapstruct/mappers/' .. case .. '/PersonMapper.java.expected')
end

describe('mapstruct quick fixes', function()
  it('adds an ignore mapping above the method, with the import', function()
    local root = with_mapper('import-only')

    local fix = titled(actions(root, 'PersonMapper.java'), 'Ignore target property `fullName`')

    assert.equal(expected('import-only'), apply(root, 'PersonMapper.java', fix))
  end)

  it('ignores every unmapped property at once, and the result has nothing left to report', function()
    local root = with_mapper('unmapped-from-address')
    local fix = titled(actions(root, 'PersonMapper.java'), 'Ignore all 3')
    local text = apply(root, 'PersonMapper.java', fix)

    assert.equal(expected('unmapped-from-address'), text)

    vim.fn.writefile(vim.split(text, '\n'), root .. '/src/main/java/com/shop/PersonMapper.java')
    assert.same({}, diagnostics(root, 'PersonMapper.java'))
  end)

  it('offers source properties of a compatible type, closest names first', function()
    local root = with_mapper('unmapped-full-name')
    local fix = titled(actions(root, 'PersonMapper.java'), 'Map target property `fullName`')
    local picks = fix.command.arguments[3]

    assert.equal('java-tools.mapstruct.map', fix.command.command)
    assert.equal('name : String', picks[1].label)
    assert.is_nil(vim.iter(picks):find(function(c)
      return c.label:find('address', 1, true)
    end))

    local path = root .. '/src/main/java/com/shop/PersonMapper.java'
    local buf = vim.fn.bufnr(path)
    vim.lsp.util.apply_text_edits(picks[1].edits, buf, 'utf-16')
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')

    assert.equal(expected('unmapped-full-name'), text)
  end)

  it('corrects a misspelled property to the closest one', function()
    local root = with_mapper('misspelled-nested-source')

    local fix = titled(actions(root, 'PersonMapper.java'), 'Change to `street`')

    assert.equal(expected('misspelled-nested-source'), apply(root, 'PersonMapper.java', fix))
  end)

  it('qualifies a source with the parameter that has the property', function()
    local root = with_mapper('unqualified-source')

    local fix = titled(actions(root, 'PersonMapper.java'), 'Change to `home.street`')

    assert.equal(expected('unqualified-source'), apply(root, 'PersonMapper.java', fix))
  end)
end)

describe('mapstruct completion, definition and hover', function()
  local function labels(items)
    return vim.tbl_map(function(i)
      return i.label
    end, items or {})
  end

  it('completes the target properties with their types', function()
    local root = with_mapper('completion')
    local items = provider.completion(open(root, 'PersonMapper.java', 7, 23))

    assert.same({ 'id', 'fullName', 'name' }, labels(items))
    assert.equal('Long', items[1].detail)
  end)

  it('completes nested source properties after a dot', function()
    local root = with_mapper('completion')
    local items = provider.completion(open(root, 'PersonMapper.java', 7, 44))

    assert.same({ 'street' }, labels(items))
  end)

  it('lists nested paths from the start of a source', function()
    local root = with_mapper('empty-source')
    local items = labels(provider.completion(open(root, 'PersonMapper.java', 7, 40)))

    assert.truthy(vim.tbl_contains(items, 'address.street'))
    assert.truthy(vim.tbl_contains(items, 'name'))
  end)

  it('offers nothing outside @Mapping strings', function()
    local root = with_mapper('completion')

    assert.is_nil(provider.completion(open(root, 'PersonMapper.java', 8, 8)))
  end)

  it('jumps from a source path segment to the field', function()
    local root = with_mapper('definition')
    local at = provider.definition(open(root, 'PersonMapper.java', 7, 50))

    assert.equal(1, #at)
    assert.truthy(at[1].uri:find('Address.java', 1, true))
    assert.equal(3, at[1].range.start.line)
  end)

  it('shows how every target property gets its value on hover', function()
    local root = with_mapper('ignored-full-name')
    local md = provider.hover(open(root, 'PersonMapper.java', 8, 15))

    assert.truthy(md:find('| `id` | `Long` | by name from `person.id` |', 1, true))
    assert.truthy(md:find('| `fullName` | `String` | ignored |', 1, true))
    assert.is_nil(provider.hover(open(root, 'PersonMapper.java', 5, 2)))
  end)
end)

describe('mapstruct properties of Lombok types', function()
  it('counts generated accessors and builders as properties', function()
    local root = project(fixture.dir('mapstruct/lombok'))

    assert.same({ 'Unmapped target property: "note".' }, messages(diagnostics(root, 'ProductMapper.java')))
  end)
end)
