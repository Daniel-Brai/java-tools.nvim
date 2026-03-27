---@mod java-tools.tools.jpa.queries queries inside Java source
---
---@brief [[
---Finds the JPQL and SQL written in Java strings: `@Query`, `@NamedQuery`,
---`@NativeQuery`, `createQuery`, `createNativeQuery` and `@Formula`. A query made of
---several concatenated literals or a text block counts as one, and every offset in it
---maps back to a buffer position.
---
---Results are cached per buffer change.
---@brief ]]

local scanner = require('java-tools.java.scanner')

local M = {}

---@class java-tools.jpa.Query
---@field text string
---@field native boolean
---@field strings java-tools.java.Token[]
---@field kind string Query, NamedQuery, createQuery, ...
---@field method? string Name of the repository method it sits on.

local ANNOTATIONS = { Query = 'value', NamedQuery = 'query', NativeQuery = 'value', NamedNativeQuery = 'query' }
local CALLS =
  { createQuery = false, createNativeQuery = true, createSelectionQuery = false, createMutationQuery = false }

local cache = {} ---@type table<integer, { tick: integer, queries: java-tools.jpa.Query[], starts: integer[] }>

---String tokens of a value from toks[i] up to `,` or `)` at depth 0.
local function collect(toks, i)
  local strings = {}
  local depth = 0

  while toks[i] do
    local t = toks[i]

    if t.t == 'op' and (t.v == '(' or t.v == '{') then
      depth = depth + 1
    elseif t.t == 'op' and (t.v == ')' or t.v == '}') then
      if depth == 0 then
        break
      end

      depth = depth - 1
    elseif t.t == 'op' and t.v == ',' and depth == 0 then
      break
    elseif t.t == 'string' or t.t == 'text' then
      strings[#strings + 1] = t
    end

    i = i + 1
  end

  return strings, i
end

---Finds queries in Java text.
---@param text string
---@return java-tools.jpa.Query[]
function M.find(text)
  local toks = scanner.tokenize(text)
  local queries = {}
  local n = #toks
  local i = 1

  while i <= n do
    local t = toks[i]

    if
      t.t == 'ident'
      and ANNOTATIONS[t.v]
      and toks[i - 1]
      and toks[i - 1].v == '@'
      and toks[i + 1]
      and toks[i + 1].v == '('
    then
      local key = ANNOTATIONS[t.v]
      local native = t.v == 'NativeQuery' or t.v == 'NamedNativeQuery'
      local j = i + 2
      local strings = {}
      local close = j

      -- Named arguments or a single value.
      if toks[j] and toks[j].t == 'ident' and toks[j + 1] and toks[j + 1].v == '=' then
        local depth = 0

        while toks[j] do
          local x = toks[j]

          if x.v == '(' then
            depth = depth + 1
          elseif x.v == ')' then
            if depth == 0 then
              break
            end

            depth = depth - 1
          end

          if depth == 0 and x.t == 'ident' and toks[j + 1] and toks[j + 1].v == '=' then
            if x.v == key or (key == 'value' and x.v == 'value') then
              strings = collect(toks, j + 2)
            elseif x.v == 'nativeQuery' and toks[j + 2] and toks[j + 2].v == 'true' then
              native = true
            end
          end

          j = j + 1
        end

        close = j
      else
        strings, close = collect(toks, j)
      end

      if #strings > 0 then
        -- The method the annotation is on: the first identifier followed by `(` after the annotation.
        local method
        local k = close + 1

        while toks[k] and k < close + 40 do
          if toks[k].t == 'ident' and toks[k + 1] and toks[k + 1].v == '(' and toks[k - 1] and toks[k - 1].v ~= '@' then
            method = toks[k].v
            break
          end

          k = k + 1
        end

        queries[#queries + 1] = {
          text = table.concat(vim.tbl_map(function(s)
            return s.v
          end, strings)),
          native = native,
          strings = strings,
          kind = t.v,
          method = method,
        }
      end

      i = close + 1
    elseif t.t == 'ident' and CALLS[t.v] ~= nil and toks[i + 1] and toks[i + 1].v == '(' then
      local strings, close = collect(toks, i + 2)

      if #strings > 0 then
        queries[#queries + 1] = {
          text = table.concat(vim.tbl_map(function(s)
            return s.v
          end, strings)),
          native = CALLS[t.v],
          strings = strings,
          kind = t.v,
        }
      end

      i = close + 1
    else
      i = i + 1
    end
  end

  return queries
end

---Queries of a buffer, cached until it changes.
---@param buf integer
---@return java-tools.jpa.Query[], integer[] line_starts
function M.of_buffer(buf)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local c = cache[buf]

  if c and c.tick == tick then
    return c.queries, c.starts
  end

  local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  local queries = M.find(text)
  local starts = scanner.line_starts(text)
  cache[buf] = { tick = tick, queries = queries, starts = starts }

  return queries, starts
end

---Buffer offset (1-based) of a query offset.
---@param q java-tools.jpa.Query
---@param offset integer 1-based in q.text
---@return integer
function M.to_buffer(q, offset)
  local acc = 0

  for _, s in ipairs(q.strings) do
    if offset <= acc + #s.v + 1 then
      return s.vs + (offset - acc) - 1
    end

    acc = acc + #s.v
  end

  local last = q.strings[#q.strings]
  return last.vs + #last.v
end

---The query under a buffer offset and the offset inside it, or nil.
---@param buf integer
---@param pos integer 1-based buffer offset of the cursor
---@return java-tools.jpa.Query|nil, integer|nil
function M.at(buf, pos)
  local queries = M.of_buffer(buf)

  for _, q in ipairs(queries) do
    local acc = 0

    for _, s in ipairs(q.strings) do
      if pos >= s.vs and pos <= s.vs + #s.v then
        return q, acc + (pos - s.vs) + 1
      end

      acc = acc + #s.v
    end
  end
end

return M
