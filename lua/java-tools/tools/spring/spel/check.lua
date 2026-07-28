---@mod java-tools.tools.spring.spel.check expression checks
---
---@brief [[
---Syntax errors from the parser, then what the context knows: functions of the root
---object and their argument counts, `#variables`, variables the context has but not
---here (like `#result` outside `unless`), beans, and strings like role names.
---@brief ]]

local parser = require('java-tools.tools.spring.spel.parser')
local scope_mod = require('java-tools.tools.spring.spel.scope')

local M = {}

local ERROR, WARN = 1, 2

---@class java-tools.spel.Problem
---@field s integer Offset in the expression.
---@field e integer
---@field severity integer
---@field message string

---@param n integer
---@param fn java-tools.spel.Function
local function arity_ok(n, fn)
  return (fn.min == nil or n >= fn.min) and (fn.max == nil or n <= fn.max)
end

---@param fn java-tools.spel.Function
local function arity_text(fn)
  if fn.min == fn.max then
    return tostring(fn.min)
  elseif fn.max == nil then
    return ('%d or more'):format(fn.min or 0)
  end

  return ('%d to %d'):format(fn.min or 0, fn.max)
end

local function bean_names(model)
  local names = {}

  for _, b in ipairs(model.beans or {}) do
    names[b.name] = true
  end

  return names
end

---Problems in one expression.
---@param site java-tools.spel.Site
---@param text string
---@param scope java-tools.spel.Scope
---@param model java-tools.index.Model
---@return java-tools.spel.Problem[]
function M.expression(site, text, scope, model)
  local parsed = parser.parse(text)
  local out = {}

  local function push(name, severity, message)
    out[#out + 1] = { s = name.s, e = name.e, severity = severity, message = message }
  end

  for _, err in ipairs(parsed.errors) do
    push(err, ERROR, err.message)
  end

  for _, call in ipairs(parsed.calls) do
    local fn = scope.functions[call.name]

    if not fn then
      if scope.strict then
        push(call, ERROR, ("'%s()' is not a function here"):format(call.name))
      end
    elseif not arity_ok(call.args, fn) then
      push(call, WARN, ("'%s' takes %s arguments, not %d"):format(call.name, arity_text(fn), call.args))
    end
  end

  if scope.strict then
    local unavailable_props = scope.unavailable_properties or {}

    for _, prop in ipairs(parsed.props) do
      if unavailable_props[prop.name] then
        push(prop, ERROR, unavailable_props[prop.name])
      elseif not scope.properties[prop.name] and not scope.functions[prop.name] then
        push(prop, ERROR, ("'%s' is not known here"):format(prop.name))
      end
    end
  end

  local variables = scope_mod.variables(scope, site)
  local unavailable = scope.unavailable or {}

  for _, var in ipairs(parsed.vars) do
    -- On a class-level annotation the parameters of each method count, so any name may be one.
    local any_param = scope.params and not site.method

    if unavailable[var.name] then
      push(var, ERROR, unavailable[var.name])
    elseif not variables[var.name] and not any_param then
      push(var, ERROR, ("'#%s' is not a variable here"):format(var.name))
    end
  end

  local beans = bean_names(model)

  -- In @Value a bare name is a bean, like #{bookService.count()}.
  if scope.bare_beans then
    for _, prop in ipairs(parsed.props) do
      if not scope.properties[prop.name] and not beans[prop.name] then
        push(prop, WARN, ("No bean called '%s' in this project"):format(prop.name))
      end
    end
  end

  for _, bean in ipairs(parsed.beans) do
    if bean.name ~= '' and not beans[bean.name] then
      push(bean, WARN, ("No bean called '%s' in this project"):format(bean.name))
    end
  end

  if site.context.check_string then
    for _, arg in ipairs(parsed.strings) do
      local message = site.context.check_string(site, model, arg.fn, arg.tok.v)

      if message then
        push(arg.tok, WARN, message)
      end
    end
  end

  return out
end

---Problems of a whole site, with offsets in the site text.
---@param site java-tools.spel.Site
---@param model java-tools.index.Model
---@return java-tools.spel.Problem[]
function M.site(site, model)
  local out = {}

  if site.mode == 'plain' then
    local message = site.context.check_string and site.context.check_string(site, model, nil, site.text)

    if message then
      out[1] = { s = 1, e = #site.text, severity = WARN, message = message }
    end

    return out
  end

  local scope = site.context.scope(site, model)

  for _, seg in ipairs(site.segments) do
    if seg.open then
      out[#out + 1] = { s = seg.s - 2, e = seg.s - 1, severity = ERROR, message = "Missing '}' to close '#{'" }
    end

    for _, p in ipairs(M.expression(site, seg.text, scope, model)) do
      p.s = p.s + seg.s - 1
      p.e = p.e + seg.s - 1
      out[#out + 1] = p
    end
  end

  return out
end

return M
