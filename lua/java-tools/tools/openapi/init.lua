---@mod java-tools.tools.openapi OpenAPI with springdoc and OpenAPI Generator
---
---@brief [[
---The spec comes from springdoc, the code from OpenAPI Generator. This tool finds,
---compares and uses what they produce. See |java-tools.tools.openapi.source| for where
---the spec is looked for.
---
---Actions (`:Java openapi {action}`), keys under the prefix:
---  spec       o o   Open the project's spec: from the running app, else the newest file
---  preview    o p   The spec of the endpoint under the cursor, or of this controller
---  diff       o d   Compare the app's spec with a spec file in the project
---  save       o s   Save the app's spec to a file, YAML or JSON
---  build      o b   Write the spec at build time with springdoc's Maven or Gradle plugin
---  springdoc  o a   Add springdoc to the project
---  http       o h   An .http file with a request for every endpoint
---  generate   o g   Controller interfaces and models from a spec, with OpenAPI Generator
---  validate   o v   Lint a spec with Redocly, when `redocly` is installed
---@brief ]]

local util = require('java-tools.core.util')

local M = {
  desc = 'OpenAPI: springdoc specs, diffs, .http files, OpenAPI Generator',
}

---A floating input, like vim.ui.input.
local function prompt(opts, on_confirm)
  require('java-tools.core.ui').prompt(opts, on_confirm)
end

local function source()
  return require('java-tools.tools.openapi.source')
end

local function yaml()
  return require('java-tools.tools.openapi.yaml')
end

local function root()
  local path = vim.api.nvim_buf_get_name(0)
  return require('java-tools.core.jdtls').root(path ~= '' and path or vim.fs.joinpath(vim.fn.getcwd(), 'x'))
end

---Runs `fn` with the project's spec, or reports why there is none.
---@param fn fun(spec: java-tools.openapi.Spec, r: string)
local function with_spec(fn)
  local r = root()

  source().get(r, function(spec, err)
    if not spec then
      util.warn(err --[[@as string]])
      return
    end

    fn(spec, r)
  end)
end

---Opens a spec in a scratch buffer as YAML.
---@param name string
---@param doc table
---@param split? string
local function show_yaml(name, doc, split)
  local text = yaml().encode(doc)
  util.scratch('java-tools://' .. name, vim.split(text, '\n', { plain = true }), { filetype = 'yaml', split = split })
end

---A mapping path the way springdoc prints it: one leading slash, no regex in variables.
---@param path string
---@return string
local function normalize_path(path)
  path = path:gsub('{([%w_]+):[^}]*}', '{%1}'):gsub('//+', '/')

  if path:sub(1, 1) ~= '/' then
    path = '/' .. path
  end

  return #path > 1 and path:gsub('/$', '') or path
end

