-- Helpers for the specs of the modern tool: a project with a Java version, the rules run over
-- a source, a fix applied to it, and javac to prove the result compiles.
local analysis = require('java-tools.tools.concurrency.analysis')
local assert = require('luassert')
local fixture = require('spec.support.fixture')

local M = {}

local roots = {} ---@type table<string, string>

---The pom of a project whose Java version is set. `nil` leaves it unset.
---@param java integer|nil
---@return string
function M.pom(java)
  if not java then
    return fixture.text('modern/pom-no-java.xml')
  end

  return (fixture.text('modern/pom.xml'):gsub('@JAVA@', tostring(java)))
end

---A project folder whose pom sets the Java version, made once per version. `nil` leaves it unset.
---@param java integer|nil
---@return string
function M.project(java)
  local key = tostring(java)

  if not roots[key] then
    local root = vim.fn.tempname()

    vim.fn.mkdir(root .. '/src/main/java', 'p')
    vim.fn.writefile(vim.split(M.pom(java), '\n'), root .. '/pom.xml')
    roots[key] = root
  end

  return roots[key]
end

---The first class a source declares, qualified by its package, and its simple name.
---@param text string
---@return string qualified, string simple
local function main_class(text)
  local package = text:match('^package%s+([%w_.]+);') or text:match('\npackage%s+([%w_.]+);')
  local simple = text:match('class%s+([%w_]+)') or 'Main'

  return package and (package .. '.' .. simple) or simple, simple
end

---The file object the rules read.
---@param text string
---@param java integer|nil
---@param opts? { preview?: boolean, var?: boolean, root?: string }
---@return java-tools.concurrency.File
function M.file(text, java, opts)
  opts = opts or {}

  local root = opts.root or M.project(java)
  local f = analysis.new {
    text = text,
    lines = vim.split(text, '\n'),
    path = root .. '/src/main/java/Sample.java',
    root = root,
  }

  f.preview = opts.preview == true
  f.var = opts.var == true

  return f
end

---Problems of one rule.
---@param rule string
---@param text string
---@param java integer|nil
---@param opts? table
---@return table[]
function M.check(rule, text, java, opts)
  return require('java-tools.tools.modern.rules.' .. rule).check(M.file(text, java, opts))
end

---Codes of problems.
---@param problems table[]
---@return string[]
function M.codes(problems)
  return vim.tbl_map(function(p)
    return p.code
  end, problems)
end

---Applies offset edits, last first so earlier offsets stay right.
---@param text string
---@param edits table[]
---@return string
function M.apply(text, edits)
  local list = vim.tbl_filter(function(e)
    return not e.raw
  end, edits)

  table.sort(list, function(a, b)
    return a.s > b.s
  end)

  for _, e in ipairs(list) do
    text = text:sub(1, e.s - 1) .. e.text .. text:sub(e.e)
  end

  return text
end

---The text after the fix of the first problem of a rule.
---@param rule string
---@param text string
---@param java integer
---@param opts? table
---@return string
function M.fixed(rule, text, java, opts)
  local problems = M.check(rule, text, java, opts)

  assert.is_true(#problems > 0, 'no problem found for ' .. rule)
  assert.is_truthy(problems[1].fix)

  return M.apply(text, problems[1].fix.edits)
end

---The newest JDK found, when it can compile for `release`. The java on PATH can be older,
---like the Java 17 of a CI runner that has newer JDKs installed beside it.
---@param release integer
---@return java-tools.Jdk|nil
local function jdk_for(release)
  local newest = require('java-tools.core.runtimes').find()[1]

  return newest and newest.major >= release and newest or nil
end

---Marks the running spec pending, which ends it. Busted only gives `pending` to the spec
---function itself, so this takes it from there, two calls up. Callers must not tail call it.
---@param release integer
local function no_jdk(release)
  getfenv(3).pending(('no JDK %d or newer installed'):format(release))
end

---Compiles `text` with `javac --release` of `jdk`.
---@param jdk java-tools.Jdk
---@param text string
---@param release integer
---@param file? string Name of the file, the first class of the source by default.
---@return boolean ok, string errors, string dir
local function javac(jdk, text, release, file)
  local dir = vim.fn.tempname()
  local path = ('%s/%s.java'):format(dir, file or select(2, main_class(text)))

  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile(vim.split(text, '\n'), path)

  local cmd = { jdk.path .. '/bin/javac', '-J-Xmx256m', '--release', tostring(release), '-d', dir, path }
  local done = vim.system(cmd, { text = true }):wait()

  return done.code == 0, done.stderr or '', dir
end

---Asserts that `text` compiles on `release`. The spec is pending when no JDK can compile for it.
---@param text string
---@param release integer
---@param file? string
function M.compiles(text, release, file)
  local jdk = jdk_for(release)

  if not jdk then
    no_jdk(release)
  end

  local ok, errors = javac(jdk, text, release, file)

  assert.is_true(ok, errors .. '\n' .. text)
end

---Compiles `text`, runs its first class and gives what it printed. The spec is pending when no
---JDK can compile for `release`.
---@param text string
---@param release integer
---@return string
function M.run(text, release)
  local jdk = jdk_for(release)

  if not jdk then
    no_jdk(release)
  end

  local ok, errors, dir = javac(jdk, text, release)

  assert.is_true(ok, errors)

  local cmd = { jdk.java, '-Xmx64m', '-XX:TieredStopAtLevel=1', '-cp', dir, (main_class(text)) }

  return vim.system(cmd, { text = true }):wait().stdout
end

return M
