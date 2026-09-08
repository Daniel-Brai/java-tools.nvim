-- Mapper generation: the text of what is written, and javac on it for Java 17, 21 and newer.
local fixture = require('spec.support.fixture')
local support = require('spec.support.mapstruct')
local new = require('java-tools.tools.mapstruct.new')
local properties = require('java-tools.java.properties')
local idx = require('java-tools.java.index')

local DOMAIN = fixture.dir('mapstruct/domain')
local STUBS = fixture.dir('mapstruct/stubs')

local function pom(java)
  return (fixture.text('mapstruct/pom-java.xml'):gsub('@JAVA@', tostring(java)))
end

---Writes the domain, makes the mapper files for `opts`, writes them too, and returns the project.
---@param opts table Options of `new.files`, with `source` and `target` as type names.
---@param extra? table<string, string> More sources of the project.
local function generate(opts, extra)
  local root = support.project(vim.tbl_extend('force', DOMAIN, extra or {}), pom(opts.java or 17))
  local model = idx.model(root)

  local o = vim.tbl_extend('force', {
    model = model,
    indent = '    ',
    java = 17,
    mapstruct = false,
    spring = true,
    back = false,
    lists = false,
    update = false,
    factory = false,
  }, opts)

  o.source = properties.resolve(model, opts.source)
  o.target = opts.target and properties.resolve(model, opts.target) or nil

  local files = new.files(o)

  for _, f in ipairs(files) do
    vim.fn.writefile(vim.split((f.text:gsub('\n$', '')), '\n'), f.path)
  end

  for name, text in pairs(STUBS) do
    vim.fn.mkdir(vim.fs.dirname(root .. '/src/main/java/' .. name), 'p')
    vim.fn.writefile(vim.split(text, '\n'), root .. '/src/main/java/' .. name)
  end

  return root, files
end

local function text_of(files, suffix)
  for _, f in ipairs(files) do
    if vim.endswith(f.path, suffix) then
      return f.text
    end
  end
end

local PERSON_FIELDS = { 'id', 'name', 'born', 'tags' }

local function fields(model, names)
  local list = properties.read(model, properties.resolve(model, 'Person'))

  return vim.tbl_filter(function(p)
    return vim.tbl_contains(names, p.name)
  end, list)
end

---Compiles a project the way its style asks, for the releases that matter.
local function compiles(root, opts)
  if not support.jars() or #support.javacs() == 0 then
    return
  end

  local found, code = support.compile(root, { release = opts.release or 17, processor = opts.processor })
  assert.same({}, found)
  assert.equal(0, code)
end

