---@mod java-tools.tools.jpa.capture.store captured statements
---
---@brief [[
---Keeps the statements the application ran, newest last, up to a cap. A select that runs
---again and again with other values in one transaction of one connection is flagged N+1
---from its third run, the first two flagged with it.
---@brief ]]

local nplus1 = require('java-tools.tools.jpa.console.nplus1')

local M = {}

M.CAP = 5000

local MAX_GROUPS = 20000

---@class java-tools.capture.Record
---@field n integer Number in the capture.
---@field kind string executeQuery, executeUpdate, executeBatch, execute
---@field sql string
---@field values? { [1]: string, [2]: string|nil }[]
---@field batch? { [1]: string, [2]: string|nil }[][]
---@field batched? integer
---@field ms number
---@field rows? integer
---@field error? string
---@field conn integer
---@field tx integer
---@field thread string
---@field via? string query, load or flush
---@field frames? string[] `class|method|line`, innermost first
---@field sampled? boolean The frames are those of an earlier run of the same SQL.
---@field at integer Epoch milliseconds.
---@field end_tx? string commit or rollback, on the last statement of its transaction
---@field group? table The statements sharing its SQL in its transaction.
---@field place? string|false Cached by M.place.
---@field vline? integer Line of its summary in a view, counting trimmed lines.

---@class java-tools.capture.Store
---@field records java-tools.capture.Record[]
---@field first integer Index of the oldest kept record.
---@field top integer Index of the newest.
---@field count integer Statements seen, kept or not.
---@field dropped integer Records the application dropped because Neovim was slow.
---@field nplus1 integer Groups flagged.
---@field groups table<string, table<string, table>> By `connection:transaction`, then SQL.
---@field open integer Transactions in groups.
---@field lasts integer Entries in last.
---@field last table<integer, java-tools.capture.Record> Last statement of each connection.

---@return java-tools.capture.Store
function M.new()
  return {
    records = {},
    first = 1,
    top = 0,
    count = 0,
    dropped = 0,
    nplus1 = 0,
    groups = {},
    open = 0,
    last = {},
    lasts = 0,
  }
end

---Whether a statement message has what the view needs. One that doesn't is dropped.
---@param m table
---@return boolean
local function valid(m)
  return type(m.sql) == 'string'
    and type(m.ms) == 'number'
    and type(m.conn) == 'number'
    and type(m.tx) == 'number'
    and (m.frames == nil or type(m.frames) == 'table')
    and (m.values == nil or type(m.values) == 'table')
end

