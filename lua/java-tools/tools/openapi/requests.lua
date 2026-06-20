---@mod java-tools.tools.openapi.requests an .http file for every endpoint
---
---@brief [[
---Writes one request per operation in the format kulala.nvim, rest.nvim, IntelliJ and
---the VS Code REST Client read. Path variables and required query parameters get
---example values, bodies get an example built from their schema, and secured APIs
---send `Authorization: Bearer {{token}}`.
---@brief ]]

local yaml = require('java-tools.tools.openapi.yaml')

local M = {}

local MAX_DEPTH = 4

---Follows a `$ref` into the document's components.
---@param doc table
---@param schema table
---@return table
local function resolve(doc, schema)
  local ref = schema['$ref']

  if not ref then
    return schema
  end

  local name = ref:match('([^/]+)$')
  local schemas = doc.components and doc.components.schemas or {}

  return schemas[name] or {}
end

local STRING_EXAMPLES = {
  date = '2026-01-01',
  ['date-time'] = '2026-01-01T09:00:00Z',
  time = '09:00:00',
  email = 'user@example.com',
  uuid = '3fa85f64-5717-4562-b3fc-2c963f66afa6',
  uri = 'https://example.com',
  binary = '',
  byte = '',
}

---An example value for a schema.
---@param doc table
---@param schema table
---@param depth? integer
---@return any
function M.example(doc, schema, depth)
  depth = depth or 0
  schema = resolve(doc, schema or {})

  if schema.example ~= nil then
    return schema.example
  end

  if schema.default ~= nil then
    return schema.default
  end

  if type(schema.enum) == 'table' and schema.enum[1] ~= nil then
    return schema.enum[1]
  end

  local t = schema.type

  if t == 'string' then
    return STRING_EXAMPLES[schema.format] or 'string'
  elseif t == 'integer' then
    return schema.minimum or 0
  elseif t == 'number' then
    return schema.minimum or 0.0
  elseif t == 'boolean' then
    return true
  elseif t == 'array' then
    if depth >= MAX_DEPTH then
      return yaml.list()
    end

    return yaml.list { M.example(doc, schema.items or {}, depth + 1) }
  end

  local out = yaml.map()

  if depth >= MAX_DEPTH or type(schema.properties) ~= 'table' then
    return out
  end

  for _, k in ipairs(yaml.keys(schema.properties)) do
    out[k] = M.example(doc, schema.properties[k], depth + 1)
  end

  return out
end

---The URL of an operation, with example path values and required query parameters.
---@param doc table
---@param path string
---@param op table
---@return string
local function url(doc, path, op)
  local query = {}
  local values = {}

  for _, p in ipairs(op.parameters or {}) do
    local value = M.example(doc, p.schema or {})

    if type(value) == 'table' then
      value = ''
    end

    if p['in'] == 'path' then
      values[p.name] = tostring(value == 0 and 1 or value)
    elseif p['in'] == 'query' and p.required then
      query[#query + 1] = p.name .. '=' .. vim.uri_encode(tostring(value))
    end
  end

  local filled = path:gsub('{([%w_]+)}', function(name)
    return values[name] or '1'
  end)

  return '{{host}}' .. filled .. (#query > 0 and ('?' .. table.concat(query, '&')) or '')
end

---The text of the .http file.
---@param doc table
---@return string text, integer requests
function M.text(doc)
  local server = doc.servers and doc.servers[1] and doc.servers[1].url or 'http://localhost:8080'
  local secured = doc.security ~= nil and #doc.security > 0
  local lines = { '@host = ' .. server }

  if secured then
    lines[#lines + 1] = '@token = '
  end

  local count = 0

  for _, path in ipairs(yaml.keys(doc.paths or {})) do
    local item = doc.paths[path]

    for _, verb in ipairs(yaml.keys(item)) do
      local op = item[verb]
      count = count + 1
      lines[#lines + 1] = ''
      lines[#lines + 1] = '### '
        .. (op.operationId or verb)
        .. (op.tags and op.tags[1] and ('  (' .. op.tags[1] .. ')') or '')
      lines[#lines + 1] = verb:upper() .. ' ' .. url(doc, path, op)

      if secured then
        lines[#lines + 1] = 'Authorization: Bearer {{token}}'
      end

      local body = op.requestBody and op.requestBody.content

      if body and body['application/json'] then
        lines[#lines + 1] = 'Content-Type: application/json'
        lines[#lines + 1] = ''
        local example = M.example(doc, body['application/json'].schema or {})
        vim.list_extend(lines, vim.split(vim.trim(yaml.encode_json(example)), '\n', { plain = true }))
      elseif body and body['multipart/form-data'] then
        lines[#lines + 1] = 'Content-Type: multipart/form-data; boundary=boundary'
        lines[#lines + 1] = ''
        lines[#lines + 1] = '--boundary'
        lines[#lines + 1] = 'Content-Disposition: form-data; name="file"; filename="file.txt"'
        lines[#lines + 1] = ''
        lines[#lines + 1] = '< ./file.txt'
        lines[#lines + 1] = '--boundary--'
      end
    end
  end

  return table.concat(lines, '\n') .. '\n', count
end

return M
