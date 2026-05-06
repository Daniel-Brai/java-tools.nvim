---@mod java-tools.tools.database.props Spring config files
---
---@brief [[
---Reads application.properties and application.yml the way Spring Boot does, closely
---enough to find datasources: flat keys, YAML documents split by `---` with their
---`spring.config.activate.on-profile`, profile files, and `${NAME:default}` placeholders
---resolved from other keys and the environment.
---@brief ]]

local M = {}

---Unescapes a .properties value or key.
---@param s string
---@return string
local function unescape(s)
  return (
    s:gsub('\\u(%x%x%x%x)', function(h)
      return vim.fn.nr2char(tonumber(h, 16))
    end)
      :gsub('\\(.)', { t = '\t', n = '\n', r = '\r', f = '\f' })
      :gsub('\\(.)', '%1')
  )
end

---Parses .properties text into a flat table.
---@param text string
---@return table<string, string>
function M.parse_properties(text)
  local out = {}
  local lines = vim.split(text, '\r?\n')
  local i = 1

  while i <= #lines do
    local line = lines[i]:gsub('^%s+', '')
    i = i + 1

    if line ~= '' and not line:match('^[#!]') then
      -- A line ending in an odd number of backslashes continues on the next one.
      while line:match('\\+$') and #line:match('\\+$') % 2 == 1 and i <= #lines do
        line = line:sub(1, -2) .. lines[i]:gsub('^%s+', '')
        i = i + 1
      end

      local key, value
      local j = 1
      local esc = false

      while j <= #line do
        local c = line:sub(j, j)

        if esc then
          esc = false
        elseif c == '\\' then
          esc = true
        elseif c == '=' or c == ':' or c:match('%s') then
          break
        end

        j = j + 1
      end

      key = line:sub(1, j - 1)
      value = line:sub(j):gsub('^%s*[=:]?%s*', '', 1)
      out[unescape(key)] = unescape(value)
    end
  end

  return out
end

