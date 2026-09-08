-- Compiles real mappers with MapStruct's processor and holds the tool's answers up against it.
local fixture = require('spec.support.fixture')
local support = require('spec.support.mapstruct')

local DOMAIN = fixture.dir('mapstruct/compile/domain')

local FIXABLE = 'mapstruct/compile/mappers/fixable/PersonMapper.java'
local NOT_FIXABLE = 'mapstruct/compile/mappers/not-fixable/PersonMapper.java'

---A PersonMapper with the methods of these mapper fixtures, which share their header.
---@param ... string
---@return string
local function mapper(...)
  local out = {}
  local bodies = {}

  for _, rel in ipairs { ... } do
    local lines = fixture.lines(rel)
    local open = 1

    while not vim.startswith(lines[open], 'public interface PersonMapper') do
      open = open + 1
    end

    out = #out > 0 and out or vim.list_slice(lines, 1, open)
    table.insert(bodies, table.concat(lines, '\n', open + 1, #lines - 1))
  end

  return table.concat(out, '\n') .. '\n' .. table.concat(bodies, '\n\n') .. '\n}'
end

---The part of a message that says what is wrong, without the processor's hints.
local function key(message)
  local text = message:gsub('%. Did you mean.*$', ''):gsub('%. Consider.*$', ''):gsub('%. Method source.*$', '')
  text = text:gsub('%.$', '')

  -- The processor lists properties in its own order.
  local head, list = text:match('^(Unmapped target propert[%a]+): "(.*)"$')

  if head then
    local names = vim.split(list, ', ', { plain = true })
    table.sort(names)

    return head .. ': ' .. table.concat(names, ',')
  end

  return text
end

local function keys(list)
  local out = vim.tbl_map(key, support.messages(list))
  table.sort(out)

  return out
end

local function project(...)
  local files = vim.tbl_extend('force', DOMAIN, { ['PersonMapper.java'] = mapper(...) })

  return support.project(files)
end

local jars = support.jars()

describe('mapstruct checks against the processor', function()
  if not jars or #support.javacs() == 0 then
    it('needs the MapStruct jars in ~/.m2 and a javac', function()
      pending('MapStruct jars or javac not found')
    end)

    return
  end

  it('reports what the processor reports, and nothing it does not', function()
    local root = project(FIXABLE, NOT_FIXABLE)
    local ours = support.diagnostics(root, 'PersonMapper.java')
    local theirs = vim.tbl_filter(function(m)
      return m.file == 'PersonMapper.java'
    end, (support.compile(root, { processor = true })))

    local expected = vim.tbl_map(function(m)
      return key(m.message)
    end, theirs)
    table.sort(expected)

    assert.same(expected, keys(ours))
    assert.truthy(#ours >= 10)
  end)

  it('reports the same severity as the processor for each diagnostic', function()
    local root = project(FIXABLE, NOT_FIXABLE)
    local kinds = {}

    for _, m in ipairs((support.compile(root, { processor = true }))) do
      kinds[key(m.message)] = m.kind
    end

    for _, d in ipairs(support.diagnostics(root, 'PersonMapper.java')) do
      local kind = d.severity == vim.diagnostic.severity.ERROR and 'error' or 'warning'
      assert.equal(kinds[key(d.message)], kind, d.message)
    end
  end)

  it('leaves nothing for the processor to report once the fixes are applied', function()
    local root = project(FIXABLE)

    for _ = 1, 40 do
      local d = support.diagnostics(root, 'PersonMapper.java')[1]

      if not d then
        break
      end

      local fix = vim.iter(support.actions(root, 'PersonMapper.java')):find(function(a)
        return a.edit ~= nil and a.diagnostics[1].message == d.message
      end)

      assert.truthy(fix, 'no fix for ' .. d.message)
      support.write(root, 'PersonMapper.java', support.apply(root, 'PersonMapper.java', fix))
    end

    assert.same({}, support.diagnostics(root, 'PersonMapper.java'))

    local after, code = support.compile(root, { processor = true })

    assert.same({}, after)
    assert.equal(0, code)
  end)
end)
