---@mod java-tools.tools.generate.templates new-file templates
---
---@brief [[
---Pure functions that turn a kind and a name into Java source. No editor state here,
---so the specs can check every template.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---@class java-tools.generate.Opts
---@field pkg string Package, empty for the default package.
---@field cls string Simple class name.
---@field lombok? boolean The project uses Lombok.
---@field persistence? string `jakarta` or `javax`.
---@field subject? string Simple name of the class a test or repository is about.
---@field subject_kind? 'controller'|'repository'|'service'|'plain' Shapes the test template.
---@field id_type? string Id type of a repository's entity. Default Long.
---@field boot_major? integer Spring Boot major version. Test slice packages moved in Boot 4.

---Splits user input into a package and class name.
---
---`Foo` goes to the current package, `.web.Foo` is relative to it, and
---`com.acme.Foo` is fully qualified.
---@param input string
---@param current string current package, may be empty
---@return string|nil pkg, string|nil cls
function M.parse_name(input, current)
  input = vim.trim(input or ''):gsub('%.java$', '')

  if input == '' then
    return nil, nil
  end

  local pkg

  if input:sub(1, 1) == '.' then
    local rel = input:sub(2)
    local p, c = rel:match('^(.*)%.([^.]+)$')

    if p then
      pkg = current ~= '' and (current .. '.' .. p) or p
      input = c
    else
      pkg = current
      input = rel
    end
  else
    local p, c = input:match('^(.*)%.([^.]+)$')

    if p then
      pkg = p
      input = c
    else
      pkg = current
    end
  end

  if not input:match('^[%a_$][%w_$]*$') then
    return nil, nil
  end

  if pkg ~= '' and not pkg:match('^[%a_][%w_]*[%w_.]*$') then
    return nil, nil
  end

  -- Class names start with a capital, so `book` makes `Book`.
  return pkg, util.upper_first(input)
end

---Package of a Java source file from its path, using the src/<set>/java convention.
---@param path string
---@return string|nil pkg, string|nil source_root
function M.package_of_path(path)
  path = path:gsub('\\', '/')
  local root, rest = path:match('^(.*/src/[^/]+/java)/(.*)$')

  if not root then
    return nil, nil
  end

  local dir = rest:match('^(.*)/[^/]+$') or ''

  return dir:gsub('/', '.'), root
end

---File path for a class in a source root.
---@param source_root string
---@param pkg string
---@param cls string
---@return string
function M.path_for(source_root, pkg, cls)
  local dir = pkg == '' and source_root or (source_root .. '/' .. pkg:gsub('%.', '/'))
  return dir .. '/' .. cls .. '.java'
end

local function header(o)
  local lines = {}

  if o.pkg ~= '' then
    table.insert(lines, 'package ' .. o.pkg .. ';')
    table.insert(lines, '')
  end

  return lines
end

local function imports(lines, list)
  table.sort(list)
  local last

  for _, imp in ipairs(list) do
    if imp ~= last then
      table.insert(lines, 'import ' .. imp .. ';')
      last = imp
    end
  end

  if #list > 0 then
    table.insert(lines, '')
  end
end

local function body(lines, decl, inner)
  table.insert(lines, decl .. ' {')

  for _, l in ipairs(inner or { '' }) do
    table.insert(lines, l == '' and '' or ('    ' .. l))
  end

  table.insert(lines, '}')

  return lines
end

local function strip(name, suffixes)
  for _, s in ipairs(suffixes) do
    if #name > #s and name:sub(-#s) == s then
      return name:sub(1, -#s - 1)
    end
  end

  return name
end

---@type table<string, fun(o: java-tools.generate.Opts): string[]>
M.kinds = {
  class = function(o)
    return body(header(o), 'public class ' .. o.cls)
  end,

  interface = function(o)
    return body(header(o), 'public interface ' .. o.cls)
  end,

  enum = function(o)
    return body(header(o), 'public enum ' .. o.cls)
  end,

  record = function(o)
    local lines = header(o)
    table.insert(lines, 'public record ' .. o.cls .. '() {')
    table.insert(lines, '}')
    return lines
  end,

  annotation = function(o)
    local lines = header(o)
    imports(lines, {
      'java.lang.annotation.ElementType',
      'java.lang.annotation.Retention',
      'java.lang.annotation.RetentionPolicy',
      'java.lang.annotation.Target',
    })
    table.insert(lines, '@Target(ElementType.TYPE)')
    table.insert(lines, '@Retention(RetentionPolicy.RUNTIME)')
    return body(lines, 'public @interface ' .. o.cls)
  end,

  exception = function(o)
    return body(header(o), 'public class ' .. o.cls .. ' extends RuntimeException', {
      'public ' .. o.cls .. '(String message) {',
      '    super(message);',
      '}',
      '',
      'public ' .. o.cls .. '(String message, Throwable cause) {',
      '    super(message, cause);',
      '}',
    })
  end,

  controller = function(o)
    local lines = header(o)
    local imps = {
      'org.springframework.stereotype.Controller',
      'org.springframework.ui.Model',
      'org.springframework.web.bind.annotation.GetMapping',
      'org.springframework.web.bind.annotation.RequestMapping',
    }
    local base = strip(o.cls, { 'Controller' }):lower()

    if o.lombok then
      table.insert(imps, 'lombok.RequiredArgsConstructor')
    end

    imports(lines, imps)
    table.insert(lines, '@Controller')
    table.insert(lines, '@RequestMapping("/' .. base .. '")')

    if o.lombok then
      table.insert(lines, '@RequiredArgsConstructor')
    end

    return body(lines, 'public class ' .. o.cls, {
      '@GetMapping',
      'public String index(Model model) {',
      '    return "' .. base .. '/index";',
      '}',
    })
  end,

  ['rest-controller'] = function(o)
    local lines = header(o)
    local imps = {
      'org.springframework.web.bind.annotation.GetMapping',
      'org.springframework.web.bind.annotation.RequestMapping',
      'org.springframework.web.bind.annotation.RestController',
    }
    local base = strip(o.cls, { 'RestController', 'Controller', 'Resource', 'Api' }):lower()

    if o.lombok then
      table.insert(imps, 'lombok.RequiredArgsConstructor')
    end

    imports(lines, imps)
    table.insert(lines, '@RestController')
    table.insert(lines, '@RequestMapping("/api/' .. base .. '")')

    if o.lombok then
      table.insert(lines, '@RequiredArgsConstructor')
    end

    return body(lines, 'public class ' .. o.cls, {
      '@GetMapping',
      'public String list() {',
      '    return "";',
      '}',
    })
  end,

  service = function(o)
    local lines = header(o)
    local imps = { 'org.springframework.stereotype.Service' }

    if o.lombok then
      table.insert(imps, 'lombok.RequiredArgsConstructor')
    end

    imports(lines, imps)
    table.insert(lines, '@Service')

    if o.lombok then
      table.insert(lines, '@RequiredArgsConstructor')
    end

    return body(lines, 'public class ' .. o.cls)
  end,

  configuration = function(o)
    local lines = header(o)
    imports(lines, { 'org.springframework.context.annotation.Configuration' })
    table.insert(lines, '@Configuration')
    return body(lines, 'public class ' .. o.cls)
  end,

  entity = function(o)
    local p = o.persistence or 'jakarta'
    local lines = header(o)
    local imps = {
      p .. '.persistence.Entity',
      p .. '.persistence.GeneratedValue',
      p .. '.persistence.GenerationType',
      p .. '.persistence.Id',
      p .. '.persistence.Table',
    }

    if o.lombok then
      vim.list_extend(imps, { 'lombok.Getter', 'lombok.NoArgsConstructor', 'lombok.Setter' })
    end

    imports(lines, imps)
    table.insert(lines, '@Entity')
    table.insert(lines, '@Table(name = "' .. util.plural(util.snake(o.cls)) .. '")')

    local inner = {
      '@Id',
      '@GeneratedValue(strategy = GenerationType.IDENTITY)',
      'private Long id;',
    }

    if o.lombok then
      vim.list_extend(lines, { '@Getter', '@Setter', '@NoArgsConstructor' })
    else
      vim.list_extend(inner, {
        '',
        'public Long getId() {',
        '    return id;',
        '}',
        '',
        'public void setId(Long id) {',
        '    this.id = id;',
        '}',
      })
    end

    return body(lines, 'public class ' .. o.cls, inner)
  end,

  repository = function(o)
    local entity = o.subject or strip(o.cls, { 'Repository', 'Repo', 'Dao' })
    local lines = header(o)
    imports(lines, { 'org.springframework.data.jpa.repository.JpaRepository' })

    return body(
      lines,
      'public interface ' .. o.cls .. ' extends JpaRepository<' .. entity .. ', ' .. (o.id_type or 'Long') .. '>'
    )
  end,

  test = function(o)
    local lines = header(o)
    local subject = o.subject or strip(o.cls, { 'Tests', 'Test', 'IT' })
    local var = subject:sub(1, 1):lower() .. subject:sub(2)
    local kind = o.subject_kind or 'plain'

    -- spring-boot-starter-test ships AssertJ, and organize imports never adds static ones.
    local assertj = o.boot_major and 'static org.assertj.core.api.Assertions.assertThat' or nil

    if kind == 'controller' then
      imports(lines, {
        'org.junit.jupiter.api.Test',
        'org.springframework.beans.factory.annotation.Autowired',
        (o.boot_major or 4) >= 4 and 'org.springframework.boot.webmvc.test.autoconfigure.WebMvcTest'
          or 'org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest',
        'org.springframework.test.web.servlet.MockMvc',
        assertj,
      })
      table.insert(lines, '@WebMvcTest(' .. subject .. '.class)')

      return body(lines, 'class ' .. o.cls, {
        '@Autowired',
        'private MockMvc mockMvc;',
        '',
        '@Test',
        'void contextLoads() throws Exception {',
        '}',
      })
    elseif kind == 'repository' then
      imports(lines, {
        'org.junit.jupiter.api.Test',
        'org.springframework.beans.factory.annotation.Autowired',
        (o.boot_major or 4) >= 4 and 'org.springframework.boot.data.jpa.test.autoconfigure.DataJpaTest'
          or 'org.springframework.boot.test.autoconfigure.orm.jpa.DataJpaTest',
        assertj,
      })
      table.insert(lines, '@DataJpaTest')

      return body(lines, 'class ' .. o.cls, {
        '@Autowired',
        'private ' .. subject .. ' ' .. var .. ';',
        '',
        '@Test',
        'void savesAndFinds() {',
        '}',
      })
    elseif kind == 'service' then
      imports(lines, {
        'org.junit.jupiter.api.Test',
        'org.junit.jupiter.api.extension.ExtendWith',
        'org.mockito.InjectMocks',
        'org.mockito.junit.jupiter.MockitoExtension',
        assertj,
      })
      table.insert(lines, '@ExtendWith(MockitoExtension.class)')

      return body(lines, 'class ' .. o.cls, {
        '@InjectMocks',
        'private ' .. subject .. ' ' .. var .. ';',
        '',
        '@Test',
        'void works() {',
        '}',
      })
    end

    imports(lines, { 'org.junit.jupiter.api.Test', 'static org.junit.jupiter.api.Assertions.*' })

    return body(lines, 'class ' .. o.cls, {
      '@Test',
      'void works() {',
      '}',
    })
  end,
}

---Source lines for a new file.
---@param kind string
---@param o java-tools.generate.Opts
---@return string[]
function M.render(kind, o)
  local fn = M.kinds[kind]
  assert(fn, 'unknown kind ' .. tostring(kind))
  return fn(o)
end

---Kinds in menu order.
M.ORDER = {
  'class',
  'interface',
  'enum',
  'record',
  'annotation',
  'exception',
  'controller',
  'rest-controller',
  'service',
  'repository',
  'entity',
  'configuration',
  'test',
}

---Which test template fits a class, from its source.
---@param text string
---@return 'controller'|'repository'|'service'|'plain'
function M.subject_kind(text)
  if text:find('@RestController', 1, true) or text:find('@Controller', 1, true) then
    return 'controller'
  elseif text:find('@Repository', 1, true) or text:match('extends%s+%w*Repository%s*<') then
    return 'repository'
  elseif text:find('@Service', 1, true) or text:find('@Component', 1, true) then
    return 'service'
  end

  return 'plain'
end

return M
