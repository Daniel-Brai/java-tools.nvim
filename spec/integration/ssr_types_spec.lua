-- Asks a real jdtls for the hover of names of the types the ssr catalog checks, the way
-- run/types.lua does, and checks the type read from it against the catalog's regexes.
-- Runs only with JAVA_TOOLS_INTEGRATION=1 and an installed jdtls, like java_spec.lua.

local install = require('java-tools.core.install')

if os.getenv('JAVA_TOOLS_INTEGRATION') ~= '1' then
  describe('ssr types with jdtls', function()
    pending('set JAVA_TOOLS_INTEGRATION=1 to run against a real jdtls', function() end)
  end)
  return
end

if not install.path('jdtls') then
  describe('ssr types with jdtls', function()
    pending('jdtls is not installed, run :Java install', function() end)
  end)
  return
end

vim.g.java_tools = { jdtls = { jvm_args = { '-Xmx1g' } } }

local repo = vim.fn.getcwd()
vim.opt.rtp:prepend(repo)
vim.cmd('filetype plugin on')
vim.cmd('runtime plugin/java-tools.lua')

local guards = require('java-tools.tools.ssr.catalog.guards')
local types = require('java-tools.tools.ssr.run.types')

local root = vim.fn.tempname() .. '/types'
vim.fn.mkdir(vim.fs.dirname(root), 'p')
vim.system({ 'cp', '-r', repo .. '/spec/fixtures/ssr/types', root }):wait()

local REGEX = {
  optional = guards.OPTIONAL,
  map = guards.map_type(),
  map_int = guards.map_type('Integer'),
  map_long = guards.map_type('Long'),
  collection = guards.COLLECTION,
  iterator = guards.ITERATOR,
  bytes = guards.BYTES,
  boolean = guards.BOOLEAN,
  string = guards.STRING,
  file = guards.FILE_OR_NAME,
}

---What each name has to read as, which regexes take it and which turn it down.
local CASES = {
  { base = 'nick', type = 'Optional<String>', ok = { 'optional' }, no = { 'map', 'collection', 'boolean' } },
  { base = 'counts', type = 'Map<String, Integer>', ok = { 'map', 'map_int' }, no = { 'optional', 'map_long' } },
  { base = 'bytes', type = 'HashMap<String, Long>', ok = { 'map', 'map_long' }, no = { 'map_int', 'collection' } },
  { base = 'hits', type = 'ConcurrentHashMap<String, Integer>', ok = { 'map', 'map_int' }, no = { 'map_long' } },
  { base = 'names', type = 'List<String>', ok = { 'collection' }, no = { 'map', 'optional', 'iterator' } },
  { base = 'tags', type = 'Set<String>', ok = { 'collection' }, no = { 'map', 'map_int', 'iterator' } },
  { base = 'cursor', type = 'Iterator<String>', ok = { 'iterator' }, no = { 'collection', 'map' } },
  { base = 'data', type = 'byte[]', ok = { 'bytes' }, no = { 'string', 'boolean' } },
  { base = 'ready', type = 'boolean', ok = { 'boolean' }, no = { 'string' } },
  { base = 'flag', type = 'Boolean', ok = {}, no = { 'boolean' } },
  { base = 'title', type = 'String', ok = { 'string', 'file' }, no = { 'boolean', 'bytes' } },
  { base = 'file', type = 'File', ok = { 'file' }, no = { 'string' } },
}

local PARAMETERS = { nick = true, counts = true, data = true, ready = true, file = true }

local function wait(ms, cond)
  return vim.wait(ms, cond, 100)
end

---The type jdtls shows for the first `word` after `before` on a line of the buffer.
local function hovered(buf, before, word)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)

  for row, line in ipairs(lines) do
    local at = line:find(before, 1, true)

    if at then
      local col = line:find(word, at, true) - 1
      local row0, col0 = row - 1, col
      local line_text = lines[row]
      local params = {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = require('java-tools.core.util').to_lsp(line_text, row0, col0),
      }
      local client = require('java-tools.core.jdtls').client(buf)
      local raw

      -- Straight to jdtls, as run/types.lua does. The project may still be indexing at first.
      wait(60000, function()
        local res = client:request_sync('textDocument/hover', params, 10000, buf)
        raw = res and res.result
        return raw ~= nil and #(raw.contents or {}) > 0 or vim.wait(1000, function()
          return false
        end)
      end)

      local ty = types.type_from_hover(raw)

      return ty
    end
  end

  error('no line with ' .. before)
end

local function accepted(name, ty)
  return vim.regex(REGEX[name]):match_str(ty) ~= nil
end

describe('ssr types with jdtls', function()
  local buf

  setup(function()
    vim.cmd.edit(root .. '/src/main/java/com/example/types/Samples.java')
    buf = vim.api.nvim_get_current_buf()

    assert.is_true(
      wait(240000, function()
        local jdtls = require('java-tools.core.jdtls')
        local client = jdtls.client(buf)
        return client ~= nil and client.initialized and jdtls.status[client.root_dir] == 'ready'
      end),
      vim.inspect(require('java-tools.core.jdtls').status)
    )
  end)

  teardown(function()
    require('java-tools.core.jdtls').stop()
  end)

  local function check(case, word)
    local ty = hovered(buf, 'sink(' .. word .. ');', word)
    assert.equal(case.type, ty, word)

    for _, name in ipairs(case.ok) do
      assert.is_true(accepted(name, ty), ('%s should take %s'):format(name, ty))
    end

    for _, name in ipairs(case.no) do
      assert.is_false(accepted(name, ty), ('%s should turn down %s'):format(name, ty))
    end
  end

  for _, case in ipairs(CASES) do
    it('reads ' .. case.type .. ' from a field and a local', function()
      check(case, case.base .. 'Field')
      check(case, case.base .. 'Local')
    end)

    if PARAMETERS[case.base] then
      it('reads ' .. case.type .. ' from a parameter', function()
        check(case, case.base .. 'Param')
      end)
    end
  end

  it('reads the type of a method call used as a receiver', function()
    assert.equal('Map<String, Integer>', hovered(buf, 'sink(counts()', 'counts'))
    assert.equal('Set<String>', hovered(buf, 'sink(this.countsField.keySet())', 'keySet'))
    assert.equal('Iterator<String>', hovered(buf, 'sink(namesField.iterator())', 'iterator'))
  end)
end)
