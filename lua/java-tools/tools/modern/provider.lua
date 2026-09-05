---@mod java-tools.tools.modern.provider modern Java hints and fixes
---
---@brief [[
---Runs the rules over a buffer and answers as hints and quick fixes. The rules live in
---`rules/`, each answering with problems in file offsets, and each judged by the Java
---version of the project, so nothing newer than the project compiles is suggested.
---
---Results are cached per buffer for a change of the text, the build files and the
---project index, and dropped when the buffer goes away.
---
---`fix_all` collects the fixes that are safe everywhere, skips any that overlaps one it
---already took and gives them as one edit, for the code action and `:Java modern file`.
---@brief ]]

local analysis = require('java-tools.tools.concurrency.analysis')
local lsputil = require('java-tools.java.lsputil')

local M = {}

local RULES = { 'instanceof', 'switch', 'patterns', 'records', 'textblock', 'var', 'sealed', 'small', 'literals' }

local SOURCE = 'modern'

local cache = require('java-tools.core.server').track {} ---@type table<integer, { key: string, value: table[] }>

---Whether the `var` hint is turned on in the config.
---@return boolean
local function var_enabled()
  return require('java-tools.config.internal').tool('modern').var == true
end

---@param ctx java-tools.server.Ctx
---@return string
local function cache_key(ctx)
  local index = require('java-tools.java.index')
  local generation = index.is_built(ctx.root) and index.get(ctx.root).generation or 0
  local stamp = require('java-tools.core.project').get(ctx.root).stamp

  return ('%d:%s:%d:%s'):format(ctx.tick, stamp, generation, tostring(var_enabled()))
end

---Edits of a fix as LSP text edits.
---@param ctx java-tools.server.Ctx
---@param edits table[]
---@return lsp.TextEdit[]
local function text_edits(ctx, edits)
  local out = {}

  for _, edit in ipairs(edits) do
    out[#out + 1] = edit.raw
      or {
        range = lsputil.range(ctx.starts, ctx.lines, edit.s, edit.e),
        newText = edit.text,
      }
  end

  return out
end

---Problems of the buffer with LSP ranges, and their fixes with the edits both ways.
---@param ctx java-tools.server.Ctx
---@return { range: lsp.Range, severity: integer, message: string, code: string, fix?: table }[]
local function problems(ctx)
  local key = cache_key(ctx)
  local hit = cache[ctx.buf]

  if hit and hit.key == key then
    return hit.value
  end

  local file = analysis.new(ctx)
  file.preview = require('java-tools.tools.concurrency.preview').enabled(ctx.root)
  file.var = var_enabled()

  local out = {}
  local uri = vim.uri_from_bufnr(ctx.buf)

  for _, name in ipairs(RULES) do
    for _, p in ipairs(require('java-tools.tools.modern.rules.' .. name).check(file)) do
      local fix = p.fix
        and {
          title = p.fix.title,
          bulk = p.fix.bulk ~= false,
          edits = p.fix.edits,
          edit = { changes = { [uri] = text_edits(ctx, p.fix.edits) } },
        }

      out[#out + 1] = {
        range = lsputil.range(ctx.starts, ctx.lines, p.s, p.e + 1),
        severity = p.severity,
        message = p.message,
        code = p.code,
        fix = fix,
      }
    end
  end

  cache[ctx.buf] = { key = key, value = out }

  return out
end

---@param ctx java-tools.server.Ctx
---@return lsp.Diagnostic[]|nil
function M.diagnostics(ctx)
  if ctx.filetype ~= 'java' then
    return nil
  end

  local out = {}

  for _, p in ipairs(problems(ctx)) do
    out[#out + 1] = { range = p.range, severity = p.severity, message = p.message, code = p.code, source = SOURCE }
  end

  return out
end

---Whether two offset edits touch the same text. Inserting at an edge is no conflict.
---@param a table
---@param b table
---@return boolean
local function conflict(a, b)
  if a.s == a.e or b.s == b.e then
    local point, other = a, b

    if b.s == b.e then
      point, other = b, a
    end

    return other.s < point.s and point.s < other.e
  end

  return a.s < b.e and b.s < a.e
end

---Key of an edit, to take the same edit of two fixes once.
---@param edit table
---@return string
local function edit_key(edit)
  return edit.raw and vim.inspect(edit.raw) or ('%d:%d:%s'):format(edit.s, edit.e, edit.text)
end

---First offset of a fix.
---@param p table
---@return integer
local function first_offset(p)
  local first = math.huge

  for _, edit in ipairs(p.fix.edits) do
    first = math.min(first, edit.s or math.huge)
  end

  return first
end

---Whether a fix can be taken beside the edits already taken.
---@param fix table
---@param taken table[]
---@return boolean
local function fits(fix, taken)
  for _, edit in ipairs(fix.edits) do
    for _, other in ipairs(taken) do
      if edit.s and other.s and conflict(edit, other) and edit_key(edit) ~= edit_key(other) then
        return false
      end
    end
  end

  return true
end

---One code action that applies every fix that is safe in the whole file.
---@param ctx java-tools.server.Ctx
---@return { title: string, kind: string, edit: table, count: integer }|nil
function M.fix_all(ctx)
  local list = vim.tbl_filter(function(p)
    return p.fix and p.fix.bulk
  end, problems(ctx))

  table.sort(list, function(a, b)
    return first_offset(a) < first_offset(b)
  end)

  local taken, seen, count = {}, {}, 0

  for _, p in ipairs(list) do
    if fits(p.fix, taken) then
      count = count + 1

      for _, edit in ipairs(p.fix.edits) do
        if not seen[edit_key(edit)] then
          seen[edit_key(edit)] = true
          taken[#taken + 1] = edit
        end
      end
    end
  end

  if count == 0 then
    return nil
  end

  local uri = vim.uri_from_bufnr(ctx.buf)
  local title = count == 1 and 'Modernize this file (1 change)' or ('Modernize this file (%d changes)'):format(count)

  local edit = { changes = { [uri] = text_edits(ctx, taken) } }

  return { title = title, kind = 'source.fixAll', edit = edit, count = count }
end

---@param ctx java-tools.server.Ctx
---@param range lsp.Range
---@return lsp.CodeAction[]|nil
function M.code_actions(ctx, range)
  if ctx.filetype ~= 'java' then
    return nil
  end

  local out = {}

  for _, p in ipairs(problems(ctx)) do
    if p.fix and lsputil.overlaps(p.range, range) then
      out[#out + 1] = {
        title = p.fix.title,
        kind = 'quickfix',
        diagnostics = {
          { range = p.range, severity = p.severity, message = p.message, code = p.code, source = SOURCE },
        },
        edit = p.fix.edit,
      }
    end
  end

  local all = M.fix_all(ctx)

  if all then
    all.count = nil
    out[#out + 1] = all
  end

  return out
end

return M
