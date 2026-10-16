local analysis = require('java-tools.tools.concurrency.analysis')
local fixture = require('spec.support.fixture')

local M = {}

M.RULES = { 'structured', 'migrate', 'virtual', 'executors', 'futures', 'spring', 'reactor' }

---A Spring Boot parent and the web starter, as extra XML for a pom.
M.BOOT = fixture.text('concurrency/boot-parent.xml')

---A Maven fragment that turns preview features on for the compiler and the test runs.
M.PREVIEW_FLAGS = fixture.text('concurrency/preview-flags.xml')

---A Maven fragment that turns preview features on for the compiler only.
M.PREVIEW_COMPILER_ONLY = fixture.text('concurrency/preview-compiler-only.xml')

---A project on disk: a pom.xml with the Java version and extra XML inside <project>, or a Gradle build.
---@param java integer
---@param extra? string
---@param build_text? string Text of a build.gradle.kts, used instead of the pom.
---@return string root
function M.project(java, extra, build_text)
  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. '/src/main/java', 'p')
  vim.fn.mkdir(root .. '/src/main/resources', 'p')

  if build_text then
    vim.fn.writefile(vim.split(build_text, '\n'), root .. '/build.gradle.kts')
  else
    local pom = fixture
      .text('concurrency/pom.xml')
      :gsub('@EXTRA@', function()
        return extra or ''
      end)
      :gsub('@JAVA@', tostring(java))
    vim.fn.writefile(vim.split(pom, '\n'), root .. '/pom.xml')
  end

  return root
end

local function file_of(root, text)
  return analysis.new {
    text = text,
    lines = vim.split(text, '\n'),
    path = root .. '/src/main/java/Subject.java',
    root = root,
  }
end

---Runs the named rules (all of them by default) over a Java source in a project.
---@param text string
---@param root string
---@param only? string[]
---@return table[]
function M.check(text, root, only)
  local out = {}

  for _, name in ipairs(only or M.RULES) do
    vim.list_extend(out, require('java-tools.tools.concurrency.rules.' .. name).check(file_of(root, text)))
  end

  return out
end

function M.by_code(problems, code)
  for _, p in ipairs(problems) do
    if p.code == code then
      return p
    end
  end
end

function M.codes(problems)
  return vim.tbl_map(function(p)
    return p.code
  end, problems)
end

---Applies the offset edits of one file, last first so earlier offsets stay right.
function M.apply(text, edits)
  edits = vim.tbl_filter(function(e)
    return not e.path and not e.raw
  end, edits)
  table.sort(edits, function(a, b)
    return a.s > b.s
  end)

  for _, e in ipairs(edits) do
    text = text:sub(1, e.s - 1) .. e.text .. text:sub(e.e)
  end

  return text
end

---The source after the quick fix of one problem code.
function M.fixed(text, root, code)
  local p = M.by_code(M.check(text, root), code)
  assert(p and p.fix, 'no fix for ' .. code)

  return M.apply(text, p.fix.edits)
end

return M
