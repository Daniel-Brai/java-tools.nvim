---@mod java-tools.tools.maven.central Maven Central client
---
---@brief [[
---Searches Maven Central and reads artifact versions from `maven-metadata.xml`.
---Results are cached in memory and on disk (stdpath('cache')/java-tools/central)
---for a day, so completion and upgrade checks don't hit the network twice.
---
---The Maven and Gradle tools share it.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

M.SEARCH = 'https://central.sonatype.com/solrsearch/select'
M.REPO = 'https://repo1.maven.org/maven2/'

local DAY = 24 * 3600
local CACHE = vim.fs.joinpath(vim.fn.stdpath('cache') --[[@as string]], 'java-tools', 'central')

local memory = {} ---@type table<string, { at: number, value: any }>

---@param key string
---@return string
local function cache_file(key)
  return vim.fs.joinpath(CACHE, (key:gsub('[^%w._-]', '_')) .. '.json')
end

---@param key string
---@param ttl number seconds
---@return any|nil
local function cached(key, ttl)
  local now = os.time()
  local hit = memory[key]

  if hit and now - hit.at < ttl then
    return hit.value
  end

  local file = cache_file(key)
  local mtime = util.mtime(file)

  if mtime and now - mtime < ttl then
    local value = util.json(util.read_file(file))

    if value ~= nil then
      memory[key] = { at = mtime, value = value }
      return value
    end
  end
end

---@param key string
---@param value any
local function store(key, value)
  memory[key] = { at = os.time(), value = value }
  pcall(util.write_file, cache_file(key), vim.json.encode(value))
end

---@class java-tools.Artifact
---@field g string groupId
---@field a string artifactId
---@field v string latest version
---@field p? string packaging

---URL-encodes a query value.
---@param s string
---@return string
function M.encode(s)
  return (s:gsub('[^%w%-._~]', function(c)
    return ('%%%02X'):format(c:byte())
  end))
end

---Searches Central. `q` can be a word, `g:group`, `a:artifact` or `group:artifact`.
---@param q string
---@param cb fun(results: java-tools.Artifact[], err: string|nil)
---@param opts? { rows?: integer, packaging?: string }
function M.search(q, cb, opts)
  opts = opts or {}
  q = vim.trim(q)

  if q == '' then
    return cb {}
  end

  local query = q
  -- `group:artifact` typed by a person, but not a Solr field query like `g:x` or `a:*y*`.
  local g, a = q:match('^([%w._-]+):([%w._-]*)$')

  if g and (g == 'g' or g == 'a' or g == 'p' or g == 'v' or g == 'id') then
    g = nil
  end

  if g then
    query = 'g:' .. g .. (a ~= '' and (' AND a:' .. a .. '*') or '')
  end

  if opts.packaging then
    query = 'p:' .. opts.packaging .. ' AND ' .. query
  end

  local key = 'search-' .. query .. '-' .. (opts.rows or 30)
  local hit = cached(key, DAY)

  if hit then
    return cb(hit)
  end

  local url = ('%s?q=%s&rows=%d&wt=json'):format(M.SEARCH, M.encode(query), opts.rows or 30)

  util.http(url, function(body, err)
    if err then
      return cb({}, err)
    end

    local data = util.json(body)
    local out = {}

    for _, d in ipairs(vim.tbl_get(data or {}, 'response', 'docs') or {}) do
      table.insert(out, { g = d.g, a = d.a, v = d.latestVersion or d.v, p = d.p })
    end

    store(key, out)
    cb(out)
  end)
end

---Whether a version looks like a pre-release or snapshot.
---@param v string
---@return boolean
function M.is_prerelease(v)
  local l = v:lower()

  return l:find('snapshot', 1, true) ~= nil
    or l:match('[%.%-_]?alpha') ~= nil
    or l:match('[%.%-_]?beta') ~= nil
    or l:match('[%.%-_]rc[%d%.]*') ~= nil
    or l:match('%-rc$') ~= nil
    or l:match('[%.%-_]m%d+$') ~= nil
    or l:match('[%.%-_]cr%d*$') ~= nil
    or l:match('[%.%-_]ea$') ~= nil
    or l:match('[%.%-_]preview') ~= nil
    or l:match('[%.%-_]dev') ~= nil
    or l:match('[%.%-_]b%d+$') ~= nil
end

---Splits a version into comparable parts: numbers compare as numbers, words as words.
---@param v string
---@return (string|number)[]
local function parts(v)
  local out = {}

  for piece in v:gmatch('[^%.%-_+]+') do
    local n = tonumber(piece)

    if n then
      table.insert(out, n)
    else
      local num, rest = piece:match('^(%d+)(.*)$')

      if num then
        table.insert(out, tonumber(num))
        table.insert(out, rest:lower())
      else
        table.insert(out, piece:lower())
      end
    end
  end

  return out
end

---Compares two Maven versions. Returns -1, 0 or 1.
---@param a string
---@param b string
---@return integer
function M.compare(a, b)
  local pa, pb = parts(a), parts(b)
  local final = { final = true, release = true, ga = true }

  for i = 1, math.max(#pa, #pb) do
    local x, y = pa[i], pb[i]

    if x == nil then
      -- `1.0` against `1.0.1` or `1.0-RC1`: a word suffix is older, a number is newer.
      if type(y) == 'string' and not final[y] then
        return 1
      end

      return -1
    elseif y == nil then
      if type(x) == 'string' and not final[x] then
        return -1
      end

      return 1
    elseif type(x) ~= type(y) then
      return type(x) == 'number' and 1 or -1
    elseif x ~= y then
      return x < y and -1 or 1
    end
  end

  return 0
end

---Every published version of an artifact, newest first.
---@param g string
---@param a string
---@param cb fun(versions: string[], err: string|nil)
function M.versions(g, a, cb)
  local key = 'versions-' .. g .. '-' .. a
  local hit = cached(key, DAY)

  if hit then
    return cb(hit)
  end

  local url = M.REPO .. g:gsub('%.', '/') .. '/' .. a .. '/maven-metadata.xml'

  util.http(url, function(body, err)
    if err or not body then
      return cb({}, err or 'no metadata')
    end

    local versions = {}

    for v in body:gmatch('<version>%s*([^<%s]+)%s*</version>') do
      table.insert(versions, v)
    end

    table.sort(versions, function(x, y)
      return M.compare(x, y) > 0
    end)

    store(key, versions)
    cb(versions)
  end)
end

---The newest version worth upgrading to from `current`: no pre-releases unless
---`current` is one.
---@param versions string[] newest first
---@param current? string
---@return string|nil
function M.latest_stable(versions, current)
  local allow_pre = current and M.is_prerelease(current)

  for _, v in ipairs(versions) do
    if allow_pre or not M.is_prerelease(v) then
      return v
    end
  end
end

---@param g string
---@param a string
---@param cb fun(version: string|nil)
---@param current? string
function M.latest(g, a, cb, current)
  M.versions(g, a, function(versions)
    cb(M.latest_stable(versions, current))
  end)
end

local inflight = {} ---@type table<string, boolean>

---Cached search results right away, or nil while a fetch runs in the background.
---For completion, which must never wait on the network.
---@param q string
---@param opts? { rows?: integer, packaging?: string }
---@param on_ready? fun() called when a fetch started here finishes
---@return java-tools.Artifact[]|nil
function M.peek_search(q, opts, on_ready)
  local key = 'peek-' .. q .. vim.inspect(opts or {})

  if inflight[key] then
    return nil
  end

  local result
  local sync = true

  inflight[key] = true
  M.search(q, function(r)
    inflight[key] = nil

    if sync then
      result = r
    elseif on_ready then
      on_ready()
    end
  end, opts)

  sync = false

  return result
end

---Cached versions right away, or nil while a fetch runs.
---@param g string
---@param a string
---@param on_ready? fun()
---@return string[]|nil
function M.peek_versions(g, a, on_ready)
  local key = 'versions-' .. g .. '-' .. a
  local hit = cached(key, DAY)

  if hit then
    return hit
  end

  if not inflight[key] then
    inflight[key] = true
    M.versions(g, a, function()
      inflight[key] = nil

      if on_ready then
        on_ready()
      end
    end)
  end
end

---Runs `jobs` (functions taking a done callback) at most `limit` at a time.
---@param jobs fun(done: fun())[]
---@param limit integer
---@param on_done fun()
function M.parallel(jobs, limit, on_done)
  local next_i, running, finished = 1, 0, 0

  if #jobs == 0 then
    return on_done()
  end

  local function pump()
    while running < limit and next_i <= #jobs do
      local job = jobs[next_i]
      next_i = next_i + 1
      running = running + 1

      job(function()
        running = running - 1
        finished = finished + 1

        if finished == #jobs then
          on_done()
        else
          pump()
        end
      end)
    end
  end

  pump()
end

---Coordinates a Spring Boot version manages: `g:a` of each managed artifact,
---plus `g:*` for every group an imported BOM covers.
---@param boot string Spring Boot version
---@param cb fun(managed: table<string, boolean>)
function M.boot_managed(boot, cb)
  local key = 'boot-managed-' .. boot
  local hit = cached(key, 3650 * DAY)

  if hit then
    return cb(hit)
  end

  local url = ('%sorg/springframework/boot/spring-boot-dependencies/%s/spring-boot-dependencies-%s.pom'):format(
    M.REPO,
    boot,
    boot
  )

  util.http(url, function(body)
    local managed = {}
    local dm = (body or ''):match('<dependencyManagement>(.-)</dependencyManagement>') or ''

    for dep in dm:gmatch('<dependency>(.-)</dependency>') do
      local g = dep:match('<groupId>%s*([^<%s]+)')
      local a = dep:match('<artifactId>%s*([^<%s]+)')

      if g and a then
        managed[g .. ':' .. a] = true

        if dep:find('<scope>%s*import%s*</scope>') then
          managed[g .. ':*'] = true
        end
      end
    end

    if next(managed) then
      store(key, managed)
    end

    cb(managed)
  end)
end

---Whether `g:a` is managed by a set from |boot_managed|.
---@param managed table<string, boolean>
---@param g string
---@param a string
---@return boolean
function M.is_managed(managed, g, a)
  return managed[g .. ':' .. a] == true or managed[g .. ':*'] == true
end

---Asks for a search term, searches live and lets the user pick an artifact and a version.
---Runs inside |java-tools.async| `run`.
---@param initial? string
---@return { g: string, a: string, v: string }|nil
function M.pick(initial)
  local async = require('java-tools.core.async')
  local ui = require('java-tools.core.ui')

  local q = initial and initial ~= '' and initial or ui.input('Search Maven Central')

  if not q then
    return nil
  end

  local results, err = async.await(M.search, q)

  if err then
    util.error('Maven Central search failed: ' .. err)
    return nil
  end

  if #results == 0 then
    util.warn('Nothing on Maven Central matches ' .. q)
    return nil
  end

  local width = 0

  for _, r in ipairs(results) do
    width = math.max(width, #(r.g .. ':' .. r.a))
  end

  local art = ui.pick_one(results, 'Artifact', function(r)
    local id = r.g .. ':' .. r.a
    return id .. string.rep(' ', width - #id + 2) .. (r.v or '')
  end)

  if not art then
    return nil
  end

  local versions = async.await(M.versions, art.g, art.a)

  if #versions == 0 then
    versions = { art.v }
  end

  local latest = M.latest_stable(versions)
  local v = ui.pick_one(versions, art.g .. ':' .. art.a .. ' version', function(x)
    return x == latest and (x .. '  (latest)') or x
  end)

  if not v then
    return nil
  end

  return { g = art.g, a = art.a, v = v }
end

return M
