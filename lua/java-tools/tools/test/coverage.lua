---@mod java-tools.tools.test.coverage line coverage
---
---@brief [[
---Runs tests with the JaCoCo agent from the vscode-java-test install, then asks
---jdtls for the coverage of each source file and marks lines in the sign column:
---covered lines green, missed lines red, partly covered branches yellow.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

M.ns = vim.api.nvim_create_namespace('java-tools.test.coverage')

---@type table<string, table> coverage detail by file uri
M.data = {}

---Folder of the coverage data of a project. jdtls reads `jacoco.exec` inside it.
---@param run java-tools.test.Run
---@return string
local function base_dir(run)
  return vim.fs.joinpath(
    vim.fn.stdpath('cache') --[[@as string]],
    'java-tools',
    'jacoco',
    vim.fn.sha256(run.root):sub(1, 8)
  )
end

---@param run java-tools.test.Run
---@return string
local function exec_file(run)
  return vim.fs.joinpath(base_dir(run), 'jacoco.exec')
end

---JVM arguments that load the agent.
---@param run java-tools.test.Run
---@return string[]
function M.vm_args(run)
  local dir = require('java-tools.core.install').path('java_test')

  if not dir then
    return {}
  end

  local agent = vim.fs.joinpath(dir, 'extension', 'server', 'jacocoagent.jar')
  local file = exec_file(run)
  vim.fn.mkdir(vim.fs.dirname(file), 'p')
  os.remove(file)

  return { ('-javaagent:%s=destfile=%s,append=false'):format(agent, file) }
end

---Draws coverage marks into a buffer.
---@param buf integer
function M.draw(buf)
  local detail = M.data[vim.uri_from_bufnr(buf)]
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)

  if not detail then
    return
  end

  local count = vim.api.nvim_buf_line_count(buf)

  for _, line in ipairs(detail.lineCoverages or detail) do
    local row = (line.lineNumber or line.line or 0) - 1

    if row >= 0 and row < count then
      local hl, text = 'DiagnosticOk', '▎'

      if (line.hit or 0) == 0 then
        hl = 'DiagnosticError'
      elseif line.branchCoverages and #line.branchCoverages > 0 then
        for _, b in ipairs(line.branchCoverages) do
          if (b.hit or 0) == 0 then
            hl = 'DiagnosticWarn'
          end
        end
      end

      pcall(vim.api.nvim_buf_set_extmark, buf, M.ns, row, 0, { sign_text = text, sign_hl_group = hl, priority = 5 })
    end
  end
end

---Loads coverage of the run and draws it in visible buffers.
---@param run java-tools.test.Run
function M.load(run)
  local file = exec_file(run)

  if not util.exists(file) then
    util.warn('No coverage data was written')
    return
  end

  local project = run.args and run.args.projectName or vim.fs.basename(run.root)
  local jdtls = require('java-tools.core.jdtls')

  jdtls.execute('vscode.java.test.jacoco.getCoverageDetail', { project, base_dir(run) }, function(err, res)
    if err or type(res) ~= 'table' then
      util.error('Could not read coverage: ' .. (err and err.message or 'no answer'))
      return
    end

    M.data = {}
    local covered, total = 0, 0

    for _, src in ipairs(res) do
      local uri = src.uriString or src.uri

      if uri then
        M.data[uri] = src

        for _, l in ipairs(src.lineCoverages or {}) do
          total = total + 1

          if (l.hit or 0) > 0 then
            covered = covered + 1
          end
        end
      end
    end

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) then
        M.draw(buf)
      end
    end

    if not M.autocmd then
      M.autocmd = vim.api.nvim_create_autocmd('BufWinEnter', {
        pattern = '*.java',
        callback = function(a)
          M.draw(a.buf)
        end,
      })
    end

    util.notify(('Coverage: %d of %d lines (%.0f%%)'):format(covered, total, total > 0 and covered / total * 100 or 0))
  end, run.buf)
end

function M.clear()
  M.data = {}

  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
    end
  end

  if M.autocmd then
    pcall(vim.api.nvim_del_autocmd, M.autocmd)
    M.autocmd = nil
  end
end

return M
