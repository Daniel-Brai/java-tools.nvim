---@mod java-tools.ui pickers and checklists
---
---@brief [[
---Single picks go through |vim.ui.select|, so Telescope, Snacks, fzf-lua or the
---built-in list show them, whichever you use.
---
---Picking several items opens a checklist float driven by keys:
---
---  <Space> or <Tab>  toggle the item under the cursor
---  a                 toggle all
---  <CR>              accept
---  q or <Esc>        cancel
---
---Every function here must run inside |java-tools.async| `run`.
---@brief ]]

local async = require('java-tools.core.async')

local M = {}

---Picks one item. Returns it right away when there is only one and `auto` is set.
---@generic T
---@param items T[]
---@param prompt string
---@param format? fun(item: T): string
---@param auto? boolean
---@return T|nil
function M.pick_one(items, prompt, format, auto)
  if #items == 0 then
    return nil
  end

  if auto and #items == 1 then
    return items[1]
  end

  return async.select(items, { prompt = prompt, format_item = format or tostring })
end

local ns = vim.api.nvim_create_namespace('java-tools.checklist')

---Opens the checklist float and calls back with the picked items, or nil on cancel.
---@generic T
---@param items T[]
---@param prompt string
---@param format fun(item: T): string
---@param selected fun(item: T): boolean
---@param cb fun(picked: T[]|nil)
function M.checklist(items, prompt, format, selected, cb)
  local state = {}

  for i, item in ipairs(items) do
    state[i] = selected(item) and true or false
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  local labels = {}
  local width = vim.fn.strdisplaywidth(prompt) + 4

  for i, item in ipairs(items) do
    labels[i] = format(item)
    width = math.max(width, vim.fn.strdisplaywidth(labels[i]) + 6)
  end

  width = math.min(width, math.floor(vim.o.columns * 0.8))

  local function render()
    local lines = {}

    for i, label in ipairs(labels) do
      lines[i] = (state[i] and ' [x] ' or ' [ ] ') .. label
    end

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

    for i = 1, #labels do
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 1, {
        end_col = 4,
        hl_group = state[i] and 'DiagnosticOk' or 'Comment',
      })
    end
  end

  render()

  local height = math.min(#items, math.floor(vim.o.lines * 0.7))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    style = 'minimal',
    border = 'rounded',
    width = width,
    height = math.max(height, 1),
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    title = ' ' .. prompt .. ' ',
    title_pos = 'center',
    footer = ' <Space> toggle  a all  <CR> accept  q cancel ',
    footer_pos = 'center',
  })
  vim.wo[win].cursorline = true

  local done = false

  local function finish(accept)
    if done then
      return
    end

    done = true
    pcall(vim.api.nvim_win_close, win, true)

    if not accept then
      cb(nil)
      return
    end

    local picked = {}

    for i, item in ipairs(items) do
      if state[i] then
        table.insert(picked, item)
      end
    end

    cb(picked)
  end

  local function toggle()
    local i = vim.api.nvim_win_get_cursor(win)[1]
    state[i] = not state[i]
    render()
  end

  local function map(lhs, fn)
    vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true })
  end

  map('<Space>', toggle)
  map('<Tab>', function()
    toggle()
    vim.cmd('normal! j')
  end)
  map('a', function()
    local all = not vim.iter(state):all(function(v)
      return v
    end)

    for i in ipairs(state) do
      state[i] = all
    end

    render()
  end)
  map('<CR>', function()
    finish(true)
  end)
  map('q', function()
    finish(false)
  end)
  map('<Esc>', function()
    finish(false)
  end)

  vim.api.nvim_create_autocmd('BufLeave', {
    buffer = buf,
    once = true,
    callback = function()
      finish(false)
    end,
  })
end

---Picks several items with the checklist float.
---@generic T
---@param items T[]
---@param prompt string
---@param format? fun(item: T): string
---@param selected? fun(item: T): boolean Starts checked when true. Everything starts checked by default.
---@return T[]|nil
function M.pick_many(items, prompt, format, selected)
  if #items == 0 then
    return {}
  end

  return async.await(M.checklist, items, prompt, format or tostring, selected or function()
    return true
  end)
end

---Asks for a line of text.
---@param prompt string
---@param default? string
---@return string|nil
function M.input(prompt, default)
  local value = async.input { prompt = prompt .. ': ', default = default }

  if value == nil or value == '' then
    return nil
  end

  return value
end

---Asks yes or no.
---@param prompt string
---@return boolean
function M.confirm(prompt)
  return M.pick_one({ 'Yes', 'No' }, prompt) == 'Yes'
end

return M