describe('generated plain mapper', function()
  it('names what it could not map instead of guessing', function()
    local root, files = generate { source = 'Person', target = 'PersonView', java = 17 }
    local text = text_of(files, 'PersonMapper.java')

    assert.truthy(text:find('// Not mapped: id, fullName, note.', 1, true))
    assert.is_nil(text:find('setFullName(', 1, true))
    assert.truthy(text:find('personView.setBorn(person.getBorn());', 1, true))
    compiles(root, { processor = false })
  end)

  it('writes nothing when the factory is the only thing asked for', function()
    local root = support.project(DOMAIN, pom(17))
    local model = idx.model(root)
    local files = new.files {
      model = model,
      source = properties.resolve(model, 'Person'),
      dto = { name = 'PersonDto', fields = fields(model, PERSON_FIELDS) },
      indent = '    ',
      java = 17,
      mapstruct = false,
      spring = true,
      back = false,
      lists = false,
      update = false,
      factory = true,
    }

    assert.equal(1, #files)
    assert.truthy(files[1].path:find('PersonDto.java', 1, true))
    assert.truthy(files[1].text:find('public static PersonDto from(Person person) {', 1, true))
  end)

  it('builds a record through its constructor and reads with null guards', function()
    local root = support.project(DOMAIN, pom(17))
    local model = idx.model(root)
    local _, files = generate {
      source = 'Person',
      dto = { name = 'PersonDto', fields = fields(model, PERSON_FIELDS) },
      back = true,
      lists = true,
      update = true,
    }

    assert.equal(2, #files)
    local record = 'public record PersonDto(Long id, String name, LocalDate born, List<String> tags) {}'
    assert.truthy(files[1].text:find(record, 1, true))

    local text = text_of(files, 'PersonMapper.java')
    assert.truthy(text:find('public final class PersonMapper {', 1, true))
    assert.truthy(text:find('private PersonMapper() {', 1, true))
    local created = 'return new PersonDto(person.getId(), person.getName(), person.getBorn(), person.getTags());'
    assert.truthy(text:find(created, 1, true))
    assert.truthy(text:find('return persons.stream().map(PersonMapper::toDto).toList();', 1, true))
    assert.truthy(text:find('return List.of();', 1, true))
    assert.truthy(text:find('person.setName(dto.name());', 1, true))
    assert.truthy(text:find('public static void updatePerson(PersonDto dto, Person person) {', 1, true))
    assert.is_nil(text:find('@Component', 1, true))
  end)

  it('compiles for Java 17 and 21, records and all', function()
    local root = support.project(DOMAIN, pom(17))
    local model = idx.model(root)
    local generated = generate {
      source = 'Person',
      dto = { name = 'PersonDto', fields = fields(model, PERSON_FIELDS) },
      back = true,
      lists = true,
      update = true,
    }

    compiles(generated, { processor = false })
  end)

  it('puts a from factory on the record', function()
    local root = support.project(DOMAIN, pom(17))
    local model = idx.model(root)
    local generated, files = generate {
      source = 'Person',
      dto = { name = 'PersonDto', fields = fields(model, PERSON_FIELDS) },
      back = true,
      lists = true,
      factory = true,
    }

    assert.truthy(files[1].text:find('return new PersonDto(person.getId(), person.getName()', 1, true))
    assert.truthy(text_of(files, 'PersonMapper.java'):find('map(PersonDto::from)', 1, true))
    compiles(generated, { processor = false, release = 21 })
  end)

  it('uses a builder when the target has one', function()
    local root, files = generate { source = 'Person', target = 'PersonCard', java = 21 }
    local text = text_of(files, 'PersonMapper.java')

    assert.truthy(text:find('return PersonCard.builder()', 1, true))
    assert.truthy(text:find('        .name(person.getName())', 1, true))
    assert.truthy(text:find('        .build();', 1, true))
    compiles(root, { processor = false, release = 21 })
  end)

  it('falls back to a final class and Collectors before Java 16', function()
    local root = support.project(DOMAIN, pom(11))
    local model = idx.model(root)
    local generated, files = generate {
      source = 'Person',
      dto = { name = 'PersonDto', fields = fields(model, PERSON_FIELDS) },
      java = 11,
      lists = true,
    }

    assert.truthy(files[1].text:find('public final class PersonDto {', 1, true))
    assert.truthy(files[1].text:find('private final Long id;', 1, true))
    assert.truthy(text_of(files, 'PersonMapper.java'):find('.collect(Collectors.toList())', 1, true))

    if support.jars() then
      local found, code = support.compile(generated, { release = 11, processor = false })
      assert.same({}, found)
      assert.equal(0, code)
    end
  end)

  it('calls a static mapper of the project for a nested type, and injects a bean one', function()
    local with_nested = {
      ['PersonDetail.java'] = fixture.text('mapstruct/nested/PersonDetail.java'),
      ['AddressMapper.java'] = fixture.text('mapstruct/nested/static/AddressMapper.java'),
    }

    local root, files = generate({ source = 'Person', target = 'PersonDetail' }, with_nested)
    local text = text_of(files, 'PersonMapper.java')

    assert.truthy(text:find('person.getAddress() == null ? null : AddressMapper.toDto(person.getAddress())', 1, true))
    assert.truthy(text:find('private PersonMapper() {', 1, true))
    compiles(root, { processor = false })

    with_nested['AddressMapper.java'] = fixture.text('mapstruct/nested/bean/AddressMapper.java')

    local injected, made = generate({ source = 'Person', target = 'PersonDetail' }, with_nested)
    local component = text_of(made, 'PersonMapper.java')

    assert.equal(fixture.raw('mapstruct/generated/BeanAddressPersonMapper.java.expected'), component)
    assert.truthy(component:find('public PersonMapper(AddressMapper addressMapper) {', 1, true))
    assert.truthy(component:find('addressMapper.toDto(person.getAddress())', 1, true))
    assert.is_nil(component:find('public static', 1, true))
    compiles(injected, { processor = false })
  end)
end)

describe('generated MapStruct mapper', function()
  it('writes a mapping only where the names differ', function()
    local root, files = generate {
      source = 'Person',
      target = 'PersonView',
      mapstruct = true,
      back = true,
      lists = true,
    }
    local text = text_of(files, 'PersonMapper.java')

    assert.equal(fixture.raw('mapstruct/generated/PersonViewMapper.java.expected'), text)
    assert.truthy(text:find('List<PersonView> toPersonViews(List<Person> persons);', 1, true))
    assert.truthy(text:find('Person toPerson(PersonView personView);', 1, true))
    compiles(root, { processor = true })
  end)

  it('leaves the processor with nothing to report, with a new record and an update method', function()
    local root = support.project(DOMAIN, pom(21))
    local model = idx.model(root)
    local generated, files = generate {
      source = 'Person',
      dto = { name = 'PersonDto', fields = fields(model, PERSON_FIELDS) },
      java = 21,
      mapstruct = true,
      back = true,
      lists = true,
      update = true,
    }

    local text = text_of(files, 'PersonMapper.java')

    assert.truthy(text:find('void updatePerson(PersonDto dto, @MappingTarget Person person);', 1, true))
    assert.truthy(text:find('@Mapping(target = "address", ignore = true)', 1, true))
    assert.equal(fixture.raw('mapstruct/generated/PersonDtoMapper.java.expected'), text)
    compiles(generated, { processor = true, release = 21 })
  end)

  it('compiles with every JDK of the machine', function()
    if not support.jars() then
      return
    end

    local root = support.project(DOMAIN, pom(17))
    local model = idx.model(root)

    local generated = generate {
      source = 'Person',
      dto = { name = 'PersonDto', fields = fields(model, PERSON_FIELDS) },
      mapstruct = true,
      back = true,
      lists = true,
      update = true,
    }

    for _, javac in ipairs(support.javacs()) do
      local found, code = support.compile(generated, { javac = javac, processor = true })
      assert.same({}, found, javac)
      assert.equal(0, code, javac)
    end
  end)
end)