---The paths and methods of the endpoint under the cursor, or of every endpoint in the file.
---@param r string
---@return table<string, table<string, boolean>> path -> lower-case methods
local function endpoints_here(r)
  local file = vim.api.nvim_buf_get_name(0)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local model = require('java-tools.java.index').model(r)
  local in_file, method = {}, nil

  for _, m in ipairs(model.mappings) do
    if m.path_file == file then
      in_file[#in_file + 1] = m

      if m.method.row <= row and (not method or m.method.row > method.row) then
        method = m.method
      end
    end
  end

  local wanted = {}

  for _, m in ipairs(in_file) do
    if not method or m.method == method then
      local path = normalize_path(m.path)
      wanted[path] = wanted[path] or {}
      wanted[path][m.verb:lower()] = true
    end
  end

  return wanted
end

---Only the parts of `doc` for the given endpoints. Components stay, so refs resolve.
---@param doc table
---@param wanted table<string, table<string, boolean>>
---@return table|nil
local function subset(doc, wanted)
  local paths = yaml().map()
  local count = 0

  for path, item in pairs(doc.paths or {}) do
    local methods = wanted[path]

    if methods then
      local picked = yaml().map()

      for verb, op in pairs(item) do
        if methods[verb] or methods.any then
          picked[verb] = op
          count = count + 1
        end
      end

      paths[path] = picked
    end
  end

  if count == 0 then
    return nil
  end

  local out = yaml().map()
  out.openapi = doc.openapi
  out.info = doc.info
  out.paths = paths
  out.components = doc.components

  return out
end

---Shows the comparison of two specs, with `d` for a side by side diff.
---@param a table
---@param b table
---@param names string[]
local function show_comparison(a, b, names)
  local compare = require('java-tools.tools.openapi.compare')
  local lines, count = compare.report(a, b, names)
  table.insert(lines, 1, '# ' .. names[1] .. ' against ' .. names[2] .. '. d shows both side by side, q closes.')
  local buf = util.scratch('java-tools://openapi-compare', lines, { filetype = 'diff' })

  vim.keymap.set('n', 'd', function()
    vim.cmd('tabnew')
    show_yaml('openapi-a.yaml', compare.plain(a), 'enew')
    vim.cmd('diffthis')
    show_yaml('openapi-b.yaml', compare.plain(b), 'vertical new')
    vim.cmd('diffthis')
  end, { buffer = buf, nowait = true, desc = 'Both specs side by side' })

  util.notify(('%d differences'):format(count))
end

---Asks for a file, offering the first one given.
---@param title string
---@param default string
---@param fn fun(path: string)
local function ask_file(title, default, fn)
  prompt({ prompt = title, default = default, completion = 'file' }, function(path)
    if path and path ~= '' then
      fn(vim.fn.fnamemodify(path, ':p'))
    end
  end)
end

---The base package of the app: the package of its @SpringBootApplication class.
---@param r string
---@return string|nil
local function app_package(r)
  for _, list in pairs(require('java-tools.java.index').model(r).types) do
    for _, entry in ipairs(list) do
      for _, a in ipairs(entry.type.annotations) do
        if a.name == 'SpringBootApplication' then
          return entry.file.package
        end
      end
    end
  end
end

M.actions = {
  spec = {
    desc = 'Open the OpenAPI spec of the project (running app, else the newest file)',
    impl = function()
      with_spec(function(spec)
        show_yaml('openapi.yaml', spec.doc, 'vertical new')
        util.notify('OpenAPI from ' .. spec.origin)
      end)
    end,
  },
  preview = {
    desc = 'OpenAPI of the endpoint under the cursor, or of this controller',
    impl = function()
      with_spec(function(spec, r)
        require('java-tools.java.index').ready(r, function()
          local part = subset(spec.doc, endpoints_here(r))

          if not part then
            util.notify('The spec has no endpoint of this file')
            return
          end

          show_yaml('openapi-preview.yaml', part, 'vertical new')
        end)
      end)
    end,
  },
  diff = {
    desc = "Compare the app's spec with a spec file in the project",
    impl = function(args)
      local r = root()

      source().fetch_live(r, function(live, err)
        if not live then
          util.warn('No running app to compare with: ' .. tostring(err))
          return
        end

        local function compare_with(file)
          local other, rerr = source().read_file(file)

          if not other then
            util.error(rerr --[[@as string]])
            return
          end

          show_comparison(live.doc, other.doc, { 'the app', vim.fs.basename(file) })
        end

        if args[1] then
          return compare_with(vim.fn.fnamemodify(args[1], ':p'))
        end

        ask_file('Compare with: ', source().files(r)[1] or '', compare_with)
      end)
    end,
  },
  save = {
    desc = "Save the running app's spec to a file (YAML, or JSON for a .json name)",
    impl = function(args)
      local r = root()

      source().fetch_live(r, function(live, err)
        if not live then
          util.warn('No running app: ' .. tostring(err))
          return
        end

        local function write(path)
          local text = path:match('%.json$') and yaml().encode_json(live.doc) or yaml().encode(live.doc)
          util.write_file(path, text)
          vim.cmd.edit(vim.fn.fnameescape(path))
          util.notify('Saved the spec of ' .. live.origin)
        end

        if args[1] then
          return write(vim.fn.fnamemodify(args[1], ':p'))
        end

        ask_file('Save to: ', vim.fs.joinpath(r, 'src', 'main', 'resources', 'static', 'openapi.yaml'), write)
      end)
    end,
  },
  build = {
    desc = "Write the spec at build time with springdoc's Maven or Gradle plugin",
    impl = function()
      local r = root()
      local plugins = require('java-tools.tools.openapi.plugins')

      if plugins.configured(r) then
        return plugins.run(r)
      end

      local docs_url = source().base_urls(r)[1] .. source().docs_path(r)

      vim.ui.select({ 'Add the springdoc build plugin, then run it', 'Cancel' }, {
        prompt = 'The build has no springdoc plugin',
      }, function(choice)
        if choice and choice:match('^Add') then
          plugins.add(r, docs_url, function(ok)
            if ok then
              plugins.run(r)
            end
          end)
        end
      end)
    end,
  },
  springdoc = {
    desc = 'Add springdoc to the project, from Maven Central',
    impl = function()
      local r = root()

      if source().has_springdoc(r) then
        util.notify('The project already has springdoc')
        return
      end

      local build = require('java-tools.core.project').get(r).build
      local artifact = source().springdoc_artifact(r)

      if build == 'maven' then
        require('java-tools.tools.maven.actions').add { artifact }
      elseif build == 'gradle' then
        require('java-tools.tools.gradle.actions').add { artifact }
      else
        util.error('Not a Maven or Gradle project')
      end
    end,
  },
  http = {
    desc = 'Write an .http file with a request for every endpoint',
    impl = function(args)
      with_spec(function(spec, r)
        local function write(path)
          local text, count = require('java-tools.tools.openapi.requests').text(spec.doc)
          util.write_file(path, text)
          vim.cmd.edit(vim.fn.fnameescape(path))
          util.notify(('%d requests from %s'):format(count, spec.origin))
        end

        if args[1] then
          return write(vim.fn.fnamemodify(args[1], ':p'))
        end

        ask_file('Write requests to: ', vim.fs.joinpath(r, 'http', 'api.http'), write)
      end)
    end,
  },
  generate = {
    desc = 'Controller interfaces and models from a spec, with OpenAPI Generator',
    impl = function(args)
      local r = root()

      local function run(spec_file, package)
        local progress = require('java-tools.core.progress')
        local token = progress.begin('OpenAPI Generator: ' .. vim.fs.basename(spec_file))

        require('java-tools.tools.openapi.generator').generate(r, spec_file, package, function(written, rest)
          if not written then
            progress.finish(token, 'OpenAPI Generator failed: ' .. tostring(rest), true)
            return
          end

          local msg = ('Generated %d files in %s'):format(#written, package)

          if #rest > 0 then
            msg = msg .. (', left %d existing ones alone'):format(#rest)
          end

          progress.finish(token, msg)
        end)
      end

      local function ask_package(spec_file)
        if args[2] then
          return run(spec_file, args[2])
        end

        require('java-tools.java.index').ready(r, function()
          prompt({ prompt = 'Package: ', default = (app_package(r) or 'com.example') .. '.openapi' }, function(pkg)
            if pkg and pkg ~= '' then
              run(spec_file, pkg)
            end
          end)
        end)
      end

      if args[1] then
        return ask_package(vim.fn.fnamemodify(args[1], ':p'))
      end

      ask_file('Spec file: ', source().files(r)[1] or '', ask_package)
    end,
  },
  validate = {
    desc = 'Lint a spec file with Redocly',
    impl = function(args)
      if vim.fn.executable('redocly') ~= 1 then
        util.warn('Redocly is not installed. npm install -g @redocly/cli adds it.')
        return
      end

      local r = root()

      local function lint(file)
        vim.system({ 'redocly', 'lint', '--format', 'stylish', file }, { text = true }, function(res)
          vim.schedule(function()
            local out = (res.stdout or '') .. (res.stderr or '')
            util.scratch('java-tools://openapi-lint', vim.split(out, '\n', { plain = true }))
          end)
        end)
      end

      if args[1] then
        return lint(vim.fn.fnamemodify(args[1], ':p'))
      end

      ask_file('Spec file: ', source().files(r)[1] or '', lint)
    end,
  },
}

M.keys = {
  { 'oo', 'spec' },
  { 'op', 'preview' },
  { 'od', 'diff' },
  { 'os', 'save' },
  { 'ob', 'build' },
  { 'oa', 'springdoc' },
  { 'oh', 'http' },
  { 'og', 'generate' },
  { 'ov', 'validate' },
}

return M
