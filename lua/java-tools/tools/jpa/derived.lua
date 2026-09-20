---@mod java-tools.tools.jpa.derived Spring Data query methods
---
---@brief [[
---Reads Spring Data derived query method names like
---`findDistinctTop3ByCompanyNameAndStatusInOrderByPostedDateDesc` against the
---repository's entity: every property must exist, nested ones too.
---
---Also proposes how a half-typed method name can go on.
---@brief ]]

local M = {}

M.SUBJECTS = { 'find', 'read', 'get', 'query', 'search', 'stream', 'count', 'exists', 'delete', 'remove' }

-- Longest first, so `LessThanEqual` wins over `LessThan`.
M.OPERATORS = {
  'IsNotEmpty',
  'NotEmpty',
  'IsEmpty',
  'Empty',
  'IsNotNull',
  'NotNull',
  'IsNull',
  'Null',
  'IsLessThanEqual',
  'LessThanEqual',
  'IsLessThan',
  'LessThan',
  'IsGreaterThanEqual',
  'GreaterThanEqual',
  'IsGreaterThan',
  'GreaterThan',
  'IsBefore',
  'Before',
  'IsAfter',
  'After',
  'IsBetween',
  'Between',
  'IsNotLike',
  'NotLike',
  'IsLike',
  'Like',
  'IsStartingWith',
  'StartingWith',
  'StartsWith',
  'IsEndingWith',
  'EndingWith',
  'EndsWith',
  'IsNotContaining',
  'NotContaining',
  'IsContaining',
  'Containing',
  'Contains',
  'IsNotIn',
  'NotIn',
  'IsIn',
  'In',
  'IsTrue',
  'True',
  'IsFalse',
  'False',
  'Exists',
  'Matches',
  'Regex',
  'IsWithin',
  'Within',
  'IsNear',
  'Near',
  'IsNot',
  'Not',
  'Equals',
  'Is',
}

local SUFFIXES = { 'AllIgnoringCase', 'AllIgnoreCase', 'IgnoringCase', 'IgnoreCase' }

---Resolves a capitalised property path like `CompanyName` or `Company_Name` on an entity.
---@param model java-tools.index.Model
---@param ent java-tools.index.Entity
---@param part string
---@return java-tools.index.Attribute[]|nil path
function M.property(model, ent, part)
  if part == '' or not ent then
    return nil
  end

  local jpql = require('java-tools.tools.jpa.jpql')

  -- Explicit traversal with underscores.
  if part:find('_', 1, true) then
    local head, rest = part:match('^([^_]+)_(.+)$')
    local attr = ent.by_name[head:sub(1, 1):lower() .. head:sub(2)]

    if not attr then
      return nil
    end

    local sub = M.property(model, jpql.entity(model, attr.target), rest)
    return sub and { attr, unpack(sub) } or nil
  end

  local whole = ent.by_name[part:sub(1, 1):lower() .. part:sub(2)]

  if whole then
    return { whole }
  end

  -- Split at each capital from the right: AddressZipCode tries AddressZip+Code, then Address+ZipCode.
  for k = #part, 2, -1 do
    if part:sub(k, k):match('%u') then
      local head = part:sub(1, k - 1)
      local attr = ent.by_name[head:sub(1, 1):lower() .. head:sub(2)]

      if attr then
        local target = jpql.entity(model, attr.target)
        local sub = target and M.property(model, target, part:sub(k))

        if sub then
          return { attr, unpack(sub) }
        end
      end
    end
  end

  return nil
end

