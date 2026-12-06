---Runs a catalog entry over a fixture the way a search does. jdtls isn't there to answer type
---questions, so a spec gives the types of the names it uses and the rules' type constraints
---are checked against those.
local M = {}

---@class java-tools.spec.SsrRun
---@field results java-tools.ssr.Result[]
---@field text string The file after the replacements and the entry's post hook.

---@class java-tools.spec.SsrOpts
---@field java? integer The project's Java major, 17 by default.
---@field types? table<string, string> The type of each name or expression that has a type constraint.

---@param results java-tools.ssr.Result[]
---@param job java-tools.ssr.Job
---@param types table<string, string>
---@return java-tools.ssr.Result[]
local function typed(results, job, types)
  local engine = require('java-tools.tools.ssr.engine')
  local kept = {}

  for _, r in ipairs(results) do
    local ok = true

    for name, v in pairs(job.rules[r.rule].pattern.vars) do
      if v.type then
        local b = r.match.binds[name]
        local ty = types[engine.span_text(r.ctx, b.s, b.e)]
        ok = ok and ty ~= nil and vim.regex(v.type):match_str(ty) ~= nil
      end
    end

    if ok then
      kept[#kept + 1] = r
    end
  end

  return kept
end

---@param id string Catalog entry.
---@param rel string Java fixture under spec/fixtures.
---@param opts? java-tools.spec.SsrOpts
---@return java-tools.spec.SsrRun
function M.run(id, rel, opts)
  opts = opts or {}
  local catalog = require('java-tools.tools.ssr.catalog')
  local engine = require('java-tools.tools.ssr.engine')
  local entry = assert(catalog.get(id), 'no entry ' .. id)
  local path = 'spec/fixtures/' .. rel
  local job = { rules = catalog.rules(entry, opts.java or 17), filter = entry.filter }
  local found

  require('java-tools.tools.ssr.run.scan').scan(job, { path }, function(results)
    found = typed(results, job, opts.types or {})
  end)

  -- A slow first slice hands the rest to the event loop.
  vim.wait(5000, function()
    return found ~= nil
  end)

  local edits = {}

  for _, r in ipairs(found) do
    edits[#edits + 1] = { s = r.ctx.toks[r.match.s].s, e = r.ctx.toks[r.match.e].e, text = r.replacement }
  end

  local old = require('java-tools.core.util').file_text(path)
  local text = engine.apply(old, edits)

  if entry.post and #edits > 0 then
    text = entry.post(text, { lombok = false, path = path })
  end

  return { results = found, text = text }
end

return M
