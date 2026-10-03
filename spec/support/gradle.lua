local M = {}

---A project folder with the given files, as a map of relative path to text.
function M.project_dir(files)
  local root = vim.fn.tempname()

  for name, text in pairs(files) do
    local path = root .. '/' .. name
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    local f = assert(io.open(path, 'w'))
    f:write(text)
    f:close()
  end

  return root
end

---A server context for the file `name` of a project, with the cursor at `col` of `row`.
function M.ctx_for(root, name, text, row, col)
  local lines = vim.split(text, '\n', { plain = true })
  local line = lines[(row or 0) + 1] or ''

  return {
    buf = 0,
    root = root,
    path = root .. '/' .. name,
    lines = lines,
    text = text,
    row = row or 0,
    col = col or #line,
    line = line,
    before = line:sub(1, col or #line),
  }
end

function M.labels(items)
  return vim.tbl_map(function(i)
    return i.label
  end, items or {})
end

---The text a range covers on one row.
function M.text_at(lines, range)
  return lines[range.start.line + 1]:sub(range.start.character + 1, range['end'].character)
end

return M
