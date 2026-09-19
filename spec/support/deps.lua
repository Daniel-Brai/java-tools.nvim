local cache = require('java-tools.tools.maven.central.cache')
local fixture = require('spec.support.fixture')
local util = require('java-tools.core.util')

local M = {}

---The recorded OSV answers the fake network replies with.
M.recorded = vim.json.decode(fixture.text('osv/recorded.json'))

---Requests the fake network has seen since the last call to `serve`.
M.requests = {}

local real_http = util.http
local real_cache_home = vim.env.XDG_CACHE_HOME
local pending = 0

---A project folder with the given files, as a map of relative path to text.
function M.project_dir(files)
  local root = vim.fn.tempname()

  for name, text in pairs(files) do
    local path = root .. '/' .. name
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    assert(util.write_file(path, text))
  end

  return root
end

---A server context for the file `name` of a project.
function M.ctx_for(root, name, text)
  return {
    buf = 0,
    root = root,
    path = root .. '/' .. name,
    lines = vim.split(text, '\n', { plain = true }),
    text = text,
    filetype = '',
  }
end

function M.project(root, extra)
  local base = { root = root, build = 'maven', build_files = { root .. '/pom.xml' }, stamp = 'a' }

  return vim.tbl_extend('force', base, extra or {})
end

---Answers OSV and Central from the recorded responses, like the network but in the next tick.
---`down` makes every request fail. `extra` adds recorded queries and advisories, `files` poms by URL.
function M.serve(opts)
  opts = opts or {}
  local extra = opts.extra or {}
  local requests = M.requests

  for i = #requests, 1, -1 do
    requests[i] = nil
  end
  pending = 0

  util.http = function(url, cb, call)
    table.insert(requests, { url = url, data = call and call.data })
    pending = pending + 1

    local body, err

    if opts.down then
      err = 'curl: (6) Could not resolve host'
    elseif call and call.data then
      local results = {}

      for _, q in ipairs(vim.json.decode(call.data).queries) do
        local key = q.package.name .. '@' .. q.version
        local ids = (extra.queries and extra.queries[key]) or M.recorded.queries[key] or {}

        table.insert(results, {
          vulns = vim.tbl_map(function(id)
            return { id = id }
          end, ids),
        })
      end

      body = vim.json.encode { results = results }
    elseif url:find('/vulns/', 1, true) then
      local id = url:match('/vulns/(.+)$')
      local raw = M.recorded.vulns[id] or (extra.vulns or {})[id]
      body, err = raw and vim.json.encode(raw), not raw and 'HTTP 404' or nil
    else
      body = (opts.files or {})[url]
      err = not body and 'HTTP 404' or nil
    end

    vim.schedule(function()
      cb(body, err)
      pending = pending - 1
    end)
  end
end

function M.settle()
  assert(vim.wait(3000, function()
    return pending == 0
  end, 10))
end

function M.whole_file()
  return { start = { line = 0, character = 0 }, ['end'] = { line = 9999, character = 0 } }
end

function M.messages(diagnostics)
  return vim.tbl_map(function(d)
    return d.message
  end, diagnostics)
end

function M.pom_url(g, a, v)
  return ('https://repo1.maven.org/maven2/%s/%s/%s/%s-%s.pom'):format(g:gsub('%.', '/'), a, v, a, v)
end

---Points the cache at a fresh folder, for a `before_each`.
function M.fresh_cache()
  vim.env.XDG_CACHE_HOME = vim.fn.tempname()
  cache.reset()
end

---Puts the real network and cache folder back, for an `after_each`.
function M.restore()
  util.http = real_http
  vim.env.XDG_CACHE_HOME = real_cache_home
  cache.reset()
end

return M