---Splits a criteria part into its property and operator: `NameIgnoreCase` gives `Name`, `IgnoreCase`.
---@param part string
---@return string property, string|nil operator
function M.split_operator(part)
  local suffix = ''

  for _, s in ipairs(SUFFIXES) do
    if part:sub(-#s) == s and #part > #s then
      suffix = s
      part = part:sub(1, -#s - 1)
      break
    end
  end

  for _, op in ipairs(M.OPERATORS) do
    if part:sub(-#op) == op and #part > #op then
      return part:sub(1, -#op - 1), op .. suffix
    end
  end

  return part, suffix ~= '' and suffix or nil
end

---Splits on And/Or not preceded by a lowercase letter that would make it part of a word.
---`OrderBy` is left alone by the caller.
---@param s string
---@return { text: string, start: integer }[]
function M.split_criteria(s)
  local parts = {}
  local start = 1
  local i = 1

  while i <= #s do
    local and_ = s:sub(i, i + 2) == 'And' and (s:sub(i + 3, i + 3):match('%u') or i + 3 > #s)
    local or_ = s:sub(i, i + 1) == 'Or' and (s:sub(i + 2, i + 2):match('%u') or i + 2 > #s)

    if i > start and (and_ or or_) then
      parts[#parts + 1] = { text = s:sub(start, i - 1), start = start }
      i = i + (and_ and 3 or 2)
      start = i
    else
      i = i + 1
    end
  end

  parts[#parts + 1] = { text = s:sub(start), start = start }

  return parts
end

---Splits what follows `OrderBy` into its properties and directions: `AuthorDescYearAsc` gives
---`Author` descending and `Year` ascending.
---@param order string
---@return { property: string, start: integer, desc: boolean }[]
function M.order_parts(order)
  local out = {}
  local i = 1

  while i <= #order do
    local seg_end = #order
    local dir_len = 0
    local desc = false
    local a = order:find('Asc', i, true)
    local d = order:find('Desc', i, true)
    local cut

    if a and (not d or a < d) and (order:sub(a + 3, a + 3) == '' or order:sub(a + 3, a + 3):match('%u')) then
      cut, dir_len = a, 3
    elseif d and (order:sub(d + 4, d + 4) == '' or order:sub(d + 4, d + 4):match('%u')) then
      cut, dir_len, desc = d, 4, true
    end

    if cut then
      seg_end = cut - 1
    end

    local prop = order:sub(i, seg_end)

    if prop ~= '' then
      out[#out + 1] = { property = prop, start = i, desc = desc }
    end

    i = seg_end + 1 + dir_len
  end

  return out
end

---@class java-tools.derived.Result
---@field ok boolean
---@field subject? string
---@field problems { s: integer, e: integer, message: string }[] Offsets inside the name, 1-based.
---@field properties { s: integer, e: integer, path: java-tools.index.Attribute[] }[]

---Checks a method name. Returns nil when it is not a derived query.
---@param model java-tools.index.Model
---@param ent java-tools.index.Entity
---@param name string
---@return java-tools.derived.Result|nil
function M.check(model, ent, name)
  local subject

  for _, s in ipairs(M.SUBJECTS) do
    if name:sub(1, #s) == s and (name:sub(#s + 1, #s + 1):match('[%uB]') or name:sub(#s + 1) == '') then
      subject = s
      break
    end
  end

  if not subject then
    return nil
  end

  local by = name:find('By', #subject + 1, true)

  if not by then
    -- findAll, countAll, deleteAll... are plain repository methods.
    return nil
  end

  local res = { ok = true, subject = subject, problems = {}, properties = {} }
  local rest_start = by + 2
  local rest = name:sub(rest_start)
  local order_at = rest:find('OrderBy', 1, true)
  local criteria = order_at and rest:sub(1, order_at - 1) or rest
  local order = order_at and rest:sub(order_at + 7) or nil

  if criteria ~= '' then
    for _, part in ipairs(M.split_criteria(criteria)) do
      local prop = M.split_operator(part.text)
      local path = M.property(model, ent, prop)
      local s = rest_start + part.start - 1

      if path then
        res.properties[#res.properties + 1] = { s = s, e = s + #prop - 1, path = path }
      else
        res.ok = false
        res.problems[#res.problems + 1] = {
          s = s,
          e = s + #prop - 1,
          message = ("No property '%s' on %s"):format(prop:sub(1, 1):lower() .. prop:sub(2), ent.class),
        }
      end
    end
  end

  if order then
    local base = rest_start + order_at + 6

    for _, seg in ipairs(M.order_parts(order)) do
      local path = M.property(model, ent, seg.property)
      local s = base + seg.start - 1

      if path then
        res.properties[#res.properties + 1] = { s = s, e = s + #seg.property - 1, path = path }
      else
        res.ok = false
        res.problems[#res.problems + 1] = {
          s = s,
          e = s + #seg.property - 1,
          message = ("No property '%s' on %s to order by"):format(
            seg.property:sub(1, 1):lower() .. seg.property:sub(2),
            ent.class
          ),
        }
      end
    end
  end

  return res
end

---How a partial method name can go on.
---@param model java-tools.index.Model
---@param ent java-tools.index.Entity
---@param word string the partial name
---@return { label: string, detail: string }[]
function M.complete(model, ent, word)
  local out = {}
  local jpql = require('java-tools.tools.jpa.jpql')

  local function cap(s)
    return s:sub(1, 1):upper() .. s:sub(2)
  end

  local function add(label, detail)
    out[#out + 1] = { label = label, detail = detail }
  end

  -- Before `By`: offer subjects.
  if not word:find('By', 2, true) then
    for _, s in ipairs(M.SUBJECTS) do
      if vim.startswith(s, word) or vim.startswith(word, s) then
        for _, mid in ipairs { '', 'Distinct', 'First', 'Top10', 'All' } do
          if mid ~= 'All' then
            add(s .. mid .. 'By', 'query method')
          end
        end
      end
    end

    return out
  end

  -- Find where the last part starts.
  local last_sep = 0

  for _, sep in ipairs { 'By', 'And', 'Or', 'OrderBy', 'Asc', 'Desc' } do
    local from = 1

    while true do
      local s, e = word:find(sep, from, true)

      if not s then
        break
      end

      local after = word:sub(e + 1, e + 1)

      if after == '' or after:match('%u') then
        if e > last_sep then
          last_sep = e
        end
      end

      from = s + 1
    end
  end

  local head = word:sub(1, last_sep)
  local partial = word:sub(last_sep + 1)
  local in_order = head:find('OrderBy', 1, true) ~= nil

  -- Properties, nested one level through relations.
  local function props(prefix_ent, prefix)
    for _, a in ipairs(prefix_ent.attributes) do
      if a.kind ~= 'transient' then
        local name = prefix .. cap(a.name)

        if vim.startswith(name, partial) then
          add(head .. name, a.type)
        end

        if a.kind == 'relation' or a.kind == 'embedded' then
          local target = jpql.entity(model, a.target)

          if target and prefix == '' and vim.startswith(cap(a.name), partial:sub(1, #a.name)) then
            for _, b in ipairs(target.attributes) do
              local nested = cap(a.name) .. cap(b.name)

              if vim.startswith(nested, partial) and b.kind ~= 'transient' then
                add(head .. nested, a.target .. '.' .. b.name)
              end
            end
          end
        end
      end
    end
  end

  local resolved = partial ~= '' and M.property(model, ent, (M.split_operator(partial)))

  if resolved and #partial > 0 then
    local _, op = M.split_operator(partial)

    if in_order then
      add(word .. 'Asc', 'ascending')
      add(word .. 'Desc', 'descending')
    else
      if not op then
        for _, o in ipairs(M.OPERATORS) do
          if not o:match('^Is') and o ~= 'Equals' then
            add(word .. o, 'operator')
          end
        end

        add(word .. 'IgnoreCase', 'operator')
      end

      add(word .. 'And', 'and')
      add(word .. 'Or', 'or')
      add(word .. 'OrderBy', 'order by')
    end
  end

  props(ent, '')

  return out
end

return M
