---@mod java-tools.project project facts
---
---@brief [[
---What a project is built with and what it uses, read from its build files without
---running Maven or Gradle. Tools use it to decide whether to wake up at all, so a
---plain Java library never starts the Spring server or parses SQL.
---
---Facts are cached per root and recomputed when a build file's mtime changes.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---@class java-tools.Project
---@field root string
---@field build 'maven'|'gradle'|'none'
---@field build_files string[] Every pom.xml or build.gradle(.kts) of the build, root first.
---@field wrapper string|nil ./mvnw or ./gradlew when present.
---@field kotlin_dsl boolean
---@field text string All build files joined, for cheap `uses` checks.
---@field java_version string|nil From <java.version>, maven.compiler.release, toolchain or sourceCompatibility.
---@field spring_boot string|nil Spring Boot version, when it is a Spring Boot project.
---@field uses table<string, boolean> What the project depends on, see `FEATURES`.
---@field stamp string Changes whenever a build file changes.

---Artifact fragments that mark a feature. A project uses a feature when any appears in its build files.
M.FEATURES = {
  spring_boot = { 'spring-boot' },
  web = { 'spring-boot-starter-web', 'spring-boot-starter-webmvc', 'spring-webmvc', 'spring-boot-starter-webflux' },
  jpa = { 'spring-boot-starter-data-jpa', 'jakarta.persistence', 'hibernate-core', 'javax.persistence' },
  jdbc = { 'spring-boot-starter-jdbc', 'spring-jdbc', 'spring-boot-starter-data-jdbc' },
  flyway = { 'flyway' },
  redis = { 'spring-boot-starter-data-redis', 'spring-data-redis', 'jedis', 'lettuce' },
  liquibase = { 'liquibase' },
  thymeleaf = { 'thymeleaf' },
  lombok = { 'lombok' },
  security = { 'spring-boot-starter-security', 'spring-security' },
  actuator = { 'spring-boot-starter-actuator' },
  validation = { 'spring-boot-starter-validation', 'jakarta.validation' },
  mapstruct = { 'mapstruct' },
  testcontainers = { 'testcontainers' },
  docker_compose = { 'spring-boot-docker-compose' },
  modulith = { 'spring-modulith' },
  junit = { 'junit' },
  mockito = { 'mockito' },
  devtools = { 'spring-boot-devtools' },
}

local cache = {} ---@type table<string, java-tools.Project>

---@param root string
---@return string[]
local function find_build_files(root)
  local files = {}

  for _, name in ipairs { 'pom.xml', 'build.gradle.kts', 'build.gradle', 'settings.gradle.kts', 'settings.gradle' } do
    local p = vim.fs.joinpath(root, name)

    if util.exists(p) then
      table.insert(files, p)
    end
  end

  -- Modules one or two levels down.
  for name, kind in
    vim.fs.dir(root, {
      depth = 2,
      skip = function(d)
        local base = vim.fs.basename(d)
        return not (base:match('^%.') or base == 'src' or base == 'target' or base == 'build' or base == 'node_modules')
      end,
    })
  do
    if kind == 'file' and name:find('/') then
      local base = vim.fs.basename(name)

      if base == 'pom.xml' or base == 'build.gradle' or base == 'build.gradle.kts' then
        table.insert(files, vim.fs.joinpath(root, name))
      end
    end
  end

  -- Gradle version catalogs list dependencies by alias.
  local catalog = vim.fs.joinpath(root, 'gradle', 'libs.versions.toml')

  if util.exists(catalog) then
    table.insert(files, catalog)
  end

  return files
end

---@param files string[]
---@return string
local function stamp_of(files)
  local parts = {}

  for _, f in ipairs(files) do
    table.insert(parts, f .. '@' .. tostring(util.mtime(f)))
  end

  return table.concat(parts, '|')
end

---@param text string
---@return string|nil
local function java_version(text)
  return text:match('<java%.version>%s*([%d.]+)%s*</java%.version>')
    or text:match('<maven%.compiler%.release>%s*([%d.]+)')
    or text:match('<maven%.compiler%.source>%s*([%d.]+)')
    or text:match('<release>%s*([%d.]+)%s*</release>')
    or text:match('languageVersion%s*[=.]%s*JavaLanguageVersion%.of%((%d+)%)')
    or text:match('languageVersion%.set%(JavaLanguageVersion%.of%((%d+)%)%)')
    or text:match('sourceCompatibility%s*=%s*[\'"]?JavaVersion%.VERSION_(%d+)')
    or text:match('sourceCompatibility%s*=%s*[\'"]?([%d.]+)')
end

---@param text string
---@return string|nil
local function boot_version(text)
  return text:match('<artifactId>spring%-boot%-starter%-parent</artifactId>%s*<version>([^<]+)</version>')
    or text:match('<artifactId>spring%-boot%-dependencies</artifactId>%s*<version>([^<]+)</version>')
    or text:match('id%s*%(?%s*[\'"]org%.springframework%.boot[\'"]%s*%)?%s*version%s*[\'"]([^\'"]+)')
    or text:match('springframework%.boot[\'"]%)%s*version%s*[\'"]([^\'"]+)')
    or text:match('spring%-boot%s*=%s*"([^"]+)"')
end

---Facts about the project `root`.
---@param root string
---@return java-tools.Project
function M.get(root)
  local cached = cache[root]
  local files = cached and cached.build_files or find_build_files(root)
  local stamp = stamp_of(files)

  if cached and cached.stamp == stamp then
    return cached
  end

  files = find_build_files(root)
  stamp = stamp_of(files)

  local texts = {}

  for _, f in ipairs(files) do
    table.insert(texts, util.read_file(f) or '')
  end

  local text = table.concat(texts, '\n')
  local build = 'none'

  for _, f in ipairs(files) do
    local base = vim.fs.basename(f)

    if base == 'pom.xml' then
      build = 'maven'
      break
    elseif base:match('^build%.gradle') or base:match('^settings%.gradle') then
      build = 'gradle'
      break
    end
  end

  local wrapper

  if build == 'maven' and util.exists(vim.fs.joinpath(root, 'mvnw')) then
    wrapper = vim.fs.joinpath(root, 'mvnw')
  elseif build == 'gradle' and util.exists(vim.fs.joinpath(root, 'gradlew')) then
    wrapper = vim.fs.joinpath(root, 'gradlew')
  end

  local uses = {}

  for feature, needles in pairs(M.FEATURES) do
    for _, n in ipairs(needles) do
      if text:find(n, 1, true) then
        uses[feature] = true
        break
      end
    end
  end

  -- Flyway also counts when migrations exist, even with the dependency in a parent POM.
  if not uses.flyway and util.is_dir(vim.fs.joinpath(root, 'src', 'main', 'resources', 'db', 'migration')) then
    uses.flyway = true
  end

  local project = {
    root = root,
    build = build,
    build_files = files,
    wrapper = wrapper,
    kotlin_dsl = vim.iter(files):any(function(f)
      return f:match('%.kts$') ~= nil
    end),
    text = text,
    java_version = java_version(text),
    spring_boot = uses.spring_boot and boot_version(text) or nil,
    uses = uses,
    stamp = stamp,
  }

  cache[root] = project

  return project
end

---Facts about the project of a buffer or path.
---@param buf_or_path? integer|string
---@return java-tools.Project
function M.of(buf_or_path)
  local path = type(buf_or_path) == 'string' and buf_or_path or vim.api.nvim_buf_get_name(buf_or_path or 0)

  if path == '' then
    path = vim.fs.joinpath(vim.fn.getcwd(), 'x')
  end

  return M.get(require('java-tools.core.jdtls').root(path))
end

---Whether the project of `buf` uses a feature.
---@param feature string
---@param buf? integer
---@return boolean
function M.uses(feature, buf)
  return M.of(buf).uses[feature] == true
end

---Source roots of a project: src/main/java, src/test/java and the same in each module.
---@param root string
---@param kind? 'main'|'test'|'resources'|'test-resources'
---@return string[]
function M.source_dirs(root, kind)
  local rel = ({
    main = 'src/main/java',
    test = 'src/test/java',
    resources = 'src/main/resources',
    ['test-resources'] = 'src/test/resources',
  })[kind or 'main']
  local dirs = {}

  for _, f in ipairs(M.get(root).build_files) do
    local dir = vim.fs.joinpath(vim.fs.dirname(f), rel)

    if util.is_dir(dir) and not vim.list_contains(dirs, dir) then
      table.insert(dirs, dir)
    end
  end

  return dirs
end

---The build command: the wrapper when there is one, else mvn or gradle.
---@param root string
---@return string|nil
function M.build_cmd(root)
  local p = M.get(root)

  if p.wrapper then
    return p.wrapper
  end

  if p.build == 'maven' then
    return 'mvn'
  elseif p.build == 'gradle' then
    return 'gradle'
  end
end

function M.clear()
  cache = {}
end

return M
