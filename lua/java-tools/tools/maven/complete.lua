---@mod java-tools.tools.maven.complete build file completion and hints
---
---@brief [[
---Completion of groupId, artifactId and version from Maven Central in pom.xml,
---build.gradle and build.gradle.kts, hints on versions with a newer release, and a
---code action to upgrade one.
---
---It never waits on the network: it answers from the cache and fetches in the
---background, and the next keystroke or the next diagnostics pass gets the result.
---@brief ]]

local central = require('java-tools.tools.maven.central')
local pom = require('java-tools.tools.maven.pom')

local M = {}

local KIND = vim.lsp.protocol.CompletionItemKind

---Asks the client to complete again once background data arrives.
local function retrigger()
  vim.schedule(function()
    local mode = vim.api.nvim_get_mode().mode

    if mode:sub(1, 1) == 'i' then
      local ok, cmp = pcall(require, 'cmp')

      if ok and cmp.visible and cmp.complete then
        cmp.complete()
        return
      end

      local ok2, blink = pcall(require, 'blink.cmp')

      if ok2 and blink.show then
        blink.show()
      end
    end
  end)
end

---@param ctx java-tools.server.Ctx
---@param start_col integer 0-based byte column where the replaced word starts
---@param labels { label: string, detail?: string, sort?: string }[]
---@param kind integer
---@return lsp.CompletionItem[]
local function items(ctx, start_col, labels, kind)
  local util = require('java-tools.core.util')
  local range = {
    start = util.to_lsp(ctx.line, ctx.row, start_col),
    ['end'] = util.to_lsp(ctx.line, ctx.row, ctx.col),
  }
  local out = {}

  for i, l in ipairs(labels) do
    table.insert(out, {
      label = l.label,
      kind = kind,
      detail = l.detail,
      sortText = l.sort or ('%05d'):format(i),
      filterText = l.label,
      textEdit = { range = range, newText = l.label },
    })
  end

  return out
end

---The open element the cursor is in, in XML: its name and the text typed so far.
---@param before_text string all text before the cursor
---@return string|nil tag, string prefix
local function xml_context(before_text)
  local tag, prefix = before_text:match('<([%w.-]+)>([^<>]*)$')
  return tag, prefix or ''
end

---Siblings of the element at the cursor: text of the enclosing <dependency> or <plugin>.
---@param text string whole buffer
---@param offset integer byte offset of the cursor
---@return string block
local function enclosing_block(text, offset)
  local before = text:sub(1, offset)
  local after = text:sub(offset + 1)
  local open = 0

  for _, tag in ipairs { 'dependency', 'plugin', 'parent', 'extension' } do
    local s = before:match('.*()<' .. tag .. '>')

    if s and s > open then
      open = s
    end
  end

  local close = after:find('</[%w]+>%s*\n%s*</') or #after

  return text:sub(open, offset + close)
end

---@param ctx java-tools.server.Ctx
---@return integer
local function cursor_offset(ctx)
  local offset = 0

  for i = 1, ctx.row do
    offset = offset + #ctx.lines[i] + 1
  end

  return offset + ctx.col
end

---Completion in pom.xml.
---@param ctx java-tools.server.Ctx
---@return lsp.CompletionItem[]|nil
function M.pom(ctx)
  local offset = cursor_offset(ctx)
  local tag, prefix = xml_context(ctx.text:sub(1, offset))

  if tag ~= 'groupId' and tag ~= 'artifactId' and tag ~= 'version' then
    return nil
  end

  local start_col = ctx.col - #prefix
  local block = enclosing_block(ctx.text, offset)
  local g = block:match('<groupId>%s*([^<%s]+)%s*</groupId>')
  local a = block:match('<artifactId>%s*([^<%s]+)%s*</artifactId>')

  if tag == 'groupId' then
    if #prefix < 2 then
      return nil
    end

    local res = central.peek_search('g:' .. prefix .. '*', { rows = 100 }, retrigger)

    if not res then
      return {}
    end

    local groups, seen = {}, {}

    for _, r in ipairs(res) do
      if not seen[r.g] then
        seen[r.g] = true
        table.insert(groups, { label = r.g })
      end
    end

    return items(ctx, start_col, groups, KIND.Module)
  elseif tag == 'artifactId' then
    local res

    if g then
      res = central.peek_search('g:' .. g, { rows = 200 }, retrigger)
    elseif #prefix >= 2 then
      res = central.peek_search(prefix, { rows = 60 }, retrigger)
    end

    if not res then
      return {}
    end

    local out = {}

    for _, r in ipairs(res) do
      table.insert(out, { label = r.a, detail = r.g .. ':' .. r.a .. ':' .. (r.v or '') })
    end

    return items(ctx, start_col, out, KIND.Module)
  else
    if not (g and a) then
      return nil
    end

    local versions = central.peek_versions(g, a, retrigger)

    if not versions then
      return {}
    end

    local latest = central.latest_stable(versions)
    local out = {}

    for _, v in ipairs(versions) do
      table.insert(out, { label = v, detail = v == latest and 'latest' or nil })
    end

    return items(ctx, start_col, out, KIND.Value)
  end
