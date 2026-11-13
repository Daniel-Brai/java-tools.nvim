---Drives the new Java project wizard with scripted answers, without a screen, Maven Central or a build tool.
local async = require('java-tools.core.async')
local stub = require('spec.support.stub')
local util = require('java-tools.core.util')

local M = {}

---Versions the stubbed Maven Central answers with.
M.CENTRAL = {
  ['org.junit:junit-bom'] = '6.1.0',
  ['org.apache.maven.plugins:maven-compiler-plugin'] = '3.15.0',
  ['org.apache.maven.plugins:maven-surefire-plugin'] = '3.5.4',
  ['org.codehaus.mojo:exec-maven-plugin'] = '3.6.0',
}

---JDKs the wizard finds.
M.JDKS = { { major = 27 }, { major = 26 }, { major = 25 }, { major = 21 } }

---@class spec.WizardRun
---@field spec java-tools.new.Spec|nil what the questions gave
---@field ok boolean|nil whether the project was written
---@field err string|nil
---@field asked string[] the prompts, in order
---@field errors string[] what was shown as an error
---@field warnings string[]
---@field wrapper integer how many times the wrapper was asked for
---@field defaults table<string, string> the suggested answer of each input
---@field opened string|nil the folder `open_project` was given, with `start`

---Runs the wizard. Each answer is a string that picks the item or the input text, a list of
---names for a checklist, or `false` for Esc. When the answers run out the next question is Esc.
---@param answers (string|string[]|false)[]
---@param opts? { wrapper?: boolean, central?: table<string, string>, jdks?: table[], start?: boolean }
---@return spec.WizardRun
function M.run(answers, opts)
  opts = opts or {}

  local run = { asked = {}, errors = {}, warnings = {}, wrapper = 0, defaults = {} }
  local n = 0

  local function answer(prompt)
    n = n + 1
    table.insert(run.asked, prompt)

    return answers[n]
  end

  local ui = require('java-tools.core.ui')

  local restore = {
    stub.stub(ui, {
      input = function(prompt, default)
        run.defaults[prompt] = default

        return answer(prompt) or nil
      end,
      pick_one = function(items, prompt, format)
        local want = answer(prompt)

        for _, item in ipairs(items) do
          if want and (format or tostring)(item):find(want, 1, true) then
            return item
          end
        end
      end,
      pick_many = function(items, prompt, format)
        local want = answer(prompt)

        if not want then
          return nil
        end

        return vim.tbl_filter(function(item)
          return vim.tbl_contains(want, format(item))
        end, items)
      end,
    }),
    stub.stub(util, {
      error = function(msg)
        table.insert(run.errors, msg)
      end,
      warn = function(msg)
        table.insert(run.warnings, msg)
      end,
    }),
    stub.stub(require('java-tools.core.runtimes'), {
      find = function()
        return opts.jdks or M.JDKS
      end,
    }),
    stub.stub(require('java-tools.tools.maven.central'), {
      latest = function(g, a, cb)
        local found = (opts.central or M.CENTRAL)[g .. ':' .. a]
        vim.schedule(function()
          cb(found)
        end)
      end,
    }),
    stub.stub(require('java-tools.tools.new'), {
      open_project = function(dir)
        run.opened = dir
      end,
    }),
    stub.stub(require('java-tools.tools.new.java.wrapper'), {
      make = function()
        run.wrapper = run.wrapper + 1
        return opts.wrapper ~= false
      end,
    }),
  }

  local done = false

  if opts.start then
    require('java-tools.tools.new.java').start()
  else
    async.run(function()
      run.spec = require('java-tools.tools.new.java.ask').ask()

      if run.spec then
        run.ok, run.err = require('java-tools.tools.new.java').generate(run.spec)
      end

      done = true
    end)
  end

  vim.wait(5000, function()
    return done or run.opened ~= nil
  end, 5)

  for _, undo in ipairs(restore) do
    undo()
  end

  assert(done or run.opened, 'the wizard did not finish')

  return run
end

---Projects the specs and their fixtures cover. `uses` lists the libraries of each module.
M.CASES = {
  maven_app = { tool = 'Maven', shape = 'Application', name = 'greeter' },
  maven_lib = { tool = 'Maven', shape = 'Library', name = 'greeter' },
  maven_app_lib = { tool = 'Maven', shape = 'Application and library', name = 'shop' },
  maven_libs_apps = {
    tool = 'Maven',
    shape = 'Several',
    name = 'shop',
    libs = 'core, util',
    apps = 'cli, web',
    uses = { util = { 'core' }, cli = { 'core', 'util' }, web = { 'core' } },
  },
  gradle_kotlin_app = { tool = 'Gradle (Kotlin', shape = 'Application', name = 'greeter' },
  gradle_kotlin_app_lib = { tool = 'Gradle (Kotlin', shape = 'Application and library', name = 'shop' },
  gradle_groovy_lib = { tool = 'Gradle (Groovy', shape = 'Library', name = 'greeter' },
  gradle_kotlin_libs_apps = {
    tool = 'Gradle (Kotlin',
    shape = 'Several',
    name = 'shop',
    libs = 'core, util',
    apps = 'cli, web',
    uses = { util = { 'core' }, cli = { 'core', 'util' }, web = { 'core' } },
  },
  gradle_groovy_libs_apps = {
    tool = 'Gradle (Groovy',
    shape = 'Several',
    name = 'shop',
    libs = 'core, util',
    apps = 'cli, web',
    uses = { util = { 'core' }, cli = { 'core', 'util' }, web = { 'core' } },
  },
}

---The answers that make a case, ending with the folder to create it in.
---@param case table one of |CASES|
---@param parent string
---@return (string|string[])[]
function M.answers(case, parent)
  local out = { case.tool, case.shape, 'com.acme.shop', 'com.acme.shop', case.name }

  if case.libs then
    local libs, apps = vim.split(case.libs, '[, ]+'), vim.split(case.apps, '[, ]+')

    vim.list_extend(out, { case.libs, case.apps })

    for _, m in ipairs(vim.list_extend(vim.list_slice(libs), apps)) do
      -- A library is only asked about the other libraries.
      if #libs > (vim.tbl_contains(libs, m) and 1 or 0) then
        table.insert(out, case.uses[m] or {})
      end
    end
  end

  vim.list_extend(out, { 'Java 25', parent })

  return out
end

---Every file under a folder by its path inside it, each read without its final line break.
---@param dir string
---@return table<string, string>
function M.tree(dir)
  local files = {}

  for name, kind in vim.fs.dir(dir, { depth = 10 }) do
    if kind == 'file' then
      files[name] = (util.read_file(vim.fs.joinpath(dir, name)):gsub('\n$', ''))
    end
  end

  return files
end

return M
