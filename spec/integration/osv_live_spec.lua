-- Asks the real OSV API about a tiny pom with a known vulnerable version, through a headless
-- Neovim without jdtls. It needs the network, so it only runs when asked:
-- JAVA_TOOLS_LIVE=1 busted spec/integration/osv_live_spec.lua

if os.getenv('JAVA_TOOLS_LIVE') ~= '1' then
  describe('OSV', function()
    pending('set JAVA_TOOLS_LIVE=1 to ask the real OSV API', function() end)
  end)
  return
end

local audit = require('java-tools.tools.maven.audit')
local fixture = require('spec.support.fixture')
local osv = require('java-tools.tools.maven.audit.osv')

local EVERYTHING = { start = { line = 0, character = 0 }, ['end'] = { line = 9999, character = 0 } }

---The context of the buffer, and the project it belongs to, once OSV has answered about its
---snakeyaml version.
local function ready(buf, root)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local ctx = {
    buf = buf,
    root = root,
    path = root .. '/pom.xml',
    lines = lines,
    text = table.concat(lines, '\n'),
    filetype = 'xml',
  }
  local v = ctx.text:match('<version>([%d.]+)</version>%s*</dependency>')
  local answered, failure = false, nil

  osv.resolve({ { g = 'org.yaml', a = 'snakeyaml', v = v } }, function(_, err)
    answered, failure = true, err
  end)

  assert(vim.wait(60000, function()
    return answered
  end, 200))
  assert.is_nil(failure)

  return ctx, { root = root, build = 'maven', build_files = { ctx.path }, stamp = 'live' }
end

describe('OSV live', function()
  local root, buf

  before_each(function()
    vim.env.XDG_CACHE_HOME = vim.fn.tempname()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, root .. '/pom.xml')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, fixture.lines('osv/vulnerable-snakeyaml.pom.xml'))
  end)

  it('reports snakeyaml 1.30 and bumps it to a version with no known vulnerability', function()
    local ctx, p = ready(buf, root)
    local found = audit.diagnostics(ctx, p)

    assert.is_true(#found >= 5)
    assert.is_truthy(found[1].message:match('^CVE%-%d+%-%d+ %(GHSA%-[%w-]+%): .+, fixed in [%d.]+$'))
    assert.are.equal(vim.lsp.protocol.DiagnosticSeverity.Warning, found[1].severity)
    assert.are.equal(9, found[1].range.start.line)

    local actions = audit.code_actions(ctx, p, EVERYTHING)

    assert.are.equal(1, #actions)
    vim.lsp.util.apply_workspace_edit(actions[1].edit, 'utf-16')
    assert.is_nil(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n'):find('1.30', 1, true))

    local after, p2 = ready(buf, root)
    assert.are.same({}, audit.diagnostics(after, p2))
  end)
end)
