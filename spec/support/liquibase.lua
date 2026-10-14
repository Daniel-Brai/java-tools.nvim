local fixture = require('spec.support.fixture')

local M = {}

M.DIR = 'src/main/resources/db/changelog/'
M.MASTER = M.DIR .. 'db.changelog-master.yaml'

---A pom that names liquibase-core, which is all the plugin looks for.
M.POM = '<project><artifactId>liquibase-core</artifactId></project>'

---The datasource of a Spring Boot application.
M.PROPS = fixture.text('liquibase/application.properties')

---A build script that applies the Liquibase Gradle plugin, with `%s` where the version goes.
M.GRADLE_PLUGIN = fixture.text('liquibase/plugin.build.gradle.kts')

function M.lines(s)
  return vim.split(s, '\n', { plain = true })
end

---A project folder with the given files, as a map of relative path to text. Wrapper scripts become executable.
function M.project(files)
  local dir = vim.fn.tempname()

  for name, text in pairs(files) do
    local p = dir .. '/' .. name
    vim.fn.mkdir(vim.fs.dirname(p), 'p')
    vim.fn.writefile(vim.split(text, '\n'), p)

    if name:match('^[mg]%a*w$') then
      vim.fn.setfperm(p, 'rwxr-xr-x')
    end
  end

  require('java-tools.core.project').clear()

  return dir
end

---A Gradle project with the Liquibase plugin, a datasource and a master changelog.
---@param extra? table<string, string> Files to add or replace.
function M.gradle_project(extra)
  local files = {
    ['build.gradle.kts'] = M.GRADLE_PLUGIN:format('3.1.1'),
    ['gradlew'] = '',
    ['src/main/resources/application.properties'] = M.PROPS,
    [M.MASTER] = 'databaseChangeLog: []',
  }

  for k, v in pairs(extra or {}) do
    files[k] = v
  end

  return M.project(files)
end

return M