---@param store java-tools.capture.Store
---@param r java-tools.capture.Record
---@param flagged java-tools.capture.Record[] Gets the earlier statements of a group that turns N+1.
local function group(store, r, flagged)
  if r.kind ~= 'executeQuery' and not (r.kind == 'execute' and r.sql:match('^%s*[Ss][Ee][Ll]')) then
    return
  end

  local tx = r.conn .. ':' .. r.tx
  local groups = store.groups[tx]

  if not groups then
    -- Connections that never commit, reads outside a transaction, leave their groups here.
    if store.open >= MAX_GROUPS then
      store.groups, store.last, store.open = {}, {}, 0
    end

    groups = {}
    store.groups[tx] = groups
    store.open = store.open + 1
  end

  local g = groups[r.sql]

  if not g then
    g = { count = 0, sql = nplus1.normalize(r.sql), early = {} }
    groups[r.sql] = g
  end

  g.count = g.count + 1
  r.group = g

  if g.count < nplus1.THRESHOLD then
    g.early[#g.early + 1] = r
  elseif g.count == nplus1.THRESHOLD then
    store.nplus1 = store.nplus1 + 1
    vim.list_extend(flagged, g.early)
    g.early = nil
  end
end

---Adds what the application sent. Returns how many records were added, how many left from
---the front, and the earlier records that became part of an N+1, whose lines a view rewrites.
---@param store java-tools.capture.Store
---@param msgs table[]
---@return integer added, integer removed, java-tools.capture.Record[] flagged
function M.add(store, msgs)
  local added, flagged = 0, {}

  for _, m in ipairs(msgs) do
    if m.t == 'stmt' and not valid(m) then
      store.dropped = store.dropped + 1
    elseif m.t == 'stmt' then
      store.count = store.count + 1
      m.n = store.count
      group(store, m, flagged)
      store.top = store.top + 1
      store.records[store.top] = m

      -- Autocommit connections never send a commit, so this is bounded with the groups.
      if not store.last[m.conn] then
        store.lasts = store.lasts + 1

        if store.lasts > MAX_GROUPS then
          store.last, store.lasts = {}, 1
        end
      end

      store.last[m.conn] = m
      added = added + 1
    elseif m.t == 'tx' then
      local last = store.last[m.conn]

      if last and last.tx == m.tx then
        last.end_tx = m.kind
      end

      store.last[m.conn] = nil

      -- A transaction that ended can't grow, so its groups are no longer needed for lookups.
      local tx = m.conn .. ':' .. m.tx

      if store.groups[tx] then
        store.groups[tx] = nil
        store.open = store.open - 1
      end
    elseif m.t == 'dropped' then
      store.dropped = store.dropped + (m.count or 0)
    end
  end

  local removed = 0
  local over = store.top - store.first + 1 - M.CAP

  while removed < over do
    store.records[store.first] = nil
    store.first = store.first + 1
    removed = removed + 1
  end

  -- Indexes grow without bound otherwise; compacting now and then keeps adds cheap.
  if store.first > M.CAP then
    store.records = vim.list_slice(store.records, store.first, store.top)
    store.top = store.top - store.first + 1
    store.first = 1
  end

  return added, removed, flagged
end

---Whether a record runs as part of an N+1.
---@param r java-tools.capture.Record
---@return boolean
function M.is_nplus1(r)
  return r.group ~= nil and r.group.count >= nplus1.THRESHOLD
end

---The records kept, oldest first.
---@param store java-tools.capture.Store
---@return fun(): integer|nil, java-tools.capture.Record
function M.each(store)
  local i = store.first - 1

  return function()
    i = i + 1
    local r = store.records[i]

    if r then
      return i, r
    end
  end
end

---The records numbered after `n`, oldest first.
---@param store java-tools.capture.Store
---@param n integer
---@return fun(): integer|nil, java-tools.capture.Record
function M.since(store, n)
  local newest = store.records[store.top]
  -- Every statement is kept and numbered in order, so a number maps to an index.
  local i = newest and math.max(store.first, store.top - (newest.n - n) + 1) - 1 or store.top

  return function()
    i = i + 1
    local r = store.records[i]

    if r then
      return i, r
    end
  end
end

---@param store java-tools.capture.Store
function M.clear(store)
  store.records, store.first, store.top, store.groups, store.open, store.last, store.lasts, store.nplus1 =
    {}, 1, 0, {}, 0, {}, 0, 0
end

---Where in the project a record came from: the nearest frame of the project with a line,
---as `Class.method:line`, or nil. Worked out once per record.
---@param r java-tools.capture.Record
---@return string|nil
function M.place(r)
  if r.place == nil then
    r.place = false

    for _, f in ipairs(r.frames or {}) do
      local class, method, line = f:match('^([^|]*)|([^|]*)|(%d+)$')

      if class and line ~= '0' and not class:find('$Proxy', 1, true) then
        r.place = ('%s.%s:%s'):format((class:match('[^.]+$'):gsub('%$%$.*', '')), method, line)
        break
      end
    end
  end

  return r.place or nil
end

---The frames of a record, innermost first.
---@param r java-tools.capture.Record
---@return { class: string, method: string, line: integer, proxy: boolean }[]
function M.frames(r)
  local out = {}

  for _, f in ipairs(r.frames or {}) do
    local class, method, line = f:match('^(.-)|(.-)|(%-?%d+)$')

    if class then
      out[#out + 1] = {
        class = class,
        method = method,
        line = tonumber(line) --[[@as integer]],
        proxy = class:find('$Proxy', 1, true) ~= nil,
      }
    end
  end

  return out
end

return M