---Strips a YAML comment and quotes from a scalar.
---@param s string
---@return string|nil
local function scalar(s)
  s = vim.trim(s)

  if s == '' or s == '~' or s == 'null' then
    return nil
  end

  local q = s:sub(1, 1)

  if q == '"' or q == "'" then
    local close = s:find(q, 2, true)

    if q == "'" then
      -- '' is an escaped quote in single-quoted YAML.
      local j = 2
      local buf = {}

      while j <= #s do
        local c = s:sub(j, j)

        if c == "'" then
          if s:sub(j + 1, j + 1) == "'" then
            table.insert(buf, "'")
            j = j + 2
          else
            break
          end
        else
          table.insert(buf, c)
          j = j + 1
        end
      end

      return table.concat(buf)
    end

    local inner = s:sub(2, (close or (#s + 1)) - 1)

    return (inner:gsub('\\n', '\n'):gsub('\\t', '\t'):gsub('\\"', '"'))
  end

  s = s:gsub('%s+#.*$', '')

  return s
end

---Parses YAML text into one flat table per document. Covers the block mappings,
---lists and scalars config files use, not the whole YAML language. Lists become
---`key[0]`, `key[1]`, as in Spring's relaxed binding.
---@param text string
---@return table<string, string>[]
function M.parse_yaml(text)
  local docs = {}
  local cur = {}
  ---@type { indent: integer, key: string, item?: boolean }[]
  local stack = {}
  local counts = {} ---@type table<string, integer>

  ---Pops frames that a line at `indent` closes and returns the parent path.
  ---A list item may sit at the same indent as its key, so it only closes deeper
  ---frames and earlier items at its own indent.
  local function parent(indent, is_item)
    while #stack > 0 do
      local top = stack[#stack]

      if top.indent > indent or (top.indent == indent and (not is_item or top.item)) then
        table.remove(stack)
      else
        break
      end
    end

    return stack[#stack] and stack[#stack].key or ''
  end

  local function join(a, b)
    return a == '' and b or (a .. '.' .. b)
  end

  local function mapping(body)
    local k, v = body:match('^([^:#]-)%s*:%s+(.*)$')

    if not k then
      k = body:match('^([^:#]-)%s*:%s*$')
    end

    if k and not k:match('^["\']') or (k and k:match('^(["\']).*%1$')) then
      return k:gsub('^["\'](.*)["\']$', '%1'), v
    end
  end

  for raw in (text .. '\n'):gmatch('(.-)\r?\n') do
    if raw:match('^%-%-%-') then
      table.insert(docs, cur)
      cur, stack, counts = {}, {}, {}
    elseif not raw:match('^%s*#') and raw:match('%S') then
      local indent = #raw:match('^(%s*)')
      local body = raw:sub(indent + 1)
      local item = body:match('^%-%s+(.*)$') or (body == '-' and '' or nil)

      if item then
        local p = parent(indent, true)
        local n = counts[p] or 0
        counts[p] = n + 1
        local key = p .. '[' .. n .. ']'
        -- The item's own keys sit two columns in, after "- ".
        table.insert(stack, { indent = indent, key = key, item = true })
        local k, v = mapping(item)

        if k then
          if v and v ~= '' and not v:match('^[|>]') then
            cur[key .. '.' .. k] = scalar(v)
          else
            table.insert(stack, { indent = indent + 2, key = key .. '.' .. k })
          end
        elseif item ~= '' then
          cur[key] = scalar(item)
        end
      else
        local k, v = mapping(body)

        if k then
          local key = join(parent(indent, false), k)

          if v and v ~= '' and not v:match('^[|>]') then
            cur[key] = scalar(v)
          else
            table.insert(stack, { indent = indent, key = key })
          end
        end
      end
    end
  end

  table.insert(docs, cur)

  return vim.tbl_filter(function(d)
    return next(d) ~= nil
  end, docs)
end

---The profile a YAML document or properties file applies to, nil for always.
---@param doc table<string, string>
---@return string|nil
local function doc_profile(doc)
  return doc['spring.config.activate.on-profile'] or doc['spring.profiles']
end

---Resolves `${NAME}` and `${NAME:default}` placeholders, nested ones too.
---@param value string
---@param lookup fun(name: string): string|nil
---@param depth? integer
---@return string
function M.resolve(value, lookup, depth)
  depth = depth or 0

  if depth > 10 or type(value) ~= 'string' or not value:find('${', 1, true) then
    return value
  end

  local out = {}
  local i = 1

  while i <= #value do
    local start = value:find('${', i, true)

    if not start then
      table.insert(out, value:sub(i))
      break
    end

    table.insert(out, value:sub(i, start - 1))

    -- Find the matching brace, counting nested placeholders.
    local level, j = 0, start

    while j <= #value do
      local two = value:sub(j, j + 1)

      if two == '${' then
        level = level + 1
        j = j + 2
      elseif value:sub(j, j) == '}' then
        level = level - 1

        if level == 0 then
          break
        end

        j = j + 1
      else
        j = j + 1
      end
    end

    local inner = value:sub(start + 2, j - 1)
    local name, default = inner, nil
    local colon = inner:find(':', 1, true)

    if colon then
      name, default = inner:sub(1, colon - 1), inner:sub(colon + 1)
    end

    local v = lookup(name)

    if v == nil then
      v = default ~= nil and M.resolve(default, lookup, depth + 1) or ('${' .. inner .. '}')
    else
      v = M.resolve(v, lookup, depth + 1)
    end

    table.insert(out, v)
    i = j + 1
  end

  return table.concat(out)
end

---Relaxed environment lookup: `spring.datasource.url` also matches SPRING_DATASOURCE_URL.
---@param env table<string, string>
---@param name string
---@return string|nil
local function env_lookup(env, name)
  return env[name] or env[(name:gsub('[.%-]', '_'):upper())]
end

---@class java-tools.db.Config
---@field props table<string, string> Merged and resolved.
---@field profiles string[] Active profiles.
---@field files string[] Files read, in order.

---Reads the Spring config of a resources folder for the given profiles.
---@param dir string src/main/resources
---@param profiles? string[] Active profiles. Defaults to spring.profiles.active.
---@param env? table<string, string> Defaults to the process environment.
---@param read? fun(path: string): string|nil
---@return java-tools.db.Config
function M.load(dir, profiles, env, read)
  env = env or vim.fn.environ()
  read = read
    or function(p)
      local fd = io.open(p, 'rb')

      if not fd then
        return nil
      end

      local s = fd:read('*a')
      fd:close()

      return s
    end

  local merged = {}
  local files = {}

  local function read_docs(name)
    local docs = {}

    for _, ext in ipairs { 'properties', 'yml', 'yaml' } do
      local path = dir .. '/' .. name .. '.' .. ext
      local text = read(path)

      if text then
        table.insert(files, path)

        if ext == 'properties' then
          -- `#---` splits a .properties file into documents too.
          for _, part in ipairs(vim.split(text, '\n#%-%-%-[^\n]*\n')) do
            table.insert(docs, M.parse_properties(part))
          end
        else
          vim.list_extend(docs, M.parse_yaml(text))
        end
      end
    end

    return docs
  end

  local base = read_docs('application')

  -- Profiles: given, or from the environment, or from the files themselves.
  if not profiles then
    local active = env.SPRING_PROFILES_ACTIVE

    if not active then
      for _, doc in ipairs(base) do
        if not doc_profile(doc) and doc['spring.profiles.active'] then
          active = doc['spring.profiles.active']
        end
      end
    end

    profiles = {}

    for p in (active or ''):gmatch('[^,%s]+') do
      table.insert(profiles, p)
    end
  end

  local function applies(doc)
    local p = doc_profile(doc)

    if not p then
      return true
    end

    for want in p:gmatch('[^,%s]+') do
      local negate = want:sub(1, 1) == '!'
      local name = negate and want:sub(2) or want
      local on = vim.list_contains(profiles, name)

      if on ~= negate then
        return true
      end
    end

    return false
  end

  for _, doc in ipairs(base) do
    if applies(doc) then
      merged = vim.tbl_extend('force', merged, doc)
    end
  end

  for _, p in ipairs(profiles) do
    for _, doc in ipairs(read_docs('application-' .. p)) do
      if applies(doc) then
        merged = vim.tbl_extend('force', merged, doc)
      end
    end
  end

  local function lookup(name)
    return env_lookup(env, name) or merged[name]
  end

  local resolved = {}

  for k, v in pairs(merged) do
    -- Environment variables override files, as with Spring's relaxed binding.
    resolved[k] = M.resolve(env_lookup(env, k) or v, lookup)
  end

  return { props = resolved, profiles = profiles, files = files }
end

return M
