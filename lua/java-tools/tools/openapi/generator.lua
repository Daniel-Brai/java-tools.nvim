---@mod java-tools.tools.openapi.generator code from a spec, with OpenAPI Generator
---
---@brief [[
---Runs the official OpenAPI Generator with its `spring` generator: controller
---interfaces you implement, and the models they use. Options follow the project:
---Spring Boot 3+ with Jakarta EE, Bean Validation, and Lombok annotations on models
---when the project has Lombok.
---
---The generator CLI is a jar from Maven Central, downloaded once into
---stdpath('cache')/java-tools/openapi-generator and checked against its SHA-1. Code is
---generated into a temporary folder and copied into src/main/java. Existing files are
---never overwritten.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

local GROUP = 'org.openapitools'
local ARTIFACT = 'openapi-generator-cli'

local function cache_dir()
  return vim.fs.joinpath(vim.fn.stdpath('cache') --[[@as string]], 'java-tools', 'openapi-generator')
end

---The SHA-1 of a file, or nil when no sha1sum is installed.
---@param path string
---@return string|nil
local function sha1(path)
  if vim.fn.executable('sha1sum') ~= 1 then
    return nil
  end

  local out = util.system { 'sha1sum', path }
  return out and out:match('^(%x+)')
end

---Calls back with the path of the generator jar, downloading it the first time.
---@param cb fun(jar: string|nil, err: string|nil)
function M.jar(cb)
  local existing = vim.fn.glob(vim.fs.joinpath(cache_dir(), ARTIFACT .. '-*.jar'), true, true)

  if existing[1] then
    return cb(existing[#existing])
  end

  require('java-tools.tools.maven.central').latest(GROUP, ARTIFACT, function(version)
    if not version then
      return cb(nil, 'could not look up the OpenAPI Generator version on Maven Central')
    end

    local name = ARTIFACT .. '-' .. version .. '.jar'
    local url = ('https://repo1.maven.org/maven2/%s/%s/%s/%s'):format(GROUP:gsub('%.', '/'), ARTIFACT, version, name)
    local dest = vim.fs.joinpath(cache_dir(), name)
    local part = dest .. '.part'
    vim.fn.mkdir(cache_dir(), 'p')

    local progress = require('java-tools.core.progress')
    local token = progress.begin('Downloading OpenAPI Generator ' .. version)

    util.http(url, function(_, err)
      if err then
        progress.finish(token, 'OpenAPI Generator download failed', true)
        os.remove(part)
        return cb(nil, err)
      end

      util.http(url .. '.sha1', function(expected)
        local actual = sha1(part)
        expected = expected and expected:match('^(%x+)')

        if actual and expected and actual ~= expected then
          os.remove(part)
          progress.finish(token, 'OpenAPI Generator checksum did not match', true)
          return cb(nil, 'the downloaded jar did not match its SHA-1')
        end

        os.rename(part, dest)
        progress.finish(token, 'OpenAPI Generator ' .. version .. ' ready')
        cb(dest)
      end)
    end, { output = part })
  end)
end

---Arguments for the spring generator.
---@param spec string spec file
---@param out string output folder
---@param package string base package: `.api` and `.model` go under it
---@param lombok boolean
---@return string[]
function M.args(spec, out, package, lombok)
  local props = {
    'interfaceOnly=true',
    'useSpringBoot3=true',
    'useJakartaEe=true',
    'useBeanValidation=true',
    'useTags=true',
    'skipDefaultInterface=true',
    'openApiNullable=false',
    'documentationProvider=none',
    'annotationLibrary=none',
  }

  if lombok then
    table.insert(
      props,
      'additionalModelTypeAnnotations=@lombok.Builder;@lombok.NoArgsConstructor;@lombok.AllArgsConstructor'
    )
  end

  return {
    'generate',
    '-g',
    'spring',
    '-i',
    spec,
    '-o',
    out,
    '--api-package',
    package .. '.api',
    '--model-package',
    package .. '.model',
    '--global-property',
    'apis,models,supportingFiles=ApiUtil.java',
    '--additional-properties',
    table.concat(props, ','),
  }
end

---Copies the generated Java files into the project, skipping ones that exist.
---@param from string generator output folder
---@param to string the project's src/main/java
---@return string[] written, string[] skipped
local function copy_sources(from, to)
  local src = vim.fs.joinpath(from, 'src', 'main', 'java')
  local written, skipped = {}, {}

  for _, file in ipairs(util.find_files(src, '%.java$')) do
    local target = vim.fs.joinpath(to, file:sub(#src + 2))

    if util.exists(target) then
      skipped[#skipped + 1] = target
    else
      util.write_file(target, util.read_file(file) or '')
      written[#written + 1] = target
    end
  end

  return written, skipped
end

---Generates code from `spec` into the project at `root`.
---@param root string
---@param spec string spec file
---@param package string
---@param cb fun(written: string[]|nil, skipped_or_err: string[]|string)
function M.generate(root, spec, package, cb)
  M.jar(function(jar, err)
    if not jar then
      return cb(nil, err or 'no generator')
    end

    local java = require('java-tools.core.runtimes').server_java()
    local out = vim.fn.tempname()
    local lombok = require('java-tools.core.project').get(root).uses.lombok == true
    local cmd = vim.list_extend({ java, '-jar', jar }, M.args(spec, out, package, lombok))

    vim.system(cmd, { text = true }, function(res)
      vim.schedule(function()
        if res.code ~= 0 then
          return cb(nil, (res.stderr ~= '' and res.stderr or res.stdout or ''):sub(1, 1500))
        end

        local written, skipped = copy_sources(out, vim.fs.joinpath(root, 'src', 'main', 'java'))
        vim.fn.delete(out, 'rf')
        cb(written, skipped)
      end)
    end)
  end)
end

return M