end

---Completion inside a Gradle dependency string: 'group:artifact:version'.
---@param ctx java-tools.server.Ctx
---@return lsp.CompletionItem[]|nil
function M.gradle(ctx)
  local quote_col, coord = ctx.before:match('()[\'"]([%w._:%-]*)$')

  if not quote_col then
    return nil
  end

  -- Only in dependency declarations.
  local head = ctx.before:sub(1, quote_col - 1)

  if not head:match('[%a]+%s*%(?%s*$') and not head:match('platform%s*%(%s*$') then
    return nil
  end

  local parts = vim.split(coord, ':', { plain = true })
  local seg_start = ctx.col - #parts[#parts]

  if #parts == 1 then
    if #coord < 2 then
      return nil
    end

    local res = central.peek_search(coord, { rows = 40 }, retrigger)

    if not res then
      return {}
    end

    local out = {}

    for _, r in ipairs(res) do
      table.insert(out, { label = r.g .. ':' .. r.a, detail = r.v })
    end

    return items(ctx, ctx.col - #coord, out, KIND.Module)
  elseif #parts == 2 then
    local res = central.peek_search('g:' .. parts[1], { rows = 200 }, retrigger)

    if not res then
      return {}
    end

    local out = {}

    for _, r in ipairs(res) do
      table.insert(out, { label = r.a, detail = r.v })
    end

    return items(ctx, seg_start, out, KIND.Module)
  else
    local versions = central.peek_versions(parts[1], parts[2], retrigger)

    if not versions then
      return {}
    end

    local latest = central.latest_stable(versions)
    local out = {}

    for _, v in ipairs(versions) do
      table.insert(out, { label = v, detail = v == latest and 'latest' or nil })
    end

    return items(ctx, seg_start, out, KIND.Value)
  end
end

---Hints on versions with a newer stable release. Uses cached versions, fetching
---missing ones in the background and diagnosing again when they arrive.
---@param ctx java-tools.server.Ctx
---@return lsp.Diagnostic[]
function M.pom_hints(ctx)
  local info = pom.read(ctx.text)
  local util = require('java-tools.core.util')
  local out = {}
  local pending = false

  local list = vim.list_extend(vim.list_extend({}, info.deps), info.plugins)

  for _, d in ipairs(list) do
    local vnode = pom.child(d.node, 'version')
    local current = vnode and pom.resolve(info, vnode.text)

    -- Literal versions only: a ${property} is upgraded through `:Java maven upgrade`.
    if vnode and vnode.text_s and current and not (vnode.text or ''):find('${', 1, true) and d.g ~= '' then
      local versions = central.peek_versions(d.g, d.a, function()
        if not pending then
          pending = true
          vim.defer_fn(function()
            require('java-tools.core.server').diagnose(ctx.buf)
          end, 200)
        end
      end)
      local latest = versions and central.latest_stable(versions, current)

      if latest and central.compare(latest, current) > 0 then
        local row, col = util.offset_to_pos(ctx.text, vnode.text_s)
        local erow, ecol = util.offset_to_pos(ctx.text, vnode.text_e + 1)
        table.insert(out, {
          range = {
            start = util.to_lsp(ctx.lines[row + 1], row, col),
            ['end'] = util.to_lsp(ctx.lines[erow + 1], erow, ecol),
          },
          severity = vim.lsp.protocol.DiagnosticSeverity.Hint,
          source = 'java-tools',
          code = 'outdated',
          message = ('%s:%s %s is available'):format(d.g, d.a, latest),
          data = { latest = latest, g = d.g, a = d.a },
        })
      end
    end
  end

  return out
end

---Code actions for outdated-version hints under the cursor.
---@param ctx java-tools.server.Ctx
---@param range lsp.Range
---@return lsp.CodeAction[]
function M.pom_actions(ctx, range)
  local out = {}

  for _, d in ipairs(M.pom_hints(ctx)) do
    if d.range.start.line <= range['end'].line and d.range['end'].line >= range.start.line then
      table.insert(out, {
        title = ('Upgrade %s to %s'):format(d.data.a, d.data.latest),
        kind = 'quickfix',
        diagnostics = { d },
        edit = { changes = { [vim.uri_from_bufnr(ctx.buf)] = { { range = d.range, newText = d.data.latest } } } },
      })
    end
  end

  return out
end

return M
