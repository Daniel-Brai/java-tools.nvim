---@mod java-tools.tools.run.play.click clicking the lens
---
---@brief [[
---Neovim draws code lenses as virtual lines, which a mouse click only turns into a click on
---the line below. This module sets a `<LeftMouse>` mapping on Java buffers that tells the two
---apart: a click on the lens line runs the lens under the pointer (Run or Debug), and a click
---in the sign or number column of the line of a main runs it. Every other click does what it
---always did, including a click on the code of that line.
---
---It also turns code lenses on for Java buffers, which Neovim leaves off. Set `tools.run.lens`
---to false to keep them off and `tools.run.click` to false to keep the mouse as it is.
---@brief ]]

local config = require('java-tools.config.internal')
local lens = require('java-tools.tools.run.play.lens')

local M = {}

local COMMANDS = { [lens.RUN] = true, [lens.DEBUG] = true }

---The lenses of a row as Neovim shows them, left to right, those of other servers too.
---@param buf integer
---@param row integer 0-based
---@return { client: vim.lsp.Client, lens: lsp.CodeLens }[]
local function row_lenses(buf, row)
  local found = {}

  for _, hit in ipairs(vim.lsp.codelens.get { bufnr = buf }) do
    local l = hit.lens

    if l.range.start.line == row and l.command then
      table.insert(found, { client = vim.lsp.get_client_by_id(hit.client_id), lens = l })
    end
  end

  table.sort(found, function(a, b)
    return a.lens.range.start.character < b.lens.range.start.character
  end)

  return found
end

---The lens at a cell of the lens line. Neovim draws the indent of the first lens, then each
---title with ` | ` between them. A cell before a title or after the last one picks the nearest.
---@param found { lens: lsp.CodeLens }[]
---@param cell integer 0-based cell of the line text
---@return integer index
local function at_cell(found, cell)
  local from = found[1].lens.range.start.character
  local sep = vim.fn.strdisplaywidth(' | ')

  for i, f in ipairs(found) do
    local to = from + vim.fn.strdisplaywidth(f.lens.command.title)

    if cell < to + sep / 2 or i == #found then
      return i
    end

    from = to + sep
  end

  return #found
end

---What a mouse click lands on: a Run or Debug lens, or nil for any other click, a lens of
---another server included.
---@param pos table getmousepos()
---@return { client: vim.lsp.Client, lens: lsp.CodeLens }|nil
function M.hit(pos)
  if pos.winid == 0 or pos.line == 0 then
    return nil
  end

  local buf = vim.api.nvim_win_get_buf(pos.winid)
  local found = row_lenses(buf, pos.line - 1)
  local ours = vim.tbl_filter(function(f)
    return COMMANDS[f.lens.command.command]
  end, found)

  if #ours == 0 then
    return nil
  end

  local info = vim.fn.getwininfo(pos.winid)[1]
  local text_row = vim.fn.screenpos(pos.winid, pos.line, 1).row

  if pos.screenrow < text_row then
    local left = vim.api.nvim_win_call(pos.winid, function()
      return vim.fn.winsaveview().leftcol
    end)

    local hit = found[at_cell(found, pos.wincol - 1 - info.textoff + left)]

    return COMMANDS[hit.lens.command.command] and hit or nil
  elseif pos.wincol <= info.textoff then
    return ours[1]
  end
end

---The mapping: runs the lens that was clicked, and clicks as usual either way.
---@return string
function M.click()
  local hit = M.hit(vim.fn.getmousepos())

  if hit then
    local buf = vim.api.nvim_get_current_buf()

    vim.schedule(function()
      hit.client:exec_cmd(hit.lens.command, { bufnr = buf })
    end)
  end

  return '<LeftMouse>'
end

---Sets lenses and the click on Java buffers the in-process server attaches to.
function M.setup()
  vim.api.nvim_create_autocmd('LspAttach', {
    group = vim.api.nvim_create_augroup('java-tools.run.click', { clear = true }),
    callback = function(args)
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      local opts = config.tool('run')

      if not client or client.name ~= 'java-tools' or vim.bo[args.buf].filetype ~= 'java' then
        return
      end

      if opts.lens ~= false then
        vim.lsp.codelens.enable(true, { bufnr = args.buf })
      end

      if opts.lens ~= false and opts.click ~= false then
        vim.keymap.set('n', '<LeftMouse>', M.click, {
          buffer = args.buf,
          expr = true,
          desc = 'Java: click Run or Debug above a main',
        })
      end
    end,
  })
end

return M
