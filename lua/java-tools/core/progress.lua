---@mod java-tools.progress progress messages
---
---@brief [[
---Long work (downloads, builds, imports) reports through Neovim's |progress-message|,
---so fidget.nvim, the status line or the message area shows it.
---@brief ]]

local M = {}

local SOURCE = 'java-tools'

---@param title string
---@return integer|string|nil id
function M.begin(title)
  local ok, id = pcall(vim.api.nvim_echo, { { title } }, false, {
    kind = 'progress',
    source = SOURCE,
    title = 'Java',
    status = 'running',
    percent = 0,
  })

  return ok and id or nil
end

---@param id integer|string|nil
---@param msg string
---@param percent? integer
function M.report(id, msg, percent)
  if not id then
    return
  end

  pcall(vim.api.nvim_echo, { { msg } }, false, {
    id = id,
    kind = 'progress',
    source = SOURCE,
    title = 'Java',
    status = 'running',
    percent = percent,
  })
end

---@param id integer|string|nil
---@param msg string
---@param failed? boolean
function M.finish(id, msg, failed)
  if not id then
    return
  end

  pcall(vim.api.nvim_echo, { { msg } }, true, {
    id = id,
    kind = 'progress',
    source = SOURCE,
    title = 'Java',
    status = failed and 'failed' or 'success',
    percent = 100,
  })
end

return M
